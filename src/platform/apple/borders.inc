// Uniform boxes keep CALayer's native border. For asymmetric sides, paint
// one rounded ring per distinct color, reusing the paths on opacity changes.
@interface NshBorderLayer : CALayer {
@public
    NshBorderSides spec;
    CGFloat widths[4], radius;
    uint8_t colors[4][4];
    CGSize size;
    BOOL valid;
    CAShapeLayer *background, *clip;
    CGPathRef outer;

}
@end
@implementation NshBorderLayer
- (void)dealloc { if (outer) CGPathRelease(outer); }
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

// CSS scales the four corners together when two touch. Each inner arc
// loses the adjacent horizontal and vertical widths independently.
static CGPathRef border_contour(CGSize size, const CGFloat radii[4], const CGFloat w[4]) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGFloat l=w[3], t=w[0], right=size.width-w[1], b=size.height-w[2];
    if (right<=l || b<=t) return path;
    CGFloat x[4], y[4];
    for (int i=0;i<4;i++) {
        x[i]=MAX(0,radii[i]-w[i&1 ? 1 : 3]);
        y[i]=MAX(0,radii[i]-w[i&2 ? 2 : 0]);
    }
    CGFloat sx=(right-l)/MAX(0.001,MAX(x[0]+x[1],x[2]+x[3]));
    CGFloat sy=(b-t)/MAX(0.001,MAX(y[0]+y[2],y[1]+y[3]));
    CGFloat scale=MIN(1,MIN(sx,sy));
    for (int i=0;i<4;i++) { x[i]*=scale; y[i]*=scale; }
    const CGFloat f=1-0.5522847498307936;
    CGPathMoveToPoint(path,NULL,l+x[0],t);
    CGPathAddLineToPoint(path,NULL,right-x[1],t);
    CGPathAddCurveToPoint(path,NULL,right-f*x[1],t,right,t+f*y[1],right,t+y[1]);
    CGPathAddLineToPoint(path,NULL,right,b-y[3]);
    CGPathAddCurveToPoint(path,NULL,right,b-f*y[3],right-f*x[3],b,right-x[3],b);
    CGPathAddLineToPoint(path,NULL,l+x[2],b);
    CGPathAddCurveToPoint(path,NULL,l+f*x[2],b,l,b-f*y[2],l,b-y[2]);
    CGPathAddLineToPoint(path,NULL,l,t+y[0]);
    CGPathAddCurveToPoint(path,NULL,l,t+f*y[0],l+f*x[0],t,l+x[0],t);
    CGPathCloseSubpath(path);
    return path;
}

static void clear_corner_layers(NshHostView *v, NshBorderLayer *layer) {
    [layer->background removeFromSuperlayer];
    layer->background = nil;
    if (layer->clip && v.layer.mask == layer->clip) v.layer.mask = nil;
    layer->clip = nil;
}

static void corner_layers(NshHostView *v, NshBorderLayer *layer) {
    if (!layer->spec.corner_mask) return;
    if (v.paint.has_bg && !v.backdrop) {
        if (!layer->background) {
            layer->background=[CAShapeLayer layer];
            layer->background.zPosition=-1024;
            [v.layer addSublayer:layer->background];
        }
        layer->background.frame=v.layer.bounds;
        layer->background.path=layer->outer;
        layer->background.fillColor=v.layer.backgroundColor;
        v.layer.backgroundColor=NULL;
    } else if (layer->background) {
        [layer->background removeFromSuperlayer];
        layer->background=nil;
    }
    if (v.overflowMode==2 || v.scrollContainer || v.backdrop) {
        if (!layer->clip) layer->clip=[CAShapeLayer layer];
        layer->clip.frame=v.layer.bounds;
        layer->clip.path=layer->outer;
        v.layer.mask=layer->clip;
    } else if (layer->clip && v.layer.mask==layer->clip) v.layer.mask=nil;
}

static void border_geometry(NshHostView *v) {
    NshBorderLayer *layer = v.borderLayer;
    if (!layer) return;
    CGSize size = v.bounds.size;
    CGFloat radius = layer->spec.corner_mask ? v.paint.radius : v.layer.cornerRadius;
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
    CGFloat radii[4];
    for (int i=0;i<4;i++)
        radii[i] = layer->spec.corner_mask & (1<<i) ? layer->spec.radii[i] : radius;
    if (layer->outer) CGPathRelease(layer->outer);
    layer->outer=border_contour(size,radii,(CGFloat[4]){0});
    if (layer->clip) {
        layer->clip.frame=v.layer.bounds;
        layer->clip.path=layer->outer;
    }
    if (layer->background) {
        layer->background.frame=v.layer.bounds;
        layer->background.path=layer->outer;
    }
    BOOL patterned=layer->spec.pattern==2 || layer->spec.pattern==3;
    CGMutablePathRef ring=NULL;
    if (!patterned && visible) {
        ring=CGPathCreateMutableCopy(layer->outer);
        CGPathRef inside=border_contour(size,radii,layer->widths);
        CGPathAddPath(ring,NULL,inside);
        CGPathRelease(inside);
    }
    NSUInteger count = 0;
    uint8_t assigned = 0;
    for (int i=0;i<4;i++) {
        if (!(visible & (1<<i)) || (assigned & (1<<i))) continue;
        const uint8_t *c = layer->colors[i];
        if (!c[3]) continue;
        uint8_t group = 0;
        for (int j=i;j<4;j++) if ((visible & (1<<j)) && (!patterned || layer->widths[i]==layer->widths[j]) && !memcmp(c,layer->colors[j],4)) group |= 1<<j;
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
        CGColorRef color=[NSColor colorWithSRGBRed:c[0]/255. green:c[1]/255. blue:c[2]/255. alpha:c[3]/255.].CGColor;
        if (patterned) {
            CGFloat w=layer->widths[i], d=w/2;
            CGPathRef stroke=border_contour(size,radii,(CGFloat[4]){d,d,d,d});
            part.path=stroke;
            CGPathRelease(stroke);
            part.fillColor=NULL;
            part.strokeColor=color;
            part.lineWidth=w;
            BOOL dots=layer->spec.pattern==3;
            part.lineDashPattern=dots ? @[@(0.001*w),@(2*w)] : @[@(3*w),@(3*w)];
            part.lineCap=dots ? kCALineCapRound : kCALineCapButt;
        } else {
            part.path=ring;
            part.strokeColor=NULL;
            part.fillColor=color;
            part.lineDashPattern=nil;
        }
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
    if (ring) CGPathRelease(ring);
    [CATransaction commit];
}

static void set_border_sides(NshHostView *v, const NshBorderSides *sides) {
    if (v.borderLayer && !sides->corner_mask) clear_corner_layers(v,v.borderLayer);
    if (!(sides->width_mask || sides->color_mask || sides->corner_mask || sides->pattern==2 || sides->pattern==3)) {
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
    if (memcmp(&v.borderLayer->spec,sides,sizeof(*sides))) v.borderLayer->valid=NO;
    v.borderLayer->spec = *sides;
}
