// Values arrive in transform declaration order. AppKit owns layer anchors,
// so surround the transform with a translation to the view's center.
typedef struct { double value; uint8_t kind; } NshSample;

void macos_animation_apply(NshMacSurface *surface, uint32_t id, const NshSample *samples, size_t count) {
    NshHostView *view = surface->views[@(id)];
    CALayer *layer = view.layer;
    if (!layer) return;
    CATransform3D matrix = CATransform3DIdentity;
    float opacity = view.curOp;
    const CGFloat dx = (0.5 - layer.anchorPoint.x) * NSWidth(layer.bounds);
    const CGFloat dy = (0.5 - layer.anchorPoint.y) * NSHeight(layer.bounds);
    matrix = CATransform3DTranslate(matrix, dx, dy, 0);
    for (size_t i = 0; i < count; ++i) {
        const double n = samples[i].value;
        switch (samples[i].kind) {
            case 0: opacity = MIN(1, MAX(0, n)); break;
            case 1: matrix = CATransform3DTranslate(matrix, n, 0, 0); break;
            case 2: matrix = CATransform3DTranslate(matrix, 0, n, 0); break;
            case 3: matrix = CATransform3DRotate(matrix, n * M_PI / 180, 0, 0, 1); break;
            case 4: matrix = CATransform3DRotate(matrix, n * M_PI / 180, 1, 0, 0); break;
            case 5: matrix = CATransform3DRotate(matrix, n * M_PI / 180, 0, 1, 0); break;
            case 6: matrix = CATransform3DScale(matrix, n, n, 1); break;
            case 7: matrix = CATransform3DScale(matrix, n, 1, 1); break;
            case 8: matrix = CATransform3DScale(matrix, 1, n, 1); break;
            case 9: if (n != 0) matrix.m34 = -1 / n; break;
        }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.opacity = opacity;
    layer.transform = CATransform3DTranslate(matrix, -dx, -dy, 0);
    [CATransaction commit];
}

double macos_animation_read(NshMacSurface *surface, uint32_t id, uint8_t field) {
    if (!surface || !surface->offscreen) return NAN;
    CALayer *layer = surface->views[@(id)].layer;
    if (!layer) return NAN;
    switch (field) {
        case 0: return layer.opacity;
        case 1: return layer.transform.m41;
        case 2: return layer.transform.m42;
        case 3: return layer.transform.m11;
        case 4: return layer.transform.m22;
        default: return NAN;
    }
}
