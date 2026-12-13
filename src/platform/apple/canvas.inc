#include "canvas_path.h"

typedef struct {
    CGAffineTransform matrix;
    const NshCanvasOp *fill, *stroke, *dash;
    size_t dashCount;
    CGFloat dashOffset;
} CanvasState;

static void apply_dash(CGContextRef c,const CanvasState *state) {
    size_t count = state->dashCount;
    CGFloat local[16], *values = count <= 16 ? local : malloc(count*sizeof(CGFloat));
    if (!values) return;
    BOOL nonzero = NO;
    for (size_t i=0;i<count;++i) {
        CGFloat value = state->dash[i].args[0];
        if (value > 0) nonzero = YES;
        values[i] = value;
    }
    CGContextSetLineDash(c,state->dashOffset,nonzero ? values : NULL,nonzero ? count : 0);
    if (values != local) free(values);
}

static const float *canvas_args(const NshCanvasOp *op, float *out, const float *samples, size_t count) {
    if (!count) return op->args;
    for (int i = 0; i < 6; ++i) {
        uint32_t n = op->slots[i];
        out[i] = n && n <= count ? samples[n-1] : op->args[i];
    }
    return out;
}

// Stops never change during animation. Build each gradient once per drawing.
static id canvas_gradient(const NshCanvasOp *stops, size_t count) {
    if (!count) return NSNull.null;
    CGFloat *storage = calloc(count * 5, sizeof(CGFloat));
    if (!storage) return NSNull.null;
    for (size_t i = 0; i < count; ++i) {
        storage[i] = stops[i].args[0];
        for (int j = 0; j < 4; ++j) storage[count+4*i+j] = stops[i].args[j+1];
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGGradientRef g = CGGradientCreateWithColorComponents(space, storage+count, storage, count);
    CGColorSpaceRelease(space);
    free(storage);
    return g ? CFBridgingRelease(g) : NSNull.null;
}

@interface NshCanvasLayer : CALayer
@property (nonatomic, strong) NSData *commands;
@property (nonatomic, strong) NSMutableData *samples;
@property (nonatomic, strong) NSDictionary<NSNumber *, id> *gradients;
@end

@implementation NshCanvasLayer
- (void)install:(const void *)data size:(size_t)size slots:(size_t)slots {
    self.commands = size ? [NSData dataWithBytes:data length:size] : nil;
    self.samples = [NSMutableData dataWithLength:slots * sizeof(float)];
    const NshCanvasOp *ops = _commands.bytes;
    const size_t n = size / sizeof(*ops);
    NSMutableDictionary *gradients = nil;
    for (size_t i = 0; i < n; ++i) {
        if (ops[i].code != Canvas_linear && ops[i].code != Canvas_radial) continue;
        size_t end = i+1;
        while (end < n && ops[end].code == Canvas_stop) ++end;
        if (!gradients) gradients = [NSMutableDictionary dictionary];
        gradients[@(i)] = canvas_gradient(ops+i+1, end-i-1);
        i = end-1;
    }
    self.gradients = gradients;
}

- (void)drawInContext:(CGContextRef)c {
    const NshCanvasOp *ops = _commands.bytes, *paint = NULL;
    const size_t n = _commands.length / sizeof(*ops);
    const float *samples = _samples.bytes;
    const size_t slots = _samples.length / sizeof(float);
    if (!n) return;
    CGContextSaveGState(c);
    if (!self.contentsAreFlipped) {
        CGContextTranslateCTM(c, 0, self.bounds.size.height);
        CGContextScaleCTM(c, 1, -1);
    }
    // Keep the path in canvas coordinates, outside the graphics state.
    CGMutablePathRef path = CGPathCreateMutable(), retained = NULL;
    CanvasState s = {.matrix = CGAffineTransformIdentity};
    NSMutableData *stack = nil;
    for (size_t i = 0; i < n; ++i) {
        const NshCanvasOp *op = ops+i;
        float args[6];
        const float *a = canvas_args(op, args, samples, slots);
        switch (op->code) {
        case Canvas_save:
            if (!stack) stack = [NSMutableData data];
            [stack appendBytes:&s length:sizeof(s)];
            CGContextSaveGState(c);
            break;
        case Canvas_restore:
            if (stack.length) {
                memcpy(&s, (const char *)stack.bytes + stack.length - sizeof(s), sizeof(s));
                stack.length -= sizeof(s);
                CGContextRestoreGState(c);
            }
            break;
        case Canvas_beginPath: CGPathRelease(path); path = CGPathCreateMutable(); break;
        case Canvas_pathStart:
            retained = path;
            path = CGPathCreateMutable();
            break;
        case Canvas_pathEnd:
            CGPathRelease(path);
            path = retained;
            retained = NULL;
            break;
        case Canvas_roundRect: {
            float radii[6];
            if (i+1 < n && ops[i+1].code == Canvas_radii)
                canvas_path_add(path,s.matrix,op->code,a,canvas_args(ops+(++i),radii,samples,slots));
            break;
        }
        case Canvas_radii: break;
        case Canvas_closePath: case Canvas_moveTo: case Canvas_lineTo: case Canvas_rect:
        case Canvas_quadraticCurveTo: case Canvas_bezierCurveTo: case Canvas_arc: case Canvas_arcTo:
            canvas_path_add(path,s.matrix,op->code,a,NULL);
            break;
        case Canvas_clip:
            CGContextAddPath(c,path);
            if (a[0]) CGContextEOClip(c); else CGContextClip(c);
            break;
        case Canvas_clearRect:
            CGContextSaveGState(c);
            CGContextConcatCTM(c,s.matrix);
            CGContextClearRect(c,CGRectMake(a[0],a[1],a[2],a[3]));
            CGContextRestoreGState(c);
            break;
        case Canvas_fill: case Canvas_stroke: case Canvas_fillRect: case Canvas_strokeRect: {
            BOOL box = op->code == Canvas_fillRect || op->code == Canvas_strokeRect;
            BOOL stroke = op->code == Canvas_stroke || op->code == Canvas_strokeRect;
            BOOL even = op->code == Canvas_fill && a[0];
            const NshCanvasOp *gradient = stroke ? s.stroke : s.fill;
            CGRect rect = CGRectMake(a[0],a[1],a[2],a[3]);
            if (s.matrix.a*s.matrix.d == s.matrix.b*s.matrix.c) break;
            if (box && !gradient && CGAffineTransformIsIdentity(s.matrix)) {
                if (stroke) CGContextStrokeRect(c,rect); else CGContextFillRect(c,rect);
                break;
            }
            CGContextSaveGState(c);
            if (!box) CGContextAddPath(c,path);
            CGContextConcatCTM(c,s.matrix);
            if (box) CGContextAddRect(c,rect);
            if (gradient) {
                if (stroke) CGContextReplacePathWithStrokedPath(c);
                if (even) CGContextEOClip(c); else CGContextClip(c);
                id obj = _gradients[@(gradient - ops)];
                if (obj && obj != NSNull.null) {
                    CGGradientRef g = (__bridge CGGradientRef)obj;
                    CGGradientDrawingOptions flags = kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation;
                    const float *v = canvas_args(gradient,args,samples,slots);
                    if (gradient->code == Canvas_linear)
                        CGContextDrawLinearGradient(c,g,CGPointMake(v[0],v[1]),CGPointMake(v[2],v[3]),flags);
                    else if (v[2] >= 0 && v[5] >= 0)
                        CGContextDrawRadialGradient(c,g,CGPointMake(v[0],v[1]),v[2],CGPointMake(v[3],v[4]),v[5],flags);
                }
            } else if (stroke) CGContextStrokePath(c);
            else if (even) CGContextEOFillPath(c);
            else CGContextFillPath(c);
            CGContextRestoreGState(c);
            break;
        }
        case Canvas_translate: case Canvas_scale: case Canvas_rotate: case Canvas_transform:
        case Canvas_setTransform: case Canvas_resetTransform:
            s.matrix = canvas_transform(s.matrix,op->code,a);
            break;
        case Canvas_alpha: if (a[0]>=0 && a[0]<=1) CGContextSetAlpha(c,a[0]); break;
        case Canvas_lineWidth: if (a[0]>0) CGContextSetLineWidth(c,a[0]); break;
        case Canvas_miterLimit: if (a[0]>0) CGContextSetMiterLimit(c,a[0]); break;
        case Canvas_setLineDash:
            s.dash = op+1;
            s.dashCount = 0;
            while (s.dashCount<n-i-1 && s.dash[s.dashCount].code==Canvas_dash) s.dashCount++;
            i += s.dashCount;
            apply_dash(c,&s);
            break;
        case Canvas_dash: break;
        case Canvas_lineDashOffset: s.dashOffset = a[0]; apply_dash(c,&s); break;
        case Canvas_lineCap: CGContextSetLineCap(c,(CGLineCap)a[0]); break;
        case Canvas_lineJoin: CGContextSetLineJoin(c,(CGLineJoin)a[0]); break;
        case Canvas_fillColor: s.fill = NULL; CGContextSetRGBFillColor(c,a[0],a[1],a[2],a[3]); break;
        case Canvas_strokeColor: s.stroke = NULL; CGContextSetRGBStrokeColor(c,a[0],a[1],a[2],a[3]); break;
        case Canvas_linear: case Canvas_radial: paint = op; break;
        case Canvas_stop: break;
        case Canvas_gradient: if (a[0]) s.stroke = paint; else s.fill = paint; break;
        }
    }
    CGPathRelease(path);
    for (size_t depth = stack.length / sizeof(s); depth; --depth) CGContextRestoreGState(c);
    CGContextRestoreGState(c);
}
@end

// Borrowed only for a synchronous test assertion on the main thread.
// Static drawings have already left the animation timeline at this point.
const uint8_t *macos_test_drawing(NshMacSurface *surface,uint32_t id,size_t *size) {
    if (!surface || !surface->offscreen) return NULL;
    NshCanvasLayer *layer = (NshCanvasLayer *)surface->views[@(id)].imageLayer;
    if (![layer isKindOfClass:NshCanvasLayer.class]) return NULL;
    *size = layer.commands.length;
    return *size ? layer.commands.bytes : (const uint8_t *)"";
}

void macos_canvas(NshMacSurface *surface, uint32_t node, bool replace, const void *bytes, size_t size,
                  const float *values, size_t len) {
    NshHostView *v = surface->views[@(node)];
    if (!v) return;
    NshCanvasLayer *layer = (NshCanvasLayer *)v.imageLayer;
    if (!layer) {
        layer = [NshCanvasLayer layer];
        layer.zPosition = -0.5;
        layer.frame = v.bounds;
        layer.needsDisplayOnBoundsChange = YES;
        [v.layer addSublayer:layer];
        v.imageLayer = layer;
        replace = true;
    }
    if (![layer isKindOfClass:NshCanvasLayer.class]) return;
    if (replace) [layer install:bytes size:size slots:len];
    if (len && layer.samples.length == len * sizeof(float))
        memcpy(layer.samples.mutableBytes, values, len * sizeof(float));
    layer.contentsScale = surface->window.backingScaleFactor;
    [layer setNeedsDisplay];
}
