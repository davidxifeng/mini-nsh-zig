// Bounds do the scaling, so native coordinate conversion and hit testing
// use the same viewport. Lists keep their translation-only fast path.
static void apply_zoom_bounds(NshHostView *v,BOOL scrolling) {
    NshScrollContainerView *container = v.scrollContainer;
    NshZoom z = container->zoom;
    NSSize size = v.bounds.size;
    v.scrollOffsetY = z.y;
    drive_scroll(v);
    pin_sticky(v.surfacePtr,container);
    v.scrollBoundsCommitted = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    container.layer.sublayerTransform = CATransform3DIdentity;
    container.bounds = NSMakeRect((z.x-z.padX)/z.scale,(z.y-z.padY)/z.scale,size.width/z.scale,size.height/z.scale);
    update_scrollbar_geometry(v,scrolling);
    [CATransaction commit];
}

void macos_view_set_zoom(NshMacSurface *surface,uint32_t node,float w,float h,const NshZoom *state) {
    if (!surface) return;
    NshHostView *v = surface->views[@(node)];
    if (!v.scrollContainer || (v.tagKind != 3 && v.tagKind != 6)) return;
    v.scrollContentSize = NSMakeSize(w,h);
    v.scrollContainer->recoverFrom = v.scrollContainer->pinchRaw = 0;
    v.scrollContainer->zoom = *state;
    v.scrollDirtyReport = NO;
    v.lastReportedOffsetY = state->y;
    v.lastReportedViewportH = v.bounds.size.height;
    apply_zoom_bounds(v,NO);
}

// Physical pinches use an unclamped cumulative scale so the elastic
// limit does not depend on the number of input samples.
static void paint_pinch(NshHostView *v,float scale,float elapsed) {
    NshScrollContainerView *c = v.scrollContainer;
    nsh_magnify(&c->zoom,v.bounds.size.width,v.bounds.size.height,
        v.scrollContentSize.width,v.scrollContentSize.height,scale,c->pinchPoint.x,c->pinchPoint.y,elapsed);
    apply_zoom_bounds(v,!v.surfacePtr->offscreen);
    v.scrollDirtyReport = YES;
}

static void sample_zoom(NshHostView *v,double now) {
    NshScrollContainerView *c = v.scrollContainer;
    double elapsed = (v.surfacePtr->accessibility & 1) ? 300 : MAX(0,now-c->recoverStart);
    paint_pinch(v,c->recoverFrom,elapsed);
    if (elapsed >= 300) c->recoverFrom = 0;
}

static BOOL pinch_zoom(NshHostView *v,float factor,NSPoint at,BOOL ended) {
    NshScrollContainerView *c = v.scrollContainer;
    NshMacSurface *s = v.surfacePtr;
    if (!s || !c || c->policy.disabled || !c->zoom.pinch || c->zoom.max <= c->zoom.min ||
        !isfinite(factor) || !isfinite(at.x) || !isfinite(at.y)) return NO;
    c->recoverFrom = 0;
    c->pinchPoint = at;
    float raw = (c->pinchRaw ?: c->zoom.scale) * factor;
    if (!isfinite(raw) || raw <= 0) return NO;
    c->pinchRaw = raw;
    paint_pinch(v,c->pinchRaw,-1);
    if (ended) {
        c->pinchRaw = 0;
        if (c->zoom.scale < c->zoom.min || c->zoom.scale > c->zoom.max) {
            c->recoverFrom = c->zoom.scale;
            c->recoverStart = s->offscreen ? s->visualTestNs / 1e6 : CACurrentMediaTime()*1000;
            if (s->accessibility & 1) sample_zoom(v,c->recoverStart);
        }
    }
    if (!s->offscreen || c->recoverFrom) {
        v.lastScrollEventTime = CACurrentMediaTime();
        [s->activeScrollViews addObject:v];
        if (!s->offscreen) ensure_display_link_running(s);
    }
    return YES;
}

static BOOL zoom_gesture(NshHostView *v,float factor,float x,float y) {
    if (!v.scrollContainer || !v.surfacePtr || !isfinite(factor) || factor < 0 || !isfinite(x) || !isfinite(y)) return NO;
    NshZoom *z = &v.scrollContainer->zoom;
    if (factor && !z->pinch) return NO;
    if (z->max <= z->min && (!v.scrollContainer->horizontal || factor != 0)) return NO;
    v.scrollContainer->recoverFrom = v.scrollContainer->pinchRaw = 0;
    NshZoom before = *z;
    nsh_zoom_gesture(z,v.bounds.size.width,v.bounds.size.height,v.scrollContentSize.width,v.scrollContentSize.height,factor,x,y);
    if (z->scale == before.scale && z->x == before.x && z->y == before.y) return YES;
    apply_zoom_bounds(v,!v.surfacePtr->offscreen);
    // Report at most once per display tick, including horizontal-only pans.
    v.scrollDirtyReport = YES;
    if (!v.surfacePtr->offscreen) {
        v.lastScrollEventTime = CACurrentMediaTime();
        [v.surfacePtr->activeScrollViews addObject:v];
        ensure_display_link_running(v.surfacePtr);
    }
    return YES;
}

bool macos_test_zoom(NshMacSurface *surface,uint32_t node,uint8_t phase,float factor,float x,float y,NshZoom *out) {
    if (!surface || !surface->offscreen || surface->window.visible || surface->window.keyWindow) return false;
    NshHostView *v = surface->views[@(node)];
    if (phase) {
        if (!v.scrollContainer || v.scrollContainer->zoom.max <= v.scrollContainer->zoom.min) return false;
        if (v.scrollContainer->zoom.pinch && !pinch_zoom(v,factor,NSMakePoint(x,y),phase == 2)) return false;
        v.scrollDirtyReport = NO;
    } else if (!zoom_gesture(v,factor,x,y)) return false;
    v.scrollDirtyReport = NO;
    *out = v.scrollContainer->zoom;
    return true;
}
