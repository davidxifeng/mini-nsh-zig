// Use the public AppKit setters through a runtime-checked protocol. Linking
// against NSGlassEffectView directly would exclude older systems and SDKs.
@protocol NshGlass <NSObject>
@property NSInteger style;
@property CGFloat cornerRadius;
@property(copy) NSColor *tintColor;
@property BOOL effectIsInteractive;
@end

@interface NshBackdropHost : NSView
@property(nonatomic,strong) NSView *effect;
@property(nonatomic,strong) CALayer *fill;
@property(nonatomic) NshBackdrop spec;
@property(nonatomic) BOOL glass;
@property(nonatomic) NSUInteger changes;
@end

@implementation NshBackdropHost
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (BOOL)acceptsFirstResponder { return NO; }
@end

static void backdrop_geometry(NshHostView *v) {
    NshBackdropHost *host = v.backdrop;
    NSRect rect = v.bounds;
    CGFloat radius = v.layer.cornerRadius;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!NSEqualRects(host.frame,rect)) {
        host.frame = rect;
        host.fill.frame = rect;
    }
    if (host.layer.cornerRadius != radius) {
        host.layer.cornerRadius = radius;
        host.fill.cornerRadius = radius;
        if (host.glass) ((id<NshGlass>)host.effect).cornerRadius = radius;
    }
    // During layout animations crop a single enlarged glass surface to
    // avoid making AppKit lay out the material on every display tick.
    CGSize size = rect.size;
    if (host.glass && v.animFrameActive) {
        size.width = MAX(size.width,MAX(v.fromFrame.size.width,v.toFrame.size.width));
        size.height = MAX(size.height,MAX(v.fromFrame.size.height,v.toFrame.size.height));
    }
    if (!CGSizeEqualToSize(host.effect.frame.size,size)) [host.effect setFrameSize:size];
    [CATransaction commit];
}

static void set_backdrop(NshHostView *v,NshBackdrop spec) {
    // A text layer draws its glyphs below every subview.
    if (v.tagKind == 1) return;
    NshBackdropHost *host = v.backdrop;
    if (host) {
        NshBackdrop old = host.spec;
        if (!memcmp(&old,&spec,sizeof(spec))) return;
    }
    Class cls = spec.glass ? NSClassFromString(@"NSGlassEffectView") : Nil;
    BOOL glass = cls != Nil;
    if (!host && !glass && spec.blur <= 0) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!glass && spec.blur <= 0) {
        [host.fill removeFromSuperlayer];
        [host removeFromSuperview];
        v.backdrop = nil;
        [CATransaction commit];
        return;
    }
    if (!host) {
        v.backdrop = host = [[NshBackdropHost alloc] initWithFrame:NSZeroRect];
        host.wantsLayer = YES;
        host.layer.masksToBounds = YES;
        host.layer.zPosition = -1024;
        [v addSubview:host positioned:NSWindowBelow relativeTo:nil];
        // The view's background is painted above its material and below
        // its gradients. Keep the app's children and hit order untouched.
        host.fill = [CALayer layer];
        host.fill.zPosition = -1023.875;
        [v.layer addSublayer:host.fill];
        v.layer.backgroundColor = NULL;
    }
    BOOL replace = !host.effect || glass != host.glass;
    if (replace) {
        [host.effect removeFromSuperview];
        if (glass) {
            host.effect = [[cls alloc] initWithFrame:host.bounds];
            ((id<NshGlass>)host.effect).cornerRadius = v.layer.cornerRadius;
        } else {
            // Like NSH, unmasked blur uses the standard popover material.
            NSVisualEffectView *material = [[NSVisualEffectView alloc] initWithFrame:host.bounds];
            material.blendingMode = NSVisualEffectBlendingModeWithinWindow;
            material.material = NSVisualEffectMaterialPopover;
            material.state = NSVisualEffectStateActive;
            host.effect = material;
        }
        host.glass = glass;
        [host addSubview:host.effect];
        host.changes++;
    }
    NshBackdrop old = host.spec;
    if (glass) {
        id<NshGlass> effect = (id<NshGlass>)host.effect;
        if (replace || old.glass != spec.glass) effect.style = spec.glass - 1;
        if (replace || old.has_tint != spec.has_tint || memcmp(old.tint,spec.tint,4)) {
            const uint8_t *t = spec.tint;
            effect.tintColor = spec.has_tint ?
                [NSColor colorWithSRGBRed:t[0]/255. green:t[1]/255. blue:t[2]/255. alpha:t[3]/255.] : nil;
        }
        if ((replace || old.interactive != spec.interactive) &&
            [effect respondsToSelector:@selector(setEffectIsInteractive:)])
            effect.effectIsInteractive = spec.interactive;
    }
    host.spec = spec;
    if (replace) backdrop_geometry(v);
    [CATransaction commit];
}

static double backdrop_test(NshHostView *view,uint8_t field) {
    NshBackdropHost *host = view.backdrop;
    id<NshGlass> glass = host.glass ? (id<NshGlass>)host.effect : nil;
    switch (field) {
        case 42: return [host.effect isKindOfClass:NSVisualEffectView.class];
        case 43: return glass ? glass.style + 1 : 0;
        case 44: return glass.tintColor ? [glass.tintColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent : -1;
        case 45: return [glass respondsToSelector:@selector(effectIsInteractive)] && glass.effectIsInteractive;
        case 46: return host.effect.frame.size.width;
        case 47: return glass ? glass.cornerRadius : host.layer.cornerRadius;
        case 48: return host.changes;
        default: return NAN;
    }
}
