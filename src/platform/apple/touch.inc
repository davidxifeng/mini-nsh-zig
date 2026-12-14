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

// Resolve the mounted, nonactivating panel without ordering it or
// consulting NSApp.keyWindow. Never fall back to another window.
static NshHostView *test_root(NshMacSurface *s, uint32_t id) {
    if (!s || !s->offscreen) return nil;
    NshHostView *root = s->views[@(id)];
    NSWindow *window = root.window;
    return window && window.contentView == root && !window.visible && !window.keyWindow ? root : nil;
}

static void remember_pointer(NshMacSurface *s, NshHostView *root, NSPoint page) {
    s->eventRoot = root;
    s->pointerRoot = root;
    s->lastPointer = page;
}

#include "mouse.inc"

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
            // Context requests have no contact ID. Pass the attributed
            // link token in that slot, without enlarging every touch sample.
            e->identifier = [v.richView linkAt:[v.richView convertPoint:page fromView:root]];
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
    BOOL capture = YES;
    if (e->phase == NshTouchStart) {
        // A scripted touch names a view, even if a popup covers the point.
        // Native input and coordinate probes always use the actual hit path.
        BOOL named = s->offscreen && e->target;
        if (s->touch.target || (!named && !s->touchListeners && !(s->offscreen && s->gestureCount)) || s->errorOverlay) return NO;
        NshHostView *hit = named ? s->views[@(e->target)] : host_at_root(s,root,page);
        BOOL hint = NO, pan = NO;
        capture = NO;
        for (NSView *v = hit; v; v = v.superview) {
            if (![v isKindOfClass:NshHostView.class]) continue;
            NshHostView *host = (NshHostView *)v;
            if (host.listenTouch) { capture = YES; break; }
            if (host.listenHint) hint = YES;
            if (s->offscreen && !host.disabled) {
                const NshGestures *g=host.gestures.bytes;
                if (g && (g->x || g->y || (g->listeners&3))) pan=YES;
            }
        }
        if (!capture && !hint && !named && !pan) return NO;
        if (!s->offscreen || !e->identifier) e->identifier = s->touch.identifier + 1;
        e->target = hit.nodeId;
    } else {
        if (!s->touch.target) return NO;
        e->identifier = s->touch.identifier;
        e->finger = s->touch.finger;
        e->target = s->touch.target;
        e->mods = s->touch.mods;
    }
    NshHostView *hit = s->views[@(e->target)];
    if (hit.window != root.window) return NO;
    NSPoint local = [hit convertPoint:page fromView:root];
    e->local_x = local.x;
    e->local_y = local.y;
    // Hints observe down only. Keep a synthetic sequence for the headless
    // driver, which also checks the matching up/cancel explicitly.
    if (!capture && !s->offscreen) return YES;
    s->touch = *e;
    if (e->phase >= NshTouchEnd) s->touch.target = 0;
    return YES;
}

static void cancel_touch(NshMacSurface *s, NshHostView *subtree) {
    if (s && subtree) cancel_gestures(s,subtree);
    if (s && s->held) cancel_hold(s,subtree);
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
        if (host.trackActive) send_press(host,nil,NshUp);
    }
}

static uint32_t outside_popup(NshMacSurface *, NshHostView *, NshHostView *);

uint8_t macos_test_touch(NshMacSurface *surface, uint32_t id, NshTouchEvent *event, uint32_t *outside) {
    NshHostView *root = test_root(surface,id);
    if (!root) return 0;
    remember_pointer(surface,root,NSMakePoint(event->page_x,event->page_y));
    if (event->phase != NshContextMenu) {
        if (!sample_touch(surface,root,event)) return 0;
        if (surface->gestureCount || surface->panHit)
            route_pan(surface,root,surface->views[@(event->target)],surface->lastPointer,event->timestamp,event->phase);
        if (event->phase == NshTouchStart)
            *outside = outside_popup(surface,root,surface->views[@(event->target)]);
        return 1;
    }
    if (surface->popupCount) {
        uint32_t outside = outside_popup(surface,root,host_at_root(surface,root,surface->lastPointer));
        if (outside && surface->views[@(outside)].choice == 12) {
            event->target = outside;
            return 2;
        }
    }
    return sample_context(surface,root,event);
}

