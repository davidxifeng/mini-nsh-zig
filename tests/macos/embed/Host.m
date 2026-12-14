// External client. Only the installed public header and dylib are available.
#import <NSHAppView.h>
#include <assert.h>
#include <stdio.h>
#include <mach/mach.h>
#include <sys/resource.h>

static NSView *find(NSView *parent, NSString *label) {
    if ([parent.accessibilityLabel isEqual:label] ||
        ([parent isKindOfClass:NSTextField.class] && [[(NSTextField *)parent stringValue] isEqual:label])) return parent;
    for (NSView *v in parent.subviews) {
        NSView *hit = find(v, label);
        if (hit) return hit;
    }
    return nil;
}

static void pump(void) {
    @autoreleasepool {
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                              beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    }
}

static void dump(NSView *v) {
    fprintf(stderr, "%s %s %s\n", NSStringFromClass(v.class).UTF8String,
            NSStringFromRect(v.frame).UTF8String, v.accessibilityLabel.UTF8String ?: "-");
    for (NSView *child in v.subviews) dump(child);
}

static NSView *waitFor(NSView *parent, NSString *label) {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 6;
    do {
        NSView *hit = find(parent,label);
        if (hit) return hit;
        pump();
    } while (NSProcessInfo.processInfo.systemUptime < deadline);
    fprintf(stderr,"missing %s\n",label.UTF8String);
    dump(parent);
    abort();
}

static void checkFrame(NSHAppView *app) {
    NSView *fill = waitFor(app,@"fill");
    NSRect frame = [fill convertRect:fill.bounds toView:app];
    assert(NSEqualRects(frame,app.bounds));
}

// Invoke the native responder with coordinates in its borrowed window.
// Never submit a mouse event to the system or move the user's pointer.
static void click(NSView *button) {
    NSPoint point = [button convertPoint:NSMakePoint(NSMidX(button.bounds), NSMidY(button.bounds)) toView:nil];
    for (int up = 0; up < 2; up++) {
        NSEvent *event = [NSEvent mouseEventWithType:up ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDown
            location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:button.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:up ? 0 : 1];
        if (up) [button mouseUp:event];
        else [button mouseDown:event];
    }
}

static void typeDraft(NSHAppView *app, NSString *text) {
    NSTextField *field = (NSTextField *)waitFor(app, @"draft");
    assert([field isKindOfClass:NSTextField.class]);
    field.stringValue = text;
    [field.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    waitFor(app, [@"press " stringByAppendingString:text]);
}

static void reload(NSHAppView *app, NSData *code, NSString *label) {
    NSView *button = waitFor(app, label);
    NSTextField *field = (NSTextField *)waitFor(app, @"draft");
    assert(![app reloadBundle:NSData.data]);
    assert([app reloadBundle:code]);
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 6;
    while (button.window && NSProcessInfo.processInfo.systemUptime < deadline) pump();
    NSView *next = waitFor(app, label);
    assert(next != button && !button.window && ![button accessibilityPerformPress]);
    assert(!field.delegate && !field.window && !find(app, @"Reload failed"));
    checkFrame(app);
}

static NSHAppView *mount(NSView *parent, NSData *code, NSURL *dir, NSRect frame) {
    NSHAppView *app = [[NSHAppView alloc] initWithFrame:frame bundle:code storageDirectory:dir];
    assert(app);
    [parent addSubview:app];
    return app;
}

static void checkPair(NSPanel *panel, NSData *code, NSData *broken, BOOL reverse) {
    NSURL *base = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath isDirectory:YES];
    NSURL *one = [base URLByAppendingPathComponent:reverse ? @"B1" : @"A1"];
    NSURL *two = [base URLByAppendingPathComponent:reverse ? @"B2" : @"A2"];
    NSView *content = panel.contentView;
    NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    NSHAppView *a = mount(content, code, reverse ? two : one, NSMakeRect(20,80,520,582));
    NSHAppView *b = mount(content, code, reverse ? one : two, NSMakeRect(0,0,260,300));
    b.frame = NSMakeRect(20,670,520,80);
    waitFor(a, @"press empty");
    waitFor(b, @"press empty");
    waitFor(b, @"width 520");
    checkFrame(a);
    checkFrame(b);
    if (!reverse) {
        NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - start;
        mach_task_basic_info_data_t info;
        mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
        assert(task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS);
        printf("pair_ready_ms=%.3f pair_rss=%llu\n", elapsed * 1000, (unsigned long long)info.resident_size);
    }
    NSHAppView *first = reverse ? b : a, *last = reverse ? a : b;
    assert([find(first, @"press empty") accessibilityPerformPress]);
    waitFor(first, @"press empty+");
    assert(find(last, @"press empty"));
    typeDraft(first, @"first");
    NSView *old = waitFor(first, @"press first");
    // Only change the private panel's responder chain. Never make it key.
    assert([panel makeFirstResponder:old]);
    assert(first.containsFirstResponder && !last.containsFirstResponder);
    assert([first reloadBundle:broken]);
    waitFor(first, @"Reload failed");
    assert(old.window == panel && !find(last, @"Reload failed"));
    typeDraft(last, @"second");
    NSView *other = waitFor(last, @"press second");
    assert([panel makeFirstResponder:other]);
    reload(first, code, @"press first");
    assert(!first.containsFirstResponder && last.containsFirstResponder && panel.firstResponder == other);
    assert(find(last, @"press second"));
    reload(last, code, @"press second");
    click(waitFor(first, @"press first"));
    waitFor(first, @"press first+");
    assert(find(last, @"press second"));
    typeDraft(first, @"saved");
    NSView *button = waitFor(first, @"press saved");
    NSTextField *field = (NSTextField *)waitFor(first, @"draft");
    NSView *survivor = waitFor(last, @"press second");
    assert([panel makeFirstResponder:survivor]);
    [first stop];
    assert(panel.firstResponder == survivor && last.containsFirstResponder && !first.containsFirstResponder);
    [first stop];
    assert(![first reloadBundle:code] && !first.subviews.count);
    assert(!field.delegate && !button.window && ![button accessibilityPerformPress]);
    last.frame = NSMakeRect(0,0,410,160);
    waitFor(last, @"width 410");
    checkFrame(last);
    typeDraft(last, @"survivor");
    assert([last reloadBundle:code]);
    [last stop]; // Outstanding worker and main-queue callbacks must be harmless.
    [first removeFromSuperview];
    [last removeFromSuperview];
    pump();
    assert(panel.contentView == content);
    // Reopen both stores with new VMs and verify the final, debounced writes.
    __weak NSHAppView *left;
    __weak NSHAppView *right;
    @autoreleasepool {
        NSHAppView *x = mount(content, code, one, a.frame);
        NSHAppView *y = mount(content, code, two, b.frame);
        waitFor(x, @"press saved");
        waitFor(y, @"press survivor");
        left = x;
        right = y;
        [x removeFromSuperview];
        [y removeFromSuperview]; // Also exercise the implicit stop on deallocation.
    }
    pump();
    assert(!left && !right);
}

