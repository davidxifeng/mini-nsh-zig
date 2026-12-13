// Config snapshots are immutable and sparse. A native gesture never
// reads engine state, constructs bindings, or waits for JS.
void macos_gestures(NshMacSurface *s,uint32_t node,const NshGestures *cfg) {
    NshHostView *v=s->views[@(node)];
    if (!v) return;
    BOOL active=cfg->listeners || cfg->x || cfg->y || cfg->scale || cfg->angle || cfg->gated;
    if (!v.gestures && active) ++s->gestureCount;
    if (v.gestures && !active) --s->gestureCount;
    v.gestures=active ? [NSData dataWithBytes:cfg length:sizeof(*cfg)] : nil;
}

bool macos_test_gestures(NshMacSurface *s,uint32_t node,NshGestures *out) {
    NshHostView *v=s->views[@(node)];
    if (!s->offscreen || !v.gestures || v.window.isKeyWindow || v.window.visible) return false;
    [v.gestures getBytes:out length:sizeof(*out)];
    return true;
}

extern float nsh_gesture_value(void *,uint32_t);
extern void nsh_drive_pair(void *,uint32_t,uint32_t,float,float);
extern void nsh_macos_gesture(void *,const NshGestureSample *);

static bool hears_gesture(NshHostView *host,int event) {
    const NshGestures *cfg=host.gestures.bytes;
    return cfg && (cfg->listeners & (1<<(event-NshPanStart)));
}

static void transform_event(NshHostView *v,bool rotation,bool end,float value) {
    int kind=(rotation ? NshRotationStart : NshPinchStart)+end;
    if (v.surfacePtr && hears_gesture(v,kind))
        nsh_macos_gesture(v.surfacePtr->userdata,&(NshGestureSample){
            .id=v.nodeId,.kind=kind-NshPanStart,.value={value,0}});
}

static void finish_transform(NshMacSurface *s,NshTransformState *t) {
    NshHostView *root=s->views[@(t->root)];
    NshHostView *v=t->target ? s->views[@(t->target)] : nil;
    NshHostView *listener=t->listener ? s->views[@(t->listener)] : nil;
    if (root && listener.window==root.window && hears_gesture(listener,NshPinch)) {
        NSPoint at=[listener convertPoint:t->last fromView:root];
        nsh_macos_gesture(s->userdata,&(NshGestureSample){.id=t->listener,.kind=NshPinch-NshPanStart,
            .phase=2,.origin={at.x,at.y},.delta={t->last.x,t->last.y}});
    }
    if (v && root && v.window==root.window) {
        if (t->zoom) pinch_zoom(v,1,[v convertPoint:t->last fromView:root],YES);
        else transform_event(v,t==&s->rotationState,true,t->amount);
    }
    *t=(NshTransformState){};
}

static void cancel_gestures(NshMacSurface *s,NshHostView *subtree) {
    NshTransformState *states[]={&s->rotationState,&s->pinchState};
    for (int i=0;i<2;++i) {
        NshTransformState *t=states[i];
        if (!t->root) continue;
        if ((t->target && [s->views[@(t->target)] isDescendantOf:subtree]) ||
            (t->listener && [s->views[@(t->listener)] isDescendantOf:subtree])) finish_transform(s,t);
    }
}

// Nearest observer wins. A nearer (or same-view) native transform runs as
// well, including scroll zoom. Preserve the targets across pointer movement.
static BOOL trackpad_step(NshMacSurface *s,NshHostView *root,NshHostView *hit,NSPoint point,
                          bool rotate,uint8_t phase,float delta,uint8_t mods) {
    NshTransformState *t=rotate ? &s->rotationState : &s->pinchState;
    if (phase==0) {
        if (t->root) finish_transform(s,t);
        *t=(NshTransformState){.amount=rotate ? 0 : 1};
        for (NSView *p=hit;p;p=p.superview) {
            if (![p isKindOfClass:NshHostView.class]) continue;
            NshHostView *v=(NshHostView *)p;
            if (v.disabled || v.hidden) continue;
            const NshGestures *g=v.gestures.bytes;
            const BOOL zoom=!rotate && v.scrollContainer && v.scrollContainer->zoom.pinch &&
                !v.scrollContainer->policy.disabled && v.scrollContainer->zoom.max>v.scrollContainer->zoom.min;
            if (!t->target && (zoom || (g && (rotate ? (g->angle || (g->listeners&48)) : (g->scale || (g->listeners&12)))))) {
                t->target=v.nodeId;
                t->zoom=zoom;
                if(!zoom) {
                    t->binding=rotate ? g->angle : g->scale;
                    if(t->binding)t->start=nsh_gesture_value(s->userdata,t->binding);
                    transform_event(v,rotate,false,t->amount);
                }
            }
            if (!rotate && hears_gesture(v,NshPinch)) {t->listener=v.nodeId; break;}
            if (v==root || (rotate && t->target)) break;
        }
        if (!t->target && !t->listener) return NO;
        t->root=root.nodeId;
    }
    if (!t->root || root.nodeId!=t->root) return NO;
    t->last=point;
    NshHostView *listener=t->listener ? s->views[@(t->listener)] : nil;
    if (listener.window==root.window && hears_gesture(listener,NshPinch)) {
        NSPoint at=[listener convertPoint:point fromView:root];
        nsh_macos_gesture(s->userdata,&(NshGestureSample){.id=t->listener,.kind=NshPinch-NshPanStart,
            .mods=mods,.phase=phase,.origin={at.x,at.y},.delta={point.x,point.y},.value={delta,0}});
    }
    NshHostView *v=t->target ? s->views[@(t->target)] : nil;
    if (v && v.window==root.window) {
        if (t->zoom) {
            NSPoint at=[v convertPoint:point fromView:root];
            pinch_zoom(v,phase==2 ? 1 : MAX(.01,1+delta),at,phase==2);
        } else if (phase==2) {
            transform_event(v,rotate,true,t->amount);
        } else {
            float amount=rotate ? t->amount+delta : MAX(.01,t->amount*(1+delta));
            if (isfinite(amount)) t->amount=amount;
            const NshGestures *g=v.gestures.bytes;
            if (t->binding && g && (rotate ? g->angle : g->scale)==t->binding)
                nsh_drive_pair(s->userdata,t->binding,0,rotate ? t->start+t->amount : t->start*t->amount,0);
        }
    }
    if (phase==2) *t=(NshTransformState){};
    return YES;
}

static BOOL route_trackpad(NshMacSurface *s,NshHostView *root,NSEvent *event) {
    bool rotate=event.type==NSEventTypeRotate;
    if (!rotate && event.type!=NSEventTypeMagnify) return NO;
    NSEventPhase flags=event.phase;
    uint8_t phase=flags&NSEventPhaseBegan ? 0 : flags&(NSEventPhaseEnded|NSEventPhaseCancelled) ? 2 : 1;
    NSPoint p=[root convertPoint:event.locationInWindow fromView:nil];
    return trackpad_step(s,root,phase==0 ? host_at_root(s,root,p) : nil,p,rotate,phase,
        rotate ? -event.rotation : event.magnification,modifier_bits(event.modifierFlags));
}

bool macos_test_trackpad(NshMacSurface *s,uint32_t node,bool rotate,uint8_t phase,float delta,float x,float y) {
    NshHostView *v=s->views[@(node)],*root=(NshHostView *)v.window.contentView;
    if(!root || !test_root(s,root.nodeId)) return false;
    return trackpad_step(s,root,v,[v convertPoint:NSMakePoint(x,y) toView:root],rotate,phase,delta,0);
}
