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

// Keep Core Animation's filter on the outer layer. Neither switching
// materials nor installing a clipping layer should recreate the filter.
static NSString *const blend_filters[] = {
    nil, @"multiplyBlendMode", @"screenBlendMode", @"overlayBlendMode", @"darkenBlendMode",
    @"lightenBlendMode", @"colorDodgeBlendMode", @"colorBurnBlendMode", @"hardLightBlendMode",
    @"softLightBlendMode", @"differenceBlendMode", @"exclusionBlendMode", @"hueBlendMode",
    @"saturationBlendMode", @"colorBlendMode", @"luminosityBlendMode", @"plusD", @"plusL"
};
static const NSVisualEffectMaterial materials[] = {
    NSVisualEffectMaterialPopover, // blur fallback
    NSVisualEffectMaterialPopover, NSVisualEffectMaterialTitlebar, NSVisualEffectMaterialSelection,
    NSVisualEffectMaterialMenu, NSVisualEffectMaterialSidebar, NSVisualEffectMaterialHeaderView,
    NSVisualEffectMaterialSheet, NSVisualEffectMaterialWindowBackground, NSVisualEffectMaterialHUDWindow,
    NSVisualEffectMaterialFullScreenUI, NSVisualEffectMaterialToolTip, NSVisualEffectMaterialContentBackground,
    NSVisualEffectMaterialUnderWindowBackground, NSVisualEffectMaterialUnderPageBackground
};
static const NSVisualEffectState states[] = {
    NSVisualEffectStateActive, NSVisualEffectStateInactive, NSVisualEffectStateFollowsWindowActiveState
};

static void set_backdrop(NshHostView *v,NshBackdrop spec) {
    // A text layer draws its glyphs below every subview.
    if (v.tagKind == 1) return;
    NshBackdropHost *host = v.backdrop;
    if (host) {
        NshBackdrop old = host.spec;
        if (!memcmp(&old,&spec,sizeof(spec))) return;
    }
    Class cls = !spec.material && spec.glass ? NSClassFromString(@"NSGlassEffectView") : Nil;
    BOOL glass = cls != Nil;
    BOOL enabled = spec.material || glass || spec.blur > 0;
    if (!host && !enabled) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!enabled) {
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
            host.effect = [[NSVisualEffectView alloc] initWithFrame:host.bounds];
        }
        host.glass = glass;
        [host addSubview:host.effect];
        host.changes++;
    }
    NshBackdrop old = host.spec;
    if (!glass) {
        NSVisualEffectView *effect = (NSVisualEffectView *)host.effect;
        if (replace || old.material != spec.material) effect.material = materials[spec.material];
        if (replace || old.blending != spec.blending) effect.blendingMode = spec.blending ?
            NSVisualEffectBlendingModeBehindWindow : NSVisualEffectBlendingModeWithinWindow;
        if (replace || old.state != spec.state) effect.state = states[spec.state];
    } else {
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
        case 53: {
            if (!host || host.glass) return 0;
            NSVisualEffectMaterial material = ((NSVisualEffectView *)host.effect).material;
            for (size_t i=1; i<sizeof(materials)/sizeof(*materials); i++) if (materials[i] == material) return i;
            return NAN;
        }
        case 54: return host && !host.glass && ((NSVisualEffectView *)host.effect).blendingMode == NSVisualEffectBlendingModeBehindWindow;
        case 55: {
            if (!host || host.glass) return NAN;
            NSVisualEffectState state = ((NSVisualEffectView *)host.effect).state;
            for (size_t i=0; i<sizeof(states)/sizeof(*states); i++) if (states[i] == state) return i;
            return NAN;
        }
        case 56: {
            id filter = view.layer.compositingFilter;
            if (!filter) return 0;
            for (size_t i=1; i<sizeof(blend_filters)/sizeof(*blend_filters); i++)
                if ([filter isEqual:blend_filters[i]]) return i;
            return NAN;
        }
        default: return NAN;
    }
}
