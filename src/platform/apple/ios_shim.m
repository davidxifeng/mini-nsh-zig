#import "ios_shim.h"
#import "apple_text.h"
#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

@class NshIosHostView;

struct NshIosSurface {
    UIWindow* window;
    NshIosHostView* root_view;
    NSMutableDictionary<NSNumber*, NshIosHostView*>* views;
    NSCache<NSString*, UIImage*>* imageCache;
    NSMutableSet<NshIosHostView*>* animatingViews;
    CADisplayLink* displayLink;
    void* userdata;
    NshIosReadyCb on_ready;
    NshIosPressCb on_press;
    NshIosActiveCb on_active;
    NshIosFocusCb on_focus;
    NshIosInputCb on_input;
    NshIosMainFn on_frame;
    NshIosScrollCb on_scroll;
    NshIosResizeCb on_resize;
};

@interface NshIosHostView : UIView <UITextFieldDelegate, UIScrollViewDelegate>
@property (nonatomic, assign) uint32_t nodeId;
@property (nonatomic, assign) uint8_t tagKind;
@property (nonatomic, assign) NshIosSurface* surfacePtr;

@property (nonatomic, assign) CTFrameRef ctFrame;
@property (nonatomic, assign) CGRect contentRect;

@property (nonatomic, assign) BOOL listenPress;
@property (nonatomic, assign) BOOL listenInput;
@property (nonatomic, assign) BOOL listenScroll;
@property (nonatomic, assign) BOOL trackActive;
@property (nonatomic, assign) BOOL trackFocus;
@property (nonatomic, assign) BOOL disabled;
@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) uint32_t maxLength;

@property (nonatomic, strong) UITextField* textField;
@property (nonatomic, assign) BOOL updatingInputFromCore;
@property (nonatomic, strong) UIScrollView* scrollView;
@property (nonatomic, strong) UIImageView* imageView;

@property (nonatomic, assign) BOOL hasInitialFrame;
@property (nonatomic, assign) BOOL animFrameActive;
@property (nonatomic, assign) CFTimeInterval animFrameStart;
@property (nonatomic, assign) CFTimeInterval animFrameDur;
@property (nonatomic, assign) CGRect fromFrame;
@property (nonatomic, assign) CGRect toFrame;

@property (nonatomic, assign) BOOL hasInitialVisual;
@property (nonatomic, assign) BOOL animVisualActive;
@property (nonatomic, assign) CFTimeInterval animVisualStart;
@property (nonatomic, assign) CFTimeInterval animVisualDur;
@property (nonatomic, assign) BOOL hasCurBg;
@property (nonatomic, assign) BOOL hasCurBc;
@property (nonatomic, assign) BOOL toHasBg;
@property (nonatomic, assign) BOOL toHasBc;
@property (nonatomic, assign) float curBgR, curBgG, curBgB, curBgA;
@property (nonatomic, assign) float fromBgR, fromBgG, fromBgB, fromBgA;
@property (nonatomic, assign) float toBgR, toBgG, toBgB, toBgA;
@property (nonatomic, assign) float curBcR, curBcG, curBcB, curBcA;
@property (nonatomic, assign) float fromBcR, fromBcG, fromBcB, fromBcA;
@property (nonatomic, assign) float toBcR, toBcG, toBcB, toBcA;
@property (nonatomic, assign) float curBW, fromBW, toBW;
@property (nonatomic, assign) float curCR, fromCR, toCR;
@property (nonatomic, assign) float curOp, fromOp, toOp;
@end

@implementation NshIosHostView

- (void)dealloc {
    if (_ctFrame != NULL) {
        CFRelease(_ctFrame);
        _ctFrame = NULL;
    }
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    if (self.ctFrame == NULL) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    CGContextSaveGState(ctx);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextTranslateCTM(ctx, self.contentRect.origin.x, self.contentRect.origin.y + self.contentRect.size.height);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CTFrameDraw(self.ctFrame, ctx);
    CGContextRestoreGState(ctx);
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesBegan:touches withEvent:event];
    if (self.disabled) return;
    if (self.listenPress || self.trackActive) {
        self.isPressed = YES;
        if (self.trackActive && self.surfacePtr && self.surfacePtr->on_active) {
            self.surfacePtr->on_active(self.surfacePtr->userdata, self.nodeId, 1);
        }
    }
}

- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesEnded:touches withEvent:event];
    if (self.disabled) {
        self.isPressed = NO;
        return;
    }
    BOOL wasPressed = self.isPressed;
    self.isPressed = NO;
    if (self.trackActive && self.surfacePtr && self.surfacePtr->on_active) {
        self.surfacePtr->on_active(self.surfacePtr->userdata, self.nodeId, 0);
    }
    if (wasPressed && self.listenPress && self.surfacePtr && self.surfacePtr->on_press) {
        UITouch* touch = [touches anyObject];
        CGPoint pt = [touch locationInView:self];
        if (CGRectContainsPoint(self.bounds, pt)) {
            self.surfacePtr->on_press(self.surfacePtr->userdata, self.nodeId);
        }
    }
}

- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesCancelled:touches withEvent:event];
    if (self.isPressed) {
        self.isPressed = NO;
        if (self.trackActive && self.surfacePtr && self.surfacePtr->on_active) {
            self.surfacePtr->on_active(self.surfacePtr->userdata, self.nodeId, 0);
        }
    }
}

- (void)scrollViewDidScroll:(UIScrollView*)scrollView {
    if ((!self.listenScroll && self.tagKind != 6) || !self.surfacePtr || !self.surfacePtr->on_scroll) return;
    self.surfacePtr->on_scroll(
        self.surfacePtr->userdata,
        self.nodeId,
        (float)scrollView.contentOffset.y,
        (float)scrollView.bounds.size.height
    );
}

- (void)textFieldDidBeginEditing:(UITextField*)textField {
    (void)textField;
    if (self.trackFocus && self.surfacePtr && self.surfacePtr->on_focus) {
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, 1);
    }
}

- (void)textFieldDidEndEditing:(UITextField*)textField {
    (void)textField;
    if (self.trackFocus && self.surfacePtr && self.surfacePtr->on_focus) {
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, 0);
    }
}

- (BOOL)textField:(UITextField*)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString*)string {
    if (self.maxLength == 0) return YES;
    NSString* cur = textField.text ?: @"";
    NSUInteger newLen = cur.length - range.length + string.length;
    return newLen <= self.maxLength;
}

- (void)onTextFieldChanged:(UITextField*)tf {
    if (self.updatingInputFromCore) return;
    NSString* str = tf.text ?: @"";
    if (self.maxLength > 0 && str.length > self.maxLength) {
        str = [str substringToIndex:self.maxLength];
        self.updatingInputFromCore = YES;
        tf.text = str;
        self.updatingInputFromCore = NO;
    }
    if (self.listenInput && self.surfacePtr && self.surfacePtr->on_input) {
        const char* utf8 = str.UTF8String;
        self.surfacePtr->on_input(self.surfacePtr->userdata, self.nodeId, utf8, utf8 ? strlen(utf8) : 0);
    }
}

@end

static void apply_ios_frame_immediate(NshIosHostView* v, CGRect rect) {
    v.frame = rect;
    CGFloat w = rect.size.width;
    CGFloat h = rect.size.height;
    if (v.textField != nil) {
        CGFloat padX = 10.0;
        v.textField.frame = CGRectMake(padX, 0.0, MAX(0.0, w - padX * 2.0), h);
    }
    if (v.scrollView != nil) {
        v.scrollView.frame = v.bounds;
    }
    if (v.imageView != nil) {
        v.imageView.frame = v.bounds;
    }
    [v setNeedsDisplay];
}

static void apply_ios_visual_immediate(
    NshIosHostView* v,
    BOOL has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
    BOOL has_border, float bc_r, float bc_g, float bc_b, float bc_a,
    float border_width,
    float corner_radius,
    float opacity
) {
    v.hasCurBg = has_bg;
    v.curBgR = bg_r; v.curBgG = bg_g; v.curBgB = bg_b; v.curBgA = bg_a;
    v.hasCurBc = has_border;
    v.curBcR = bc_r; v.curBcG = bc_g; v.curBcB = bc_b; v.curBcA = bc_a;
    v.curBW = border_width;
    v.curCR = corner_radius;
    v.curOp = opacity;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (has_bg) {
        v.layer.backgroundColor = [UIColor colorWithRed:bg_r green:bg_g blue:bg_b alpha:bg_a].CGColor;
    } else {
        v.layer.backgroundColor = NULL;
    }
    if (has_border && border_width > 0.0f) {
        v.layer.borderColor = [UIColor colorWithRed:bc_r green:bc_g blue:bc_b alpha:bc_a].CGColor;
        v.layer.borderWidth = (CGFloat)border_width;
    } else {
        v.layer.borderWidth = 0.0;
    }
    v.layer.cornerRadius = (CGFloat)corner_radius;
    v.layer.masksToBounds = (corner_radius > 0.0f);
    v.layer.opacity = opacity;
    [CATransaction commit];
}