// A desktop popup has no transparent click catcher. Inspect the same
// hit target that AppKit will dispatch to and let a primary click pass.
static uint32_t outside_popup(NshMacSurface *s, NshHostView *content, NshHostView *hit) {
    if (!s->popupCount || s->errorOverlay || !hit) return 0;
    NSView *root = content.activeDialog ?: content;
    for (NSView *v in root.subviews.reverseObjectEnumerator) {
        if (![v isKindOfClass:NshHostView.class]) continue;
        NshHostView *popup = (NshHostView *)v;
        if ((popup.tagKind != 10 && popup.tagKind != 5) || popup.hidden || popup.pointerEvents == 2) continue;
        // Cascading menus are sibling portals in AppKit. A press anywhere
        // inside the chain belongs to that menu. Dismiss only at its root.
        while (popup.popupOwner.tagKind == 10) {
            if ([hit isDescendantOf:popup]) return 0;
            popup = popup.popupOwner;
        }
        if ([hit isDescendantOf:popup] || (popup.popupOwner && [hit isDescendantOf:popup.popupOwner])) return 0;
        return popup.nodeId;
    }
    return 0;
}

uint32_t macos_test_click(NshMacSurface *s,uint32_t id,float x,float y,uint32_t *outside,uint32_t *link,uint32_t *hint,NshPress *press,uint32_t duration,NshPress *hold) {
    NshHostView *root = test_root(s,id);
    if (!root) return 0;
    remember_pointer(s,root,NSMakePoint(x,y));
    NshHostView *hit = host_at_root(s, root, NSMakePoint(x,y));
    *outside = outside_popup(s,root,hit);
    for (NSView *v = hit; v; v = v.superview) {
        if ([v isKindOfClass:NshHostView.class] && ((NshHostView *)v).listenHint) {
            *hint = hit.nodeId;
            break;
        }
    }
    for (NSView *view = hit; view; view = view.superview) {
        if (![view isKindOfClass:NshHostView.class]) continue;
        NshHostView *v = (NshHostView *)view;
        if (v.disabled) return 0;
        if (v.richView) {
            *link = [v.richView linkAt:[v.richView convertPoint:NSMakePoint(x,y) fromView:root]];
            if (*link) return v.nodeId;
        }
        if (v.listenPress || v.listenLong) {
            if (v.listenLong && duration >= v.longDelay) {
                *hold = press_at(v,root,NSMakePoint(x,y),NshHold);
                hold->clicks = 1;
                hold->mods = 0;
            }
            NshHostView *tap = tap_owner(v);
            *press = press_at(tap,root,NSMakePoint(x,y),NshActivate);
            press->clicks = 1;
            press->mods = 0;
            return tap.nodeId;
        }
        if (v.textField || v.slider || v.trackActive) break;
    }
    return 0;
}

// WindowParts is packed by the JS bridge and diffed with the event mask.
static uint8_t window_control(NshHostView *v) { return (v.windowParts >> 2) & 3; }
static uint8_t resize_edge(NshHostView *v) { return v.windowParts >> 4; }

int16_t macos_test_window_parts(NshMacSurface *s, uint32_t id) {
    NshHostView *v = s && s->offscreen ? s->views[@(id)] : nil;
    return v.window && !v.window.visible && !v.window.keyWindow ? v.windowParts : -1;
}

static BOOL perform_window_control(NshHostView *view, NSEventModifierFlags mods) {
    NSWindow *w = view.window;
    if (!w || !view.surfacePtr || view.surfacePtr->offscreen || view.disabled ||
        (view.access.state & NshAxDisabled) || w.attachedSheet || view.isHiddenOrHasHiddenAncestor) return NO;
    switch (window_control(view)) {
        case 1: [w miniaturize:nil]; break;
        case 2:
            if ((mods & NSEventModifierFlagOption) || (w.collectionBehavior & NSWindowCollectionBehaviorFullScreenNone))
                [w zoom:nil];
            else [w toggleFullScreen:nil];
            break;
        case 3:
            // A custom bar may have no standard close button. Respect the
            // same delegate veto and closeOnPress callback as a system press.
            if (![w.delegate respondsToSelector:@selector(windowShouldClose:)] ||
                [w.delegate windowShouldClose:w]) [w close];
            break;
        default: return NO;
    }
    return YES;
}

// A drag can start on any descendant of a marked region. Resolve only
// the hit path. A nearer control owns the press, including inside a bar.
static BOOL window_drag(NshHostView *root, NshHostView *hit, NSPoint page, NshHostView **part) {
    if (!hit || root.activeDialog || root.surfacePtr->errorOverlay) return NO;
    for (NSView *v = hit; v; v = v.superview) {
        if (![v isKindOfClass:NshHostView.class]) continue;
        NshHostView *host = (NshHostView *)v;
        if (host.textField || host.editor || host.richView || host.slider || host.splitterAxis) return NO;
        if (window_control(host) || resize_edge(host)) {
            if (part && !host.disabled && !(host.access.state & NshAxDisabled)) *part = host;
            return NO;
        }
        if (host.windowParts & 3) return (host.windowParts & 3) == 2;
        if (host.listenPress || host.listenTouch || host.tagKind == 10) return NO;
        if (host == root) break;
    }
    return page.y >= 0 && page.y < root.dragStripHeight;
}

