// Keep in sync with core/scroll.zig Input.
enum { WheelDrag, WheelRelease, WheelCoast, WheelFinish, WheelNotch, WheelIdle, WheelLine };
extern uint8_t nsh_wheel_update(uint8_t *state,uint8_t input);
extern void nsh_scroll_phases(void *userdata,uint32_t id,uint8_t mask,float x,float y);
#include "pull.inc"
static CGFloat scroll_max(NshHostView *v) {
    NshInsets inset = v.scrollContainer->policy.inset;
    return MAX(-inset.top,v.scrollContentSize.height-v.bounds.size.height+inset.bottom);
}
static CGFloat wheel_line(NshScrollContainerView *c) {
    return c->policy.line > 0 ? c->policy.line : 10;
}
static void report_scroll(NshMacSurface *surface, NshHostView *v) {
    NshZoom zoom = v.scrollContainer->zoom;
    BOOL zoomable = v.scrollContainer->horizontal || zoom.max > zoom.min;
    if (v.scrollDirtyReport && (zoomable || v.listenScroll || v.tagKind == 6 || surface->popupCount) && surface->on_scroll) {
        v.scrollDirtyReport = NO;
        if (zoomable || fabs(v.scrollOffsetY - v.lastReportedOffsetY) >= 0.5 ||
            fabs(v.bounds.size.height - v.lastReportedViewportH) >= 0.5) {
            v.lastReportedOffsetY = v.scrollOffsetY;
            v.lastReportedViewportH = v.bounds.size.height;
            surface->on_scroll(surface->userdata, v.nodeId, (float)v.scrollOffsetY, (float)v.bounds.size.height,zoom.x,zoom.scale ?: 1);
        }
    }
}

static void wheel_phase(NshHostView *v,uint8_t input) {
    NshScrollContainerView *c = v.scrollContainer;
    if (!c->phaseMask && !c->wheel && !c->policy.snap.paging && !c->policy.snap.interval && !c->snapPoints && !c->policy.snap.smooth) return;
    uint8_t mask = nsh_wheel_update(&c->wheel,input) & c->phaseMask;
    if (!mask) return;
    NshMacSurface *surface = v.surfacePtr;
    if (v.scrollDirtyReport) report_scroll(surface,v);
    nsh_scroll_phases(surface->userdata,v.nodeId,mask,c->zoom.x,v.scrollOffsetY);
}

enum { TrackSmooth = 1, TrackSnap = 2, WheelRolling = 4 };

static BOOL wheel_snaps(NshScrollContainerView *c) {
    return c->zoom.max <= c->zoom.min && (c->policy.snap.paging || c->policy.snap.interval > 0 || c->snapPoints);
}
static float wheel_position(NshHostView *v) {
    return v.scrollContainer->horizontal ? v.scrollContainer->zoom.x : v.scrollOffsetY;
}
static float wheel_limit(NshHostView *v) {
    NshScrollContainerView *c = v.scrollContainer;
    return c->horizontal ? MAX(-c->policy.inset.left,v.scrollContentSize.width-v.bounds.size.width+c->policy.inset.right) : scroll_max(v);
}
static void wheel_sample(NshHostView *v,double now) {
    NshScrollContainerView *c = v.scrollContainer;
    BOOL snap = c->motion.kind == TrackSnap;
    if (v.surfacePtr->accessibility & 1) now = c->motion.start+c->motion.duration;
    float next = nsh_wheel_sample(&c->motion,now);
    if (c->horizontal) {
        zoom_gesture(v,0,next-c->zoom.x,0);
        if (v.surfacePtr->offscreen) v.scrollDirtyReport = YES;
    } else apply_scroll_offset_fast(v.surfacePtr,v,next);
    if (!c->motion.kind && snap) wheel_phase(v,WheelFinish);
}
static void wheel_snap(NshHostView *v,double now) {
    NshScrollContainerView *c = v.scrollContainer;
    float velocity = now-c->movedAt < 80 ? c->speed : 0;
    nsh_wheel_snap(&c->motion,&c->policy.snap,c->snapPoints.bytes,c->snapPoints.length/sizeof(float),
        now,wheel_position(v),velocity,c->travel,c->horizontal ? v.bounds.size.width : v.bounds.size.height,wheel_limit(v));
    c->travel = c->speed = 0;
    if (c->motion.duration > 0) wheel_phase(v,WheelCoast);
    wheel_sample(v,now);
}
static void wheel_idle(NshHostView *v,double now) {
    NshScrollContainerView *c = v.scrollContainer;
    if (c->wheel == WheelRolling && wheel_snaps(c)) wheel_snap(v,now);
    else wheel_phase(v,WheelIdle);
}
static void wheel_tick(NshHostView *v,double now) {
    NshScrollContainerView *c = v.scrollContainer;
    if (c->motion.kind) wheel_sample(v,now);
    if (!c->motion.kind && c->wheel && now - c->inputTime >= 150) wheel_idle(v,now);
}

