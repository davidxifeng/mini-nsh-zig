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

static NshHostView *host_at_root(NshMacSurface *s, NshHostView *root, NSPoint page) {
    // A scroll in flight uses a layer transform. Bring hit testing up to
    // date at pointer down, without walking the entire mounted tree.
    for (NshHostView *scroll in s->activeScrollViews) commit_scroll_bounds(scroll);
    NSView *hit = [root hitTest:[root convertPoint:page toView:root.superview]];
    while (hit && ![hit isKindOfClass:NshHostView.class]) hit = hit.superview;
    return (NshHostView *)hit;
}

static NshHostView *host_at(NshMacSurface *s, NSPoint page) {
    return host_at_root(s, s->root_view, page);
}

// A secondary click targets one listener, with coordinates relative to
// that listener. Preserve native field editing menus inside a parent row.
static BOOL sample_context(NshMacSurface *s, NshHostView *root, NshTouchEvent *e) {
    if (s->errorOverlay) return NO;
    NSPoint page = NSMakePoint(e->page_x,e->page_y);
    for (NSView *view = host_at_root(s,root,page); view; view = view.superview) {
        if (![view isKindOfClass:NshHostView.class]) continue;
        NshHostView *v = (NshHostView *)view;
        if (v.disabled) return NO;
        if (v.listenContext) {
            e->target = v.nodeId;
            NSPoint local = [v convertPoint:page fromView:root];
            e->local_x = local.x;
            e->local_y = local.y;
            return YES;
        }
        if (v.textField) return NO;
    }
    return NO;
}

static BOOL sample_touch(NshMacSurface *s, NshHostView *root, NshTouchEvent *e) {
    NSPoint page = NSMakePoint(e->page_x, e->page_y);
    if (e->phase == NshTouchStart) {
        if (s->touch.target || !s->touchListeners || s->errorOverlay) return NO;
        NshHostView *hit = host_at_root(s,root, page);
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
    NSPoint local = [hit convertPoint:page fromView:root];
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
    return surface && surface->offscreen &&
        (event->phase == NshContextMenu ? sample_context(surface,surface->root_view,event) : sample_touch(surface,surface->root_view,event));
}

// A desktop popup has no transparent click catcher. Inspect the same
// hit target that AppKit will dispatch to and let a primary click pass.
static uint32_t outside_popup(NshMacSurface *s, NshHostView *hit) {
    if (!s->popupCount || s->errorOverlay || !hit) return 0;
    NSView *root = s->dialog ?: s->root_view;
    for (NSView *v in root.subviews.reverseObjectEnumerator) {
        if (![v isKindOfClass:NshHostView.class]) continue;
        NshHostView *popup = (NshHostView *)v;
        if (popup.tagKind != 10 || popup.hidden || popup.pointerEvents == 2) continue;
        if ([hit isDescendantOf:popup] || [hit isDescendantOf:popup.popupOwner]) return 0;
        return popup.nodeId;
    }
    return 0;
}
extern void nsh_macos_outside(void *,uint32_t);

uint32_t macos_test_click(NshMacSurface *s,float x,float y,uint32_t *outside,uint32_t *link) {
    if (!s || !s->offscreen) return 0;
    NshHostView *hit = host_at(s, NSMakePoint(x,y));
    *outside = outside_popup(s,hit);
    for (NSView *view = hit; view; view = view.superview) {
        if (![view isKindOfClass:NshHostView.class]) continue;
        NshHostView *v = (NshHostView *)view;
        if (v.disabled) return 0;
        if (v.richView) {
            *link = [v.richView linkAt:[v.richView convertPoint:NSMakePoint(x,y) fromView:s->root_view]];
            if (*link) return v.nodeId;
        }
        if (v.listenPress) return v.nodeId;
        if (v.textField || v.slider || v.trackActive) break;
    }
    return 0;
}

static BOOL route_pointer(NshMacSurface *s, NshHostView *root, NSEvent *event) {
    if (s && (event.type == NSEventTypeRightMouseDown ||
        (event.type == NSEventTypeLeftMouseDown && (event.modifierFlags & NSEventModifierFlagControl)))) {
        NSPoint page = [root convertPoint:event.locationInWindow fromView:nil];
        NshTouchEvent e = { .phase = NshContextMenu, .timestamp = event.timestamp * 1000,
            .page_x = page.x, .page_y = page.y, .mods = modifier_bits(event.modifierFlags) };
        if (sample_context(s,root,&e)) {
            nsh_macos_touch(s->userdata,&e);
            return YES;
        }
    }
    if (s && (s->touchListeners || s->touch.target)) {
        switch (event.type) {
            case NSEventTypeLeftMouseDown:
            case NSEventTypeLeftMouseDragged:
            case NSEventTypeLeftMouseUp: {
                if (event.type == NSEventTypeLeftMouseDown) cancel_touch(s, nil);
                NSPoint page = [root convertPoint:event.locationInWindow fromView:nil];
                NshTouchEvent e = {
                    .phase = event.type == NSEventTypeLeftMouseDown ? NshTouchStart :
                             event.type == NSEventTypeLeftMouseUp ? NshTouchEnd : NshTouchMove,
                    .page_x = page.x, .page_y = page.y, .timestamp = event.timestamp * 1000,
                    .mods = modifier_bits(event.modifierFlags),
                };
                if (sample_touch(s, root, &e)) nsh_macos_touch(s->userdata, &e);
                break;
            }
            case NSEventTypeKeyDown:
                if (event.keyCode == 53) cancel_touch(s, nil);
                break;
            default: break;
        }
    }
    return NO;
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
    if (s && s->popupCount && (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown)) {
        NSPoint point = [s->root_view convertPoint:event.locationInWindow fromView:nil];
        uint32_t outside = outside_popup(s, host_at(s,point));
        if (outside) {
            nsh_macos_outside(s->userdata,outside);
            if (event.type == NSEventTypeRightMouseDown) return;
        }
    }
    if (s && route_pointer(s, s->root_view, event)) return;
    [super sendEvent:event];
}
@end
