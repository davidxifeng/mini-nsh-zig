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