static float ios_lerpf(float a, float b, float t) {
    return a + (b - a) * t;
}

@interface NshIosAnimTarget : NSObject
@property (nonatomic, assign) NshIosSurface* surface;
@end

@implementation NshIosAnimTarget
- (void)step:(CADisplayLink*)link {
    (void)link;
    NshIosSurface* surface = self.surface;
    if (!surface) return;
    CFTimeInterval now = CACurrentMediaTime();
    NSMutableArray<NshIosHostView*>* finished = nil;

    for (NshIosHostView* v in [surface->animatingViews copy]) {
        if (v.animFrameActive) {
            double raw = (now - v.animFrameStart) / MAX(0.001, v.animFrameDur);
            float t = (float)(raw >= 1.0 ? 1.0 : (1.0 - pow(1.0 - raw, 3.0)));
            CGRect r = CGRectMake(
                ios_lerpf((float)v.fromFrame.origin.x, (float)v.toFrame.origin.x, t),
                ios_lerpf((float)v.fromFrame.origin.y, (float)v.toFrame.origin.y, t),
                ios_lerpf((float)v.fromFrame.size.width, (float)v.toFrame.size.width, t),
                ios_lerpf((float)v.fromFrame.size.height, (float)v.toFrame.size.height, t)
            );
            apply_ios_frame_immediate(v, r);
            if (raw >= 1.0) v.animFrameActive = NO;
        }
        if (v.animVisualActive) {
            double raw = (now - v.animVisualStart) / MAX(0.001, v.animVisualDur);
            float t = (float)(raw >= 1.0 ? 1.0 : (1.0 - pow(1.0 - raw, 3.0)));
            apply_ios_visual_immediate(
                v,
                v.toHasBg || v.hasCurBg,
                ios_lerpf(v.fromBgR, v.toBgR, t),
                ios_lerpf(v.fromBgG, v.toBgG, t),
                ios_lerpf(v.fromBgB, v.toBgB, t),
                ios_lerpf(v.fromBgA, v.toBgA, t),
                v.toHasBc || v.hasCurBc,
                ios_lerpf(v.fromBcR, v.toBcR, t),
                ios_lerpf(v.fromBcG, v.toBcG, t),
                ios_lerpf(v.fromBcB, v.toBcB, t),
                ios_lerpf(v.fromBcA, v.toBcA, t),
                ios_lerpf(v.fromBW, v.toBW, t),
                ios_lerpf(v.fromCR, v.toCR, t),
                ios_lerpf(v.fromOp, v.toOp, t)
            );
            if (raw >= 1.0) {
                v.animVisualActive = NO;
                apply_ios_visual_immediate(
                    v,
                    v.toHasBg, v.toBgR, v.toBgG, v.toBgB, v.toBgA,
                    v.toHasBc, v.toBcR, v.toBcG, v.toBcB, v.toBcA,
                    v.toBW, v.toCR, v.toOp
                );
            }
        }
        if (!v.animFrameActive && !v.animVisualActive) {
            if (!finished) finished = [NSMutableArray array];
            [finished addObject:v];
        }
    }

    if (finished) {
        for (NshIosHostView* v in finished) {
            [surface->animatingViews removeObject:v];
        }
    }
    if (surface->on_frame) {
        NshIosMainFn frame = surface->on_frame;
        surface->on_frame = NULL;
        frame(surface->userdata);
    }
    if (surface->animatingViews.count == 0 && surface->displayLink != nil) {
        surface->displayLink.paused = YES;
    }
}
@end

static NshIosAnimTarget* g_anim_target = nil;

static void ensure_ios_display_link(NshIosSurface* surface, NshIosHostView* v) {
    if (v) [surface->animatingViews addObject:v];
    if (surface->displayLink == nil) {
        g_anim_target = [[NshIosAnimTarget alloc] init];
        g_anim_target.surface = surface;
        surface->displayLink = [CADisplayLink displayLinkWithTarget:g_anim_target selector:@selector(step:)];
        [surface->displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    surface->displayLink.paused = NO;
}

static NshIosSurface* g_pending_surface_cfg = NULL;

@interface NshIosViewController : UIViewController
@property (nonatomic, assign) NshIosSurface* surface;
@end

@implementation NshIosViewController
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!self.surface) return;
    CGRect bounds = self.view.bounds;
    if (self.surface->root_view) {
        self.surface->root_view.frame = bounds;
    }
    if (self.surface->on_resize) {
        self.surface->on_resize(self.surface->userdata, (float)bounds.size.width, (float)bounds.size.height);
    }
}
@end

