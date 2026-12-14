// Minimal AppKit host for a relocated Counter.app. No application event loop
// or window activation is needed to confirm that the bundled TSX mounted.
#import <NSHAppView.h>
#include <assert.h>
#include <stdio.h>

static NSHAppView *mountCounter(NSView *parent, NSURL *storage) {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"Counter" withExtension:@"nshbc"];
    NSData *code = url ? [NSData dataWithContentsOfURL:url] : nil;
    if (!code) return nil;
    NSHAppView *app = [[NSHAppView alloc] initWithFrame:parent.bounds
                                                bundle:code
                                      storageDirectory:storage];
    if (!app) return nil;
    app.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [parent addSubview:app];
    return app;
}

static BOOL containsText(NSView *view, NSString *expected) {
    if ([view.accessibilityValue isEqual:expected] || [view.accessibilityLabel isEqual:expected]) return YES;
    for (NSView *child in view.subviews) if (containsText(child, expected)) return YES;
    return NO;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        assert(NSApp.activationPolicy == NSApplicationActivationPolicyProhibited);
        NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,510,570)
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        panel.ignoresMouseEvents = YES;
        NSHAppView *app = mountCounter(panel.contentView, nil);
        assert(app);
        NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 6;
        while (!containsText(app, @"Count: 0") && NSProcessInfo.processInfo.systemUptime < deadline) {
            @autoreleasepool {
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
            }
        }
        assert(containsText(app, @"Count: 0"));
        [app stop];
        assert(!app.subviews.count && !NSApp.active && !NSApp.keyWindow && !NSApp.mainWindow && !panel.visible);
        puts("Relocated signed NSHAppView client loaded original Counter");
    }
    return 0;
}
