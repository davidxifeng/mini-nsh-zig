// One panel per secondary layout root. Its delegate belongs to the published
// shell generation, and sends only immutable messages carrying the root id.
@class NshScene;
@interface NshScenePanel : NSPanel
@property(nonatomic,weak) NshScene *scene;
@property(nonatomic) BOOL testTitled;
@end

@interface NshScene : NSObject <NSWindowDelegate>
@property(nonatomic,weak) NshShell *shell;
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,weak) NSWindow *modalParent, *ownerWindow;
@property(nonatomic,copy) NSString *kind;
@property(nonatomic,strong) NSNumber *root;
@property(nonatomic,copy) NSString *key;
@property(nonatomic,strong) NSMutableDictionary *attrs;
@property(nonatomic,strong) NSDictionary *last;
@property(nonatomic,strong) NSTimer *pointerTimer;
@property(nonatomic) BOOL shown, queued, detached, blurQueued;
- (void)report;
- (void)dismiss:(NSString *)reason;
- (void)dispose;
- (void)perform:(NSDictionary *)cmd;
@end

// AppKit routes normal input to the sheet. Explicit menu/shortcut closes
// and headless presses must also respect the sheet on this particular owner.
static BOOL scene_blocked(NshShell *shell, NSWindow *owner) {
    if (!owner) return NO;
    for (NshScene *child in shell.scenes.objectEnumerator) {
        if (child.modalParent == owner && child.shown && !child.detached &&
            (shell.offscreen || child.window.visible)) return YES;
    }
    return NO;
}

@implementation NshScenePanel
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    return modal_allows(self, responder) && [super makeFirstResponder:responder];
}
- (BOOL)canBecomeKeyWindow { return self.scene && !self.scene.shell.offscreen && ![self.scene.attrs[@"focusable"] isEqual:@NO]; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown && event.keyCode == 53 &&
        [self.scene.attrs[@"closeOnEscape"] boolValue] &&
        !([self.firstResponder conformsToProtocol:@protocol(NSTextInputClient)] &&
          [(id<NSTextInputClient>)self.firstResponder hasMarkedText])) {
        [self.scene dismiss:@"escape"];
        return;
    }
    NshHostView *root = (NshHostView *)self.contentView;
    if ([root isKindOfClass:NshHostView.class] && root.surfacePtr && route_pointer(root.surfacePtr,root,event)) return;
    [super sendEvent:event];
}
@end

// A sheet belongs to the user's titled key window, falling back to the
// main window for borderless popups. Offscreen panels are all borderless
// and never key, so use the modeled frame and last input window there.
static NSWindow *sheet_parent(NshMacSurface *s) {
    NSWindow *window = s->offscreen ? s->eventRoot.window : NSApp.keyWindow;
    if (![window isKindOfClass:NshScenePanel.class] || !key_root(s,window)) return s->window;
    BOOL titled = s->offscreen ? ((NshScenePanel *)window).testTitled : (window.styleMask & NSWindowStyleMaskTitled) != 0;
    return titled ? window : s->window;
}

static CGFloat primaryHeight(void) { return NSHeight(NSScreen.screens.firstObject.frame); }

static NSRect sceneFrame(NSDictionary *bounds) {
    NSDictionary *size = bounds[@"size"], *origin = bounds[@"origin"];
    CGFloat height = [size[@"height"] doubleValue];
    return NSMakeRect([origin[@"x"] doubleValue], primaryHeight() - [origin[@"y"] doubleValue] - height,
                      [size[@"width"] doubleValue],height);
}

static NSString *sceneMode(NSWindow *w) {
    if (w.styleMask & NSWindowStyleMaskFullScreen) return @"fullScreen";
    return w.zoomed ? @"maximized" : @"normal";
}

static NSString *window_close_reason(NSWindow *window) {
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeKeyDown) return @"shortcut";
    if (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeLeftMouseUp)
        return event.window == window ? @"closeButton" : @"menu";
    return @"system";
}