// A native client can decide to unmount from inside an AppKit notification.
static void stopFromLayout(NSPanel *panel, NSData *code) {
    NSHAppView *app = mount(panel.contentView, code, nil, NSMakeRect(0,0,200,120));
    NSView *fill = waitFor(app, @"fill");
    waitFor(app, @"width 200");
    fill.postsFrameChangedNotifications = YES;
    __block BOOL stopped = NO;
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:NSViewFrameDidChangeNotification
        object:fill queue:nil usingBlock:^(NSNotification *note) {
            if (stopped) return;
            stopped = YES;
            [app stop];
            assert(![app reloadBundle:code] && fill.window == panel);
        }];
    app.frame = NSMakeRect(0,0,310,120);
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 6;
    while (app.subviews.count && NSProcessInfo.processInfo.systemUptime < deadline) pump();
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    assert(stopped && !app.subviews.count && !fill.window);
    [app removeFromSuperview];
    pump();
}

@interface HostDelegate : NSObject <NSWindowDelegate, NSApplicationDelegate>
@end
@implementation HostDelegate
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        assert(NSApp.activationPolicy == NSApplicationActivationPolicyProhibited);
        NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,560,760)
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        panel.ignoresMouseEvents = YES;
        HostDelegate *host = [HostDelegate new];
        panel.delegate = host;
        NSApp.delegate = host;
        NSMenu *menu = NSApp.mainMenu;
        for (NSString *name in @[NSApplicationDidBecomeActiveNotification, NSWindowDidBecomeKeyNotification,
                                 NSWindowDidBecomeMainNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                usingBlock:^(NSNotification *note) { fprintf(stderr,"unexpected focus change\n"); abort(); }];
        }
        NSData *code = [NSData dataWithContentsOfFile:@"App.nshbc"];
        NSData *broken = [NSData dataWithContentsOfFile:@"Broken.nshbc"];
        for (int reverse = 0; reverse < 2; reverse++) {
            @autoreleasepool {
                checkPair(panel, code, broken, reverse);
            }
            assert(panel.delegate == host && NSApp.delegate == host && NSApp.mainMenu == menu);
            assert(NSApp.activationPolicy == NSApplicationActivationPolicyProhibited);
            assert(!NSApp.active && !panel.visible && !NSApp.keyWindow && !NSApp.mainWindow);
        }
        stopFromLayout(panel, code);
        struct rusage usage;
        assert(getrusage(RUSAGE_SELF, &usage) == 0);
        printf("peak_rss=%ld\n", usage.ru_maxrss);
    }
    return 0;
}
