// Only loaded by the opt-in Launch Services probe.
#import "../interaction/Live.h"
#include "native.h"

static NSWindow *mainWindow;

// Navigate the real, attached native menu without touching the mouse.
static BOOL trackMenu(NSMenu *menu) {
    NSMenuItem *count = [menu itemWithTitle:@"Count"];
    __block int index = 0;
    __block BOOL submitted = NO;
    NSTimer *input = [NSTimer timerWithTimeInterval:0.12 repeats:YES block:^(NSTimer *t) {
        if (!NSApp.active || ++index > 12) {
            [menu cancelTracking];
            [t invalidate];
        } else if (!submitted && menu.highlightedItem == count) {
            submitted = YES;
            key(mainWindow, 36, @"\r", 0);
        } else if (index == 1) {
            key(mainWindow, 125, @"\uf701", NSEventModifierFlagFunction | NSEventModifierFlagNumericPad);
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:input forMode:NSEventTrackingRunLoopMode];
    BOOL picked = [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(36,100) inView:mainWindow.contentView];
    [input invalidate];
    fprintf(stderr, "[desktop] menu keys=%d selected=%d\n", index, picked);
    return picked;
}

static void advance(void) {
    NSWindow *window = NSApp.keyWindow;
    NSView *root = window.contentView;
    switch (step) {
        case 0:
            WAIT_FOR(findView(root, @"events idle"));
            CHECK(NSApp.activationPolicy == NSApplicationActivationPolicyRegular);
            mainWindow = window;
            break;
        case 1: {
            WAIT_FOR(findView(root, @"files 1"));
            // Opening with -a alone can bypass the system's document association.
            NSURL *app = NSBundle.mainBundle.bundleURL;
            NSURL *file = [app.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Next #2.nshm5probe"];
            static NSTimeInterval nextCheck;
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            WAIT_FOR(now >= nextCheck);
            nextCheck = now + 0.15;
            NSArray<NSURL *> *handlers = [NSWorkspace.sharedWorkspace URLsForApplicationsToOpenURL:file];
            BOOL registered = NO;
            for (NSURL *handler in handlers) {
                if ([handler.URLByResolvingSymlinksInPath.path isEqual:app.URLByResolvingSymlinksInPath.path]) {
                    registered = YES;
                    break;
                }
            }
            WAIT_FOR(registered);
            fprintf(stderr, "[desktop] file handler discovered\n");
            break;
        }
        case 2: {
            WAIT_FOR(window == mainWindow && findView(root, @"files 3"));
            NSMenu *menu = [NSApp.mainMenu itemWithTitle:@"Probe"].submenu;
            NSMenu *nested = [menu itemWithTitle:@"Choice"].submenu;
            NSMenuItem *count = [nested itemWithTitle:@"Count"];
            NSMenuItem *blocked = [nested itemWithTitle:@"Blocked"];
            CHECK(count.enabled && count.image && blocked && !blocked.enabled);
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
            if (@available(macOS 27, *)) {
                CHECK(count.preferredImageVisibility == NSMenuItemImageVisibilityVisible);
            }
#endif
            key(window, 37, @"l", NSEventModifierFlagCommand);
            key(window, 40, @"k", NSEventModifierFlagCommand);
            break;
        }
        case 3: {
            WAIT_FOR(findView(root, @"events K"));
            NSMenu *menu = [NSApp.mainMenu itemWithTitle:@"Probe"].submenu;
            CHECK(trackMenu([menu itemWithTitle:@"Choice"].submenu));
            break;
        }
        case 4:
            WAIT_FOR(findView(root, @"events KK"));
            key(window, 38, @"j", NSEventModifierFlagCommand);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                if (!done && !mainWindow.visible) fprintf(stderr, "[desktop] hidden\n");
            });
            break;
        case 5:
            WAIT_FOR(window == mainWindow && findView(root, @"events KKHR"));
            CHECK(findView(root, @"files 3"));
            key(window, 12, @"q", NSEventModifierFlagCommand);
            break;
        case 6:
            WAIT_FOR(findView(root, @"events KKHRQ"));
            return finish(NULL);
    }
    ++step;
}

static JSValue unused(const MiniCall *call, const void *method, void **out) { return JS_UNDEFINED; }
static void drop(void *instance) {}
const MiniPlugin *mini_nsh_plugin_v1(void) {
    static const MiniExport empty = {0};
    static const MiniPlugin plugin = {.abi=1, .specifier="desktop-probe", .exports=&empty,
                                      .invoke=unused, .drop_instance=drop};
    const char *pid = getenv("NSH_TEST_RETURN_PID");
    if (pid && getenv("NSH_TEST_ACTIVE_WINDOW")) {
        previous = [NSRunningApplication runningApplicationWithProcessIdentifier:atoi(pid)];
        fprintf(stderr, "[desktop] pid=%d\n",getpid());
        dispatch_async(dispatch_get_main_queue(), ^{ startProbe(advance); });
    }
    return &plugin;
}
