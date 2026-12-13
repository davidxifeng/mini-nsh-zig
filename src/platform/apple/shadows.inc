// Reuse casters across resizes. Like nsh, opaque boxes cover their own
// shadows. Only translucent boxes need the extra cutout mask.
@interface NshShadows : NSObject
@property(nonatomic,strong) NSData *spec;
@property(nonatomic,strong) CALayer *outer, *inner;
@property(nonatomic,strong) CAShapeLayer *insetMask;
@property(nonatomic) CGSize size;
@property(nonatomic) CGFloat radius, border;
@property(nonatomic) BOOL covered, dirty;
@end
@implementation NshShadows
@end

// The outer holder is a sibling, below the backing layer. Clipping a
// scroll or a rounded panel's contents must not crop its own shadow.
static void place_shadows(NshHostView *v, BOOL reorder) {
    CALayer *holder = v.shadows.outer;
    if (!holder) return;
    CALayer *layer = v.layer;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    // An unordered panel can retain a backing layer without connecting
    // it to its parent. Use the native view hierarchy in that case.
    CALayer *parent = layer.superlayer ?: v.superview.layer;
    if (reorder || holder.superlayer != parent) {
        [holder removeFromSuperlayer];
        if (layer.superlayer) [parent insertSublayer:holder below:layer];
        else [parent insertSublayer:holder atIndex:0];
    }
    holder.bounds = layer.bounds;
    holder.anchorPoint = layer.anchorPoint;
    holder.position = layer.superlayer ? layer.position :
        CGPointMake(v.frame.origin.x+layer.anchorPoint.x*v.frame.size.width,
                    v.frame.origin.y+layer.anchorPoint.y*v.frame.size.height);
    holder.transform = layer.transform;
    holder.zPosition = layer.zPosition;
    holder.opacity = layer.opacity;
    holder.hidden = v.hidden || layer.hidden;
    [CATransaction commit];
}

// A nonzero-winding shadowPath needs the inner rounded hole wound
// opposite the surrounding rectangle.
static void shadow_hole(CGMutablePathRef path, CGRect rect, CGFloat radius) {
    if (CGRectIsEmpty(rect)) return;
    CGFloat l = CGRectGetMinX(rect), r = CGRectGetMaxX(rect);
    CGFloat t = CGRectGetMinY(rect), b = CGRectGetMaxY(rect);
    CGFloat d = cornerRadiusForSize(radius,rect.size);
    CGPathMoveToPoint(path,NULL,l+d,t);
    CGPathAddArcToPoint(path,NULL,l,t,l,b,d);
    CGPathAddArcToPoint(path,NULL,l,b,r,b,d);
    CGPathAddArcToPoint(path,NULL,r,b,r,t,d);
    CGPathAddArcToPoint(path,NULL,r,t,l,t,d);
    CGPathCloseSubpath(path);
}

static CAShapeLayer *shadow_caster(CALayer *holder, NSUInteger index) {
    if (index < holder.sublayers.count) return (CAShapeLayer *)holder.sublayers[index];
    CAShapeLayer *caster = [CAShapeLayer layer];
    caster.fillRule = kCAFillRuleEvenOdd;
    [holder addSublayer:caster];
    return caster;
}

// Keep the sibling in the same local clip as the view. Its existing
// cutout mask must survive a clip transition and a translucent background.
static void shadow_clip(NshHostView *v) {
    NshShadows *s=v.shadows;
    CALayer *holder=s.outer;
    if (!holder) return;
    if (s.insetMask && holder.mask==s.insetMask) holder.mask=nil;
    CALayer *target=holder.mask ?: holder;
    if (!v.insetMask) {
        if (s.insetMask && target.mask==s.insetMask) target.mask=nil;
        s.insetMask=nil;
        return;
    }
    if (!s.insetMask) s.insetMask=[CAShapeLayer layer];
    s.insetMask.frame=v.layer.bounds;
    s.insetMask.path=v.insetMask.path;
    target.mask=s.insetMask;
}

