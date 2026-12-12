// A session belongs to one published engine generation. In tests it uses
// detached controls and has no application delegate or global resources.
@interface NshShell : NSObject <NSApplicationDelegate>
@property(nonatomic) NshMacRequest context;
@property(nonatomic) NshMacAnswer answer;
@property(nonatomic,weak) NSWindow *window;
@property(nonatomic,weak) id<NSApplicationDelegate> originalDelegate;
@property(nonatomic,strong) NSMutableSet<NSString *> *listeners;
@property(nonatomic,copy) NSString *mode;
@property(nonatomic) BOOL offscreen, closed, quitting, finished, hidden;
@property(nonatomic) NSUInteger sent;
@property(nonatomic,strong) NshTray *tray;
@property(nonatomic,strong) NshHotkeys *keys;
- (void)emit:(NSDictionary *)message;
- (void)quit;
- (void)command:(NSDictionary *)command;
@end

static void shell_close_window(NshShell *shell) {
    if (shell.hidden || shell.quitting) return;
    shell.hidden = YES;
    if (!shell.offscreen) [shell.window orderOut:nil];
    if ([shell.listeners containsObject:@"lastWindowClosed"]) [shell emit:@{@"event":@"lastWindowClosed"}];
    if ([shell.mode isEqual:@"lastWindowClosed"]) [shell quit];
}

@implementation NshShell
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
    if (!_offscreen) stop_app_loop_cleanly();
}

- (void)quit {
    if (_quitting || _closed) return;
    _quitting = YES;
    if (![_listeners containsObject:@"quit"]) { [self finish]; return; }
    [self emit:@{@"event":@"quit"}];
    // Give JS a turn to tear down the application's resources. A failed
    // script or a stalled engine cannot permanently veto termination.
    if (!_offscreen) {
        __weak NshShell *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC),dispatch_get_main_queue(),^{ [weak finish]; });
    }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    if ([_listeners containsObject:@"quitRequest"]) [self emit:@{@"event":@"quitRequest"}];
    else [self quit];
    return NSTerminateCancel;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    if ([_listeners containsObject:@"reopen"]) [self emit:@{@"event":@"reopen"}];
    else if (!visible) [self command:@{@"op":@"focus"}];
    return NO;
}

- (void)application:(NSApplication *)sender openFiles:(NSArray<NSString *> *)paths {
    BOOL handled = [_listeners containsObject:@"openFiles"];
    if (handled) [self emit:@{@"event":@"openFiles",@"paths":paths}];
    if (!_offscreen) [sender replyToOpenOrPrint:handled ? NSApplicationDelegateReplySuccess : NSApplicationDelegateReplyFailure];
}

- (void)command:(NSDictionary *)cmd {
    NSString *op = cmd[@"op"];
    if ([op isEqual:@"listen"] && [cmd[@"name"] isKindOfClass:NSString.class]) {
        if ([cmd[@"enabled"] isEqual:@YES]) [_listeners addObject:cmd[@"name"]];
        else [_listeners removeObject:cmd[@"name"]];
    } else if ([op isEqual:@"quitMode"] && [cmd[@"mode"] isKindOfClass:NSString.class]) {
        _mode = [cmd[@"mode"] copy];
    } else if ([op isEqual:@"quit"]) [self quit];
    else if ([op isEqual:@"finishQuit"]) [self finish];
    else if ([op isEqual:@"close"]) shell_close_window(self);
    else if ([op isEqual:@"hide"]) {
        _hidden = YES;
        if (!_offscreen) [_window orderOut:nil];
    } else if ([op isEqual:@"show"] || [op isEqual:@"focus"]) {
        _hidden = NO;
        if (_offscreen) return;
        if (_window.miniaturized) [_window deminiaturize:nil];
        if ([op isEqual:@"focus"]) [_window makeKeyAndOrderFront:nil];
        else [_window orderFront:nil];
    } else if ([op isEqual:@"center"] && !_offscreen) [_window center];
}
@end

void macos_shell_command(void **owner, NshMacSurface *s, const uint8_t *bytes, size_t len,
                         const NshMacRequest *ctx, NshMacAnswer answer, const void *batch) {
    NshShell *shell = (__bridge NshShell *)*owner;
    if (!shell) {
        shell = [NshShell new];
        NshMacRequest events = *ctx;
        events.id = 0;
        shell.context = events;
        shell.answer = answer;
        shell.window = s->window;
        shell.offscreen = s->offscreen;
        shell.mode = @"lastWindowClosed";
        shell.listeners = [NSMutableSet set];
        if (!s->offscreen) {
            shell.originalDelegate = NSApp.delegate;
            NSApp.delegate = shell;
        }
        s->shell = shell;
        *owner = (__bridge_retained void *)shell;
    }
    NSDictionary *cmd = alert_json(bytes,len);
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
        [shell.tray configure:cmd batch:batch];
    } else [shell command:cmd];
}

void macos_shell_close(void *owner) {
    NshShell *shell = (__bridge_transfer NshShell *)owner;
    shell.closed = YES;
    [shell.keys clear];
    [shell.tray remove];
    if (!shell.offscreen && NSApp.delegate == shell) NSApp.delegate = shell.originalDelegate;
}

uint8_t macos_shell_test(void *owner, const uint8_t *bytes, size_t len, bool emit) {
    NshShell *shell = (__bridge NshShell *)owner;
    if (!shell.offscreen) return 0;
    NSDictionary *test = alert_json(bytes,len);
    if (!test.count) return 0;
    NSUInteger before = shell.sent;
    if (!emit && test[@"tray"]) {
        if ([test[@"tray"] isEqual:@NO]) return shell.tray ? 0 : 1;
        return [shell.tray check:test] ? 1 : 0;
    }
    if (!emit) {
        NSDictionary *state = @{@"quitMode":shell.mode,@"hidden":@(shell.hidden),@"quit":@(shell.finished),@"shortcuts":@(shell.keys.byStroke.count)};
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
        } else if ([name isEqual:@"trayClick"] && shell.tray.clicks) [shell.tray click:nil];
        else if ([name isEqual:@"trayMenu"] && shell.tray.menu) {
            if (!test_menu_item(shell.tray.menu,test,true)) return 0;
        } else if ([name isEqual:@"reopen"]) [shell applicationShouldHandleReopen:nil hasVisibleWindows:!shell.hidden];
        else if ([name isEqual:@"lastWindowClosed"]) shell_close_window(shell);
        else if ([name isEqual:@"quitRequest"]) [shell applicationShouldTerminate:nil];
        else if ([name isEqual:@"openFiles"] && [test[@"paths"] isKindOfClass:NSArray.class])
            [shell application:nil openFiles:test[@"paths"]];
        else return 0;
    }
    return before == shell.sent ? 1 : 2;
}