@implementation NshScene
- (void)report {
    if (_detached || !_shell || !_window) return;
    CGFloat top = primaryHeight();
    NSRect content = [_window convertRectToScreen:[_window.contentView convertRect:_window.contentView.bounds toView:nil]];
    NSDictionary *state = @{@"event":@"window", @"root":_root, @"action":@"state",
        @"bounds":screenBounds(_window.frame,top), @"contentBounds":screenBounds(content,top),
        @"visible":@(_shell.offscreen ? _shown : _window.visible && !_window.miniaturized),
        @"focused":@(_window.keyWindow), @"mode":sceneMode(_window),
        @"minimized":@(_window.miniaturized), @"display":screenIdentifier(_window.screen)};
    if ([_last isEqual:state]) return;
    _last = state;
    [_shell emit:state];
}
- (void)schedule {
    if (_queued || _detached) return;
    _queued = YES;
    __weak NshScene *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        NshScene *scene = weak;
        scene.queued = NO;
        [scene report];
    });
}
- (void)dismiss:(NSString *)reason {
    if (!_detached && !scene_blocked(_shell,_window)) [_shell emit:@{@"event":@"window", @"root":_root, @"action":@"dismiss", @"reason":reason}];
}
- (void)pressClose:(NSString *)reason {
    if (_detached || scene_blocked(_shell,_window)) return;
    [_shell emit:@{@"event":@"window", @"root":_root, @"action":@"closePress", @"reason":reason,
                   @"close":@(![_attrs[@"closeOnPress"] isEqual:@NO])}];
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    [self pressClose:window_close_reason(sender)];
    return NO;
}
- (void)windowDidBecomeKey:(NSNotification *)note {
    [self schedule];
    if ([_window.contentView isKindOfClass:NshHostView.class]) modal_focus((NshHostView *)_window.contentView, NO, YES);
}
// AppKit resigns the previous key window before announcing its successor.
// Resolve only after that transition, including a popup opening a child.
- (void)settleBlur:(NSWindow *)next {
    if (_detached || !_shown || ![_attrs[@"closeOnBlur"] boolValue] ||
        (!_shell.offscreen && !_window.visible) || next == _window) return;
    if ([next isKindOfClass:NshScenePanel.class] && ((NshScenePanel *)next).scene.ownerWindow == _window) return;
    [self dismiss:@"blur"];
}
- (void)windowDidResignKey:(NSNotification *)note {
    NshHostView *root = (NshHostView *)_window.contentView;
    if ([root isKindOfClass:NshHostView.class]) {
        leave_mouse(root.surfacePtr, root);
        cancel_touch(root.surfacePtr, root);
    }
    [self schedule];
    if (_shown && !_blurQueued && [_attrs[@"closeOnBlur"] boolValue]) {
        _blurQueued = YES;
        __weak NshScene *weak = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            NshScene *scene = weak;
            scene.blurQueued = NO;
            [scene settleBlur:NSApp.keyWindow];
        });
    }
}
- (void)windowDidResize:(NSNotification *)note { [self schedule]; }
- (void)windowDidMove:(NSNotification *)note { [self schedule]; }
- (void)windowDidChangeScreen:(NSNotification *)note { [self schedule]; }
- (void)windowDidMiniaturize:(NSNotification *)note { [self schedule]; }
- (void)windowDidDeminiaturize:(NSNotification *)note { [self schedule]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)note {
    NshHostView *view = (NshHostView *)_window.contentView;
    if (!_detached && [view isKindOfClass:NshHostView.class] && view.surfacePtr) macos_gpu_revisit(view.surfacePtr);
}
- (void)dispose {
    _detached = YES;
    [_pointerTimer invalidate];
    _pointerTimer = nil;
    if (_root.unsignedIntValue == 1) {
        [NSNotificationCenter.defaultCenter removeObserver:self];
        return;
    }
    _window.delegate = nil;
    if (_window.sheetParent) [_window.sheetParent endSheet:_window];
    if (_window.parentWindow) [_window.parentWindow removeChildWindow:_window];
    [_window orderOut:nil];
    _window.contentView = nil;
    [_window close];
    _window = nil;
}
- (void)updatePointer {
    if (!_shown || _detached || _shell.offscreen || NSEvent.pressedMouseButtons) return;
    NSView *root = _window.contentView;
    NSView *hit = [root hitTest:[root.superview convertPoint:_window.mouseLocationOutsideOfEventStream fromView:nil]];
    BOOL ignore = hit == nil || hit == root;
    if (_window.ignoresMouseEvents != ignore) _window.ignoresMouseEvents = ignore;
}
- (void)syncPointerTimer {
    if (_shell.offscreen) return;
    if (!_shown || ![_attrs[@"pointerEvents"] isEqual:@"box-none"]) {
        [_pointerTimer invalidate];
        _pointerTimer = nil;
        return;
    }
    if (_pointerTimer) return;
    // Click-through windows otherwise stop receiving mouse movement.
    __weak NshScene *weak = self;
    _pointerTimer = [NSTimer scheduledTimerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer *timer) {
        [weak updatePointer];
    }];
    [self updatePointer];
}
- (void)apply:(NSDictionary *)patch {
    [_attrs addEntriesFromDictionary:patch];
    NSWindow *w = _window;
    if (patch[@"title"]) w.title = patch[@"title"];
    if (patch[@"shadow"]) w.hasShadow = [patch[@"shadow"] boolValue];
    if (patch[@"transparent"]) {
        BOOL clear = [patch[@"transparent"] boolValue];
        w.opaque = !clear;
        w.backgroundColor = clear ? NSColor.clearColor : NSColor.windowBackgroundColor;
    }
    if (patch[@"barHeight"] && [w.contentView isKindOfClass:NshHostView.class])
        ((NshHostView *)w.contentView).dragStripHeight = [patch[@"barHeight"] doubleValue];
    if (patch[@"movable"]) w.movable = [patch[@"movable"] boolValue];
    if (patch[@"minSize"]) w.contentMinSize = sceneFrame(@{@"size":patch[@"minSize"]}).size;
    if (patch[@"maxSize"]) w.contentMaxSize = sceneFrame(@{@"size":patch[@"maxSize"]}).size;
    if (_shell.offscreen) return;
    if (patch[@"pointerEvents"]) {
        w.ignoresMouseEvents = [patch[@"pointerEvents"] isEqual:@"none"];
        [self syncPointerTimer];
    }
    if (patch[@"level"]) {
        NSString *level = patch[@"level"];
        w.level = [level isEqual:@"floating"] ? NSFloatingWindowLevel :
            [level isEqual:@"aboveDock"] ? NSDockWindowLevel+1 :
            [level isEqual:@"desktopIcon"] ? CGWindowLevelForKey(kCGDesktopIconWindowLevelKey) :
            [level isEqual:@"screenSaver"] ? NSScreenSaverWindowLevel : NSNormalWindowLevel;
    }
    if (patch[@"workspaces"]) {
        w.collectionBehavior = [patch[@"workspaces"] isEqual:@"all"]
            ? NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary
            : NSWindowCollectionBehaviorDefault;
    }
    NSWindowStyleMask style = w.styleMask;
    if (patch[@"activate"] && ([_kind isEqual:@"panel"] || [_kind isEqual:@"overlay"])) {
        if ([patch[@"activate"] boolValue]) style &= ~NSWindowStyleMaskNonactivatingPanel;
        else style |= NSWindowStyleMaskNonactivatingPanel;
    }
    if (patch[@"frame"] || patch[@"closable"] || patch[@"minimizable"]) {
        style &= ~(NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable);
        if (![_attrs[@"frame"] isEqual:@"none"]) {
            style |= NSWindowStyleMaskTitled;
            if (![_attrs[@"closable"] isEqual:@NO]) style |= NSWindowStyleMaskClosable;
            if (![_attrs[@"minimizable"] isEqual:@NO]) style |= NSWindowStyleMaskMiniaturizable;
        }
    }
    if (patch[@"resizable"]) style = [patch[@"resizable"] boolValue] ? style | NSWindowStyleMaskResizable : style & ~NSWindowStyleMaskResizable;
    if (patch[@"barHeight"]) {
        BOOL hidden = [patch[@"barHeight"] doubleValue] > 0;
        style = hidden ? style | NSWindowStyleMaskFullSizeContentView : style & ~NSWindowStyleMaskFullSizeContentView;
        w.titleVisibility = hidden ? NSWindowTitleHidden : NSWindowTitleVisible;
        w.titlebarAppearsTransparent = hidden;
    }
    if (style != w.styleMask) w.styleMask = style;
}
- (void)perform:(NSDictionary *)cmd {
    NSString *action = cmd[@"action"];
    NSWindow *w = _window;
    BOOL live = !_shell.offscreen;
    if ([action isEqual:@"set"]) [self apply:cmd[@"attrs"]];
    else if ([action isEqual:@"bounds"]) [w setFrame:sceneFrame(cmd[@"bounds"]) display:live animate:live && [cmd[@"animated"] boolValue]];
    else if ([action isEqual:@"center"]) [w center];
    else if ([action isEqual:@"hide"]) {
        _shown = NO;
        [self syncPointerTimer];
        if (live && w.sheetParent) [w.sheetParent endSheet:w];
        if (live) [w orderOut:nil];
    } else if ([action isEqual:@"show"] || [action isEqual:@"focus"]) {
        _shown = YES;
        [self syncPointerTimer];
        if (live) {
            if (w.miniaturized) [w deminiaturize:nil];
            if (_modalParent) {
                if (!w.sheetParent) [_modalParent beginSheet:w completionHandler:nil];
            } else if (w.canBecomeKeyWindow && ([action isEqual:@"focus"] || ![_attrs[@"activate"] isEqual:@NO])) [w makeKeyAndOrderFront:nil];
            else [w orderFront:nil];
        }
    } else if (live && [action isEqual:@"minimize"]) [w miniaturize:nil];
    else if (live && [action isEqual:@"restore"]) [w deminiaturize:nil];
    else if (live && [action isEqual:@"attention"]) [NSApp requestUserAttention:[cmd[@"critical"] boolValue] ? NSCriticalRequest : NSInformationalRequest];
    else if (live && [action isEqual:@"mode"]) {
        NSString *mode = cmd[@"mode"];
        if ([mode isEqual:@"fullScreen"] != !!(w.styleMask & NSWindowStyleMaskFullScreen)) [w toggleFullScreen:nil];
        else if (![mode isEqual:@"fullScreen"] && [mode isEqual:@"maximized"] != w.zoomed) [w zoom:nil];
    }
    if (live) [self schedule]; else [self report];
}
@end

