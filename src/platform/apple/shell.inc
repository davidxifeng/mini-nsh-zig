// A session belongs to one published engine generation. In tests it uses
// detached controls and has no application delegate or global resources.
@class NshScene, NshNotifications;
typedef NS_ENUM(NSUInteger, NshQuitRequest) { NshQuitNone, NshQuitUser, NshQuitSystem };
// AppKit delivers the launching Apple event before the first engine
// batch. Own only URLs here, with no reference to a VM or surface.
@interface NshLaunchOpens : NSObject <NSApplicationDelegate>
@property(nonatomic,strong) NSMutableArray<NSURL *> *urls;
@end
@implementation NshLaunchOpens
- (void)application:(NSApplication *)sender openURLs:(NSArray<NSURL *> *)urls {
    if (!_urls) _urls = [NSMutableArray array];
    for (NSURL *url in urls) {
        if (_urls.count == 64) [_urls removeObjectAtIndex:0];
        [_urls addObject:url];
    }
}
@end

@interface NshShell : NSObject <NSApplicationDelegate>
@property(nonatomic) BOOL documents;
@property(nonatomic,strong) NSMutableArray<NSString *> *pendingFiles;
@property(nonatomic,strong) NSArray<NSURL *> *launchURLs;
@property(nonatomic) NshMacRequest context;
@property(nonatomic) NshMacAnswer answer;
@property(nonatomic,weak) NSWindow *window;
@property(nonatomic,weak) id<NSApplicationDelegate> originalDelegate;
@property(nonatomic,strong) NSMutableSet<NSString *> *listeners;
@property(nonatomic,strong) NshNotifications *notifications;
@property(nonatomic,copy) NSString *mode;
@property(nonatomic) BOOL modeSelected;
@property(nonatomic) BOOL offscreen, closed, quitting, restarting, finished, hidden, mainClosed;
@property(nonatomic) BOOL applying, pendingLastClose, pendingMainClose;
- (void)windowClosed:(BOOL)main;
@property(nonatomic) NSUInteger sent, closeSerial, pendingClose;
@property(nonatomic) BOOL closeAfterPress, askMainClose, askSystem, approveSystem;
@property(nonatomic) NshQuitRequest pendingQuit;
@property(nonatomic) NSUInteger quitSerial;
@property(nonatomic,weak) NshWindowDelegate *owner;
- (NSApplicationTerminateReply)requestQuit:(BOOL)system;
- (void)cancelQuitRequest;
@property(nonatomic,strong) NSMutableDictionary<NSNumber *,NshScene *> *scenes;
@property(nonatomic,strong) NshScene *primary;
@property(nonatomic,strong) NshTray *tray;
@property(nonatomic,strong) NshHotkeys *keys;
- (void)emit:(NSDictionary *)message;
- (void)quit;
- (void)command:(NSDictionary *)command;
@end

#include "windows.inc"

static void shell_close_window(NshShell *shell) {
    if (shell.mainClosed || shell.quitting) return;
    shell.pendingClose = 0;
    shell.mainClosed = YES;
    shell.hidden = YES;
    if (!shell.offscreen) [shell.window orderOut:nil];
    shell.primary.shown = NO;
    [shell.primary report];
    [shell windowClosed:YES];
}

static void shell_finish_close(NshShell *shell, NSUInteger serial) {
    if (!serial || shell.pendingClose != serial || shell.closed) return;
    shell.pendingClose = 0;
    if (shell.closeAfterPress) shell_close_window(shell);
}

static void shell_press_close(NshShell *shell, NSString *reason) {
    if (shell.pendingClose || shell.mainClosed || shell.quitting || shell.closed) return;
    if (scene_blocked(shell,shell.window)) return;
    NshScene *primary = shell.primary;
    if (shell.askMainClose && [shell.mode isEqual:@"lastWindowClosed"] &&
        ![primary.attrs[@"closeOnPress"] isEqual:@NO] && [shell.listeners containsObject:@"quitRequest"]) {
        [shell requestQuit:NO];
        return;
    }
    if (!primary) { shell_close_window(shell); return; }
    // Capture the policy at the press. A handler can change it for the next
    // press, or explicitly close a guarded window after asynchronous work.
    NSUInteger serial = shell.closeSerial + 1;
    shell.closeSerial = shell.pendingClose = serial;
    shell.closeAfterPress = ![primary.attrs[@"closeOnPress"] isEqual:@NO];
    [primary report];
    [shell emit:@{@"event":@"window", @"root":@1, @"action":@"closePress",
                  @"serial":@(serial), @"close":@(shell.closeAfterPress), @"reason":reason}];
    if (!shell.offscreen && shell.closeAfterPress) {
        // Match NSH's grace period if the VM stops responding.
        __weak NshShell *weak = shell;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            shell_finish_close(weak,serial);
        });
    }
}

