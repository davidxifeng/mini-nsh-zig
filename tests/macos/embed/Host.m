// External client. Only the installed public header and dylib are available.
#import <NSHAppView.h>
#include <assert.h>
#include <stdio.h>

static NSView *find(NSView *parent, NSString *label) {
    if ([parent.accessibilityLabel isEqual:label]) return parent;
    for (NSView *v in parent.subviews) {
        NSView *hit = find(v, label);
        if (hit) return hit;
    }
    return nil;
}

static void pump(void) {
    @autoreleasepool {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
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

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        assert(NSApp.activationPolicy == NSApplicationActivationPolicyProhibited);
        NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,560,760)
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        panel.ignoresMouseEvents = YES;
        NSData *app = [NSData dataWithContentsOfFile:@"App.nshbc"];
        NSHAppView *a = [[NSHAppView alloc] initWithFrame:NSMakeRect(20,80,520,582) bundle:app storageDirectory:nil];
        NSHAppView *b = [[NSHAppView alloc] initWithFrame:NSMakeRect(0,0,260,300) bundle:app storageDirectory:nil];
        assert(a && b);
        b.frame = NSMakeRect(20,670,520,80);
        [panel.contentView addSubview:a];
        [panel.contentView addSubview:b];
        waitFor(a,@"press empty");
        waitFor(b,@"press empty");
        waitFor(b,@"width 520");
        checkFrame(a);
        checkFrame(b);
        assert([find(a,@"press empty") accessibilityPerformPress]);
        waitFor(a,@"press empty+");
        assert(find(b,@"press empty"));
        [a stop];
        [b stop];
        pump();
        assert(!NSApp.active && !panel.visible && !panel.keyWindow && !panel.mainWindow);
        puts("Two embedded AppKit views passed");
    }
    return 0;
}