int8_t macos_test_drag(NshMacSurface *s,uint32_t id,float x,float y) {
    NshHostView *root = test_root(s,id);
    NSPoint p = NSMakePoint(x,y);
    if (!root || !NSPointInRect(p,root.bounds)) return -1;
    return window_drag(root,host_at_root(s,root,p),p,NULL);
}

@interface NshWindowPress : NSObject
@property(nonatomic,weak) NshHostView *hit;
@property(nonatomic,strong) NSEvent *down;
@property(nonatomic) NSPoint page, screen, origin;
@property(nonatomic) BOOL following;
@property(nonatomic) uint8_t parts;
@property(nonatomic) NSRect frame;
@end
@implementation NshWindowPress
@end

static BOOL route_window_drag(NshMacSurface *s, NshHostView *root, NSEvent *event) {
    if (s->offscreen) return NO;
    NSWindow *window = root.window;
    NSPoint page = s->lastPointer;
    if (event.type == NSEventTypeLeftMouseDown) {
        root.windowPress = nil;
        NshHostView *hit = host_at_root(s,root,page);
        NshHostView *part = nil;
        if (!window_drag(root,hit,page,&part)) {
            if (!part) return NO;
            NshWindowPress *press = [NshWindowPress new];
            press.hit = part;
            press.parts = part.windowParts;
            root.windowPress = press;
            if (window_control(part)) return NO; // also deliver pressed state to the app
            cancel_touch(s,nil);
            press.screen = NSEvent.mouseLocation;
            press.frame = window.frame;
            return YES;
        }
        cancel_touch(s,nil);
        if (event.clickCount == 2) {
            NSString *action = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
            if ([action isEqual:@"Minimize"]) [window miniaturize:nil];
            else if (![action isEqual:@"None"]) [window zoom:nil];
            return YES;
        }
        NshWindowPress *press = [NshWindowPress new];
        press.hit = hit;
        press.down = event;
        press.page = page;
        root.windowPress = press;
        return YES;
    }
    NshWindowPress *press = root.windowPress;
    if (!press) return NO;
    if (press.parts) {
        NshHostView *part = press.hit;
        BOOL control = (press.parts & 12) != 0;
        if (!part || part.window != window || part.windowParts != press.parts || root.activeDialog ||
            s->errorOverlay || part.disabled || (part.access.state & NshAxDisabled)) {
            root.windowPress = nil;
            return !control;
        }
        if (event.type == NSEventTypeLeftMouseUp) {
            root.windowPress = nil;
            if (control && [host_at_root(s,root,page) isDescendantOf:part])
                perform_window_control(part,event.modifierFlags);
        } else if (!control && event.type == NSEventTypeLeftMouseDragged) {
            NSPoint mouse = NSEvent.mouseLocation;
            extern void nsh_resize_frame(uint8_t,double *,double,double,double,double,double,double);
            double bounds[] = {NSMinX(press.frame),NSMinY(press.frame),NSWidth(press.frame),NSHeight(press.frame)};
            nsh_resize_frame(press.parts,bounds,mouse.x-press.screen.x,mouse.y-press.screen.y,
                             window.minSize.width,window.minSize.height,window.maxSize.width,window.maxSize.height);
            NSRect frame = NSMakeRect(bounds[0],bounds[1],bounds[2],bounds[3]);
            if (!NSEqualRects(frame,window.frame)) [window setFrame:frame display:YES];
        }
        return !control;
    }
    BOOL close = hypot(page.x-press.page.x,page.y-press.page.y) < 3;
    if (event.type == NSEventTypeLeftMouseUp) {
        root.windowPress = nil;
        // A stationary click still belongs to the originally pressed view.
        NshHostView *hit = press.hit;
        if (!press.following && close && hit && host_at_root(s,root,press.page) == hit && window_drag(root,hit,press.page,NULL)) {
            NshTouchEvent e = {.phase=NshTouchStart,.page_x=press.page.x,.page_y=press.page.y,
                .timestamp=press.down.timestamp*1000,.mods=modifier_bits(press.down.modifierFlags)};
            if (sample_touch(s,root,&e)) {
                nsh_macos_touch(s->userdata,&e);
                e.phase = NshTouchEnd;
                e.timestamp = event.timestamp*1000;
                if (sample_touch(s,root,&e)) nsh_macos_touch(s->userdata,&e);
            }
            [hit mouseDown:press.down];
            [hit mouseUp:event];
        }
        return YES;
    }
    if (event.type != NSEventTypeLeftMouseDragged) return NO;
    if (!press.following) {
        if (close) return YES;
        if (!window.movable) { root.windowPress = nil; return YES; }
        if (!(window.styleMask & NSWindowStyleMaskNonactivatingPanel)) {
            root.windowPress = nil;
            [window performWindowDragWithEvent:event];
            return YES;
        }
        // Nonactivating panels cannot start a window-server drag from
        // a dragged event. Follow screen coordinates without a tracking loop.
        press.following = YES;
        press.screen = NSEvent.mouseLocation;
        press.origin = window.frame.origin;
    }
    NSPoint mouse = NSEvent.mouseLocation;
    NSPoint origin = NSMakePoint(press.origin.x+mouse.x-press.screen.x,press.origin.y+mouse.y-press.screen.y);
    for (NSScreen *screen in NSScreen.screens) if (NSPointInRect(mouse,screen.frame)) {
        origin.y = MIN(origin.y,NSMaxY(screen.visibleFrame)-NSHeight(window.frame));
        break;
    }
    [window setFrameOrigin:origin];
    return YES;
}

