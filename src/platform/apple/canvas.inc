#include "canvas_path.h"
#include "canvas_text.h"
#import <ImageIO/ImageIO.h>

typedef struct {
    CGAffineTransform matrix;
    const NshCanvasOp *fill, *stroke, *dash;
    size_t dashCount;
    CGFloat dashOffset;
    int align, baseline;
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

// Native Shell samples a conic gradient at one midpoint per degree.
// Cache those colors on replacement and reuse them for every paint.
enum { CanvasWedges = 360 };
static id canvas_wedges(const NshCanvasOp *stops,size_t count) {
    if (!count) return NSNull.null;
    NSMutableData *data = [NSMutableData dataWithLength:CanvasWedges*4*sizeof(float)];
    float *colors = data.mutableBytes;
    size_t j = 0;
    for (int i=0; i<CanvasWedges; ++i) {
        float t = (i+0.5f)/CanvasWedges;
        while (j<count && stops[j].args[0]<=t) ++j;
        const float *a = stops[j ? j-1 : 0].args;
        const float *b = stops[j<count ? j : count-1].args;
        float u = b[0]>a[0] ? (t-a[0])/(b[0]-a[0]) : 0;
        for (int k=1; k<=4; ++k) *colors++ = a[k]+(b[k]-a[k])*u;
    }
    return data;
}
static void canvas_conic(CGContextRef c, const float *v, NSData *data) {
    CGRect clip = CGContextGetClipBoundingBox(c);
    if (CGRectIsEmpty(clip)) return;
    CGFloat x = v[1], y = v[2];
    CGFloat r = hypot(fabs(CGRectGetMidX(clip)-x)+clip.size.width/2,
                      fabs(CGRectGetMidY(clip)-y)+clip.size.height/2)+1;
    const float *rgba = data.bytes;
    for (int i=0; i<CanvasWedges; ++i,rgba+=4) {
        CGFloat a = v[0] + i*(2*M_PI/CanvasWedges);
        CGContextMoveToPoint(c,x,y);
        CGContextAddArc(c,x,y,r,a,a+2*M_PI/CanvasWedges+0.002,0);
        CGContextSetRGBFillColor(c,rgba[0],rgba[1],rgba[2],rgba[3]);
        CGContextFillPath(c);
    }
}

static NSData *canvas_payload(const NshCanvasOp *op,size_t remaining) {
    const size_t len = op->slots[5];
    if (len > remaining*NSH_CANVAS_BYTES) return nil;
    NSMutableData *bytes = [NSMutableData dataWithLength:len];
    for (size_t n=0;n<len;n+=NSH_CANVAS_BYTES) {
        ++op;
        if (op->code != Canvas_utf8) return nil;
        memcpy((uint8_t *)bytes.mutableBytes+n,(const uint8_t *)op+sizeof(op->code),MIN(NSH_CANVAS_BYTES,len-n));
    }
    return bytes;
}

static id canvas_bitmap(const NshCanvasOp *op, size_t remaining) {
    NSData *bytes = canvas_payload(op,remaining);
    if (op->args[1] && bytes) bytes = [[NSData alloc] initWithBase64EncodedData:bytes options:0];
    if (!bytes.length) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)bytes,NULL);
    if (!src) return nil;
    NSDictionary *meta = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src,0,NULL));
    double w = [meta[(__bridge NSString *)kCGImagePropertyPixelWidth] doubleValue];
    double h = [meta[(__bridge NSString *)kCGImagePropertyPixelHeight] doubleValue];
    CGImageRef image = NULL;
    if (w > 0 && h > 0 && w*h <= 8192.0*8192.0) image = CGImageSourceCreateImageAtIndex(src,0,NULL);
    CFRelease(src);
    return CFBridgingRelease(image);
}

static CGImageRef canvas_crop(CGImageRef image, const float *a) {
    if (!image || !(a[2] > 0 && a[3] > 0)) return NULL;
    return CGImageCreateWithImageInRect(image,CGRectMake(a[0],a[1],a[2],a[3]));
}

static bool canvas_static_crop(const NshCanvasOp *op) {
    return !(op->slots[0] | op->slots[1] | op->slots[2] | op->slots[3]);
}

