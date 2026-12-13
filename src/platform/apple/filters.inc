// The host layer owns the filter list. Image decoding, box shadows and
// backdrop material each have independent layers. Never mutate a CIFilter
// after attaching it to Core Animation.
static CIFilter *foreground_blur(float radius) {
    if (radius <= 0) return nil;
    CIFilter *filter = [CIFilter filterWithName:@"CIGaussianBlur"];
    [filter setValue:@(radius) forKey:kCIInputRadiusKey];
    return filter;
}

static void set_content_shadow(NshHostView *view, const NshFilter *drop) {
    CALayer *layer = view.layer;
    if (!drop) {
        layer.shadowOpacity = 0;
        layer.shadowColor = nil;
        return;
    }
    uint32_t color = drop->rgba;
    layer.shadowColor = [NSColor colorWithSRGBRed:(color>>24)/255.0 green:((color>>16)&255)/255.0
                                             blue:((color>>8)&255)/255.0 alpha:1].CGColor;
    layer.shadowOpacity = (color&255)/255.f;
    layer.shadowRadius = drop->value/2;
    layer.shadowOffset = CGSizeMake(drop->x,view.surfacePtr->offscreen ? -drop->y : drop->y);
    layer.shadowPath = nil;
}

static CIFilter *color_filter(const NshFilter *op) {
    CIFilter *filter;
    float x = op->value;
    switch (op->kind) {
        case NshOpacity:
        case NshInvert:
        case NshBrightness: {
            filter = [CIFilter filterWithName:@"CIColorMatrix"];
            if (op->kind == NshOpacity) {
                [filter setValue:[CIVector vectorWithX:0 Y:0 Z:0 W:x] forKey:@"inputAVector"];
                break;
            }
            float scale = op->kind == NshInvert ? 1-2*x : x;
            [filter setValue:[CIVector vectorWithX:scale Y:0 Z:0 W:0] forKey:@"inputRVector"];
            [filter setValue:[CIVector vectorWithX:0 Y:scale Z:0 W:0] forKey:@"inputGVector"];
            [filter setValue:[CIVector vectorWithX:0 Y:0 Z:scale W:0] forKey:@"inputBVector"];
            if (op->kind == NshInvert)
                [filter setValue:[CIVector vectorWithX:x Y:x Z:x W:0] forKey:@"inputBiasVector"];
            break;
        }
        case NshGrayscale:
        case NshSaturate:
        case NshContrast:
            filter = [CIFilter filterWithName:@"CIColorControls"];
            [filter setValue:@(op->kind == NshGrayscale ? 1-x : x)
                      forKey:op->kind == NshContrast ? kCIInputContrastKey : kCIInputSaturationKey];
            break;
        case NshHue:
            filter = [CIFilter filterWithName:@"CIHueAdjust"];
            [filter setValue:@(x * M_PI/180) forKey:kCIInputAngleKey];
            break;
        case NshSepia:
            filter = [CIFilter filterWithName:@"CISepiaTone"];
            [filter setValue:@(x) forKey:kCIInputIntensityKey];
            break;
        default: return nil;
    }
    return filter;
}

static void set_chain(NshHostView *view,const NshFilter *ops,size_t count) {
    NSMutableArray *filters = [NSMutableArray array];
    const NshFilter *drop = NULL;
    BOOL srgb = NO;
    for (size_t i=0;i<count;i++) {
        const NshFilter *op = ops+i;
        if (op->kind == NshDropShadow) {
            // NSH draws the widest content shadow, last of equal radii.
            if (!drop || drop->value <= op->value) drop = op;
            continue;
        }
        BOOL isBlur = op->kind == NshBlur;
        CIFilter *filter = isBlur ? foreground_blur(op->value) : color_filter(op);
        if (!filter) continue;
        // Keep adjacent CSS color operations in sRGB, including brightness.
        if (srgb == isBlur) {
            [filters addObject:[CIFilter filterWithName:isBlur ? @"CISRGBToneCurveToLinear" : @"CILinearToSRGBToneCurve"]];
            srgb = !isBlur;
        }
        [filters addObject:filter];
    }
    if (srgb) [filters addObject:[CIFilter filterWithName:@"CISRGBToneCurveToLinear"]];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    view.layer.filters = filters.count ? filters : nil;
    set_content_shadow(view,drop);
    [CATransaction commit];
}
