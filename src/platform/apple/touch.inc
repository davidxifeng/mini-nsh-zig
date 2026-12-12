// Only the app's own interactive window sees NSEvents. The hidden test panel
// calls sample_touch directly, with no ordering, activation or event posting.
extern void nsh_macos_touch(void *userdata, const NshTouchEvent *event);

static uint8_t modifier_bits(NSEventModifierFlags flags) {
    return ((flags & NSEventModifierFlagControl) ? 1 : 0) |
           ((flags & NSEventModifierFlagOption) ? 2 : 0) |
           ((flags & NSEventModifierFlagShift) ? 4 : 0) |
           ((flags & NSEventModifierFlagCommand) ? 8 : 0);
}

static void commit_scroll_bounds(NshHostView *v);

static NshHostView *host_at(NshMacSurface *s, NSPoint page) {
    // A scroll in flight uses a layer transform. Bring hit testing up to
    // date at pointer down, without walking the entire mounted tree.
    for (NshHostView *scroll in s->activeScrollViews) commit_scroll_bounds(scroll);
    NshHostView *root = s->root_view;
    NSView *hit = [root hitTest:[root convertPoint:page toView:root.superview]];
    while (hit && ![hit isKindOfClass:NshHostView.class]) hit = hit.superview;
    return (NshHostView *)hit;
}

static BOOL sample_touch(NshMacSurface *s, NshTouchEvent *e) {
    NSPoint page = NSMakePoint(e->page_x, e->page_y);
    if (e->phase == NshTouchStart) {
        if (s->touch.target || !s->touchListeners || s->errorOverlay) return NO;
        NshHostView *hit = host_at(s, page);
        BOOL listens = NO;
        for (NSView *v = hit; v; v = v.superview) {
            if ([v isKindOfClass:NshHostView.class] && ((NshHostView *)v).listenTouch) {
                listens = YES;
                break;
            }
        }
        if (!listens) return NO;
        e->identifier = s->touch.identifier + 1;
        e->target = hit.nodeId;
    } else {
        if (!s->touch.target) return NO;
        e->identifier = s->touch.identifier;
        e->target = s->touch.target;
        e->mods = s->touch.mods;
    }
    NshHostView *hit = s->views[@(e->target)];
    NSPoint local = [hit convertPoint:page fromView:s->root_view];
    e->local_x = local.x;
    e->local_y = local.y;
    s->touch = *e;
    if (e->phase >= NshTouchEnd) s->touch.target = 0;
    return YES;
}

static void cancel_touch(NshMacSurface *s, NshHostView *subtree) {
    if (!s || !s->touch.target) return;
    NshHostView *target = s->views[@(s->touch.target)];
    if (subtree && target != subtree && ![target isDescendantOf:subtree]) return;
    NshTouchEvent e = s->touch;
    e.phase = NshTouchCancel;
    s->touch.target = 0;
    if (!s->offscreen) e.timestamp = NSProcessInfo.processInfo.systemUptime * 1000;
    nsh_macos_touch(s->userdata, &e);
    if (s->offscreen) return;
    for (NSView *v = target; v; v = v.superview) {
        if (![v isKindOfClass:NshHostView.class]) continue;
        NshHostView *host = (NshHostView *)v;
        if (!host.isPressed) continue;
        host.isPressed = NO;
        if (host.trackActive && s->on_active) s->on_active(s->userdata, host.nodeId, 0);
    }
}

uint8_t macos_test_touch(NshMacSurface *surface, NshTouchEvent *event) {
    return surface && surface->offscreen && sample_touch(surface, event);
}

@interface NshWindow : NSWindow
@end

@implementation NshWindow
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    NshMacSurface *surface = ((NshWindowDelegate *)self.delegate).surface;
    NshHostView *dialog = surface ? surface->dialog : nil;
    if (dialog && [responder isKindOfClass:NSView.class]) {
        NSView *view = (NSView *)responder;
        if ([view isKindOfClass:NSTextView.class] && [(NSTextView *)view isFieldEditor])
            view = (NSView *)[(NSTextView *)view delegate];
        if ([view isKindOfClass:NSView.class] && ![view isDescendantOf:dialog]) return NO;
    }
    return [super makeFirstResponder:responder];
}
- (void)sendEvent:(NSEvent *)event {
    NshMacSurface *s = ((NshWindowDelegate *)self.delegate).surface;
    if (s && (s->touchListeners || s->touch.target)) {
        switch (event.type) {
            case NSEventTypeLeftMouseDown:
            case NSEventTypeLeftMouseDragged:
            case NSEventTypeLeftMouseUp: {
                if (event.type == NSEventTypeLeftMouseDown) cancel_touch(s, nil);
                NSPoint page = [s->root_view convertPoint:event.locationInWindow fromView:nil];
                NshTouchEvent e = {
                    .phase = event.type == NSEventTypeLeftMouseDown ? NshTouchStart :
                             event.type == NSEventTypeLeftMouseUp ? NshTouchEnd : NshTouchMove,
                    .page_x = page.x, .page_y = page.y, .timestamp = event.timestamp * 1000,
                    .mods = modifier_bits(event.modifierFlags),
                };
                if (sample_touch(s, &e)) nsh_macos_touch(s->userdata, &e);
                break;
            }
            case NSEventTypeKeyDown:
                if (event.keyCode == 53) cancel_touch(s, nil);
                break;
            default: break;
        }
    }
    [super sendEvent:event];
}
@end