// Only on replacement. A moving label reuses its shaped line on every tick.
static NSDictionary *canvas_lines(const NshCanvasOp *ops,size_t count) {
    NSMutableDictionary *lines = [NSMutableDictionary dictionary];
    NSMutableArray *stack = [NSMutableArray array];
    id font = CFBridgingRelease(CTFontCreateUIFontForLanguage(kCTFontUIFontSystem,10,NULL));
    for (size_t i=0;i<count;i++) {
        const NshCanvasOp *op = ops+i;
        switch (op->code) {
        case Canvas_save: [stack addObject:font]; break;
        case Canvas_restore:
            if (stack.count) { font = stack.lastObject; [stack removeLastObject]; }
            break;
        case Canvas_font: {
            NSData *data = canvas_payload(op,count-i-1);
            if (!data) break;
            NshCanvasFont spec = {op->args[0],op->slots[4],(uint16_t)op->args[1],(uint8_t)op->args[2]};
            CTFontRef next = canvas_font(spec,data.bytes,data.length);
            if (next) font = CFBridgingRelease(next);
            break;
        }
        case Canvas_fillText: case Canvas_strokeText: {
            NSData *data = canvas_payload(op,count-i-1);
            if (!data.length) break;
            CTLineRef line = canvas_line((__bridge CTFontRef)font,data.bytes,data.length);
            if (line) lines[@(i)] = CFBridgingRelease(line);
            break;
        }
        default: break;
        }
    }
    return lines;
}

@interface NshCanvasDrawing : NSObject
@property (nonatomic, strong) NSData *commands;
@property (nonatomic, strong) NSMutableData *samples;
@property (nonatomic, strong) NSDictionary<NSNumber *, id> *gradients, *lines, *images;
@end

@implementation NshCanvasDrawing
- (void)install:(NSData *)commands slots:(size_t)slots {
    self.commands = commands;
    const size_t size = commands.length;
    self.samples = [NSMutableData dataWithLength:slots * sizeof(float)];
    const NshCanvasOp *ops = _commands.bytes;
    const size_t n = size / sizeof(*ops);
    NSMutableDictionary *gradients = nil, *images = nil;
    self.lines = nil;
    for (size_t i = 0; i < n; ++i) {
        if (ops[i].code == Canvas_bitmap) {
            if (!images) images = [NSMutableDictionary dictionary];
            images[@(ops[i].args[0])] = canvas_bitmap(ops+i,n-i-1);
            i += (ops[i].slots[5]+NSH_CANVAS_BYTES-1)/NSH_CANVAS_BYTES;
            continue;
        }
        // Positive keys are image IDs. Keep fixed sprite crops under their
        // negative command index, independent of animated destinations.
        if (ops[i].code == Canvas_drawImage && ops[i].args[5] == 1 && i+1 < n &&
            ops[i+1].code == Canvas_crop && canvas_static_crop(ops+i+1)) {
            CGImageRef src = (__bridge CGImageRef)images[@(ops[i].args[0])];
            images[@(-1-(NSInteger)i)] = CFBridgingRelease(canvas_crop(src,ops[i+1].args));
        }
        if (!_lines && (ops[i].code == Canvas_fillText || ops[i].code == Canvas_strokeText))
            self.lines = canvas_lines(ops,n);
        if (ops[i].code != Canvas_linear && ops[i].code != Canvas_radial && ops[i].code != Canvas_conic) continue;
        size_t end = i+1;
        while (end < n && ops[end].code == Canvas_stop) ++end;
        if (!gradients) gradients = [NSMutableDictionary dictionary];
        gradients[@(i)] = ops[i].code == Canvas_conic ? canvas_wedges(ops+i+1,end-i-1) : canvas_gradient(ops+i+1, end-i-1);
        i = end-1;
    }
    self.gradients = gradients;
    self.images = images;
}

