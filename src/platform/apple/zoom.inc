// Bounds do the scaling, so native coordinate conversion and hit testing
// use the same viewport. Lists keep their translation-only fast path.
static void apply_zoom_bounds(NshHostView *v,BOOL scrolling) {
    NshScrollContainerView *container = v.scrollContainer;
    NshZoom z = container->zoom;
    NSSize size = v.bounds.size;
    v.scrollOffsetY = z.y;
    drive_scroll(v);
    v.scrollBoundsCommitted = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    container.layer.sublayerTransform = CATransform3DIdentity;
    container.bounds = NSMakeRect(z.x/z.scale,z.y/z.scale,size.width/z.scale,size.height/z.scale);
    update_scrollbar_geometry(v,scrolling);
    [CATransaction commit];
}

void macos_view_set_zoom(NshMacSurface *surface,uint32_t node,float w,float h,const NshZoom *state) {
    if (!surface) return;
    NshHostView *v = surface->views[@(node)];
    if (!v.scrollContainer || v.tagKind != 3) return;
    v.scrollContentSize = NSMakeSize(w,h);
    v.scrollContainer->zoom = *state;
    v.scrollDirtyReport = NO;
    v.lastReportedOffsetY = state->y;
    v.lastReportedViewportH = v.bounds.size.height;
    apply_zoom_bounds(v,NO);
}

static BOOL zoom_gesture(NshHostView *v,float factor,float x,float y) {
    if (!v.scrollContainer || !v.surfacePtr || !isfinite(factor) || factor < 0 || !isfinite(x) || !isfinite(y)) return NO;
    NshZoom *z = &v.scrollContainer->zoom;
    if (z->max <= z->min && (!v.scrollContainer->horizontal || factor != 0)) return NO;
    NshZoom before = *z;
    nsh_zoom_gesture(z,v.bounds.size.width,v.bounds.size.height,v.scrollContentSize.width,v.scrollContentSize.height,factor,x,y);
    if (z->scale == before.scale && z->x == before.x && z->y == before.y) return YES;
    apply_zoom_bounds(v,!v.surfacePtr->offscreen);
    // Report at most once per display tick, including horizontal-only pans.
    if (!v.surfacePtr->offscreen) {
        v.lastScrollEventTime = CACurrentMediaTime();
        v.scrollDirtyReport = YES;
        [v.surfacePtr->activeScrollViews addObject:v];
        ensure_display_link_running(v.surfacePtr);
    }
    return YES;
}

bool macos_test_zoom(NshMacSurface *surface,uint32_t node,float factor,float x,float y,NshZoom *out) {
    if (!surface || !surface->offscreen || surface->window.visible || surface->window.keyWindow) return false;
    NshHostView *v = surface->views[@(node)];
    if (!zoom_gesture(v,factor,x,y)) return false;
    *out = v.scrollContainer->zoom;
    return true;
}
