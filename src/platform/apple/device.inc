// Main-queue only. Do not retain a surface in a path callback or queued
// notification. Destruction clears delegate.surface and cancels the monitor.
extern void nsh_macos_device(void *, uint8_t, uint32_t, uint32_t, bool);

static uint32_t accentShade(NSAppearanceName name) {
    __block uint32_t shade = 0x1000000;
    [[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{
        NSColor *color = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (color) shade = ((uint32_t)lround(color.redComponent*255)<<16) |
            ((uint32_t)lround(color.greenComponent*255)<<8) | (uint32_t)lround(color.blueComponent*255);
    }];
    return shade;
}

static void reportAccent(NshMacSurface *s, BOOL initial) {
    if (s) nsh_macos_device(s->userdata, 0, accentShade(NSAppearanceNameAqua),
                            accentShade(NSAppearanceNameDarkAqua), initial);
}

static void reportActivity(NshMacSurface *s, BOOL initial) {
    if (!s) return;
    uint32_t state = NSApp.hidden || !(NSApp.occlusionState & NSApplicationOcclusionStateVisible)
        ? 2 : (NSApp.active ? 0 : 1);
    nsh_macos_device(s->userdata, 1, state, 0, initial);
}

static uint32_t pathKind(nw_path_t path) {
    switch (nw_path_get_status(path)) {
    case nw_path_status_invalid: return 0;
    case nw_path_status_unsatisfied: return 1;
    default:
        if (nw_path_uses_interface_type(path,nw_interface_type_wifi)) return 2;
        if (nw_path_uses_interface_type(path,nw_interface_type_cellular)) return 3;
        if (nw_path_uses_interface_type(path,nw_interface_type_wired)) return 4;
        return 5;
    }
}

@implementation NshWindowDelegate (Device)
- (void)deviceActivity:(NSNotification *)notification {
    reportActivity(self.surface, NO);
}
- (void)deviceAccent:(NSNotification *)notification {
    reportAccent(self.surface, NO);
}
- (void)deviceWake:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        NshMacSurface *s = self.surface;
        if (s) nsh_macos_device(s->userdata, 2, 0, 0, false);
    });
}
- (void)observeDevice:(BOOL)start {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[NSApplicationDidBecomeActiveNotification,NSApplicationDidResignActiveNotification,
        NSApplicationDidHideNotification,NSApplicationDidUnhideNotification,
        NSApplicationDidChangeOcclusionStateNotification]) {
        if (start) [nc addObserver:self selector:@selector(deviceActivity:) name:name object:NSApp];
        else [nc removeObserver:self name:name object:NSApp];
    }
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    if (!start) {
        [nc removeObserver:self name:NSSystemColorsDidChangeNotification object:nil];
        [workspace removeObserver:self name:NSWorkspaceDidWakeNotification object:nil];
        if (self.routeMonitor) nw_path_monitor_cancel(self.routeMonitor);
        self.routeMonitor = nil;
        return;
    }
    [nc addObserver:self selector:@selector(deviceAccent:) name:NSSystemColorsDidChangeNotification object:nil];
    [workspace addObserver:self selector:@selector(deviceWake:) name:NSWorkspaceDidWakeNotification object:nil];
    reportAccent(self.surface, YES);
    reportActivity(self.surface, YES);

    nw_path_monitor_t monitor = nw_path_monitor_create();
    if (!monitor) return;
    self.routeMonitor = monitor;
    __weak NshWindowDelegate *weak = self;
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        NshWindowDelegate *owner = weak;
        if (!owner.routeMonitor || !owner.surface) return;
        uint32_t flags = (nw_path_is_expensive(path) ? 1 : 0) | (nw_path_is_constrained(path) ? 2 : 0);
        nsh_macos_device(owner.surface->userdata, 3, pathKind(path), flags, false);
    });
    nw_path_monitor_start(monitor);
}
@end