// Scope the override to this surface. App-wide appearance would also
// change other engines, including an independently mounted settings app.
void macos_set_scheme(NshMacSurface *surface, uint8_t mode) {
    NSAppearance *appearance = mode == 2 ? nil : [NSAppearance appearanceNamed:
        mode == 1 ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    if (surface->embedded) surface->root_view.appearance = appearance;
    else surface->window.appearance = appearance;
    for (NshScene *scene in surface->shell.scenes.allValues)
        scene.window.appearance = appearance;
}

static NSString *scene_scheme(NSWindow *window) {
    if (!window.appearance) return @"system";
    return [window.appearance.name isEqual:NSAppearanceNameDarkAqua] ? @"dark" : @"light";
}

static void scene_command(NshShell *shell, NshMacSurface *surface, NSDictionary *cmd) {
    NSNumber *root = cmd[@"root"];
    NSString *action = cmd[@"action"];
    NshScene *scene = shell.scenes[root];
    if (root.unsignedIntValue == 1) {
        if (!shell.primary) {
            shell.primary = [NshScene new];
            shell.primary.shell = shell;
            shell.primary.window = surface->window;
            shell.primary.root = root;
            shell.primary.attrs = [NSMutableDictionary new];
            shell.primary.shown = !shell.hidden;
            if (!shell.offscreen) {
                for (NSString *name in @[NSWindowDidMoveNotification,NSWindowDidResizeNotification,
                     NSWindowDidChangeScreenNotification,NSWindowDidBecomeKeyNotification,NSWindowDidResignKeyNotification,
                     NSWindowDidMiniaturizeNotification,NSWindowDidDeminiaturizeNotification])
                    [NSNotificationCenter.defaultCenter addObserver:shell.primary selector:@selector(windowDidMove:)
                        name:name object:surface->window];
            }
        }
        [shell.primary perform:cmd];
        return;
    }
    if ([action isEqual:@"close"]) {
        [scene dispose];
        [shell.scenes removeObjectForKey:root];
        if (scene && shell.mainClosed && !shell.scenes.count) [shell windowClosed:NO];
        return;
    }
    if (![action isEqual:@"open"]) { [scene perform:cmd]; return; }
    NshHostView *view = surface->views[root];
    if (!view || scene || view.window) return; // open and close can share a commit
    NSRect frame = sceneFrame(cmd[@"bounds"]);
    NSString *kind = cmd[@"kind"];
    BOOL popup = [kind isEqual:@"popup"];
    NSDictionary *attrs = cmd[@"attrs"];
    NSWindowStyleMask style = NSWindowStyleMaskBorderless;
    BOOL titled = ![attrs[@"frame"] isEqual:@"none"];
    if (!shell.offscreen) {
        if (titled) {
            style |= NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
            if ([kind isEqual:@"panel"]) style |= NSWindowStyleMaskUtilityWindow;
        }
        if (![attrs[@"resizable"] isEqual:@NO]) style |= NSWindowStyleMaskResizable;
    }
    if (shell.offscreen || popup || (([kind isEqual:@"panel"] || [kind isEqual:@"overlay"]) &&
        [attrs[@"activate"] isEqual:@NO])) style |= NSWindowStyleMaskNonactivatingPanel;
    NshScenePanel *panel = [[NshScenePanel alloc] initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
    panel.appearance = surface->window.appearance;
    panel.releasedWhenClosed = NO;
    if (shell.offscreen) panel.testTitled = titled;
    panel.hidesOnDeactivate = NO;
    panel.ignoresMouseEvents = shell.offscreen;
    panel.becomesKeyOnlyIfNeeded = [attrs[@"focusable"] isEqual:@NO];
    scene = [NshScene new];
    scene.shell = shell;
    scene.window = panel;
    scene.root = root;
    scene.shown = YES;
    scene.key = cmd[@"key"];
    scene.kind = kind;
    scene.attrs = [NSMutableDictionary new];
    shell.scenes[root] = scene;
    panel.scene = scene;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    panel.contentView = view;
    [scene apply:attrs];
    [panel setContentSize:frame.size];
    NSWindow *parent = [cmd[@"parent"] unsignedIntValue] == 1 ? surface->window : shell.scenes[cmd[@"parent"]].window;
    scene.ownerWindow = parent;
    if ([cmd[@"modal"] boolValue]) scene.modalParent = parent;
    if ([cmd[@"center"] boolValue]) {
        if (parent) [panel setFrameOrigin:NSMakePoint(NSMidX(parent.frame)-NSWidth(panel.frame)/2,NSMidY(parent.frame)-NSHeight(panel.frame)/2)];
        else [panel center];
    } else [panel setFrameTopLeftPoint:NSMakePoint(NSMinX(frame),NSMaxY(frame))];
    if (!shell.offscreen) {
        if ([attrs[@"restoreBounds"] boolValue]) [panel setFrameAutosaveName:
            [NSString stringWithFormat:@"mini-nsh.%llx.%@", (unsigned long long)surface->projectID,scene.key]];
        panel.delegate = scene;
        if (parent && !scene.modalParent) [parent addChildWindow:panel ordered:NSWindowAbove];
        [scene perform:@{@"action":@"show"}];
    }
    [scene report];
    macos_gpu_revisit(surface);
}
