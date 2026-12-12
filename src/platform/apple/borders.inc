// Uniform boxes keep CALayer's native border. For asymmetric sides, paint
// one rounded ring per distinct color, reusing the paths on opacity changes.
@interface NshBorderLayer : CALayer {
@public
    NshBorderSides spec;
    CGFloat widths[4], radius;
    uint8_t colors[4][4];
    CGSize size;
    BOOL valid;
}
@end
@implementation NshBorderLayer
@end

static CGFloat edge_distance(CGPoint p, CGSize size, int side) {
    switch (side) {
        case 0: return p.y;
        case 1: return size.width-p.x;
        case 2: return size.height-p.y;
        default: return p.x;
    }
}

// As in nsh's border_parts, intersect the box with the three half-planes
// where this side is nearest in units of its own width. The joins extend
// through rounded corners. Zero-width sides never take a piece.
static void add_side(CGMutablePathRef path, CGSize size, const CGFloat *w, int side) {
    CGPoint poly[8] = {{0,0},{size.width,0},{size.width,size.height},{0,size.height}}, next[8];
    int n = 4;
    for (int other=0;other<4 && n;other++) {
        if (other==side || w[other]<=0) continue;
        int m = 0;
        CGPoint a = poly[n-1];
        CGFloat d = edge_distance(a,size,side)*w[other] - edge_distance(a,size,other)*w[side];
        for (int i=0;i<n;i++) {
            CGPoint b = poly[i];
            CGFloat e = edge_distance(b,size,side)*w[other] - edge_distance(b,size,other)*w[side];
            if ((d<0 && e>0) || (d>0 && e<0)) {
                CGFloat t = d/(d-e);
                next[m++] = CGPointMake(a.x+t*(b.x-a.x),a.y+t*(b.y-a.y));
            }
            if (e<=0) next[m++] = b;
            a=b;
            d=e;
        }
        n=m;
        memcpy(poly,next,sizeof(CGPoint)*n);
    }
    if (n>=3) {
        CGPathAddLines(path,NULL,poly,n);
        CGPathCloseSubpath(path);
    }
}

static CGPathRef border_ring(CGSize size, CGFloat r, const CGFloat *w) {
    CGMutablePathRef ring = CGPathCreateMutable();
    CGPathAddRoundedRect(ring,NULL,(CGRect){CGPointZero,size},r,r);
    CGFloat l=w[3], t=w[0], right=size.width-w[1], b=size.height-w[2];
    if (right<=l || b<=t) return ring;
    // The inside arcs have different vertical and horizontal radii.
    CGFloat x1=MAX(0,r-l), x2=MAX(0,r-w[1]), y1=MAX(0,r-t), y2=MAX(0,r-w[2]);
    CGFloat k=0.5522847498307936;
    CGFloat sx = MIN(1,(right-l)/MAX(x1+x2,0.001));
    CGFloat sy = MIN(1,(b-t)/MAX(y1+y2,0.001));
    x1*=sx; x2*=sx; y1*=sy; y2*=sy;
    CGPathMoveToPoint(ring,NULL,l+x1,t);
    CGPathAddLineToPoint(ring,NULL,right-x2,t);
    CGPathAddCurveToPoint(ring,NULL,right-x2+k*x2,t,right,t+y1-k*y1,right,t+y1);
    CGPathAddLineToPoint(ring,NULL,right,b-y2);
    CGPathAddCurveToPoint(ring,NULL,right,b-y2+k*y2,right-x2+k*x2,b,right-x2,b);
    CGPathAddLineToPoint(ring,NULL,l+x1,b);
    CGPathAddCurveToPoint(ring,NULL,l+x1-k*x1,b,l,b-y2+k*y2,l,b-y2);
    CGPathAddLineToPoint(ring,NULL,l,t+y1);
    CGPathAddCurveToPoint(ring,NULL,l,t+y1-k*y1,l+x1-k*x1,t,l+x1,t);
    CGPathCloseSubpath(ring);
    return ring;
}

static void border_geometry(NshHostView *v) {
    NshBorderLayer *layer = v.borderLayer;
    if (!layer) return;
    CGSize size = v.bounds.size;
    CGFloat radius = v.layer.cornerRadius;
    uint8_t base[4] = {0,0,0,255};
    if (v.paint.has_bc) {
        const float rgba[] = {v.paint.bc[0],v.paint.bc[1],v.paint.bc[2],v.paint.bc[3]};
        for (int i=0;i<4;i++) base[i] = (uint8_t)roundf(fminf(1,fmaxf(0,rgba[i]))*255);
    }
    BOOL changed = !layer->valid || !CGSizeEqualToSize(size,layer->size) || radius!=layer->radius;
    uint8_t visible = 0;
    for (int i=0;i<4;i++) {
        const uint8_t *c = layer->spec.color_mask & (1<<i) ? layer->spec.colors[i] : base;
        CGFloat width = layer->spec.width_mask & (1<<i) ? layer->spec.widths[i] : v.paint.width;
        if (width>0) visible |= 1<<i;
        if (width!=layer->widths[i] || memcmp(c,layer->colors[i],4)) changed=YES;
        layer->widths[i] = width;
        memcpy(layer->colors[i],c,4);
    }
    if (!changed) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer->valid = YES;
    layer->size = size;
    layer->radius = radius;
    layer.frame = v.layer.bounds;
    CGPathRef ring = border_ring(size,radius,layer->widths);
    NSUInteger count = 0;
    uint8_t assigned = 0;
    for (int i=0;i<4;i++) {
        if (!(visible & (1<<i)) || (assigned & (1<<i))) continue;
        const uint8_t *c = layer->colors[i];
        if (!c[3]) continue;
        uint8_t group = 0;
        for (int j=i;j<4;j++) if ((visible & (1<<j)) && !memcmp(c,layer->colors[j],4)) group |= 1<<j;
        assigned |= group;
        CAShapeLayer *part;
        if (count < layer.sublayers.count) part = (CAShapeLayer *)layer.sublayers[count];
        else {
            part = [CAShapeLayer layer];
            part.fillRule = kCAFillRuleEvenOdd;
            [layer addSublayer:part];
        }
        count++;
        part.frame = layer.bounds;
        part.path = ring;
        part.fillColor = [NSColor colorWithSRGBRed:c[0]/255. green:c[1]/255. blue:c[2]/255. alpha:c[3]/255.].CGColor;
        if (group==visible) part.mask = nil;
        else {
            CAShapeLayer *mask = (CAShapeLayer *)part.mask ?: [CAShapeLayer layer];
            CGMutablePathRef path = CGPathCreateMutable();
            for (int j=0;j<4;j++) if (group & (1<<j)) add_side(path,size,layer->widths,j);
            mask.frame = layer.bounds;
            mask.path = path;
            part.mask = mask;
            CGPathRelease(path);
        }
    }
    while (layer.sublayers.count>count) [layer.sublayers.lastObject removeFromSuperlayer];
    CGPathRelease(ring);
    [CATransaction commit];
}

static void set_border_sides(NshHostView *v, const NshBorderSides *sides) {
    if (!(sides->width_mask || sides->color_mask)) {
        [v.borderLayer removeFromSuperlayer];
        v.borderLayer = nil;
        return;
    }
    if (!v.borderLayer) {
        NshBorderLayer *layer = [NshBorderLayer layer];
        layer.zPosition = 0.75;
        v.borderLayer = layer;
        [v.layer addSublayer:layer];
    }
    v.borderLayer->spec = *sides;
}
