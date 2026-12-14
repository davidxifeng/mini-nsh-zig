#import <NSHAppView.h>
#import "../interaction/Live.h"

static NSWindow *host;
static NSHAppView *left, *right;
static NSTextField *outside;
static int ticks;
static double start, last, worst;

// Only the input values consumed by NSResponder.scrollWheel:. Never move
// the user's pointer or submit a scroll event to another application.
@interface LocalWheel : NSEvent
@property NSPoint point;
@end
@implementation LocalWheel
- (NSWindow *)window { return host; }
- (NSPoint)locationInWindow { return _point; }
- (NSEventType)type { return NSEventTypeScrollWheel; }
- (NSEventPhase)phase { return NSEventPhaseNone; }
- (NSEventPhase)momentumPhase { return NSEventPhaseNone; }
- (BOOL)hasPreciseScrollingDeltas { return YES; }
- (CGFloat)scrollingDeltaX { return 0; }
- (CGFloat)scrollingDeltaY { return -8; }
- (NSTimeInterval)timestamp { return NSProcessInfo.processInfo.systemUptime; }
- (NSEventModifierFlags)modifierFlags { return 0; }
@end

@interface LocalTransform : LocalWheel
@property NSEventType kind;
@property NSEventPhase samplePhase;
@end
@implementation LocalTransform
- (NSEventType)type { return _kind; }
- (NSEventPhase)phase { return _samplePhase; }
- (CGFloat)magnification { return _samplePhase == NSEventPhaseChanged ? 0.25 : 0; }
- (float)rotation { return _samplePhase == NSEventPhaseChanged ? -15 : 0; }
@end

static void transform(NSView *pad, NSEventType type) {
    for (NSNumber *stage in @[@(NSEventPhaseBegan), @(NSEventPhaseChanged), @(NSEventPhaseEnded)]) {
        LocalTransform *event = [LocalTransform new];
        event.samplePhase = stage.unsignedIntegerValue;
        event.kind = type;
        // Move outside the pad after begin. Target selection must stay latched.
        NSPoint point = event.samplePhase == NSEventPhaseBegan ? NSMakePoint(20, 12) : NSMakePoint(20, -5);
        event.point = [pad convertPoint:point toView:nil];
        if (type == NSEventTypeMagnify) [pad magnifyWithEvent:event];
        else [pad rotateWithEvent:event];
    }
}

@interface Frames : NSObject
@end
@implementation Frames
- (void)tick:(CADisplayLink *)link {
    if (!ticks) start = link.timestamp;
    else worst = MAX(worst, link.timestamp - last);
    last = link.timestamp;
    ++ticks;
}
@end

static void advance(void) {
    NSTextField *a = (NSTextField *)findView(left, @"draft");
    NSTextField *b = (NSTextField *)findView(right, @"draft");
    switch (step) {
        case 0:
            WAIT_FOR(a && b && findView(left, @"keys 0") && findView(right, @"keys 0"));
            CHECK(!left.containsFirstResponder && !right.containsFirstResponder);
            outside.nextKeyView = a;
            a.nextKeyView = b;
            b.nextKeyView = outside;
            key(host, 48, @"\t", 0);
            break;
        case 1:
            WAIT_FOR(left.containsFirstResponder && findView(left, @"focus 1/0"));
            CHECK(!right.containsFirstResponder && a.currentEditor == host.firstResponder);
            [(NSTextView *)a.currentEditor insertText:@"A" replacementRange:NSMakeRange(NSNotFound,0)];
            key(host, 40, @"k", NSEventModifierFlagCommand);
            break;
        case 2:
            WAIT_FOR(findView(left, @"keys 1"));
            CHECK(findView(left, @"focus 1/0") && findView(right, @"keys 0"));
            key(host, 48, @"\t", 0);
            break;
        case 3:
            WAIT_FOR(right.containsFirstResponder && findView(right, @"focus 1/0") && findView(left, @"focus 1/1"));
            CHECK(!left.containsFirstResponder && [a.stringValue isEqual:@"A"]);
            key(host, 40, @"k", NSEventModifierFlagCommand);
            break;
        case 4: {
            WAIT_FOR(findView(right, @"keys 1") && findView(left, @"frames 30") && findView(right, @"frames 30"));
            CHECK(findView(left, @"keys 1") && ticks > 1 && last > start);
            fprintf(stderr,"[live] display callbacks=%d mean_ms=%.3f max_ms=%.3f\n",
                    ticks, (last-start)*1000/(ticks-1), worst*1000);
            NSView *pad = findView(left, @"wheel 0");
            CHECK(pad);
            LocalWheel *event = [LocalWheel new];
            event.point = [pad convertPoint:NSMakePoint(NSMidX(pad.bounds),NSMidY(pad.bounds)) toView:nil];
            [pad scrollWheel:event];
            break;
        }
        case 5:
            WAIT_FOR(findView(left, @"wheel 1"));
            CHECK(findView(right, @"wheel 0") && right.containsFirstResponder);
            transform(findView(left, @"wheel 1"), NSEventTypeMagnify);
            break;
        case 6:
            WAIT_FOR(findView(left, @"gestures p1P1.25"));
            transform(findView(left, @"wheel 1"), NSEventTypeRotate);
            break;
        case 7:
            WAIT_FOR(findView(left, @"gestures p1P1.25r0R15"));
            CHECK(findView(right, @"gestures idle") && right.containsFirstResponder);
            [left stop];
            CHECK(right.containsFirstResponder);
            key(host, 40, @"k", NSEventModifierFlagCommand);
            break;
        case 8:
            WAIT_FOR(findView(right, @"keys 2"));
            key(host, 48, @"\t", 0);
            break;
        case 9:
            WAIT_FOR(outside.currentEditor && findView(right, @"focus 1/1"));
            CHECK(!right.containsFirstResponder && !left.containsFirstResponder);
            [right stop];
            CHECK(outside.currentEditor == host.firstResponder);
            return finish(NULL);
    }
    ++step;
}

int main(void) {
    @autoreleasepool {
        if (!getenv("NSH_TEST_ACTIVE_WINDOW")) return 2;
        previous = NSWorkspace.sharedWorkspace.frontmostApplication;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        host = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,580,332)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        host.title = @"NSH · 双视图交互验收";
        [host center];
        outside = [[NSTextField alloc] initWithFrame:NSMakeRect(12,293,556,27)];
        outside.placeholderString = @"AppKit 宿主输入框";
        [host.contentView addSubview:outside];
        NSData *code = [NSData dataWithContentsOfFile:@"Live.nshbc"];
        left = [[NSHAppView alloc] initWithFrame:NSMakeRect(12,12,272,270) bundle:code storageDirectory:nil];
        right = [[NSHAppView alloc] initWithFrame:NSMakeRect(296,12,272,270) bundle:code storageDirectory:nil];
        if (!left || !right) return 3;
        [host.contentView addSubview:left];
        [host.contentView addSubview:right];
        host.initialFirstResponder = outside;
        [host makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        CADisplayLink *link = [host displayLinkWithTarget:[Frames new] selector:@selector(tick:)];
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        startProbe(advance);
        [NSApp run];
        [link invalidate];
        [left stop];
        [right stop];
        [host orderOut:nil];
    }
    return 0;
}