@implementation NshShell
- (void)windowClosed:(BOOL)main {
    // Match Core::flush_windows: replacing the last scene within a commit
    // must not terminate the app. Native close events outside a commit and
    // the unresponsive-VM fallback still take effect immediately.
    if (_applying) {
        _pendingLastClose = YES;
        _pendingMainClose |= main;
        return;
    }
    if (!_mainClosed || _scenes.count || _quitting || _closed) return;
    if ([_listeners containsObject:@"lastWindowClosed"]) [self emit:@{@"event":@"lastWindowClosed"}];
    // The implicit root's default applies only when it disappeared in
    // this commit. A later close of a secondary scene uses macOS policy.
    if ((_modeSelected || main) && [_mode isEqual:@"lastWindowClosed"]) [self quit];
}
- (void)emit:(NSDictionary *)message {
    if (_closed) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (!data) return;
    _sent++;
    _answer(&_context,1,data.bytes,data.length);
}

- (void)finish {
    if (_finished || _closed || !_quitting) return;
    _finished = YES;
    if (_offscreen) return;
    if (!_approveSystem) { stop_app_loop_cleanly(); return; }
    // Leave the current mount before joining engines. An affirmative reply
    // can end the process without returning from NSApplication.run.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.approveSystem || self.closed) return;
        self.approveSystem = NO;
        NshMacSurface *surface = self.owner.surface;
        if (!surface || !surface->beforeTermination) {
            [NSApp replyToApplicationShouldTerminate:NO];
            return;
        }
        surface->beforeTermination(surface->terminationContext);
        [NSApp replyToApplicationShouldTerminate:YES];
    });
}

- (void)quit {
    if (_quitting || _closed) return;
    _quitting = YES;
    _approveSystem = _pendingQuit == NshQuitSystem;
    _pendingQuit = NshQuitNone;
    if (![_listeners containsObject:@"quit"]) { [self finish]; return; }
    [self emit:@{@"event":@"quit"}];
    // Give JS a turn to tear down the application's resources. A failed
    // script or a stalled engine cannot permanently veto termination.
    if (!_offscreen) {
        __weak NshShell *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ [weak finish]; });
    }
}

- (void)cancelQuitRequest {
    BOOL reply = _pendingQuit == NshQuitSystem;
    _pendingQuit = NshQuitNone;
    if (reply && !_offscreen) dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp replyToApplicationShouldTerminate:NO];
    });
}

- (void)expireQuitRequest:(NSUInteger)serial {
    if (_pendingQuit == NshQuitSystem && _quitSerial == serial) [self cancelQuitRequest];
}

- (NSApplicationTerminateReply)requestQuit:(BOOL)system {
    if (_closed || _quitting) return NSTerminateCancel;
    if (![_listeners containsObject:@"quitRequest"] || (system && !_askSystem)) {
        [self quit];
        return NSTerminateCancel;
    }
    // The legacy listener receives every ordinary request. Once opted in,
    // a logout can join an existing prompt without opening a second one.
    BOOL notify = _pendingQuit == NshQuitNone;
    if ((_askMainClose || _askSystem) && (notify || (system && _pendingQuit != NshQuitSystem))) {
        _pendingQuit = system ? NshQuitSystem : NshQuitUser;
        NSUInteger serial = ++_quitSerial;
        if (system && !_offscreen) {
            __weak NshShell *weak = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,110*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                [weak expireQuitRequest:serial];
            });
        }
    }
    if (notify) [self emit:@{@"event":@"quitRequest"}];
    return system ? NSTerminateLater : NSTerminateCancel;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    // keyAEQuitReason ('why?') distinguishes logout/restart/shutdown from Cmd-Q.
    NSAppleEventDescriptor *event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
    return [self requestQuit:[event attributeDescriptorForKeyword:0x7768793f] != nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    if ([_listeners containsObject:@"reopen"]) [self emit:@{@"event":@"reopen"}];
    else if (!visible) [self command:@{@"op":@"focus"}];
    return NO;
}