@interface NshIosAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow* window;
@end

@implementation NshIosAppDelegate
- (BOOL)application:(UIApplication*)application didFinishLaunchingWithOptions:(NSDictionary*)launchOptions {
    (void)application; (void)launchOptions;
    NshIosSurface* s = g_pending_surface_cfg;
    CGRect bounds = [UIScreen mainScreen].bounds;
    UIWindow* window = [[UIWindow alloc] initWithFrame:bounds];

    NshIosViewController* vc = [[NshIosViewController alloc] init];
    vc.surface = s;

    NshIosHostView* root = [[NshIosHostView alloc] initWithFrame:bounds];
    root.backgroundColor = [UIColor systemBackgroundColor];
    root.nodeId = 1;
    root.surfacePtr = s;
    vc.view = root;

    s->window = window;
    s->root_view = root;
    s->views = [[NSMutableDictionary alloc] init];
    s->views[@(1)] = root;
    s->imageCache = [[NSCache alloc] init];
    s->animatingViews = [[NSMutableSet alloc] init];

    window.rootViewController = vc;
    [window makeKeyAndVisible];
    self.window = window;

    if (s->on_ready) {
        s->on_ready(s->userdata, s, (float)bounds.size.width, (float)bounds.size.height);
    }
    return YES;
}
@end

int ios_run_app(
    int argc,
    char** argv,
    void* userdata,
    NshIosReadyCb on_ready,
    NshIosPressCb on_press,
    NshIosActiveCb on_active,
    NshIosFocusCb on_focus,
    NshIosInputCb on_input,
    NshIosScrollCb on_scroll,
    NshIosResizeCb on_resize
) {
    NshIosSurface* s = (NshIosSurface*)calloc(1, sizeof(NshIosSurface));
    s->userdata = userdata;
    s->on_ready = on_ready;
    s->on_press = on_press;
    s->on_active = on_active;
    s->on_focus = on_focus;
    s->on_input = on_input;
    s->on_scroll = on_scroll;
    s->on_resize = on_resize;
    g_pending_surface_cfg = s;
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([NshIosAppDelegate class]));
    }
}

void ios_view_create(NshIosSurface* surface, uint32_t node_id, uint8_t tag) {
    if (!surface || surface->views[@(node_id)] != nil) return;
    NshIosHostView* v = [[NshIosHostView alloc] initWithFrame:CGRectZero];
    v.opaque = NO;
    v.backgroundColor = [UIColor clearColor];
    v.nodeId = node_id;
    v.tagKind = tag;
    v.surfacePtr = surface;

    if (tag == 2) {
        UITextField* tf = [[UITextField alloc] initWithFrame:CGRectZero];
        tf.borderStyle = UITextBorderStyleNone;
        tf.font = [UIFont systemFontOfSize:14.0];
        tf.delegate = v;
        [tf addTarget:v action:@selector(onTextFieldChanged:) forControlEvents:UIControlEventEditingChanged];
        [v addSubview:tf];
        v.textField = tf;
    } else if (tag == 3 || tag == 6) {
        UIScrollView* sv = [[UIScrollView alloc] initWithFrame:CGRectZero];
        sv.delegate = v;
        sv.showsVerticalScrollIndicator = YES;
        sv.showsHorizontalScrollIndicator = NO;
        [v addSubview:sv];
        v.scrollView = sv;
    } else if (tag == 4) {
        UIImageView* iv = [[UIImageView alloc] initWithFrame:CGRectZero];
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.clipsToBounds = YES;
        [v addSubview:iv];
        v.imageView = iv;
    } else if (tag == 5) {
        v.layer.zPosition = 1000.0;
    }

    surface->views[@(node_id)] = v;
}

