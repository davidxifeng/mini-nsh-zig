#include "../../core/transform.h"
// Values arrive in transform declaration order. AppKit owns layer anchors,
// so surround the transform with a translation to the view's center.
typedef struct { double value; uint8_t kind; } NshSample;

typedef struct { float opacity, scale, rotate, shift; } NshKeyframeExtra;
void macos_animation_apply(NshMacSurface *surface, uint32_t id, const NshSample *samples, size_t count,
                           const NshKeyframeExtra *extra) {
    NshHostView *view = surface->views[@(id)];
    CALayer *layer = view.layer;
    if (!layer) return;
    CATransform3D matrix = CATransform3DIdentity;
    float opacity = view.paint.opacity;
    const NshTransform *spec=view.transformSpec.bytes;
    const CGFloat w=NSWidth(layer.bounds), h=NSHeight(layer.bounds);
    CGFloat dx=w/2,dy=h/2,dz=0;
    if (spec && (spec->mask&16)) {
        dx=spec->origin.xyz[0]*((spec->origin.percent&1) ? w/100 : 1);
        dy=spec->origin.xyz[1]*((spec->origin.percent&2) ? h/100 : 1);
        dz=spec->origin.xyz[2];
    }
    dx-=layer.anchorPoint.x*w;
    dy-=layer.anchorPoint.y*h;
    matrix = CATransform3DTranslate(matrix, dx, dy, dz);
    size_t index=0;
    if (count && samples[0].kind==0) {
        opacity=MIN(1,MAX(0,samples[0].value));
        ++index;
    }
    for (unsigned i=0;spec && i<spec->len;++i) {
        const NshTransformStep *step=&spec->steps[i];
        double n=step->value;
        if (step->animated && index<count) n=samples[index++].value;
        switch (step->kind) {
            case 1: matrix = CATransform3DTranslate(matrix, n, 0, 0); break;
            case 2: matrix = CATransform3DTranslate(matrix, 0, n, 0); break;
            case 3: matrix = CATransform3DRotate(matrix, n * M_PI / 180, 0, 0, 1); break;
            case 4: matrix = CATransform3DRotate(matrix, n * M_PI / 180, 1, 0, 0); break;
            case 5: matrix = CATransform3DRotate(matrix, n * M_PI / 180, 0, 1, 0); break;
            case 6: matrix = CATransform3DScale(matrix, n, n, 1); break;
            case 7: matrix = CATransform3DScale(matrix, n, 1, 1); break;
            case 8: matrix = CATransform3DScale(matrix, 1, n, 1); break;
            case 9: case 10: case 11: {
                CATransform3D part=CATransform3DIdentity;
                if (step->kind==9 && n!=0) part.m34=-1/n;
                if (step->kind==10) part.m21=tan(n*M_PI/180);
                if (step->kind==11) part.m12=tan(n*M_PI/180);
                matrix=CATransform3DConcat(part,matrix);
                break;
            }
        }
    }
    if (extra) {
        opacity *= extra->opacity;
        if (extra->rotate) matrix = CATransform3DRotate(matrix,extra->rotate * M_PI / 180,0,0,1);
        if (extra->scale != 1) matrix = CATransform3DScale(matrix,extra->scale,extra->scale,1);
        if (extra->shift) matrix = CATransform3DTranslate(matrix,0,extra->shift * NSHeight(layer.bounds),0);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.opacity = opacity;
    layer.transform = CATransform3DTranslate(matrix, -dx, -dy, -dz);
    if (view.shadows) place_shadows(view,NO);
    [CATransaction commit];
}

void macos_transform(NshMacSurface *surface,uint32_t id,const NshTransform *spec) {
    NshHostView *view=surface->views[@(id)];
    if (!view) return;
    view.transformSpec=spec->len || spec->mask || spec->back ?
        [NSData dataWithBytes:spec length:sizeof(*spec)] : nil;
    view.layer.doubleSided=spec->back!=2;
    macos_animation_apply(surface,id,NULL,0,NULL);
}

double macos_animation_read(NshMacSurface *surface, uint32_t id, uint8_t field) {
    if (!surface || !surface->offscreen) return NAN;
    CALayer *layer = surface->views[@(id)].layer;
    if (!layer) return NAN;
    CALayer *fill = surface->views[@(id)].backdrop.fill ?: layer;
    switch (field) {
        case 0: return layer.opacity;
        case 1: return layer.transform.m41;
        case 2: return layer.transform.m42;
        case 3: return layer.transform.m11;
        case 4: return layer.transform.m22;
        case 5: return layer.bounds.size.width;
        case 6: return layer.bounds.size.height;
        case 7: return surface->exits.count;
        case 8: return surface->views[@(id)].outlineLayer.lineWidth;
        case 9: case 10: {
            CGPathRef path = surface->views[@(id)].outlineLayer.path;
            if (!path) return NAN;
            CGRect rect = CGPathGetBoundingBox(path);
            return field == 9 ? rect.origin.x : rect.size.width;
        }
        case 11: {
            CGColorRef color = surface->views[@(id)].outlineLayer.strokeColor;
            return color ? CGColorGetComponents(color)[0] : NAN;
        }
        case 12: return surface->views[@(id)].outlineLayer.lineDashPattern.firstObject.doubleValue;
        case 13: return layer.masksToBounds;
        case 25: return surface->views[@(id)].borderLayer.sublayers.count;
        case 26: case 27: case 28: case 29: {
            NshBorderLayer *b = surface->views[@(id)].borderLayer;
            return b ? b->widths[field-26] : layer.borderWidth;
        }
        case 32: return fill.backgroundColor ? CGColorGetComponents(fill.backgroundColor)[0] : NAN;
        case 33: return fill.backgroundColor ? CGColorGetAlpha(fill.backgroundColor) : 0;
        case 34: return layer.cornerRadius;
        case 53: case 54: case 55: case 56:
        case 42: case 43: case 44: case 45: case 46: case 47: case 48:
            return backdrop_test(surface->views[@(id)],field);
        case 57: {
            NshHostView *v=surface->views[@(id)];
            CGRect frame=v.imagePicture.frame;
            return CGSizeEqualToSize(frame.size,v.imageObj.size) &&
                fabs(CGRectGetMidX(frame)-CGRectGetMidX(v.bounds))<0.001 &&
                fabs(CGRectGetMidY(frame)-CGRectGetMidY(v.bounds))<0.001;
        }
        case 61: case 62: {
            NshHostView *host = surface->views[@(id)];
            CALayer *glyphs = host.richView ? host.richView.layer : host.contentLayer;
            return field == 61 ? glyphs.shadowRadius : glyphs.shadowOpacity;
        }
        case 63: return [(CAShapeLayer *)surface->views[@(id)].borderLayer.sublayers.firstObject lineDashPattern].firstObject.doubleValue;
        case 64: {
            NshBorderLayer *border = surface->views[@(id)].borderLayer;
            return border && border->background.path && border->background.fillColor;
        }
        case 65:
            if (@available(macOS 10.15,*)) return [layer.cornerCurve isEqual:kCACornerCurveContinuous];
            return 0;
        case 66: return surface->views[@(id)].imagePicture.frame.origin.x;
        case 67: return surface->views[@(id)].imagePicture.frame.origin.y;
        case 68: return [surface->views[@(id)].imagePicture.magnificationFilter isEqual:kCAFilterNearest];
        case 69: return surface->views[@(id)].isHidden;
        case 70: return style_cursor(surface->views[@(id)].styleCursor)==NSCursor.crosshairCursor;
        case 71: {
            CGPathRef path=surface->views[@(id)].insetMask.path;
            if (!path) return -1;
            return CGPathIsEmpty(path) ? 0 : CGRectGetWidth(CGPathGetBoundingBox(path));
        }
        case 72: return surface->views[@(id)].gradientMask.colors.count;
        case 73: return [surface->views[@(id)].gradients.firstObject.type isEqual:kCAGradientLayerRadial];
        case 75: return layer.filters.count;
        case 76: {
            for (CIFilter *op in layer.filters)
                if ([op.name isEqual:@"CIGaussianBlur"]) return [[op valueForKey:kCIInputRadiusKey] doubleValue];
            return 0;
        }
        case 77: return layer.shadowRadius;
        case 78: return layer.shadowOpacity;
        case 79: return layer.shadowColor ? CGColorGetComponents(layer.shadowColor)[0] : -1;
        case 74: return [surface->views[@(id)].gradients.firstObject.type isEqual:kCAGradientLayerConic];
        case 59: return surface->views[@(id)].scrollContainer ? surface->views[@(id)].scrollContainer->pull.visible : NAN;
        case 60: return surface->views[@(id)].scrollContainer && surface->views[@(id)].scrollContainer->spinner != nil;
        case 58: return [[surface->views[@(id)].imageLayer.filters.firstObject valueForKey:kCIInputRadiusKey] doubleValue];
        case 52: {
            NSImage *image = surface->views[@(id)].imageObj;
            CGImageRef pixels = [image CGImageForProposedRect:NULL context:nil hints:nil];
            return pixels ? CGImageGetWidth(pixels) : 0;
        }
        case 49: case 50: case 51: {
            NshScrollContainerView *view = surface->views[@(id)].scrollContainer;
            if (!view || !view.bounds.size.width) return NAN;
            CGFloat scale = view.frame.size.width/view.bounds.size.width;
            return field == 49 ? scale : scale * (field == 50 ? view.bounds.origin.x : view.bounds.origin.y);
        }
        case 35: return surface->views[@(id)].motion != nil;
        case 36: return surface->views[@(id)].gradients.count;
        case 37: return surface->views[@(id)].gradients.firstObject.colors.count;
        case 38: return surface->views[@(id)].gradients.firstObject.endPoint.x;
        case 39: return surface->views[@(id)].gradients.firstObject.endPoint.y;
        case 40: return surface->views[@(id)].gradients.firstObject.bounds.size.width;
        case 41: {
            CGColorRef first = (__bridge CGColorRef)surface->views[@(id)].gradients.firstObject.colors.firstObject;
            return first ? CGColorGetComponents(first)[0] : NAN;
        }
        case 30: case 31: {
            NshHostView *host = surface->views[@(id)];
            NSRect rect = host.inputArea ? host.inputArea.enclosingScrollView.frame :
                host.textField ? host.textField.frame : host.contentRect;
            return field == 30 ? rect.origin.x : rect.size.width;
        }
        case 14: case 15: case 16: case 17: case 18: case 19: case 20: case 21: case 22: case 23: case 24: {
            NshShadows *state = surface->views[@(id)].shadows;
            CALayer *front = state.outer.sublayers.lastObject;
            switch (field) {
                case 14: return state.outer.sublayers.count;
                case 15: return state.inner.sublayers.count;
                case 16: return front.shadowRadius;
                case 17: return front.shadowOffset.width;
                case 18: return front.shadowOffset.height;
                case 19: return front.shadowColor ? CGColorGetComponents(front.shadowColor)[0] : NAN;
                case 20: return front.shadowOpacity;
                case 21: return front.shadowPath ? CGPathGetBoundingBox(front.shadowPath).size.width : NAN;
                case 22: return state.outer.mask != nil;
                case 23: return state.outer.superlayer && (layer.superlayer ?
                    state.outer.superlayer == layer.superlayer &&
                    [layer.superlayer.sublayers indexOfObjectIdenticalTo:state.outer] < [layer.superlayer.sublayers indexOfObjectIdenticalTo:layer] :
                    state.outer.superlayer == surface->views[@(id)].superview.layer);
                case 24: return state.inner.sublayers.lastObject.shadowRadius;
            }
            return NAN;
        }
        default: return NAN;
    }
}

// The old JS owner and native view disappear immediately. A non-interactive
// bitmap layer can continue fading without holding controls or responders.
void macos_capture_exit(NshMacSurface *s, uint32_t id) {
    NshHostView *v = s->views[@(id)];
    if (!v.window || v.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(v.visibleRect)) return;
    for (NSView *p = v.superview; p; p = p.superview) {
        if ([p isKindOfClass:NshHostView.class] && s->exits[@(((NshHostView *)p).nodeId)]) return;
    }
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    if (!rep) return;
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    CALayer *ghost = [CALayer layer];
    ghost.frame = [v convertRect:v.bounds toView:s->root_view];
    ghost.contents = (__bridge NSObject *)rep.CGImage;
    ghost.zPosition = 1;
    [s->root_view.layer addSublayer:ghost];
    if (!s->exits) s->exits = [NSMutableDictionary dictionary];
    s->exits[@(id)] = ghost;
}

void macos_clear_exits(NshMacSurface *s) {
    for (CALayer *layer in s->exits.allValues) [layer removeFromSuperlayer];
    s->exits = nil;
}

void macos_appearance(NshMacSurface *s, uint32_t id, bool leaving, bool scale, double amount, bool done) {
    CALayer *layer = leaving ? s->exits[@(id)] : s->views[@(id)].layer;
    if (!layer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (done && leaving) {
        [layer removeFromSuperlayer];
        [s->exits removeObjectForKey:@(id)];
    } else if (scale) {
        CGFloat x = (0.5 - layer.anchorPoint.x) * layer.bounds.size.width;
        CGFloat y = (0.5 - layer.anchorPoint.y) * layer.bounds.size.height;
        CATransform3D m = CATransform3DMakeTranslation(x, y, 0);
        layer.transform = CATransform3DTranslate(CATransform3DScale(m, amount, amount, 1), -x, -y, 0);
    } else {
        layer.opacity = MIN(1, MAX(0, amount)) * (leaving ? 1 : s->views[@(id)].paint.opacity);
    }
    [CATransaction commit];
}