- (void)notificationPressed:(NSString *)identifier {
    if (_closed || !identifier.length) return;
    _sent++;
    _answer(&_context,3,(const uint8_t *)identifier.UTF8String,[identifier lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}

// Deliver untrusted input through the generation-bound engine queue.
// The engine validates the URL against that generation's manifest.
- (BOOL)receiveLink:(NSString *)url {
    NSUInteger len = [url lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (_closed || !len || len > 16 * 1024) return NO;
    _sent++;
    _answer(&_context,2,(const uint8_t *)url.UTF8String,len);
    return YES;
}

- (void)receiveFiles:(NSArray<NSString *> *)paths {
    if (_closed || !_documents || !paths.count) return;
    if ([_listeners containsObject:@"openFiles"]) {
        [self emit:@{@"event":@"openFiles",@"paths":paths}];
        return;
    }
    // Like NSH, keep only the newest 64 files until the next listener.
    if (!_pendingFiles) _pendingFiles = [NSMutableArray array];
    for (NSString *path in paths) {
        if (_pendingFiles.count == 64) [_pendingFiles removeObjectAtIndex:0];
        [_pendingFiles addObject:path];
    }
}

- (void)application:(NSApplication *)sender openURLs:(NSArray<NSURL *> *)urls {
    // AppKit can use openURLs for documents once this delegate implements
    // it. Retain the existing batched file delivery for those URLs.
    NSMutableArray *paths = nil;
    for (NSURL *url in urls) {
        if (!url.isFileURL) [self receiveLink:url.absoluteString];
        else if (_documents && url.path) {
            if (!paths) paths = [NSMutableArray array];
            [paths addObject:url.path];
        }
    }
    if (paths.count) [self receiveFiles:paths];
}

- (BOOL)application:(NSApplication *)sender continueUserActivity:(NSUserActivity *)activity
        restorationHandler:(void (^)(NSArray<id<NSUserActivityRestoring>> *))restore {
    return [activity.activityType isEqual:NSUserActivityTypeBrowsingWeb] && [self receiveLink:activity.webpageURL.absoluteString];
}

- (void)application:(NSApplication *)sender openFiles:(NSArray<NSString *> *)paths {
    BOOL handled = _documents && !_closed;
    if (handled) [self receiveFiles:paths];
    if (!_offscreen) [sender replyToOpenOrPrint:handled ? NSApplicationDelegateReplySuccess : NSApplicationDelegateReplyFailure];
}

- (void)command:(NSDictionary *)cmd {
    NSString *op = cmd[@"op"];
    if ([op isEqual:@"listen"] && [cmd[@"name"] isKindOfClass:NSString.class]) {
        if ([cmd[@"enabled"] isEqual:@YES]) [_listeners addObject:cmd[@"name"]];
        else {
            [_listeners removeObject:cmd[@"name"]];
            if ([cmd[@"name"] isEqual:@"quitRequest"]) [self cancelQuitRequest];
        }
    } else if ([op isEqual:@"quitRequestOptions"]) {
        [self cancelQuitRequest];
        _askMainClose = [cmd[@"mainWindowClose"] isEqual:@YES];
        _askSystem = [cmd[@"system"] isEqual:@YES];
    } else if ([op isEqual:@"cancelQuitRequest"]) {
        [self cancelQuitRequest];
    } else if ([op isEqual:@"declareMain"]) {
        // A plain implicit root quits on close. An explicit window follows
        // macOS unless the manifest or Application already selected a mode.
        if (!_modeSelected) _mode = @"platform";
    } else if ([op isEqual:@"quitMode"] && [cmd[@"mode"] isKindOfClass:NSString.class]) {
        _modeSelected = YES;
        _mode = [cmd[@"mode"] copy];
    } else if ([op isEqual:@"quit"]) [self quit];
    else if ([op isEqual:@"finishQuit"]) [self finish];
    else if ([op isEqual:@"finishClose"]) shell_finish_close(self,[cmd[@"serial"] unsignedIntegerValue]);
    else if ([op isEqual:@"close"]) shell_close_window(self);
    else if ([op isEqual:@"hide"]) {
        _hidden = YES;
        if (!_offscreen) [_window orderOut:nil];
        _primary.shown = NO;
        [_primary report];
    } else if ([op isEqual:@"show"] || [op isEqual:@"focus"]) {
        _hidden = NO;
        _mainClosed = NO;
        _primary.shown = YES;
        if (_offscreen) { [_primary report]; return; }
        [_primary schedule];
        if (_window.miniaturized) [_window deminiaturize:nil];
        if ([op isEqual:@"focus"]) [_window makeKeyAndOrderFront:nil];
        else [_window orderFront:nil];
    } else if ([op isEqual:@"center"] && !_offscreen) [_window center];
}
@end

static void relabel_tray(NshShell *shell, NSDictionary *texts) {
    relabel_menu(shell.tray.menu,texts);
}

static NshShell *ensure_shell(void **owner, NshMacSurface *s, const NshMacRequest *ctx, NshMacAnswer answer) {
    NshShell *shell = (__bridge NshShell *)*owner;
    if (!shell) {
        shell = [NshShell new];
        NshMacRequest events = *ctx;
        events.id = 0;
        shell.context = events;
        shell.answer = answer;
        shell.window = s->window;
        shell.owner = s->delegate;
        shell.offscreen = s->offscreen;
        shell.mode = @"lastWindowClosed";
        shell.listeners = [NSMutableSet set];
        shell.scenes = [NSMutableDictionary new];
        if (!s->offscreen && !s->childClose) {
            if ([NSApp.delegate isKindOfClass:NshLaunchOpens.class]) {
                NshLaunchOpens *launch = (NshLaunchOpens *)NSApp.delegate;
                shell.launchURLs = launch.urls;
                launch.urls = nil;
            } else shell.originalDelegate = NSApp.delegate;
            NSApp.delegate = shell;
        }
        s->shell = shell;
        *owner = (__bridge_retained void *)shell;
    }
    return shell;
}

void macos_shell_links(void **owner, NshMacSurface *s, const NshMacRequest *ctx, NshMacAnswer answer, bool documents) {
    ensure_shell(owner,s,ctx,answer).documents = documents;
}

#include "notifications.inc"

void macos_shell_command(void **owner, NshMacSurface *s, const uint8_t *bytes, size_t len,
                         const NshMacRequest *ctx, NshMacAnswer answer, const void *batch, bool application) {
    NSDictionary *cmd = alert_json(bytes,len);
    if (!application) {
        // Secondary scenes have their own windows grant. Observation and
        // acknowledgements must still work when the host initiates a close.
        NSString *op = cmd[@"op"];
        BOOL scene = [op isEqual:@"window"] &&
            ([cmd[@"root"] unsignedIntValue] > 1 || [cmd[@"action"] isEqual:@"observe"]);
        BOOL listener = [op isEqual:@"listen"] && ![cmd[@"name"] isEqual:@"quitRequest"];
        if (!scene && !listener && ![op isEqual:@"declareMain"] &&
            ![op isEqual:@"finishClose"] && ![op isEqual:@"finishQuit"]) return;
    }
    NshShell *shell = ensure_shell(owner,s,ctx,answer);
    shell.applying = YES;
    if (ctx->id) {
        if (!shell.keys) {
            shell.keys = [NshHotkeys new];
            shell.keys.offscreen = shell.offscreen;
            __weak NshShell *weak = shell;
            shell.keys.emit = ^(NSDictionary *message) { [weak emit:message]; };
        }
        BOOL ok = [cmd[@"stroke"] isKindOfClass:NSNumber.class] &&
            [shell.keys registerStroke:[cmd[@"stroke"] unsignedShortValue] version:cmd[@"version"]];
        answer(ctx,ok ? 1 : 0,NULL,0);
    } else if ([cmd[@"op"] isEqual:@"restart"]) {
        if (!shell.quitting && !shell.closed && shell.pendingQuit != NshQuitSystem &&
            !s->childClose && (s->offscreen || s->beforeTermination)) {
            shell.restarting = YES;
            [shell quit];
        }
    } else if (s->childClose && [cmd[@"op"] isEqual:@"close"]) {
        s->childClose(s->userdata);
    } else if ([cmd[@"op"] isEqual:@"window"]) {
        scene_command(shell,s,cmd);
    } else if ([cmd[@"op"] isEqual:@"unregister"]) {
        if ([cmd[@"stroke"] isKindOfClass:NSNumber.class]) [shell.keys remove:[cmd[@"stroke"] unsignedShortValue]];
        else [shell.keys clear];
    } else if ([cmd[@"op"] isEqual:@"tray"]) {
        if ([cmd[@"remove"] isEqual:@YES]) {
            [shell.tray remove];
            shell.tray = nil;
            return;
        }
        if (!shell.tray) {
            shell.tray = [NshTray new];
            shell.tray.offscreen = s->offscreen;
            __weak NshShell *weak = shell;
            shell.tray.emit = ^(NSDictionary *message) { [weak emit:message]; };
        }
        [shell.tray configure:cmd batch:batch texts:s->menus.texts ?: default_texts()];
    } else [shell command:cmd];
}

void macos_shell_flush(void *owner) {
    NshShell *shell = (__bridge NshShell *)owner;
    shell.applying = NO;
    // Resolve listeners after the entire batch, including unsubscribe and
    // resubscribe in the same turn. Consume the startup event only once.
    if (shell.launchURLs) {
        NSArray *urls = shell.launchURLs;
        shell.launchURLs = nil;
        [shell application:NSApp openURLs:urls];
    }
    if (shell.pendingFiles.count && [shell.listeners containsObject:@"openFiles"]) {
        NSArray *files = shell.pendingFiles;
        shell.pendingFiles = nil;
        [shell receiveFiles:files];
    }
    if (shell.pendingLastClose) {
        BOOL main = shell.pendingMainClose;
        shell.pendingLastClose = NO;
        shell.pendingMainClose = NO;
        [shell windowClosed:main];
    }
}

bool macos_shell_restarting(void *owner) {
    NshShell *shell = (__bridge NshShell *)owner;
    return shell.restarting && shell.finished && !shell.closed && !shell.offscreen;
}

// As in NSH, keep argv out of the script. The helper waits for teardown,
// including adapter finalizers, before starting a replacement executable.
bool macos_relaunch(void) {
    @autoreleasepool {
        NSURL *exe = NSBundle.mainBundle.executableURL;
        if (!exe.fileSystemRepresentation) return false;
        NSMutableArray *args = [NSMutableArray arrayWithObjects:@"-c",
            @"i=0; while kill -0 \"$0\" 2>/dev/null && [ \"$i\" -lt 100 ]; do /bin/sleep 0.1; i=$((i+1)); done; exec \"$@\"",
            @(getpid()).stringValue,exe.path,nil];
        NSArray *original = NSProcessInfo.processInfo.arguments;
        if (original.count > 1) [args addObjectsFromArray:[original subarrayWithRange:NSMakeRange(1,original.count-1)]];
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
        task.arguments = args;
        task.standardInput = task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
        return [task launchAndReturnError:NULL];
    }
}

void macos_shell_close(void *owner) {
    NshShell *shell = (__bridge_transfer NshShell *)owner;
    shell.closed = YES;
    [shell.notifications detach];
    shell.notifications = nil;
    if (shell.approveSystem) shell.pendingQuit = NshQuitSystem;
    [shell cancelQuitRequest];
    [shell.primary dispose];
    for (NshScene *scene in shell.scenes.allValues) [scene dispose];
    [shell.scenes removeAllObjects];
    [shell.keys clear];
    [shell.tray remove];
    if (!shell.offscreen && NSApp.delegate == shell) NSApp.delegate = shell.originalDelegate;
}

uint8_t macos_shell_test(void **owner, NshMacSurface *s, const NshMacRequest *ctx, NshMacAnswer answer,
                         const uint8_t *bytes, size_t len, bool emit) {
    // An app can receive a quit request before issuing any desktop command.
    if (!s || !s->offscreen) return 0;
    NshShell *shell = ensure_shell(owner,s,ctx,answer);
    if (!shell.offscreen) return 0;
    NSDictionary *test = alert_json(bytes,len);
    if (!test.count) return 0;
    NSUInteger before = shell.sent;
    NSString *reason = test[@"reason"] ?: @"closeButton";
    if ([test[@"event"] isEqual:@"closePress"] &&
        ![@[@"closeButton",@"shortcut",@"menu",@"system"] containsObject:reason]) return 0;
    if (test[@"window"]) {
        NshScene *found = nil;
        for (NshScene *scene in shell.scenes.allValues) if ([scene.key isEqual:test[@"window"]]) found = scene;
        if (!found) return !emit && [test[@"absent"] isEqual:@YES];
        NSWindow *w = found.window;
        if (w.visible || w.keyWindow || w.mainWindow || !w.ignoresMouseEvents ||
            !(w.styleMask & NSWindowStyleMaskNonactivatingPanel) || NSApp.active || NSApp.keyWindow ||
            !w.contentView.subviews.count || w.contentView.window != w) return 0;
        if (emit) {
            if ([test[@"event"] isEqual:@"closePress"]) [found pressClose:reason];
            else if ([test[@"event"] isEqual:@"escape"] && [found.attrs[@"closeOnEscape"] boolValue]) [found dismiss:@"escape"];
            else if ([test[@"event"] isEqual:@"blur"]) {
                NSWindow *next = nil;
                if (test[@"to"]) {
                    for (NshScene *candidate in shell.scenes.objectEnumerator)
                        if ([candidate.key isEqual:test[@"to"]]) next = candidate.window;
                    if (!next) return 0;
                }
                [found settleBlur:next];
            }
            else return 0;
            return before == shell.sent ? 1 : 2;
        }
        NSDictionary *state = @{@"window":found.key, @"appearance":scene_scheme(w), @"title":w.title, @"width":@(NSWidth(w.contentView.bounds)),
             @"height":@(NSHeight(w.contentView.bounds)), @"shown":@(found.shown), @"pointerEvents":found.attrs[@"pointerEvents"] ?: @"auto"};
        for (NSString *key in test) if (![state[key] isEqual:test[key]]) return 0;
        return 1;
    }
    if (!emit && test[@"tray"]) {
        if ([test[@"tray"] isEqual:@NO]) return shell.tray ? 0 : 1;
        return [shell.tray check:test] ? 1 : 0;
    }
    if (!emit) {
        NSDictionary *state = @{@"appearance":scene_scheme(shell.window), @"quitMode":shell.mode,
            @"pendingQuit":@[@"none",@"user",@"system"][shell.pendingQuit],@"quitSerial":@(shell.quitSerial),
            @"restart":@(shell.restarting && shell.finished),@"approvedSystemQuit":@(shell.approveSystem && shell.finished),@"hidden":@(shell.hidden),@"quit":@(shell.finished),@"shortcuts":@(shell.keys.byStroke.count),@"windows":@(shell.scenes.count)};
        for (NSString *key in test) if (![state[key] isEqual:test[key]]) return 0;
    } else {
        NSString *name = test[@"event"];
        if ([name isEqual:@"shortcut"]) {
            extern uint32_t nsh_menu_stroke(const char *,size_t);
            NSString *key = test[@"key"];
            if (![key isKindOfClass:NSString.class] || shell.keys.handler) return 0;
            uint16_t stroke = (uint16_t)nsh_menu_stroke(key.UTF8String,[key lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
            if (!stroke) return 0;
            NshShortcut *entry = shell.keys.byStroke[@(stroke)];
            if ([test[@"absent"] isEqual:@YES]) return entry ? 0 : 1;
            if (![shell.keys fire:entry]) return 0;
        } else if ([name isEqual:@"trayClick"]) {
            if (![shell.tray testClick:test[@"frame"]]) return 0;
        } else if ([name isEqual:@"trayMenu"] && shell.tray.menu) {
            if (!test_menu_item(shell.tray.menu,test,true)) return 0;
        } else if ([name isEqual:@"reopen"]) [shell applicationShouldHandleReopen:nil hasVisibleWindows:!shell.hidden];
        else if ([name isEqual:@"closePress"]) shell_press_close(shell,reason);
        else if ([name isEqual:@"lastWindowClosed"]) shell_close_window(shell);
        else if ([name isEqual:@"quitRequest"]) [shell requestQuit:[test[@"system"] isEqual:@YES]];
        else if ([name isEqual:@"quitTimeout"] && [test[@"serial"] isKindOfClass:NSNumber.class])
            [shell expireQuitRequest:[test[@"serial"] unsignedIntegerValue]];
        else if ([name isEqual:@"notificationPress"] && [test[@"id"] isKindOfClass:NSString.class])
            [shell notificationPressed:test[@"id"]];
        else if ([name isEqual:@"openURL"] && [test[@"url"] isKindOfClass:NSString.class])
            [shell receiveLink:test[@"url"]];
        else if ([name isEqual:@"openFiles"] && [test[@"paths"] isKindOfClass:NSArray.class])
            [shell application:nil openFiles:test[@"paths"]];
        else return 0;
    }
    return before == shell.sent ? 1 : 2;
}