- (void)paint:(CGContextRef)c flipHeight:(CGFloat)flipHeight {
    const NshCanvasOp *ops = _commands.bytes, *paint = NULL;
    const size_t n = _commands.length / sizeof(*ops);
    const float *samples = _samples.bytes;
    const size_t slots = _samples.length / sizeof(float);
    if (!n) return;
    CGContextSaveGState(c);
    if (flipHeight != 0) {
        CGContextTranslateCTM(c, 0, flipHeight);
        CGContextScaleCTM(c, 1, -1);
    }
    // Keep the path in canvas coordinates, outside the graphics state.
    CGMutablePathRef path = CGPathCreateMutable(), retained = NULL;
    CanvasState s = {.matrix = CGAffineTransformIdentity};
    NSMutableData *stack = nil;
    for (size_t i = 0; i < n; ++i) {
        const NshCanvasOp *op = ops+i;
        if (op->code == Canvas_bitmap) {
            i += (op->slots[5]+NSH_CANVAS_BYTES-1)/NSH_CANVAS_BYTES;
            continue;
        }
        if (op->code == Canvas_utf8 || op->code == Canvas_font) continue;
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
        case Canvas_ellipse: case Canvas_roundRect: {
            float radii[6];
            if (i+1 < n && ops[i+1].code == (op->code == Canvas_ellipse ? Canvas_angles : Canvas_radii))
                canvas_path_add(path,s.matrix,op->code,a,canvas_args(ops+(++i),radii,samples,slots));
            break;
        }
        case Canvas_angles: case Canvas_radii: break;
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
        case Canvas_textAlign: s.align = (int)a[0]; break;
        case Canvas_textBaseline: s.baseline = (int)a[0]; break;
        case Canvas_bitmap: case Canvas_crop: case Canvas_utf8: case Canvas_font: break;
        case Canvas_drawImage: {
            if (s.matrix.a*s.matrix.d == s.matrix.b*s.matrix.c) break;
            CGImageRef image = (__bridge CGImageRef)_images[@(a[0])], part = NULL;
            if (!image) break;
            CGFloat w = a[3], h = a[4];
            if (a[5] < 0) {
                w = CGImageGetWidth(image) / -a[5];
                h = CGImageGetHeight(image) / -a[5];
            }
            if (!w || !h) break;
            if (a[5] == 1) {
                if (i+1 >= n || op[1].code != Canvas_crop) break;
                if (canvas_static_crop(op+1)) image = (__bridge CGImageRef)_images[@(-1-(NSInteger)i)];
                else {
                    float source[6];
                    image = part = canvas_crop(image,canvas_args(op+1,source,samples,slots));
                }
                ++i;
                if (!image) break;
            }
            CGContextSaveGState(c);
            CGContextConcatCTM(c,s.matrix);
            CGContextTranslateCTM(c,a[1],a[2]+h);
            CGContextScaleCTM(c,1,-1);
            CGContextDrawImage(c,CGRectMake(0,0,w,h),image);
            CGContextRestoreGState(c);
            if (part) CGImageRelease(part);
            break;
        }
        case Canvas_fillText: case Canvas_strokeText:
        case Canvas_fill: case Canvas_stroke: case Canvas_fillRect: case Canvas_strokeRect: {
            BOOL label = op->code==Canvas_fillText || op->code==Canvas_strokeText;
            BOOL box = op->code == Canvas_fillRect || op->code == Canvas_strokeRect;
            BOOL stroke = op->code == Canvas_stroke || op->code == Canvas_strokeRect || op->code == Canvas_strokeText;
            BOOL even = op->code == Canvas_fill && a[0];
            const NshCanvasOp *gradient = stroke ? s.stroke : s.fill;
            CGRect rect = CGRectMake(a[0],a[1],a[2],a[3]);
            if (s.matrix.a*s.matrix.d == s.matrix.b*s.matrix.c) break;
            if (box && !gradient && CGAffineTransformIsIdentity(s.matrix)) {
                if (stroke) CGContextStrokeRect(c,rect); else CGContextFillRect(c,rect);
                break;
            }
            CGContextSaveGState(c);
            if (!box && !label) CGContextAddPath(c,path);
            CGContextConcatCTM(c,s.matrix);
            if (box) CGContextAddRect(c,rect);
            if (label) {
                CTLineRef line = (__bridge CTLineRef)_lines[@(i)];
                if (!line || a[2]==0) { CGContextRestoreGState(c); break; }
                CGFloat ascent,descent;
                CGFloat width = CTLineGetTypographicBounds(line,&ascent,&descent,NULL);
                CGFloat scale = a[2]>0 && width>a[2] ? a[2]/width : 1;
                CGFloat x = a[0], y = a[1];
                if (s.align==1 || s.align==4) x -= width*scale;
                else if (s.align==3) x -= width*scale*0.5;
                switch (s.baseline) {
                case 1: y += ascent; break;
                case 2: y += ascent*0.8; break;
                case 3: y += (ascent-descent)*0.5; break;
                case 4: case 5: y -= descent; break;
                }
                // CoreText positions glyphs using the context transform.
                // Scaling only the text matrix leaves their advances intact.
                CGContextTranslateCTM(c,x,y);
                CGContextScaleCTM(c,scale,-1);
                CGContextSetTextMatrix(c,CGAffineTransformIdentity);
                CGContextSetTextPosition(c,0,0);
                CGContextSetTextDrawingMode(c,gradient ? kCGTextClip : (stroke ? kCGTextStroke : kCGTextFill));
                CTLineDraw(line,c);
                if (gradient) {
                    CGContextScaleCTM(c,1/scale,-1);
                    CGContextTranslateCTM(c,-x,-y);
                }
            }
            if (gradient) {
                if (!label) {
                    if (stroke) CGContextReplacePathWithStrokedPath(c);
                    if (even) CGContextEOClip(c); else CGContextClip(c);
                }
                id obj = _gradients[@(gradient - ops)];
                if (obj && obj != NSNull.null) {
                    CGGradientRef g = (__bridge CGGradientRef)obj;
                    CGGradientDrawingOptions flags = kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation;
                    const float *v = canvas_args(gradient,args,samples,slots);
                    if (gradient->code == Canvas_conic)
                        canvas_conic(c,v,obj);
                    else if (gradient->code == Canvas_linear)
                        CGContextDrawLinearGradient(c,g,CGPointMake(v[0],v[1]),CGPointMake(v[2],v[3]),flags);
                    else if (v[2] >= 0 && v[5] >= 0)
                        CGContextDrawRadialGradient(c,g,CGPointMake(v[0],v[1]),v[2],CGPointMake(v[3],v[4]),v[5],flags);
                }
            } else if (label) { /* CTLineDraw painted directly. */ }
            else if (stroke) CGContextStrokePath(c);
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
        case Canvas_linear: case Canvas_radial: case Canvas_conic: paint = op; break;
        case Canvas_stop: break;
        case Canvas_gradient: if (a[0]) s.stroke = paint; else s.fill = paint; break;
        }
    }
    CGPathRelease(path);
    for (size_t depth = stack.length / sizeof(s); depth; --depth) CGContextRestoreGState(c);
    CGContextRestoreGState(c);
}
@end

