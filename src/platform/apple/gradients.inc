// The CSS shape is stable across resizes. Keep colors and locations unless
// the number of repetitions needed for a radial gradient changes.
@interface NshGradientLayer : CAGradientLayer
@property(nonatomic) NshGradientStop shape;
@property(nonatomic) CGFloat reach;
@property(nonatomic,strong) NSArray *tileColors;
@property(nonatomic,strong) NSArray<NSNumber *> *tileLocations;
@end
@implementation NshGradientLayer
@end

static void gradient_repeat(NshGradientLayer *g, CGFloat reach) {
    if (!g.tileColors || g.reach==reach) return;
    g.reach=reach;
    CGFloat first=g.tileLocations.firstObject.doubleValue;
    CGFloat last=g.tileLocations.lastObject.doubleValue;
    CGFloat period=last-first;
    if (period<=FLT_EPSILON || !isfinite(reach) || ceil(reach/period+2)*g.tileColors.count>16384) {
        g.colors=g.tileColors;
        g.locations=g.tileLocations;
        return;
    }
    NSMutableArray *colors=[NSMutableArray array], *locations=[NSMutableArray array];
    NSInteger begin=floor(-first/period), end=ceil((reach-first)/period);
    for (NSInteger tile=begin; tile<end; tile++) {
        for (NSUInteger i=0;i<g.tileColors.count;i++) {
            CGFloat t=g.tileLocations[i].doubleValue+tile*period;
            id color=g.tileColors[i];
            // Interpolate the two cuts at the ends of partial tiles.
            if (i) {
                CGFloat previous=g.tileLocations[i-1].doubleValue+tile*period;
                for (int k=0;k<=1;k++) {
                    CGFloat limit=reach*k;
                    if (previous>=limit || t<=limit) continue;
                    const CGFloat *a=CGColorGetComponents((__bridge CGColorRef)g.tileColors[i-1]);
                    const CGFloat *b=CGColorGetComponents((__bridge CGColorRef)color);
                    CGFloat u=(limit-previous)/(t-previous), c[4];
                    for (int j=0;j<4;j++) c[j]=a[j]+(b[j]-a[j])*u;
                    [colors addObject:CFBridgingRelease(CGColorCreateSRGB(c[0],c[1],c[2],c[3]))];
                    [locations addObject:@(k)];
                }
            }
            if (t<0 || t>reach) continue;
            [colors addObject:color];
            [locations addObject:@(t/reach)];
        }
    }
    g.colors=colors;
    g.locations=locations;
}

static void gradient_shape(NshGradientLayer *g,CGRect bounds,CGFloat radius) {
    g.frame=bounds;
    g.cornerRadius=radius;
    NshGradientStop s=g.shape;
    CGFloat w=MAX(1,bounds.size.width),h=MAX(1,bounds.size.height),reach=1;
    CGFloat x=s.center[0]/100.,y=s.center[1]/100.;
    CGFloat a=s.degrees*M_PI/180.;
    if (s.kind==1) {
        g.type=kCAGradientLayerRadial;
        BOOL nearest=s.extent&1;
        CGFloat dx=(nearest ? MIN(x,1-x) : MAX(x,1-x))*w;
        CGFloat dy=(nearest ? MIN(y,1-y) : MAX(y,1-y))*h;
        if (s.circle) {
            dx=dy=s.extent<2 ? hypot(dx,dy) : (nearest ? MIN(dx,dy) : MAX(dx,dy));
        } else if (s.extent<2) {
            dx*=M_SQRT2;
            dy*=M_SQRT2;
        }
        if (s.repeating && dx>0 && dy>0) reach=MAX(1,hypot(MAX(x,1-x)*w/dx,MAX(y,1-y)*h/dy));
        g.startPoint=CGPointMake(x,y);
        g.endPoint=CGPointMake(x+dx*reach/w,y+dy*reach/h);
    } else if (s.kind==2) {
        g.type=kCAGradientLayerConic;
        g.startPoint=CGPointMake(x,y);
        g.endPoint=CGPointMake(x+sin(a)/2,y-cos(a)/2);
    } else {
        g.type=kCAGradientLayerAxial;
        x=sin(a); y=-cos(a);
        if (s.corner_x) {
            CGFloat d=hypot(w,h);
            x=s.corner_x*h/d;
            y=s.corner_y*w/d;
        }
        CGFloat half=(fabs(w*x)+fabs(h*y))/2;
        CGFloat dx=x*half/w,dy=y*half/h;
        g.startPoint=CGPointMake(0.5-dx,0.5-dy);
        g.endPoint=CGPointMake(0.5+dx,0.5+dy);
    }
    if (s.repeating) gradient_repeat(g,reach);
}

static void gradient_geometry(NshHostView *host) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NshGradientLayer *g in host.gradients)
        gradient_shape(g,host.layer.bounds,host.layer.cornerRadius);
    if (host.gradientMask) gradient_shape((NshGradientLayer *)host.gradientMask,host.layer.bounds,0);
    [CATransaction commit];
}

static void gradient_stops(NshGradientLayer *g,const NshGradientStop *stops) {
    g.shape=*stops;
    NSMutableArray *colors=[NSMutableArray arrayWithCapacity:stops->count];
    NSMutableArray *positions=[NSMutableArray arrayWithCapacity:stops->count];
    for (size_t i=0;i<stops->count;i++) {
        const uint8_t *c=stops[i].rgba;
        [colors addObject:CFBridgingRelease(CGColorCreateSRGB(c[0]/255.,c[1]/255.,c[2]/255.,c[3]/255.))];
        [positions addObject:@(stops[i].position)];
    }
    g.reach=0;
    g.tileColors=stops->repeating ? colors : nil;
    g.tileLocations=stops->repeating ? positions : nil;
    if (!stops->repeating) {
        g.colors=colors;
        g.locations=positions;
    }
}

void macos_view_set_gradients(NshMacSurface *surface,uint32_t node_id,const NshGradientStop *stops,size_t count,size_t maskCount) {
    if (!surface) return;
    NshHostView *host=surface->views[@(node_id)];
    if (!host || !host.layer || host.tagKind==1) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (count && !host.gradients) host.gradients=[NSMutableArray array];
    size_t index=0;
    while (count>=2 && stops->count>=2 && stops->count<=count) {
        NshGradientLayer *g;
        if (index<host.gradients.count) g=host.gradients[index];
        else {
            g=[NshGradientLayer layer];
            g.zPosition=-1023.75;
            g.masksToBounds=YES;
            [host.layer insertSublayer:g atIndex:0];
            [host.gradients addObject:g];
        }
        gradient_stops(g,stops);
        index++;
        count-=stops->count;
        stops+=stops->count;
    }
    while (host.gradients.count>index) {
        [host.gradients.lastObject removeFromSuperlayer];
        [host.gradients removeLastObject];
    }
    if (!index) host.gradients=nil;
    // Like NSH use the frontmost gradient's alpha as the mask.
    if (maskCount>=2 && stops->count>=2 && stops->count<=maskCount) {
        if (!host.gradientMask) host.gradientMask=[NshGradientLayer layer];
        gradient_stops((NshGradientLayer *)host.gradientMask,stops);
    } else host.gradientMask=nil;
    if (index || host.gradientMask) gradient_geometry(host);
    attach_inset_mask(host);
    [CATransaction commit];
}
