// Shared by two opt-in clients. Events go to this NSApplication only.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <stdio.h>

static NSRunningApplication *previous;
static BOOL activated, done;
static unsigned step;
static NSTimeInterval deadline;
static NSTimer *timer;

static void finish(const char *reason) {
    if (done) return;
    done = YES;
    if (reason) fprintf(stderr, "[live] responder=%s\n",
                        NSStringFromClass(NSApp.keyWindow.firstResponder.class).UTF8String ?: "-");
    [timer invalidate];
    timer = nil;
    fprintf(stderr, "[live] step=%u %s\n", step, reason ?: "passed");
    if (NSApp.isActive && previous && !previous.terminated)
        [previous activateWithOptions:0];
    [NSApp stop:nil];
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
        location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
        subtype:0 data1:0 data2:0] atStart:YES];
}

static NSView *findView(NSView *view, NSString *label) {
    if ([view.accessibilityLabel isEqual:label] || [view.accessibilityValue isEqual:label]) return view;
    for (NSView *child in view.subviews) {
        NSView *match = findView(child, label);
        if (match) return match;
    }
    return nil;
}

static void key(NSWindow *window, unsigned short code, NSString *text, NSEventModifierFlags mods) {
    if (!NSApp.active || !window.keyWindow || !window.visible) return finish("lost key window");
    for (int up = 0; up < 2; ++up) {
        NSEvent *event = [NSEvent keyEventWithType:up ? NSEventTypeKeyUp : NSEventTypeKeyDown
            location:NSZeroPoint modifierFlags:mods timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text
            isARepeat:NO keyCode:code];
        [NSApp postEvent:event atStart:NO];
    }
}

static void startProbe(void (*advance)(void)) {
    deadline = NSProcessInfo.processInfo.systemUptime + 5;
    timer = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *t) {
        if (activated && !NSApp.active) return finish("user changed applications");
        if (NSProcessInfo.processInfo.systemUptime > deadline) return finish("timeout");
        if (!NSApp.active || !NSApp.keyWindow.visible) return;
        if (!activated) {
            activated = YES;
            fprintf(stderr, "[live] key window, fullKeyboardAccess=%d VoiceOver=%d displayMax=%ld\n",
                    NSApp.fullKeyboardAccessEnabled, NSWorkspace.sharedWorkspace.voiceOverEnabled,
                    (long)NSApp.keyWindow.screen.maximumFramesPerSecond);
        }
        unsigned before = step;
        advance();
        if (step != before) {
            if (step > before) fprintf(stderr, "[live] step=%u complete\n", before);
            else fprintf(stderr, "[live] retry on a native control\n");
            deadline = NSProcessInfo.processInfo.systemUptime + 2;
        }
    }];
}

#define WAIT_FOR(condition) do { if (!(condition)) return; } while (0)
#define CHECK(condition) do { if (!(condition)) return finish(#condition); } while (0)