@interface NshCanvasLayer : CALayer
@property (nonatomic,strong) NshCanvasDrawing *drawing;
@end
@implementation NshCanvasLayer
- (void)drawInContext:(CGContextRef)c {
    [_drawing paint:c flipHeight:self.contentsAreFlipped ? 0 : self.bounds.size.height];
}
@end

// A job owns immutable command bytes. No AppKit, CALayer or QuickJS state
// crosses the worker boundary. ImageIO can release the bitmap on return.
uint8_t *macos_render_canvas(const uint8_t *bytes,size_t len,uint32_t w,uint32_t h,float scale,size_t *size) {
    @autoreleasepool {
        CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(NULL,w,h,8,0,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(rgb);
        if (!c) return NULL;
        CGContextTranslateCTM(c,0,h);
        CGContextScaleCTM(c,scale,-scale);
        if (len) {
            NshCanvasDrawing *drawing = [NshCanvasDrawing new];
            [drawing install:[NSData dataWithBytesNoCopy:(void *)bytes length:len freeWhenDone:NO] slots:0];
            [drawing paint:c flipHeight:0];
        }
        CGImageRef image = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        if (!image) return NULL;
        NSMutableData *out = [NSMutableData data];
        CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out,CFSTR("public.png"),1,NULL);
        if (dest) CGImageDestinationAddImage(dest,image,NULL);
        BOOL ok = dest && CGImageDestinationFinalize(dest);
        if (dest) CFRelease(dest);
        CGImageRelease(image);
        if (!ok) return NULL;
        uint8_t *copy = malloc(out.length);
        if (!copy) return NULL;
        *size = out.length;
        memcpy(copy,out.bytes,*size);
        return copy;
    }
}

// Borrowed only for a synchronous test assertion on the main thread.
// Static drawings have already left the animation timeline at this point.
const uint8_t *macos_test_drawing(NshMacSurface *surface,uint32_t id,size_t *size) {
    if (!surface || !surface->offscreen) return NULL;
    NshCanvasLayer *layer = (NshCanvasLayer *)surface->views[@(id)].imageLayer;
    if (![layer isKindOfClass:NshCanvasLayer.class]) return NULL;
    *size = layer.drawing.commands.length;
    return *size ? layer.drawing.commands.bytes : (const uint8_t *)"";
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
    if (replace) {
        NshCanvasDrawing *drawing = [NshCanvasDrawing new];
        [drawing install:size ? [NSData dataWithBytes:bytes length:size] : nil slots:len];
        layer.drawing = drawing;
    }
    if (len && layer.drawing.samples.length == len * sizeof(float))
        memcpy(layer.drawing.samples.mutableBytes, values, len * sizeof(float));
    layer.contentsScale = surface->window.backingScaleFactor;
    [layer setNeedsDisplay];
}