void ios_view_insert(NshIosSurface* surface, uint32_t parent_id, uint32_t child_id, uint32_t before_id, uint8_t has_before) {
    if (!surface) return;
    NshIosHostView* parent = surface->views[@(parent_id)];
    NshIosHostView* child = surface->views[@(child_id)];
    if (!parent || !child) return;

    if (child.superview != nil) {
        [child removeFromSuperview];
    }

    UIView* targetParent = (child.tagKind == 5)
        ? (UIView*)surface->root_view
        : ((parent.scrollView != nil) ? (UIView*)parent.scrollView : (UIView*)parent);

    if (has_before != 0) {
        NshIosHostView* before_view = surface->views[@(before_id)];
        if (before_view != nil && before_view.superview == targetParent) {
            [targetParent insertSubview:child belowSubview:before_view];
            return;
        }
    }
    [targetParent addSubview:child];
}

void ios_view_remove(NshIosSurface* surface, uint32_t node_id) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (v) {
        [v removeFromSuperview];
    }
}

void ios_view_delete(NshIosSurface* surface, uint32_t node_id) {
    if (!surface || node_id == 1) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (v) {
        [surface->animatingViews removeObject:v];
        [v removeFromSuperview];
        [surface->views removeObjectForKey:@(node_id)];
    }
}

void ios_view_set_frame(NshIosSurface* surface, uint32_t node_id, float x, float y, float w, float h, uint16_t transition_ms) {
    if (!surface || node_id == 1) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v) return;
    CGRect target = CGRectMake((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
    if (transition_ms > 0 && v.hasInitialFrame) {
        v.fromFrame = v.frame;
        v.toFrame = target;
        v.animFrameStart = CACurrentMediaTime();
        v.animFrameDur = (double)transition_ms / 1000.0;
        v.animFrameActive = YES;
        ensure_ios_display_link(surface, v);
        return;
    }
    v.hasInitialFrame = YES;
    v.animFrameActive = NO;
    apply_ios_frame_immediate(v, target);
}

void ios_view_set_visual(
    NshIosSurface* surface,
    uint32_t node_id,
    uint8_t has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
    uint8_t has_border, float bc_r, float bc_g, float bc_b, float bc_a,
    float border_width,
    float corner_radius,
    float opacity,
    uint16_t transition_ms
) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v) return;

    if (transition_ms > 0 && v.hasInitialVisual) {
        v.fromBgR = v.hasCurBg ? v.curBgR : bg_r;
        v.fromBgG = v.hasCurBg ? v.curBgG : bg_g;
        v.fromBgB = v.hasCurBg ? v.curBgB : bg_b;
        v.fromBgA = v.hasCurBg ? v.curBgA : 0.0f;
        v.toHasBg = (has_bg != 0);
        v.toBgR = bg_r; v.toBgG = bg_g; v.toBgB = bg_b; v.toBgA = has_bg ? bg_a : 0.0f;

        v.fromBcR = v.hasCurBc ? v.curBcR : bc_r;
        v.fromBcG = v.hasCurBc ? v.curBcG : bc_g;
        v.fromBcB = v.hasCurBc ? v.curBcB : bc_b;
        v.fromBcA = v.hasCurBc ? v.curBcA : 0.0f;
        v.toHasBc = (has_border != 0);
        v.toBcR = bc_r; v.toBcG = bc_g; v.toBcB = bc_b; v.toBcA = has_border ? bc_a : 0.0f;

        v.fromBW = v.curBW; v.toBW = border_width;
        v.fromCR = v.curCR; v.toCR = corner_radius;
        v.fromOp = v.curOp; v.toOp = opacity;
        v.animVisualStart = CACurrentMediaTime();
        v.animVisualDur = (double)transition_ms / 1000.0;
        v.animVisualActive = YES;
        ensure_ios_display_link(surface, v);
        return;
    }

    v.hasInitialVisual = YES;
    v.animVisualActive = NO;
    apply_ios_visual_immediate(
        v,
        has_bg != 0, bg_r, bg_g, bg_b, bg_a,
        has_border != 0, bc_r, bc_g, bc_b, bc_a,
        border_width, corner_radius, opacity
    );
}

