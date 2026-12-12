// NSH paints backgrounds below inset shadows and content. Keep the native
// layers and their color arrays across resizes and unrelated style changes.
@interface NshGradientLayer : CAGradientLayer
@property(nonatomic) CGFloat degrees, cornerX, cornerY;
@end
@implementation NshGradientLayer
@end

static void gradient_geometry(NshHostView *host) {
    CGRect bounds = host.layer.bounds;
    CGFloat w = MAX(1,bounds.size.width), h = MAX(1,bounds.size.height);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NshGradientLayer *g in host.gradients) {
        g.frame = bounds;
        g.cornerRadius = host.layer.cornerRadius;
        // CSS angles start at the top and turn clockwise. For a named
        // corner the line is perpendicular to the other diagonal.
        CGFloat a = g.degrees * M_PI / 180.0;
        CGFloat x = sin(a), y = -cos(a);
        if (g.cornerX) {
            CGFloat d = hypot(w,h);
            x = g.cornerX * h/d;
            y = g.cornerY * w/d;
        }
        CGFloat reach = (fabs(w*x) + fabs(h*y)) * 0.5;
        CGFloat dx = x * reach/w, dy = y * reach/h;
        g.startPoint = CGPointMake(0.5-dx,0.5-dy);
        g.endPoint = CGPointMake(0.5+dx,0.5+dy);
    }
    [CATransaction commit];
}

void macos_view_set_gradients(NshMacSurface *surface,uint32_t node_id,const NshGradientStop *stops,size_t count) {
    if (!surface) return;
    NshHostView *host = surface->views[@(node_id)];
    if (!host || !host.layer || host.tagKind == 1) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (count && !host.gradients) host.gradients = [NSMutableArray array];
    size_t index = 0;
    while (count >= 2 && stops->count >= 2 && stops->count <= count) {
        NshGradientLayer *g;
        if (index < host.gradients.count) g = host.gradients[index];
        else {
            g = [NshGradientLayer layer];
            g.zPosition = -1023.75;
            g.masksToBounds = YES;
            // The first CSS background is closest to the viewer.
            [host.layer insertSublayer:g atIndex:0];
            [host.gradients addObject:g];
        }
        g.degrees = stops->degrees;
        g.cornerX = stops->corner_x;
        g.cornerY = stops->corner_y;
        NSMutableArray *colors = [NSMutableArray arrayWithCapacity:stops->count];
        NSMutableArray *positions = [NSMutableArray arrayWithCapacity:stops->count];
        for (size_t i=0;i<stops->count;i++) {
            const uint8_t *c = stops[i].rgba;
            CGColorRef color = CGColorCreateSRGB(c[0]/255.,c[1]/255.,c[2]/255.,c[3]/255.);
            [colors addObject:(__bridge id)color];
            CGColorRelease(color);
            [positions addObject:@(stops[i].position)];
        }
        g.colors = colors;
        g.locations = positions;
        index++;
        count -= stops->count;
        stops += stops->count;
    }
    while (host.gradients.count > index) {
        [host.gradients.lastObject removeFromSuperlayer];
        [host.gradients removeLastObject];
    }
    if (!index) host.gradients = nil;
    else gradient_geometry(host);
    [CATransaction commit];
}