static void wheel_move(NshHostView *v,uint8_t input,CGFloat dx,CGFloat dy) {
    NshScrollContainerView *c = v.scrollContainer;
    if (c->policy.disabled) return;
    NshMacSurface *surface = v.surfacePtr;
    double now = surface->offscreen ? surface->visualTestNs / 1e6 : CACurrentMediaTime()*1000;
    if (input == WheelIdle) {
        if (!c->motion.kind) wheel_idle(v,now);
        return;
    }
    BOOL snaps = wheel_snaps(c);
    if (snaps && (input == WheelCoast || input == WheelFinish)) return;
    BOOL line = input == WheelLine;
    if (line) {
        CGFloat k = wheel_line(c);
        dx *= k;
        dy *= k;
        input = WheelNotch;
    }
    BOOL last = input == WheelRelease || input == WheelFinish || input == WheelIdle;
    BOOL glide = line && c->policy.snap.smooth && !snaps && c->zoom.max <= c->zoom.min &&
        !(surface->accessibility & 1) && !c->pull.visible;
    if (!glide) c->motion.kind = 0;
    if (!last) wheel_phase(v,input);
    float main = c->horizontal && dx ? dx : dy;
    if (snaps && main) {
        double elapsed = now-c->movedAt;
        c->speed = input == WheelDrag && c->travel && elapsed > 0 && elapsed < 80 ? main/elapsed : 0;
        c->movedAt = now;
        c->travel += main;
    }
    c->inputTime = now;
    if (glide && main) {
        const float pos = wheel_position(v);
        const float base = c->motion.kind == TrackSmooth ? c->motion.to : pos;
        const float low = c->horizontal ? -c->policy.inset.left : -c->policy.inset.top;
        nsh_wheel_glide(&c->motion,now,pos,MIN(wheel_limit(v),MAX(low,base+main)));
        wheel_sample(v,now);
    } else if (dx || dy) {
        if (c->zoom.max > c->zoom.min || c->horizontal) {
            zoom_gesture(v,0,c->horizontal && !dx ? dy : dx,c->horizontal ? 0 : dy);
            if (v.surfacePtr->offscreen) v.scrollDirtyReport = YES;
        } else {
            CGFloat next = v.scrollOffsetY + dy + c->policy.inset.top;
            if (!c->policy.rigid && (c->phaseMask & NshRefreshMask) && !c->pull.active && (input == WheelDrag || input == WheelRelease) &&
                (next < 0 || c->pull.force > 0)) {
                next = nsh_pull_drag(&c->pull,&c->config,next);
                paint_pull(v);
            } else if (c->pull.visible > 0 && next > 0) {
                CGFloat used = MIN(next,c->pull.visible);
                next -= used;
                c->pull.visible -= used;
                c->pull.force = 0;
                paint_pull(v);
            }
            next = MAX(0,next)-c->policy.inset.top;
            if (v.scrollOffsetY != next) apply_scroll_offset_fast(v.surfacePtr,v,next);
        }
    }
    if (last) wheel_phase(v,input);
    if (input == WheelRelease && c->pull.force > 0) {
        bool refresh = nsh_pull_release(&c->pull,&c->config);
        paint_pull(v);
        if (refresh) nsh_scroll_phases(v.surfacePtr->userdata,v.nodeId,NshRefreshMask,0,0);
    }
    if (snaps && input == WheelRelease && !c->pull.visible) wheel_snap(v,now);
    if (surface->offscreen && (c->motion.kind || c->wheel)) [surface->activeScrollViews addObject:v];
    if ((c->wheel || c->motion.kind) && !v.surfacePtr->offscreen) {
        v.lastScrollEventTime = CACurrentMediaTime();
        [v.surfacePtr->activeScrollViews addObject:v];
        ensure_display_link_running(v.surfacePtr);
    }
}