void ios_view_set_image(NshIosSurface* surface, uint32_t node_id, const char* src, size_t len, uint8_t fit) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v || !v.imageView) return;

    NSString* key = (src && len > 0) ? [[NSString alloc] initWithBytes:src length:len encoding:NSUTF8StringEncoding] : @"";
    UIImage* img = nil;
    if (key.length > 0) {
        img = [surface->imageCache objectForKey:key];
        if (!img) {
            if ([key hasPrefix:@"sf:"]) {
                NSString* sym = [key substringFromIndex:3];
                img = [UIImage systemImageNamed:sym];
                v.imageView.tintColor = [UIColor colorWithRed:0.145 green:0.388 blue:0.922 alpha:1.0];
            } else {
                v.imageView.tintColor = nil;
                img = [UIImage imageWithContentsOfFile:key];
            }
            if (img) {
                [surface->imageCache setObject:img forKey:key];
            }
        }
    }
    v.imageView.image = img;
    if (fit == 2) {
        v.imageView.contentMode = UIViewContentModeScaleToFill;
    } else if (fit == 1) {
        v.imageView.contentMode = UIViewContentModeScaleAspectFill;
    } else {
        v.imageView.contentMode = UIViewContentModeScaleAspectFit;
    }
}

void ios_view_set_text(
    NshIosSurface* surface,
    uint32_t node_id,
    void* ct_frame_retained,
    float content_x,
    float content_y,
    float content_w,
    float content_h
) {
    if (!surface) {
        if (ct_frame_retained) CFRelease((CFTypeRef)ct_frame_retained);
        return;
    }
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v) {
        if (ct_frame_retained) CFRelease((CFTypeRef)ct_frame_retained);
        return;
    }
    if (v.ctFrame != NULL) {
        CFRelease(v.ctFrame);
        v.ctFrame = NULL;
    }
    v.ctFrame = (CTFrameRef)ct_frame_retained;
    v.contentRect = CGRectMake(content_x, content_y, content_w, content_h);
    [v setNeedsDisplay];
}

void ios_view_set_events(
    NshIosSurface* surface,
    uint32_t node_id,
    uint8_t listen_press,
    uint8_t listen_input,
    uint8_t listen_scroll,
    uint8_t track_active,
    uint8_t track_focus,
    uint8_t disabled
) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v) return;
    v.listenPress = (listen_press != 0);
    v.listenInput = (listen_input != 0);
    v.listenScroll = (listen_scroll != 0);
    v.trackActive = (track_active != 0);
    v.trackFocus = (track_focus != 0);
    v.disabled = (disabled != 0);
    if (v.textField != nil) {
        v.textField.enabled = (disabled == 0);
    }
}

void ios_view_set_input_value(NshIosSurface* surface, uint32_t node_id, const char* text, size_t len) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    NSString* s = (text && len > 0) ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : @"";
    if (![v.textField.text isEqualToString:s]) {
        v.updatingInputFromCore = YES;
        v.textField.text = s ?: @"";
        v.updatingInputFromCore = NO;
    }
}

void ios_view_set_input_placeholder(NshIosSurface* surface, uint32_t node_id, const char* text, size_t len) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    NSString* s = (text && len > 0) ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : @"";
    v.textField.placeholder = s ?: @"";
}

void ios_view_set_input_max_length(NshIosSurface* surface, uint32_t node_id, uint32_t max_length) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v) return;
    v.maxLength = max_length;
}

void ios_view_set_input_style(NshIosSurface* surface, uint32_t node_id, float r, float g, float b, float a, float font_size) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    v.textField.textColor = [UIColor colorWithRed:r green:g blue:b alpha:a];
    if (font_size > 0.0f) {
        v.textField.font = [UIFont systemFontOfSize:(CGFloat)font_size];
    }
}

void ios_view_set_scroll_offset(NshIosSurface* surface, uint32_t node_id, float y) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    [v.scrollView setContentOffset:CGPointMake(0, y) animated:NO];
}

void ios_view_set_scroll_content_size(NshIosSurface* surface, uint32_t node_id, float width, float height) {
    if (!surface) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v || !v.scrollView) return;
    v.scrollView.contentSize = CGSizeMake(MAX(v.bounds.size.width, (CGFloat)width), MAX(v.bounds.size.height, (CGFloat)height));
}

void ios_view_set_hidden(NshIosSurface* surface, uint32_t node_id, uint8_t hidden) {
    if (!surface || node_id == 1) return;
    NshIosHostView* v = surface->views[@(node_id)];
    if (!v) return;
    v.hidden = (hidden != 0);
}

void ios_request_frame(NshIosSurface* surface, NshIosMainFn callback) {
    surface->on_frame = callback;
    ensure_ios_display_link(surface, nil);
}

void ios_dispatch_main(NshIosMainFn fn, void* ctx) {
    dispatch_async_f(dispatch_get_main_queue(), ctx, fn);
}