// The key monitor may consume an event before sendEvent. Both paths
// converge here and only a change crosses the thread boundary.
extern void nsh_macos_modality(void *,uint8_t);
static void report_modality(NshMacSurface *s, NSEvent *event) {
    if (!s || s->offscreen) return;
    uint8_t next;
    switch (event.type) {
        case NSEventTypeKeyDown:
            if (event.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagControl|NSEventModifierFlagOption)) return;
            next = 1;
            break;
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            next = 2;
            break;
        default: return;
    }
    if (next == s->modality) return;
    s->modality = next;
    nsh_macos_modality(s->userdata,next);
}

static BOOL route_wheel(NshMacSurface *, NshHostView *, NSEvent *);
static BOOL route_pointer(NshMacSurface *s, NshHostView *root, NSEvent *event) {
    report_modality(s,event);
    if (s && s->wheelListeners && !s->errorOverlay && event.type == NSEventTypeScrollWheel)
        return route_wheel(s,root,event);
    if(s && s->gestureCount && !s->errorOverlay && route_trackpad(s,root,event)) return YES;
    if (s && s->mouseListeners && event.type != NSEventTypeMouseEntered && event.type != NSEventTypeMouseExited)
        route_mouse(s,root,event);
    BOOL down = event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown;
    if (s && (down || event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeLeftMouseDragged))
        remember_pointer(s,root,[root convertPoint:event.locationInWindow fromView:nil]);
    if (s && s->popupCount && down) {
        NSPoint point = s->lastPointer;
        uint32_t outside = outside_popup(s, root, host_at_root(s,root,point));
        if (outside) {
            s->on_press(s->userdata,&(NshPress){.id=outside,.kind=NshOutside,.page_x=point.x,.page_y=point.y});
            if (s->views[@(outside)].choice == 12 && (event.type == NSEventTypeRightMouseDown ||
                (event.modifierFlags & NSEventModifierFlagControl))) return YES;
        }
    }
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
    if (s && route_selection(s,root,event)) return YES;
    if (s && (event.type == NSEventTypeLeftMouseDown || root.windowPress) && route_window_drag(s,root,event)) return YES;
    BOOL captured=NO;
    if (s && (s->touchListeners || s->touch.target || s->gestureCount || s->panHit)) {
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
                if ((s->touchListeners || s->touch.target) && sample_touch(s, root, &e))
                    nsh_macos_touch(s->userdata, &e);
                if (s->gestureCount || s->panHit) captured=route_pan(s,root,nil,page,e.timestamp,e.phase);
                break;
            }
            case NSEventTypeKeyDown:
                if (event.keyCode == 53) cancel_touch(s, root);
                break;
            default: break;
        }
    }
    return captured;
}

@interface NshWindow : NSWindow
@end

@implementation NshWindow
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    return modal_allows(self, responder) && [super makeFirstResponder:responder];
}
- (void)sendEvent:(NSEvent *)event {
    NshMacSurface *s = ((NshWindowDelegate *)self.delegate).surface;
    if (s && route_pointer(s, s->root_view, event)) return;
    [super sendEvent:event];
}
@end