// Resolve and latch on AppKit's thread before deciding whether to continue
// along the native responder chain. Only value copies go to the engine.
static BOOL wheel_listener(NshMacSurface *s, NshHostView *root, NSView *hit, NSPoint page,
                           uint8_t input, BOOL began, float x, float y, uint8_t mods, double now, BOOL *observed) {
    if (s->wheelRoot != root) {
        s->wheelRoot = root;
        s->wheelLatch = (NshWheelLatch){0};
    }
    NshHostView *listener = nil;
    BOOL takes = YES;
    for (NSView *p = hit; p; p = p.superview) {
        if (![p isKindOfClass:NshHostView.class]) {
            if ([p isKindOfClass:NSScrollView.class] || [p isKindOfClass:NSTextView.class]) takes = NO;
            continue;
        }
        NshHostView *v = (NshHostView *)p;
        if (v.scrollContainer || v.textField || v.editor || v.richView || v.component) takes = NO;
        if (v.listenWheel && !v.disabled) { listener = v; break; }
        if (v == root) break;
    }
    NshHostView *held = s->wheelLatch.target ? s->views[@(s->wheelLatch.target)] : nil;
    BOOL alive = held && held.window == root.window && held.listenWheel && !held.disabled && !held.isHiddenOrHasHiddenAncestor;
    uint32_t owner = nsh_route_wheel(&s->wheelLatch,input,began,now,alive,x,y,
        takes ? listener.nodeId : 0,listener.gestures.bytes,mods & 1);
    if (owner) listener = held.nodeId == owner ? held : listener;
    if (observed) *observed = listener != nil;
    if (listener && (x || y)) {
        NSPoint local = [listener convertPoint:page fromView:root];
        NshTouchEvent sample = {.target=listener.nodeId, .phase=NshWheel, .timestamp=now, .mods=mods,
            .page_x=page.x, .page_y=page.y, .local_x=local.x, .local_y=local.y,
            .delta_x=x, .delta_y=y, .lines=input==WheelLine};
        nsh_macos_touch(s->userdata,&sample);
    }
    return owner != 0;
}

static BOOL route_wheel(NshMacSurface *s,NshHostView *root,NSEvent *event) {
    if (event.phase & NSEventPhaseMayBegin) {
        s->wheelLatch = (NshWheelLatch){0};
        return NO;
    }
    NSEventPhase ended = NSEventPhaseEnded | NSEventPhaseCancelled;
    uint8_t input = event.momentumPhase ? (event.momentumPhase & ended ? WheelFinish : WheelCoast)
        : event.phase ? (event.phase & ended ? WheelRelease : WheelDrag)
        : event.hasPreciseScrollingDeltas ? WheelNotch : WheelLine;
    NSPoint page = [root convertPoint:event.locationInWindow fromView:nil];
    for (NshHostView *v in s->activeScrollViews) commit_scroll_bounds(v);
    NSView *hit = [root hitTest:[root convertPoint:page toView:root.superview]];
    return wheel_listener(s,root,hit,page,input,(event.phase & NSEventPhaseBegan) != 0,
        -event.scrollingDeltaX,-event.scrollingDeltaY,modifier_bits(event.modifierFlags),event.timestamp*1000,NULL);
}

bool macos_test_wheel(NshMacSurface *surface,uint32_t id,uint8_t input,float dx,float dy,uint8_t mods) {
    if (!surface || !surface->offscreen) return false;
    NshHostView *v = surface->views[@(id)], *root = (NshHostView *)v.window.contentView;
    if (!root || v.window.visible || v.window.keyWindow) return false;
    BOOL observed = NO;
    if (surface->wheelListeners) {
        NSPoint point = [v convertPoint:NSMakePoint(NSMidX(v.bounds),NSMidY(v.bounds)) toView:root];
        BOOL began = input == WheelDrag && !surface->wheelDragging;
        surface->wheelDragging = input == WheelDrag;
        if (wheel_listener(surface,root,v,point,input,began,dx,dy,mods,surface->visualTestNs/1e6,&observed)) return true;
    }
    for (NSView *p = v; p; p = p.superview) {
        if (![p isKindOfClass:NshHostView.class]) continue;
        NshHostView *scroll = (NshHostView *)p;
        if (!scroll.scrollContainer) continue;
        wheel_move(scroll,input,dx,dy);
        report_scroll(surface,scroll);
        return true;
    }
    return observed;
}
