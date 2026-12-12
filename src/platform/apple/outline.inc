// Like nsh's macOS set_outline, use a single shape layer above content. No
// new views, hit targets or Taffy insets. Only outlined nodes own a path.
@interface NshOutlineLayer : CAShapeLayer
@property(nonatomic) CGFloat offset;
@end
@implementation NshOutlineLayer
@end

static void outline_geometry(NshHostView *view) {
    NshOutlineLayer *ring = view.outlineLayer;
    if (!ring) return;
    CGRect bounds = view.layer.bounds;
    CGFloat d = ring.offset + ring.lineWidth * 0.5;
    CGRect rect = CGRectInset(bounds, -d, -d);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ring.frame = bounds;
    if (CGRectIsEmpty(bounds) || CGRectIsEmpty(rect)) ring.path = NULL;
    else {
        CGFloat radius = view.layer.cornerRadius;
        if (radius > 0) radius = cornerRadiusForSize(radius + d, rect.size);
        CGPathRef path = CGPathCreateWithRoundedRect(rect,radius,radius,NULL);
        ring.path = path;
        CGPathRelease(path);
    }
    [CATransaction commit];
}

static void outline_clip(NshHostView *view) {
    NshOutlineLayer *ring = view.outlineLayer;
    BOOL outside = ring && ring.lineWidth + ring.offset > 0;
    // Keep implicit corner clipping for existing rounded controls. Explicit
    // visible allows descendants outside the box, except scroll viewports.
    BOOL rounded = !view.overflowMode && view.paint.radius > 0 && !view.sliderRail && !outside;
    BOOL clips = view.scrollContainer != nil || view.overflowMode == 2 || rounded;
    if (view.layer.masksToBounds != clips) view.layer.masksToBounds = clips;
}

static void set_outline(NshHostView *view, const NshOutline *spec) {
    NshOutlineLayer *ring = view.outlineLayer;
    BOOL visible = spec->width > 0 && spec->rgba[3] && spec->style != NshOutlineNone;
    if (!ring && !visible) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!visible) {
        [ring removeFromSuperlayer];
        view.outlineLayer = nil;
    } else {
        if (!ring) {
            ring = [NshOutlineLayer layer];
            ring.zPosition = 2048;
            ring.fillColor = NULL;
            view.outlineLayer = ring;
            [view.layer addSublayer:ring];
        }
        const uint8_t *c = spec->rgba;
        ring.strokeColor = [NSColor colorWithSRGBRed:c[0]/255. green:c[1]/255. blue:c[2]/255. alpha:c[3]/255.].CGColor;
        CGFloat w = spec->width;
        ring.offset = spec->offset;
        ring.lineWidth = w;
        ring.lineCap = spec->style == NshOutlineDotted ? kCALineCapRound : kCALineCapButt;
        ring.lineDashPattern = spec->style == NshOutlineDashed ? @[@(3*w),@(3*w)] :
            spec->style == NshOutlineDotted ? @[@0,@(2*w)] : nil;
        outline_geometry(view);
    }
    outline_clip(view);
    [CATransaction commit];
}
