// Only loaded by the opt-in Launch Services probe.
#import "../interaction/Live.h"
#include "native.h"

static NSWindow *mainWindow;

static void advance(void) {
    NSWindow *window = NSApp.keyWindow;
    NSView *root = window.contentView;
    switch (step) {
        case 0:
            WAIT_FOR(findView(root, @"events idle"));
            CHECK(NSApp.activationPolicy == NSApplicationActivationPolicyRegular);
            mainWindow = window;
            break;
        case 1:
            WAIT_FOR(findView(root, @"files 1"));
            break;
        case 2:
            WAIT_FOR(window == mainWindow && findView(root, @"files 3"));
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