static void shadow_geometry(NshHostView *v) {
    NshShadows *state = v.shadows;
    if (!state) return;
    CGRect box = v.layer.bounds;
    CGFloat radius = v.layer.cornerRadius;
    BOOL covered = v.paint.has_bg && v.paint.bg[3] >= 1;
    if (!state.dirty && CGSizeEqualToSize(box.size,state.size) && radius == state.radius &&
        state.border == v.paint.width && state.covered == covered) {
        place_shadows(v,NO);
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    state.size = box.size;
    state.radius = radius;
    state.border = v.paint.width;
    state.covered = covered;
    state.dirty = NO;
    CGFloat reach = 0;
    NSUInteger outer = 0, inner = 0;
    const NshShadow *layers = state.spec.bytes;
    CGRect padding = CGRectInset(box,state.border,state.border);
    CGFloat innerRadius = cornerRadiusForSize(radius-state.border,padding.size);
    // CSS lists the top layer first. CALayer draws the last one on top.
    for (NSUInteger i = state.spec.length/sizeof(NshShadow); i > 0; i--) {
        const NshShadow *s = &layers[i-1];
        if (!s->rgba[3]) continue;
        CGFloat extent = MAX(fabs(s->x),fabs(s->y))+fabs(s->spread)+2*s->blur+4;
        CAShapeLayer *caster;
        CGMutablePathRef path = CGPathCreateMutable();
        if (s->inset) {
            if (!state.inner) {
                state.inner = [CALayer layer];
                state.inner.zPosition = -0.25;
                state.inner.masksToBounds = YES;
                [v.layer addSublayer:state.inner];
            }
            state.inner.frame = padding;
            state.inner.bounds = padding;
            state.inner.cornerRadius = innerRadius;
            caster = shadow_caster(state.inner,inner++);
            CGRect hole = CGRectOffset(CGRectInset(padding,s->spread,s->spread),s->x,s->y);
            CGPathAddRect(path,NULL,CGRectInset(box,-extent,-extent));
            shadow_hole(path,hole,innerRadius > 0 ? innerRadius-s->spread : 0);
            caster.shadowOffset = CGSizeZero;
        } else {
            if (!state.outer) state.outer = [CALayer layer];
            reach = MAX(reach,extent);
            caster = shadow_caster(state.outer,outer++);
            CGRect rect = CGRectInset(box,-s->spread,-s->spread);
            CGFloat r = radius > 0 ? cornerRadiusForSize(radius+s->spread,rect.size) : 0;
            if (!CGRectIsEmpty(rect)) CGPathAddRoundedRect(path,NULL,rect,r,r);
            // AppKit's bitmap cache draws the shadow in Quartz's Y-up space.
            caster.shadowOffset = CGSizeMake(s->x,v.surfacePtr->offscreen ? -s->y : s->y);
        }
        const uint8_t *c = s->rgba;
        NSColor *color = [NSColor colorWithSRGBRed:c[0]/255. green:c[1]/255. blue:c[2]/255. alpha:1];
        caster.frame = box;
        caster.shadowColor = color.CGColor;
        caster.shadowRadius = s->blur/2;
        caster.shadowOpacity = c[3]/255.f;
        caster.shadowPath = path;
        // renderInContext: shadows layer contents. Give offscreen casters
        // content confined to the region hidden by the box or its mask.
        if (v.surfacePtr->offscreen && s->blur == 0) {
            // Hard spread shadows are just filled paths. The enclosing
            // box or cutout hides the interior in the bitmap renderer.
            CGAffineTransform shift = CGAffineTransformMakeTranslation(s->inset ? 0 : s->x,s->inset ? 0 : s->y);
            CGPathRef shape = CGPathCreateCopyByTransformingPath(path,&shift);
            caster.path = shape;
            caster.fillColor = [color colorWithAlphaComponent:c[3]/255.].CGColor;
            caster.shadowOpacity = 0;
            CGPathRelease(shape);
        } else if (v.surfacePtr->offscreen) {
            CGMutablePathRef content = CGPathCreateMutable();
            if (s->inset) {
                CGPathAddRect(content,NULL,CGRectInset(box,-extent,-extent));
                CGPathAddRect(content,NULL,box);
            } else if (!CGRectIsEmpty(CGRectInset(box,1,1))) {
                CGFloat r = MAX(0,radius-1);
                CGPathAddRoundedRect(content,NULL,CGRectInset(box,1,1),r,r);
            }
            caster.path = content;
            caster.fillColor = color.CGColor;
            CGPathRelease(content);
        } else caster.fillColor = NULL;
        CGPathRelease(path);
    }
    while (state.outer.sublayers.count > outer) [state.outer.sublayers.lastObject removeFromSuperlayer];
    while (state.inner.sublayers.count > inner) [state.inner.sublayers.lastObject removeFromSuperlayer];
    if (!outer) { [state.outer removeFromSuperlayer]; state.outer = nil; }
    if (!inner) { [state.inner removeFromSuperlayer]; state.inner = nil; }
    if (outer) {
        place_shadows(v,NO);
        if (state.insetMask && state.outer.mask==state.insetMask) state.outer.mask=nil;
        if (covered) state.outer.mask = nil;
        else {
            CAShapeLayer *mask = (CAShapeLayer *)state.outer.mask ?: [CAShapeLayer layer];
            CGRect around = CGRectInset(box,-reach,-reach);
            mask.frame = around;
            mask.bounds = around;
            CGMutablePathRef path = CGPathCreateMutable();
            CGPathAddRect(path,NULL,around);
            CGPathAddRoundedRect(path,NULL,box,radius,radius);
            mask.fillRule = kCAFillRuleEvenOdd;
            mask.path = path;
            state.outer.mask = mask;
            CGPathRelease(path);
        }
        if (v.insetMask) shadow_clip(v);
    }
    [CATransaction commit];
}

void macos_view_set_shadows(NshMacSurface *surface,uint32_t id,const NshShadow *layers,size_t count) {
    NshHostView *v = surface->views[@(id)];
    if (!v) return;
    if (!count) {
        [v.shadows.outer removeFromSuperlayer];
        [v.shadows.inner removeFromSuperlayer];
        v.shadows = nil;
        return;
    }
    if (!v.shadows) v.shadows = [NshShadows new];
    v.shadows.spec = [NSData dataWithBytes:layers length:sizeof(NshShadow)*count];
    v.shadows.dirty = YES;
    shadow_geometry(v);
}
