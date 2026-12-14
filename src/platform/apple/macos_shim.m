#import "macos_shim.h"
#import "apple_text.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <Network/Network.h>
#import "gpu.h"
#import "component.h"
#import <objc/runtime.h>

@class NshMountedComponent, NshDropOffer, NshDropSession;
static NSDictionary<NSString *, Class> *componentClasses;
#import <CoreText/CoreText.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@class NshBorderLayer, NshShadows, NshMouseTracker, NshSelection, NshOutlineLayer, NshHostView, NshRichView, NshEditor;
@interface NshSlider : NSObject {
@public
    NshSliderSpec spec;
    NshSliderDrag drag;
}
@property (nonatomic, weak) NshHostView *root, *rail, *fill, *low, *high;
- (void)pointer:(NSEvent*)event phase:(uint8_t)phase;
- (void)send:(NshSliderInput)input;
- (BOOL)key:(uint8_t)key thumb:(NshHostView*)thumb;
@end

@interface NshContentLayerDelegate : NSObject <CALayerDelegate>
@property(nonatomic) NshDecoration decoration;
@property (nonatomic, weak) NshHostView* hostView;
@end

@class NshPin;
@interface NshScrollContainerView : NSView {
@public
    NSMutableArray<NshPin *> *pins;
    NshZoom zoom;
    BOOL horizontal;
    uint8_t phaseMask, wheel;
    NshScrollConfig config;
    NshScrollPolicy policy;
    NshWheelTrack motion;
    NSData *snapPoints;
    float travel, speed;
    double movedAt, inputTime;
    NshPull pull;
    float drivenOffset, pinchRaw, recoverFrom;
    NSPoint pinchPoint;
    double recoverStart;
    CAShapeLayer *spinner;
}
@property (nonatomic, weak) NshHostView* scrollOwner;
@end

@interface NshVisualMotion : NSObject {
@public
    NshTransitionTrack track;
}
@end
@implementation NshVisualMotion
@end

@class NshWindowPress;
@class NshGradientLayer, NshBackdropHost;
@interface NshHostView : NSView <NSTextFieldDelegate, NSTextViewDelegate>
@property (nonatomic, assign) uint32_t nodeId;
@property (nonatomic, assign) uint8_t tagKind;
@property (nonatomic, weak) NSView *returnFocus;
@property (nonatomic, weak) NshHostView *popupOwner;
@property (nonatomic, assign) NSRect hitOverflow;
@property (nonatomic, assign) uint8_t pointerEvents, overflowMode, userSelect;
@property (nonatomic, assign) BOOL selectableArea, listenSelection;
@property (nonatomic, weak) NshHostView *activeDialog; // only set on a window root
@property (nonatomic, assign) NshMacSurface* surfacePtr;

@property (nonatomic, assign) CFTypeRef ctFrame;
@property (nonatomic, strong) NshRichView *richView;
@property (nonatomic, copy) NSDictionary *codeSyntax;
@property (nonatomic, strong) NshEditor *editor;
@property (nonatomic, assign) CGRect contentRect;
@property (nonatomic, strong) CALayer* contentLayer;
@property (nonatomic, strong) NshContentLayerDelegate* contentLayerDelegate;
@property (nonatomic, strong) CALayer* imageLayer;
@property (nonatomic, strong) NSView *gpuContent;
@property (nonatomic) BOOL gpuEffect;
@property (nonatomic, assign) uint32_t shaderResultToken;
@property (nonatomic, strong) NshMountedComponent *component;
@property (nonatomic, assign) BOOL gpuListens, gpuRenderer;
@property (nonatomic, strong) NshContentLayerDelegate* imageLayerDelegate;

@property (nonatomic, assign) BOOL listenPress;
@property (nonatomic) NSEdgeInsets hitSlop;
@property (nonatomic, assign) uint8_t listenMouse;
@property (nonatomic, assign) BOOL listenWheel;
@property (nonatomic, assign) BOOL listenTouch, listenHint, listenContext;
@property (nonatomic, assign) uint8_t splitterAxis;
@property (nonatomic, assign) BOOL listenDrop;
@property (nonatomic, weak) NshHostView *dragTarget;
@property (nonatomic, strong) NshDropOffer *dragOffer;
@property (nonatomic, strong) NSData *gestures, *transformSpec;
@property (nonatomic, assign) uint16_t inputFlags;
@property (nonatomic, assign) uint8_t keyEvents, keyCapture;
@property (nonatomic, strong) NSData *capturedStrokes;
@property (nonatomic, strong) NSNumber *pasteMaxSize;
@property (nonatomic, assign) BOOL listenInput;
@property (nonatomic, assign) BOOL listenSubmit;
@property (nonatomic, assign) BOOL keepFocus;
@property (nonatomic, assign) BOOL autoFocus;
@property (nonatomic, assign) BOOL needsModalFocus;
- (BOOL)isSliderThumb;
@property (nonatomic, assign) BOOL listenScroll;
@property (nonatomic, assign) BOOL trackHover;
@property (nonatomic, assign) BOOL trackActive, listenTap, listenLong;
@property (nonatomic, assign) float longDelay;
@property (nonatomic, assign) BOOL trackFocus, inputFocused;
@property (nonatomic, assign) BOOL disabled;
@property (nonatomic, assign) uint8_t choice, windowParts, axRole, blendMode;
@property (nonatomic) NshAccessibility access;
@property (nonatomic,strong) NshOutlineLayer *outlineLayer;
@property (nonatomic,strong) NshBorderLayer *borderLayer;
@property (nonatomic,strong) CAShapeLayer *insetMask;
@property (nonatomic,strong) CAGradientLayer *gradientMask;
@property (nonatomic,strong) NshShadows *shadows;
@property (nonatomic,strong) NshBackdropHost *backdrop;
@property (nonatomic,strong) NSMutableArray<NshGradientLayer *> *gradients;
@property (nonatomic,copy) NSString *axText;
@property (nonatomic,copy) NSString *attachmentText;
@property (nonatomic,copy) NSArray<NSDictionary *> *axActions;
@property (nonatomic,copy) NSDictionary *axValue;
@property (nonatomic) CGFloat dragStripHeight;
@property (nonatomic,strong) NshWindowPress *windowPress;
@property (nonatomic, assign) NshChoiceLinks links;
@property (nonatomic, assign) BOOL sliderRail;
@property (nonatomic, strong) NshSlider *slider;
@property (nonatomic, weak) NshSlider *sliderPart;
@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) uint8_t pressMods;
@property (nonatomic, assign) uint32_t pressClicks;
@property (nonatomic, assign) uint32_t maxLength;
@property (nonatomic, strong) NSTrackingArea* trackingArea;
@property (nonatomic, strong) NSTextField* textField;
@property (nonatomic, strong) NSTextView *inputArea;
@property (nonatomic, assign) BOOL updatingInputFromCore;
@property (nonatomic, strong) NshScrollContainerView* scrollContainer;
@property (nonatomic, strong) CALayer* scrollbarLayer;
@property (nonatomic, assign) CGSize scrollContentSize;
@property (nonatomic, assign) CGFloat scrollOffsetY;
@property (nonatomic, assign) BOOL scrollBoundsCommitted;
@property (nonatomic, assign) BOOL scrollDirtyReport;
@property (nonatomic, assign) CFTimeInterval lastScrollEventTime;
@property (nonatomic, assign) CGFloat lastReportedOffsetY;
@property (nonatomic, assign) CGFloat lastReportedViewportH;
@property (nonatomic, strong) NSImage* imageObj;
@property (nonatomic, assign) uint8_t styleCursor;
@property (nonatomic, assign) BOOL styleHidden, mountHidden;
@property (nonatomic, assign) uint8_t imageFit;
@property (nonatomic) NshObjectPosition imagePosition;
@property (nonatomic, strong) CALayer *imagePicture;

@property (nonatomic, assign) BOOL hasInitialFrame;
@property (nonatomic, assign) BOOL animFrameActive;
@property (nonatomic, assign) CFTimeInterval animFrameStart;
@property (nonatomic, assign) CFTimeInterval animFrameDur;
@property (nonatomic, assign) NSRect fromFrame;
@property (nonatomic, assign) NSRect toFrame;

@property (nonatomic, assign) BOOL hasInitialVisual;
@property (nonatomic, strong) NshVisualMotion *motion;
@property (nonatomic, assign) NshPaint paint;
@end

@interface NshHeldPress : NSObject
@property (nonatomic,weak) NshHostView *source, *tap;
@property (nonatomic,assign) BOOL fired;
@end
@implementation NshHeldPress
@end

@class NshPerfPanel, NshGpuDriver, NshGpuMount, NshWindowDelegate, NshShell, NshMenus;
static void shell_press_close(NshShell *shell, NSString *reason);
static NSString *window_close_reason(NSWindow *window);
static void ensure_display_link_running(NshMacSurface* surface);
static void fit_image(NshHostView *v);
void macos_gpu_revisit(NshMacSurface* surface);
typedef struct {
    uint32_t root,target,listener,binding;
    NSPoint last;
    float start,amount;
    bool zoom;
} NshTransformState;

struct NshMacSurface {
    NshTransformState pinchState,rotationState;
    uint32_t panHit;
    BOOL panStarted;
    NSPoint panPoint;
    double panTime;
    NshWindowDelegate* delegate;
    NshDropSession *drops;
    uint64_t projectID;
    NshPerfPanel *perf;
    uint8_t perfMode;
    uint64_t traceId;
    CFTimeInterval traceMounted;
    unsigned tracePending;
    BOOL offscreen;
    NshMacMainFn childClose, beforeTermination;
    void *terminationContext;
    BOOL childVisible;
    BOOL presented;
    BOOL activate;
    CGFloat barHeight;
    uint32_t gestureCount;
    uint32_t touchListeners, mouseListeners, wheelListeners, popupCount;
    NshWheelLatch wheelLatch;
    __weak NshHostView *wheelRoot;
    BOOL wheelDragging;
    NshMouseTracker *mouse;
    NshHeldPress *held;
    NshTouchEvent touch;
    NSWindow* window; // Owned windows only. Embedded roots borrow root_view.window.
    BOOL embedded;
    // Main-thread only. An embedding host may run a nested loop or stop
    // in response to a frame change while a batch or display tick is live.
    BOOL applying;
    NshMacMainFn deferredDrain, deferredStop;
    void *stopContext;
    NshSelection *selection;
    NshHostView* root_view;
    __weak NshHostView *eventRoot;
    __weak NshHostView *pointerRoot;
    NSPoint lastPointer;
    __weak NshShell *shell;
    __weak NshMenus *menus;
    __weak NSView* errorOverlay;
    NSMutableDictionary<NSNumber*, NshHostView*>* views;
    NSCache<NSString*, NSImage*>* imageCache;
    NSMutableDictionary<NSValue*, NshGpuDriver*> *gpuDrivers;
    NSMutableDictionary<NSNumber*, NshGpuMount*> *gpuViews;
    NSDictionary<NSString *, Class> *componentRegistry;
    NSMutableArray<dispatch_block_t> *componentQueue;
    NSMutableDictionary<NSNumber*, CALayer*> *exits;
    NSMutableSet<NshHostView*>* animatingViews;
    uint64_t visualTestNs;
    uint32_t testInputFocus;
    NSMutableDictionary<NSNumber *,NshPin *> *pins;
    NSMutableSet<NshPin *> *animatedPins;
    NSMutableSet<NshHostView*>* activeScrollViews;
    NSMutableSet<NshEditor*> *dirtyEditors;
    NSMutableSet<NshHostView*> *dirtyInputs;
    NSScrollView *preparedInput;
    NSMutableSet<NshRichView*> *dirtyCode;
    CVDisplayLinkRef displayLink;
    CADisplayLink *windowLink;
    float graphRate, preferredRate;
    BOOL gpuPending;
    BOOL displayLinkRunning;
    BOOL playing, disconnected;
    void* userdata;
    id keyMonitor;
    uint32_t keyObservers;
    uint8_t accessibility, modality;
    NshMacDisplaysCb on_displays;
    NshMacPreferencesCb on_preferences;
    NshMacAccessibilityCb on_accessibility;
    NshMacKeyCb on_key;
    NshMacPressCb on_press;
    NshMacHoverCb on_hover;
    NshMacFocusCb on_focus;
    NshMacInputCb on_input;
    NshMacMainFn on_frame;
    NshMacScrollCb on_scroll;
    NshMacResizeCb on_resize;
};

@interface NshWindowDelegate : NSObject <NSWindowDelegate>
@property (nonatomic, strong) nw_path_monitor_t routeMonitor;
@property (nonatomic, assign) NshMacSurface* surface;
@end

static BOOL is_dialog(NSView *view) {
    if (![view isKindOfClass:NshHostView.class]) return NO;
    uint8_t tag = ((NshHostView *)view).tagKind;
    return tag == 8 || tag == 9;
}

static NshHostView *key_root(NshMacSurface *surface, NSWindow *window) {
    if (!surface || !window) return nil;
    if (surface->embedded) return surface->root_view.window == window ? surface->root_view : nil;
    NshHostView *root = (NshHostView *)window.contentView;
    return [root isKindOfClass:NshHostView.class] && root.surfacePtr == surface ? root : nil;
}

#include "modal_focus.inc"
#include "editor_syntax.inc"
static BOOL test_area_selection(NshHostView *host, uint32_t offset, NSString *expected);
static NshHostView *selection_area(NshHostView *text);
#include "rich_text.inc"
static uint8_t modifier_bits(NSEventModifierFlags flags);

static NshPress press_at(NshHostView *view, NshHostView *root, NSPoint page, uint8_t kind) {
    NSPoint local = [view convertPoint:page fromView:root];
    return (NshPress){view.nodeId,local.x,local.y,page.x,page.y,view.pressClicks,view.pressMods,kind};
}

static void press_begin(NshHostView *view, NSEvent *event) {
    view.pressMods = modifier_bits(event.modifierFlags);
    view.pressClicks = (uint32_t)MAX(event.clickCount,1);
}

static void send_press(NshHostView *view, NSEvent *event, uint8_t kind) {
    NshMacSurface *s = view.surfacePtr;
    if (!s || !s->on_press) return;
    NshHostView *root = key_root(s,view.window);
    if (!root) return;
    NSPoint page = event ? [root convertPoint:event.locationInWindow fromView:nil] : s->lastPointer;
    NshPress press = press_at(view,root,page,kind);
    s->on_press(s->userdata,&press);
}

// A long-only child borrows its nearest tap ancestor for ordinary clicks.
// Only an actual hold candidate needs state or a delayed main-queue block.
static NshHostView *tap_owner(NshHostView *source) {
    if (!source.listenLong || source.listenTap) return source;
    for (NSView *v=source.superview; v; v=v.superview) {
        if (![v isKindOfClass:NshHostView.class]) continue;
        NshHostView *parent = (NshHostView *)v;
        if (parent.listenTap && !parent.disabled) return parent;
    }
    return source;
}

static void cancel_hold(NshMacSurface *s, NshHostView *subtree) {
    NshHeldPress *held = s->held;
    if (!held || (subtree && ![held.source isDescendantOf:subtree])) return;
    s->held = nil;
    if (held.source.isPressed) {
        held.source.isPressed = NO;
        if (held.tap.trackActive) send_press(held.tap,nil,NshUp);
    }
}

static void begin_hold(NshHostView *source, NshHostView *tap) {
    NshHeldPress *held = [NshHeldPress new];
    source.surfacePtr->held = held;
    held.source = source;
    held.tap = tap;
    __weak NshHeldPress *pending = held;
    int64_t delay = (int64_t)(MIN(source.longDelay,UINT32_MAX) * (double)NSEC_PER_MSEC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,delay),dispatch_get_main_queue(),^{
        NshHeldPress *live = pending;
        NshHostView *v = live.source;
        if (!v.isPressed || !v.window || v.disabled || !v.listenLong || !v.surfacePtr || v.surfacePtr->held != live) return;
        live.fired = YES;
        send_press(v,nil,NshHold);
    });
}

static void send_input_event(NshHostView *, uint8_t, NSDictionary *);
// Only views with an explicit editing color own a palette.
@interface NshEditPalette : NSObject
@property(nonatomic,strong) NSColor *selection,*caret,*placeholder;
@end
@implementation NshEditPalette
@end
static char paletteKey;
static NshEditPalette *palette(NshHostView *v) {
    return objc_getAssociatedObject(v,&paletteKey);
}
#include "selection.inc"
static CGFloat cornerRadiusForSize(CGFloat radius, NSSize size);
#include "shadows.inc"
static void flush_input_layouts(NshMacSurface *s);
static BOOL test_input(NshHostView *host, NSDictionary *cmd);
static void commit_input_composition(NshHostView *host);
static void insert_input_text(NshHostView *host, NSString *text);
static void set_text_corrections(NSTextView *, BOOL);
#include "editor.inc"
static BOOL pinch_zoom(NshHostView *,float,NSPoint,BOOL);
static NshHostView *test_root(NshMacSurface *,uint32_t);
#include "gestures.inc"
#include "touch.inc"
#include "pasteboard.inc"
#include "file_types.inc"
#include "file_drop.inc"

// NSH measures from the upper left of the primary display in points.
static NSDictionary *screenBounds(NSRect r, CGFloat primaryHeight) {
    return @{@"origin": @{@"x": @(NSMinX(r)), @"y": @(primaryHeight - NSMaxY(r))},
             @"size": @{@"width": @(NSWidth(r)), @"height": @(NSHeight(r))}};
}

static NSString *screenIdentifier(NSScreen *screen) {
    NSNumber *number = screen.deviceDescription[@"NSScreenNumber"];
    if (!number) return @"0000000000000000";
    CGDirectDisplayID display = number.unsignedIntValue;
    uint32_t serial = CGDisplaySerialNumber(display);
    char name[64];
    snprintf(name, sizeof(name), "%x:%x:%s%x", CGDisplayVendorNumber(display), CGDisplayModelNumber(display),
             serial ? "" : "unit", serial ? serial : CGDisplayUnitNumber(display));
    uint64_t hash = UINT64_C(0xcbf29ce484222325);
    for (const char *p = name; *p; ++p) hash = (hash ^ (uint8_t)*p) * UINT64_C(0x100000001b3);
    return [NSString stringWithFormat:@"%016llx", (unsigned long long)hash];
}

static void reportDisplays(NshMacSurface *surface, BOOL initial) {
    if (!surface || !surface->on_displays) return;
    NSArray<NSScreen *> *screens = NSScreen.screens;
    CGFloat height = NSHeight(screens.firstObject.frame);
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:screens.count];
    for (NSScreen *screen in screens) {
        NSRect bounds = screen.frame;
        NSArray *cutouts = @[];
        NSInteger rate = 0;
        if (@available(macOS 12.0, *)) {
            rate = screen.maximumFramesPerSecond;
            NSRect left = screen.auxiliaryTopLeftArea, right = screen.auxiliaryTopRightArea;
            CGFloat top = screen.safeAreaInsets.top;
            CGFloat gap = NSWidth(bounds) - NSWidth(left) - NSWidth(right);
            if (!NSIsEmptyRect(left) && !NSIsEmptyRect(right) && top > 0 && gap > 0) {
                NSRect notch = NSMakeRect(NSMinX(bounds) + NSWidth(left), NSMaxY(bounds) - top, gap, top);
                cutouts = @[screenBounds(notch, height)];
            }
        }
        [items addObject:@{@"id": screenIdentifier(screen), @"name": screen.localizedName,
            @"bounds": screenBounds(bounds, height), @"visibleBounds": screenBounds(screen.visibleFrame, height),
            @"primary": @(NSEqualPoints(bounds.origin, NSZeroPoint)), @"scaleFactor": @(screen.backingScaleFactor),
            @"refreshRate": rate > 0 ? @(rate) : NSNull.null, @"cutouts": cutouts}];
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:items options:NSJSONWritingSortedKeys error:nil];
    if (json) surface->on_displays(surface->userdata, json.bytes, json.length, initial);
}

void macos_observe_displays(NshMacSurface *surface, NshMacDisplaysCb handler) {
    surface->on_displays = handler;
    if (!surface->offscreen) {
        [NSNotificationCenter.defaultCenter addObserver:surface->delegate selector:@selector(displaysChanged:)
            name:NSApplicationDidChangeScreenParametersNotification object:nil];
    }
    reportDisplays(surface, YES);
}

static char voiceOverContext, appearanceContext;
static uint8_t accessibilityFlags(void) {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    return (workspace.accessibilityDisplayShouldReduceMotion ? 1 : 0) |
           (workspace.isVoiceOverEnabled ? 2 : 0);
}

// Finish the active pass before destroying its backing tables. Keep the
// queue's existing single wakeup if a nested run loop consumed the dispatch.
void macos_embed_stop(NshMacSurface *s, NshMacMainFn stop, void *context) {
    if (!s->applying) return stop(context);
    s->deferredStop = stop;
    s->stopContext = context;
}

static void finish_embedded_pass(NshMacSurface *s) {
    s->applying = NO;
    if (s->deferredStop) {
        s->deferredStop(s->stopContext);
        return; // s has been freed
    }
    if (s->deferredDrain) {
        NshMacMainFn drain = s->deferredDrain;
        s->deferredDrain = NULL;
        macos_dispatch_main(s,drain);
    }
}

static void step_surface_animations(NshMacSurface *, CFTimeInterval, double);
static void surface_tick(NshMacSurface *s, CFTimeInterval time, double period) {
    if (!s || s->applying) return;
    if (!s->embedded) return step_surface_animations(s,time,period);
    s->applying = YES;
    step_surface_animations(s,time,period);
    finish_embedded_pass(s);
}
extern void nsh_macos_backing_scale(void *, float);
@implementation NshWindowDelegate
- (void)displayTick:(CADisplayLink *)link API_AVAILABLE(macos(14.0)) {
    surface_tick(self.surface, link.timestamp, link.targetTimestamp - link.timestamp);
}
- (void)windowDidBecomeKey:(NSNotification *)note { if (self.surface) modal_focus(self.surface->root_view, NO, YES); }
- (void)windowDidResignKey:(NSNotification *)note {
    if (!self.surface) return;
    leave_mouse(self.surface, self.surface->root_view);
    cancel_touch(self.surface, self.surface->root_view);
}
- (void)displaysChanged:(NSNotification*)notification {
    dispatch_async(dispatch_get_main_queue(), ^{ reportDisplays(self.surface, NO); });
}
- (void)localeChanged:(NSNotification*)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        NshMacSurface *surface = self.surface;
        if (!surface || !surface->on_preferences) return;
        const char *identifier = NSLocale.currentLocale.localeIdentifier.UTF8String;
        if (identifier) surface->on_preferences(surface->userdata, 0, identifier, strlen(identifier));
    });
}
- (void)accessibilityChanged:(NSNotification*)notification {
    // KVO can arrive on another thread. Only look up the surface on main.
    dispatch_async(dispatch_get_main_queue(), ^{
        NshMacSurface *surface = self.surface;
        if (!surface || !surface->on_accessibility) return;
        uint8_t flags = accessibilityFlags();
        if (flags == surface->accessibility) return;
        surface->accessibility = flags;
        surface->on_accessibility(surface->userdata, flags);
    });
}
- (void)observeValueForKeyPath:(NSString*)path ofObject:(id)object
                       change:(NSDictionary*)change context:(void*)context {
    if (context == &appearanceContext) {
        // Observe the application's inherited appearance, not a window whose
        // explicit override may hide system changes.
        dispatch_async(dispatch_get_main_queue(), ^{
            NshMacSurface *surface = self.surface;
            if (!surface || !surface->on_preferences) return;
            NSString *name = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:
                @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
            surface->on_preferences(surface->userdata, [name isEqual:NSAppearanceNameDarkAqua], NULL, 0);
        });
    } else if (context == &voiceOverContext) [self accessibilityChanged:nil];
    else [super observeValueForKeyPath:path ofObject:object change:change context:context];
}

- (void)windowDidChangeOcclusionState:(NSNotification*)note { macos_gpu_revisit(self.surface); }
- (void)windowDidChangeBackingProperties:(NSNotification*)note {
    if (!self.surface) return;
    macos_gpu_revisit(self.surface);
    nsh_macos_backing_scale(self.surface->userdata, macos_surface_scale(self.surface));
}
- (void)windowDidResize:(NSNotification*)notification {
    (void)notification;
    if (!self.surface) return;
    NSRect bounds = self.surface->window.contentView.bounds;
    if (self.surface->on_resize) {
        self.surface->on_resize(self.surface->userdata, (float)bounds.size.width, (float)bounds.size.height);
    }
}
static void stop_app_loop_cleanly(void) {
    [NSApp stop:nil];
    NSEvent* ev = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                      location:NSZeroPoint
                                 modifierFlags:0
                                     timestamp:0
                                  windowNumber:0
                                       context:nil
                                       subtype:0
                                         data1:0
                                         data2:0];
    [NSApp postEvent:ev atStart:YES];
}

- (BOOL)windowShouldClose:(NSWindow*)sender {
    (void)sender;
    if (self.surface && self.surface->childClose) {
        self.surface->childVisible = NO;
        [sender orderOut:nil];
        self.surface->childClose(self.surface->userdata);
        return NO;
    }
    if (self.surface && self.surface->shell) {
        shell_press_close(self.surface->shell,window_close_reason(sender));
        return NO;
    }
    stop_app_loop_cleanly();
    return YES;
}
@end

@implementation NshContentLayerDelegate
- (id<CAAction>)actionForLayer:(CALayer*)layer forKey:(NSString*)event {
    (void)layer;
    (void)event;
    return (id)[NSNull null];
}

- (void)drawLayer:(CALayer*)layer inContext:(CGContextRef)ctx {
    NshHostView* v = self.hostView;
    if (!v || v.ctFrame == NULL || !ctx) return;

    CGContextSaveGState(ctx);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    if (layer.contentsAreFlipped) {
        CGContextTranslateCTM(ctx, 0.0, layer.bounds.size.height);
        CGContextScaleCTM(ctx, 1.0, -1.0);
    }
    apple_text_draw(v.ctFrame, ctx);
    if (_decoration.lines > NshLineNone) apple_text_decorate(v.ctFrame,ctx,&_decoration);
    CGContextRestoreGState(ctx);
}
@end

#include "sticky.inc"

@implementation NshScrollContainerView
- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }

- (NSView*)hitTest:(NSPoint)point {
    if (self.isHidden || !NSPointInRect(point, self.frame)) return nil;
    if ((horizontal && !pins.count) || zoom.max > zoom.min) return [super hitTest:point];
    CGFloat offsetY = self.scrollOwner ? self.scrollOwner.scrollOffsetY : self.bounds.origin.y;
    NSPoint local = NSMakePoint(
        point.x - self.frame.origin.x + self.bounds.origin.x,
        point.y - self.frame.origin.y + offsetY - pull.visible
    );
    // Layer zPosition does not change AppKit's hit-test order.
    for (NshPin *pin in pins) {
        if (pin->range.stacked) continue;
        NSView *cell = pin.cell;
        NSView *parent = cell.superview;
        if (!parent || cell.hiddenOrHasHiddenAncestor) continue;
        NSPoint pointInParent = parent == self ? local : [parent convertPoint:local fromView:self];
        if (parent != self && !NSPointInRect(pointInParent,parent.bounds)) continue;
        NSView *hit = [cell hitTest:pointInParent];
        if (hit) return hit;
    }
    NSArray<NSView*>* subs = self.subviews;
    for (NSInteger i = (NSInteger)subs.count - 1; i >= 0; i--) {
        NSView* sub = subs[(NSUInteger)i];
        if (sub.isHidden) continue;
        NSView* hit = [sub hitTest:local];
        if (hit != nil) return hit;
    }
    return self;
}
@end

static void ensure_display_link_running(NshMacSurface* surface);
static void apply_scroll_offset_fast(NshMacSurface* surface, NshHostView* v, CGFloat nextY);
static BOOL zoom_gesture(NshHostView *v,float factor,float x,float y);
static BOOL pinch_zoom(NshHostView *v,float factor,NSPoint at,BOOL ended);
#include "wheel.inc"

static uint8_t shortcutKey(NSEvent *event);
extern uint32_t nsh_choice_key(const NshChoiceLinks *, uint32_t, uint8_t, uint8_t);

extern void nsh_macos_splitter(void *, uint32_t, uint8_t);

static NSDictionary *alert_json(const uint8_t *bytes, size_t len);
#include "paste.inc"
#include "input_field.inc"
#include "accessibility.inc"

int64_t macos_test_paste_limit(NshMacSurface *s,uint32_t node) {
    if (!s->offscreen) return -1;
    NSNumber *number=s->views[@(node)].pasteMaxSize;
    return number ? number.longLongValue : -1;
}

void macos_input_options(NshMacSurface *s,uint32_t node,uint8_t flags,uint32_t start,uint32_t end) {
    NshHostView *host=s->views[@(node)];
    NSTextField *field=host.textField;
    if (!field) return;
    BOOL secure=(flags & InputMasked)!=0;
    NshInputCell *cell=(NshInputCell *)field.cell;
    BOOL focused=NO;
    if ([field isKindOfClass:NSSecureTextField.class]!=secure) {
        // Only a change of security mode needs a new field. Never substitute
        // our general-purpose field editor into an NSSecureTextField.
        NSText *editor=field.currentEditor;
        focused=editor && !s->offscreen && field.window.isKeyWindow;
        NSString *text=[(editor.string ?: field.stringValue) copy];
        if (editor) [field abortEditing];
        NSTextField *replacement=secure ? [[NshSecureField alloc] initWithFrame:field.frame] :
                                          [[NshInputField alloc] initWithFrame:field.frame];
        replacement.font=field.font;
        replacement.textColor=field.textColor;
        replacement.autoresizingMask=field.autoresizingMask;
        replacement.bordered=NO;
        replacement.drawsBackground=NO;
        replacement.focusRingType=NSFocusRingTypeNone;
        replacement.hidden=field.hidden;
        replacement.enabled=field.enabled;
        replacement.editable=field.editable;
        replacement.selectable=field.selectable;
        replacement.stringValue=text;
        replacement.placeholderAttributedString=field.placeholderAttributedString;
        if (!replacement.placeholderAttributedString) replacement.placeholderString=field.placeholderString;
        replacement.accessibilityLabel=field.accessibilityLabel;
        replacement.accessibilityHelp=field.accessibilityHelp;
        replacement.delegate=host;
        ((NshInputField *)replacement).invalid=((NshInputField *)field).invalid;
        [(NshInputCell *)replacement.cell setPadding:cell.padding];
        field.delegate=nil;
        [host replaceSubview:field with:replacement];
        host.textField=field=replacement;
        cell=(NshInputCell *)field.cell;
    }
    cell.options=flags;
    cell.requested=NSMakeRange(MIN(start,end),MAX(start,end)-MIN(start,end));
    if (focused && field.enabled) [field.window makeFirstResponder:field];
    apply_input_range(host,s->offscreen ? field_editor(host) : (host.inputArea ?: (NSTextView *)field.currentEditor),NO);
}

#include "../../core/cursor.h"
#include "cursor.inc"

@implementation NshHostView
- (NSArray *)accessibilityChildren {
    if (self.access.hidden) return @[];
    NSArray *children = [super accessibilityChildren];
    if (!children.count || !ax_folds(self)) return children;
    NSMutableArray *controls = [NSMutableArray array];
    ax_controls(children,controls);
    return controls;
}
- (NSString *)accessibilityLabel {
    NSString *explicit = [super accessibilityLabel];
    if (explicit.length) return explicit;
    if (self.axText.length) return self.axText;
    if (!self.listenPress && self.axRole != NshAxHeader && !ax_folds(self)) return nil;
    NSMutableArray *parts = [NSMutableArray array];
    ax_collect_text(self,parts);
    return [parts componentsJoinedByString:@" "];
}
- (BOOL)splitterAction:(uint8_t)action {
    if (self.disabled || !self.surfacePtr || !self.splitterAxis) return NO;
    nsh_macos_splitter(self.surfacePtr->userdata, self.nodeId, action);
    return YES;
}
- (BOOL)isSliderThumb {
    NshSlider *s = self.sliderPart;
    return s && (self == s.high || (self == s.low && (s->spec.flags & 1)));
}
- (BOOL)accessibilityPerformIncrement {
    if (ax_send(self,@"increment")) return YES;
    return self.splitterAxis ? [self splitterAction:0] : [self.sliderPart key:134 thumb:self];
}
- (BOOL)accessibilityPerformDecrement {
    if (ax_send(self,@"decrement")) return YES;
    return self.splitterAxis ? [self splitterAction:1] : [self.sliderPart key:135 thumb:self];
}
- (BOOL)acceptsFirstResponder {
    if (self.disabled || self.access.focusable == 2 || (self.access.state & NshAxDisabled)) return NO;
    return self.access.focusable == 1 || self.links.entry || self.links.axes || self.isSliderThumb ||
        (self.listenPress && !self.choice && !self.textField && !self.editor && !self.slider);
}
- (BOOL)canBecomeKeyView {
    return self.acceptsFirstResponder && (!self.choice || self.access.focusable == 1 ||
            self.links.entry || self.isSliderThumb) && [super canBecomeKeyView];
}
- (BOOL)becomeFirstResponder {
    if (![super becomeFirstResponder]) return NO;
    if (self.surfacePtr && self.surfacePtr->on_focus) {
        NSEventType event = NSApp.currentEvent.type;
        BOOL pointer = event == NSEventTypeLeftMouseDown || event == NSEventTypeLeftMouseUp ||
                       event == NSEventTypeRightMouseDown || event == NSEventTypeRightMouseUp;
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, pointer ? NshPointerFocused : NshFocused);
    }
    return YES;
}
- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    if (self.surfacePtr && self.surfacePtr->on_focus)
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, 0);
    return YES;
}
- (uint32_t)choiceTarget:(uint8_t)key rtl:(BOOL)rtl {
    if (!self.acceptsFirstResponder || !self.surfacePtr) return 0;
    if (self.access.focusable == 1 && !self.choice && !self.listenPress) return 0;
    NshChoiceLinks links = self.links;
    uint32_t target = nsh_choice_key(&links, self.nodeId, key, rtl);
    if (!target) return 0;
    NshHostView *view = self.surfacePtr->views[@(target)];
    return view.acceptsFirstResponder && !view.isHiddenOrHasHiddenAncestor ? target : 0;
}
- (void)keyDown:(NSEvent*)event {
    if (self.surfacePtr && !self.surfacePtr->offscreen &&
        !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                NSEventModifierFlagOption | NSEventModifierFlagShift))) {
        if ((event.keyCode == 36 || event.keyCode == 49) && modal_button(self) && [self accessibilityPerformPress]) return;
        if (self.isSliderThumb && [self.sliderPart key:shortcutKey(event) thumb:self]) return;
        uint32_t target = [self choiceTarget:shortcutKey(event)
                                       rtl:self.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft];
        if (target) {
            NshHostView *view = self.surfacePtr->views[@(target)];
            const BOOL barItem = self.choice == 35 || self.choice == 36;
            const BOOL activate = !barItem || event.keyCode == 36 || event.keyCode == 49;
            if ([self.window makeFirstResponder:view] && activate && self.surfacePtr->on_press)
                self.surfacePtr->on_press(self.surfacePtr->userdata, &(NshPress){.id=target});
            return;
        }
    }
    [super keyDown:event];
}
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
    if (self.axActions.count) {
        if (selector == @selector(accessibilityPerformPress) && ax_offers(self,@"activate")) return YES;
        if (selector == @selector(accessibilityPerformIncrement) && ax_offers(self,@"increment")) return YES;
        if (selector == @selector(accessibilityPerformDecrement) && ax_offers(self,@"decrement")) return YES;
    }
    if (selector == @selector(accessibilityPerformShowMenu)) {
        if (!self.listenContext || !self.surfacePtr || !self.window || self.disabled ||
            (self.access.state & NshAxDisabled) || self.surfacePtr->errorOverlay ||
            self.isHiddenOrHasHiddenAncestor || !modal_allows(self.window,self) || self.window.attachedSheet) return NO;
        for (NSView *view = self; view; view = view.superview)
            if (view.isAccessibilityHidden) return NO;
        return YES;
    }
    return [super isAccessibilitySelectorAllowed:selector];
}

- (BOOL)accessibilityPerformShowMenu {
    if (![self isAccessibilitySelectorAllowed:_cmd]) return NO;
    NshHostView *root = key_root(self.surfacePtr,self.window);
    if (!root) return NO;
    BOOL rtl = self.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
    NSPoint local = NSMakePoint(rtl ? NSMaxX(self.bounds) : NSMinX(self.bounds),NSMaxY(self.bounds));
    NSPoint page = [self convertPoint:local toView:root];
    NshTouchEvent event = { .phase = NshContextMenu, .target = self.nodeId, .no_pointer = 1,
        .local_x = local.x, .local_y = local.y, .page_x = page.x, .page_y = page.y };
    nsh_macos_touch(self.surfacePtr->userdata,&event);
    return YES;
}

- (BOOL)accessibilityPerformPress {
    if (ax_send(self,@"activate")) return YES;
    BOOL menuItem = ((self.choice >= 13 && self.choice <= 17) || (self.choice >= 22 && self.choice <= 24)) && !self.disabled;
    if (self.disabled || self.access.state & NshAxDisabled) return NO;
    if (window_control(self)) return perform_window_control(self, 0);
    BOOL button = self.listenPress;
    if (self.isSliderThumb || (!button && !menuItem && !self.acceptsFirstResponder) || !self.surfacePtr || self.surfacePtr->offscreen || !self.surfacePtr->on_press) return NO;
    self.surfacePtr->on_press(self.surfacePtr->userdata, &(NshPress){.id=self.nodeId});
    return YES;
}


- (BOOL)isFlipped {
    return YES;
}

- (BOOL)wantsUpdateLayer {
    return YES;
}

- (void)dealloc {
    if (_contentLayer != nil) {
        _contentLayer.delegate = nil;
        [_contentLayer removeFromSuperlayer];
        _contentLayer = nil;
    }
    _contentLayerDelegate = nil;
    if (_imageLayer != nil) {
        _imageLayer.delegate = nil;
        [_imageLayer removeFromSuperlayer];
        _imageLayer = nil;
    }
    _imageLayerDelegate = nil;
    if (_scrollbarLayer != nil) {
        [_scrollbarLayer removeFromSuperlayer];
        _scrollbarLayer = nil;
    }
    if (_ctFrame != NULL) {
        CFRelease(_ctFrame);
        _ctFrame = NULL;
    }
}

// Borrowed windows do not run NshWindow's pointer preflight. Resolve
// the transform at the inline root, before any native zoom consumes it.
- (void)rotateWithEvent:(NSEvent *)event {
    NshMacSurface *s = self.surfacePtr;
    if (s && s->embedded && s->gestureCount && !s->errorOverlay &&
        self == s->root_view && self.window == event.window &&
        route_trackpad(s,self,event)) return;
    [super rotateWithEvent:event];
}

- (void)magnifyWithEvent:(NSEvent *)event {
    NshMacSurface *s = self.surfacePtr;
    if (s && s->embedded && s->gestureCount && !s->errorOverlay &&
        (self == s->root_view || accepts_pinch(self.scrollContainer)) &&
        s->root_view.window == event.window && route_trackpad(s,s->root_view,event)) return;
    NSPoint at = [self convertPoint:event.locationInWindow fromView:nil];
    BOOL ended = (event.phase & (NSEventPhaseEnded | NSEventPhaseCancelled)) != 0;
    if (!pinch_zoom(self,MAX(0.01,1+event.magnification),at,ended)) [super magnifyWithEvent:event];
}

- (void)scrollWheel:(NSEvent*)event {
    NshScrollContainerView *c = self.scrollContainer;
    BOOL scrollable = c && !c->policy.disabled && (c->horizontal || c->zoom.max > c->zoom.min ||
               scroll_max(self) > -c->policy.inset.top || (c->phaseMask & NshRefreshMask));
    // A borrowed window has no NshWindow.sendEvent: preflight. Resolve
    // listeners once, at the first scrolling ancestor or the inline root.
    NshMacSurface *s = self.surfacePtr;
    if (s && s->embedded && s->wheelListeners && !s->errorOverlay &&
        (scrollable || self == s->root_view) && s->root_view.window == event.window &&
        route_wheel(s,s->root_view,event)) return;
    if (!scrollable) {
        [super scrollWheel:event];
        return;
    }
    CGFloat dx = -event.scrollingDeltaX, dy = -event.scrollingDeltaY;
    if (c->zoom.pinch && c->zoom.max > c->zoom.min && (event.modifierFlags & NSEventModifierFlagControl)) {
        NSPoint at = [self convertPoint:event.locationInWindow fromView:nil];
        zoom_gesture(self,pow(1.1,MAX(-100,MIN(100,event.hasPreciseScrollingDeltas ? -dy/10.0 : -dy))),at.x,at.y);
        return;
    }
    NSEventPhase ended = NSEventPhaseEnded | NSEventPhaseCancelled;
    uint8_t input = event.momentumPhase ? (event.momentumPhase & ended ? WheelFinish : WheelCoast)
        : event.phase ? (event.phase & ended ? WheelRelease : WheelDrag) : WheelNotch;
    wheel_move(self,input == WheelNotch && !event.hasPreciseScrollingDeltas ? WheelLine : input,dx,dy);
}

- (void)resetCursorRects {
    [super resetCursorRects];
    if (self.styleCursor>NshCursorAuto) {
        [self addCursorRect:self.bounds cursor:style_cursor(self.styleCursor)];
    } else if (self.splitterAxis && !self.disabled) {
        [self addCursorRect:self.bounds cursor:self.splitterAxis == 2 ? NSCursor.resizeUpDownCursor : NSCursor.resizeLeftRightCursor];
    } else if (self.listenPress && !self.disabled) {
        [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
    }
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.listenMouse && self.window && self.surfacePtr && !self.surfacePtr->offscreen && !self.surfacePtr->embedded)
        self.window.acceptsMouseMovedEvents = YES;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.trackingArea != nil) {
        [self removeTrackingArea:self.trackingArea];
        self.trackingArea = nil;
    }
    if ((self.trackHover || self.splitterAxis || self.listenMouse) && !self.disabled) {
        NSTrackingAreaOptions opts = NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect;
        self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds options:opts owner:self userInfo:nil];
        [self addTrackingArea:self.trackingArea];
    }
}

- (void)mouseEntered:(NSEvent*)event {
    if (event && self.listenMouse && self.window)
        route_mouse(self.surfacePtr,key_root(self.surfacePtr,self.window),event);
    if (self.disabled) return;
    if (self.splitterAxis) [self splitterAction:2];
    if (self.trackHover && self.surfacePtr && self.surfacePtr->on_hover) {
        self.surfacePtr->on_hover(self.surfacePtr->userdata, self.nodeId, 1);
    }
}

- (void)mouseExited:(NSEvent*)event {
    if (event && self.listenMouse && self.window)
        route_mouse(self.surfacePtr,key_root(self.surfacePtr,self.window),event);
    if (self.disabled) return;
    if (self.splitterAxis) [self splitterAction:3];
    if (self.trackHover && self.surfacePtr && self.surfacePtr->on_hover) {
        self.surfacePtr->on_hover(self.surfacePtr->userdata, self.nodeId, 0);
    }
}

- (NSView*)hitTest:(NSPoint)point {
    if (self.tagKind == 10 && self.pointerEvents == 2) return nil;
    if (_insetMask) {
        NSPoint local = [self convertPoint:point fromView:self.superview];
        if (!_insetMask.path || !CGPathContainsPoint(_insetMask.path,NULL,local,false)) return nil;
    }
    NSView *hit = [super hitTest:point];
    // AppKit skips children outside the parent. Descend only inside the
    // extent computed by the shadow tree and preserve native sibling order.
    if (!hit && !NSIsEmptyRect(_hitOverflow) && self.pointerEvents != 4 &&
        !self.hidden && !self.disabled && self.alphaValue > 0 && !self.layer.masksToBounds) {
        NSPoint local = [self convertPoint:point fromView:self.superview];
        if (NSPointInRect(local,_hitOverflow)) {
            for (NSView *child in self.subviews.reverseObjectEnumerator) {
                if (![child isKindOfClass:NshHostView.class]) continue;
                hit = [child hitTest:local];
                if (hit) break;
            }
        }
    }
    // Insets affect this view only. Parent clipping, child order, disabled
    // controls and pointer-event inheritance still apply.
    if (!hit && !self.hidden && !self.disabled && self.alphaValue > 0 && self.listenPress) {
        NSEdgeInsets edges = self.hitSlop;
        if (edges.top || edges.right || edges.bottom || edges.left) {
            NSPoint p = [self convertPoint:point fromView:self.superview];
            NSRect box = self.bounds;
            box.origin.x -= edges.left;
            box.origin.y -= edges.top;
            box.size.width += edges.left + edges.right;
            box.size.height += edges.top + edges.bottom;
            if (NSPointInRect(p,box)) hit = self;
        }
    }
    if (!hit) return nil;
    // Only a candidate checks inheritance. A child with explicit auto can
    // opt back in through a none parent. A box-only parent always wins.
    if (self.pointerEvents == 4) return self;
    BOOL own = hit == self || (self.editor && [hit isDescendantOf:self.editor.enclosingScrollView]) || (self.inputArea && [hit isDescendantOf:self.inputArea.enclosingScrollView]) || hit == self.textField || hit == self.richView || hit == self.scrollContainer;
    if (own && (self.tagKind == 7 || self.pointerEvents == 3)) return nil;
    if (own || self.slider) {
        for (NSView *v = self; v; v = v.superview) {
            if (![v isKindOfClass:NshHostView.class]) continue;
            uint8_t mode = ((NshHostView *)v).pointerEvents;
            if (mode == 2) return nil;
            if (mode == 1) break;
        }
    }
    return self.slider ? self : hit;
}
- (void)mouseDragged:(NSEvent*)event {
    if (self.slider) [self.slider pointer:event phase:3];
    else [super mouseDragged:event];
}
- (void)mouseDown:(NSEvent*)event {
    if (self.disabled) return;
    if (self.slider) { [self.slider pointer:event phase:0]; return; }
    // Tab visits ordinary buttons, but pointer activation must leave an
    // editor's first responder alone. Dialogs retain their own focus loop.
    if (self.surfacePtr && !self.surfacePtr->offscreen && self.window.isKeyWindow &&
        self.acceptsFirstResponder && self.choice != 19 && self.choice != 20 &&
        (self.choice || self.isSliderThumb || modal_button(self) || (!self.listenPress && self.access.focusable == 1)))
        [self.window makeFirstResponder:self];
    if (!self.listenPress && !self.trackActive) {
        [super mouseDown:event];
        return;
    }
    if (self.surfacePtr) cancel_hold(self.surfacePtr,nil);
    self.isPressed = YES;
    NshHostView *tap = tap_owner(self);
    press_begin(self,event);
    if (tap != self) press_begin(tap,event);
    if (self.listenLong && self.surfacePtr) begin_hold(self,tap);
    if (tap.trackActive) send_press(tap,event,NshDown);
}

- (void)mouseUp:(NSEvent*)event {
    if (self.slider) { [self.slider pointer:event phase:4]; return; }
    if (self.disabled) {
        self.isPressed = NO;
        return;
    }
    if (!self.listenPress && !self.trackActive) {
        [super mouseUp:event];
        return;
    }
    BOOL wasPressed = self.isPressed;
    self.isPressed = NO;
    NshHeldPress *held = self.surfacePtr ? self.surfacePtr->held : nil;
    NshHostView *tap = self;
    if (held.source == self) {
        tap = held.tap;
        self.surfacePtr->held = nil;
    }
    if (wasPressed && tap.trackActive) send_press(tap,event,NshUp);
    if (wasPressed && !held.fired && tap.listenPress && !tap.disabled &&
        NSPointInRect([tap convertPoint:event.locationInWindow fromView:nil],tap.bounds))
        send_press(tap,event,NshActivate);
}

- (void)textDidChange:(NSNotification *)note {
    if (note.object == self.inputArea) [self controlTextDidChange:note];
}
- (BOOL)textView:(NSTextView *)editor doCommandBySelector:(SEL)command {
    return [self control:self.textField textView:editor doCommandBySelector:command];
}
- (void)controlTextDidBeginEditing:(NSNotification*)obj {
    if (self.inputFocused) return;
    self.inputFocused = YES;
    if (!self.inputArea) apply_input_range(self,(NSTextView *)self.textField.currentEditor,YES);
    if (self.trackFocus && self.surfacePtr && self.surfacePtr->on_focus) {
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, 1);
    }
}

- (void)controlTextDidEndEditing:(NSNotification*)obj {
    if (!self.inputFocused) return;
    self.inputFocused = NO;
    if (self.trackFocus && self.surfacePtr && self.surfacePtr->on_focus) {
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, 0);
    }
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)editor doCommandBySelector:(SEL)command {
    if (self.disabled || !editor.editable) return NO;
    if (editor.hasMarkedText) {
        if (command != @selector(insertNewline:)) return NO;
        [editor unmarkText];
        return YES;
    }
    if (command != @selector(insertNewline:)) {
        if (self.inputFlags & NshObserveKey) {
            if (command==@selector(deleteBackward:) && !editor.string.length && editor.editable) input_key(self,@"Backspace");
            if (command==@selector(moveUp:)) input_key(self,@"ArrowUp");
            if (command==@selector(moveDown:)) input_key(self,@"ArrowDown");
            if (command==@selector(cancelOperation:)) input_key(self,@"Escape");
        }
        return NO;
    }
    if (editor == self.inputArea && ((!self.keepFocus && !(self.inputFlags & NshBlurSubmit)) ||
        (self.surfacePtr && !self.surfacePtr->offscreen && (NSApp.currentEvent.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagOption))))) return NO;
    input_key(self,@"Enter");
    submit_input(self,editor);
    return YES;
}

- (void)controlTextDidChange:(NSNotification*)obj {
    (void)obj;
    if (self.updatingInputFromCore || !self.textField) return;
    NshFieldEditor *editor = field_editor(self);
    if (editor.changingMark || editor.hasMarkedText || editor.lastMark) return;
    NSString* str = editor ? editor.string : self.textField.stringValue ?: @"";
    /* Pre-mounted maxLength decision: clamp synchronously on main thread, never wait for JS. */
    if (self.maxLength > 0 && str.length > self.maxLength) {
        NSUInteger limit = self.maxLength;
        if (CFStringIsSurrogateHighCharacter([str characterAtIndex:limit - 1])) --limit;
        str = [str substringToIndex:limit];
        self.updatingInputFromCore = YES;
        if (editor) editor.string = str;
        self.textField.stringValue = str;
        self.updatingInputFromCore = NO;
    }
    report_input_size(self);
    if (self.listenInput && self.surfacePtr && self.surfacePtr->on_input) {
        const char* utf8 = str.UTF8String;
        self.surfacePtr->on_input(self.surfacePtr->userdata, self.nodeId, utf8, [str lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 0);
    }
}

@end


static void install_standard_menus(void);

// The embedded root follows the container's frame, even when multiple
// roots share a window. Reparenting preserves the VM and its storage.
@interface NshInlineRoot : NshHostView
@end
@implementation NshInlineRoot
- (void)setFrameSize:(NSSize)size {
    NSSize before = self.bounds.size;
    [super setFrameSize:size];
    NshMacSurface *s = self.surfacePtr;
    if (s && s->on_resize && !NSEqualSizes(before, self.bounds.size))
        s->on_resize(s->userdata, self.bounds.size.width, self.bounds.size.height);
}
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    NshMacSurface *s = self.surfacePtr;
    if (s && s->userdata && self.window) {
        macos_gpu_revisit(s);
        nsh_macos_backing_scale(s->userdata, macos_surface_scale(s));
    }
}
@end

NshMacSurface* macos_surface_create(
    const char* title,
    float width,
    float height,
    uint8_t offscreen,
    void *container,
    NshMacMainFn child_close,
    void* userdata,
    NshMacPressCb on_press,
    NshMacHoverCb on_hover,
    NshMacFocusCb on_focus,
    NshMacInputCb on_input,
    NshMacScrollCb on_scroll,
    NshMacResizeCb on_resize
) {
    if (!container) [NSApplication sharedApplication];
    if (container) {
        if (![NSThread isMainThread] || !NSApp) return NULL;
    } else if (offscreen) {
        if (NSApp.activationPolicy != NSApplicationActivationPolicyProhibited) {
            [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
            if (NSApp.activationPolicy != NSApplicationActivationPolicyProhibited) return NULL;
        }
    } else {
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        if (!child_close) install_standard_menus();
    }

    NshMacSurface* s = (NshMacSurface*)calloc(1, sizeof(NshMacSurface));
    if (!s) return NULL;
    s->embedded = container != NULL;
    s->offscreen = offscreen;
    s->childClose = child_close;
    s->activate = YES;
    s->userdata = userdata;
    s->on_press = on_press;
    s->on_hover = on_hover;
    s->on_focus = on_focus;
    s->on_input = on_input;
    s->on_scroll = on_scroll;
    s->on_resize = on_resize;
    s->views = [[NSMutableDictionary alloc] init];
    s->componentRegistry = componentClasses;
    s->imageCache = [[NSCache alloc] init];
    s->imageCache.countLimit = 512;
    s->imageCache.totalCostLimit = 96 * 1024 * 1024;
    s->animatingViews = [[NSMutableSet alloc] init];
    s->activeScrollViews = [[NSMutableSet alloc] init];

    NSRect frame = NSMakeRect(0, 0, (CGFloat)width, (CGFloat)height);
    NSWindow* window = nil;
    if (container) {
        // Lifetime token for main-queue work, never the host's window delegate.
        s->delegate = [NshWindowDelegate new];
        s->delegate.surface = s;
    } else if (offscreen) {
        // Keep a backing surface for layer scale and AppKit text fields. Never
        // order this panel on screen, register a menu or ask for activation.
        window = [[NSPanel alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        window.ignoresMouseEvents = YES;
    } else {
        NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                  NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
        window = [[NshWindow alloc] initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
        window.title = title ? [NSString stringWithUTF8String:title] : @"Mini NSH (Zig)";
        [window setMinSize:NSMakeSize(420, 420)];
        [window center];
        s->delegate = [[NshWindowDelegate alloc] init];
        s->delegate.surface = s;
        window.delegate = s->delegate;
    }

    Class rootClass = container ? NshInlineRoot.class : NshHostView.class;
    NshHostView* root = [[rootClass alloc] initWithFrame:frame];
    root.wantsLayer = YES;
    root.nodeId = 1;
    root.surfacePtr = s;
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    s->window = window;
    s->root_view = root;
    s->views[@(1)] = root;
    if (container) [(__bridge NSView *)container addSubview:root];
    else window.contentView = root;

    return s;
}

// The mounted table belongs to the main thread. Ask Zig for an immediate
// decision before menus and field editors run. No JS runs in this monitor.
static const uint16_t namedCodes[] = {36,53,48,51,117,114,126,125,123,124,115,119,116,121};
static const uint16_t functionCodes[] = {122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90};
static const char usKeys[] = "asdfhgzxcv\0bqweryt123465=97-80]ou[ip\0lj'k;\\,/nm.\0\0\x60";

static uint8_t shortcutKey(NSEvent *event) {
    uint16_t code = event.keyCode;
    if (code == 49) return ' ';
    if (code == 76) return 128; // keypad enter
    for (size_t i = 0; i < sizeof(namedCodes)/sizeof(*namedCodes); i++)
        if (code == namedCodes[i]) return 128 + i;
    for (size_t i = 0; i < sizeof(functionCodes)/sizeof(*functionCodes); i++)
        if (code == functionCodes[i]) return 161 + i;
    uint8_t us = code < sizeof(usKeys) ? usKeys[code] : 0;
    NSEventModifierFlags mods = event.modifierFlags;
    if ((mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) && us >= '0' && us <= '9') return us;
    NSString *text = event.charactersIgnoringModifiers;
    unichar ch = text.length ? [text characterAtIndex:0] : 0;
    if (ch >= 'A' && ch <= 'Z') return ch + 32;
    if (ch >= 'a' && ch <= 'z') return ch;
    if (mods & NSEventModifierFlagShift) {
        text = [event charactersByApplyingModifiers:0];
        ch = text.length ? [text characterAtIndex:0] : 0;
    }
    return ch >= 33 && ch <= 126 ? (uint8_t)ch : us;
}

#include "keyboard.inc"

static uint64_t matchKey(NshMacSurface *surface, NshHostView *root, NSEvent *event, BOOL editing, BOOL control, BOOL covered) {
    surface->eventRoot = root;
    if (!surface->on_key) return 0;
    uint8_t key = shortcutKey(event);
    if (!key) return 0;
    uint8_t mods = modifier_bits(event.modifierFlags);
    return surface->on_key(surface->userdata, root.nodeId, key, mods, editing, control, covered, event.isARepeat);
}

void macos_set_key_handler(NshMacSurface *surface, NshMacKeyCb handler) {
    surface->on_key = handler;
    BOOL active = handler != NULL || surface->keyObservers;
    if (!active && surface->keyMonitor) {
        [NSEvent removeMonitor:surface->keyMonitor];
        surface->keyMonitor = nil;
    }
    if (!active || surface->offscreen || surface->keyMonitor) return;
    __weak NshWindowDelegate *owner = surface->delegate;
    surface->keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown|NSEventMaskKeyUp|NSEventMaskFlagsChanged handler:^NSEvent *(NSEvent *event) {
        NshMacSurface *s = owner.surface;
        NSWindow *window = event.window;
        if (!s || !window.isKeyWindow || window.attachedSheet || s->errorOverlay ||
            (NSApp.modalWindow && NSApp.modalWindow != window)) return event;
        NshHostView *root = key_root(s, window);
        if (!root || !owns_focus(s)) return event;
        NSResponder *responder = window.firstResponder;
        BOOL composing = [responder conformsToProtocol:@protocol(NSTextInputClient)] &&
            [(id<NSTextInputClient>)responder hasMarkedText];
        BOOL covered = root.activeDialog && !modal_allows(window, responder);
        if (event.type == NSEventTypeKeyUp)
            return !covered && raw_key(s,root,responder_view(window),event,composing,NULL,NULL) ? nil : event;
        if (event.type == NSEventTypeFlagsChanged) {
            if (!covered) raw_key(s,root,responder_view(window),event,composing,NULL,NULL);
            // Command can be pressed or released over a stationary word.
            NSPoint p = window.mouseLocationOutsideOfEventStream;
            NSView *hit = [window.contentView hitTest:[window.contentView.superview convertPoint:p fromView:nil]];
            if ([hit isKindOfClass:NshEditor.class] && (!root.activeDialog || modal_allows(window,hit)))
                [(NshEditor *)hit pointerMoved:[hit convertPoint:p fromView:nil] flags:event.modifierFlags];
            return event;
        }
        report_modality(s,event);
        if (composing) {
            if (!covered) raw_key(s,root,responder_view(window),event,YES,NULL,NULL);
            return event;
        }
        BOOL editing = [responder isKindOfClass:NSTextView.class] || [responder isKindOfClass:NSTextField.class];
        BOOL control = [responder isKindOfClass:NSButton.class] ||
            ([responder isKindOfClass:NshHostView.class] && (((NshHostView *)responder).listenPress || ((NshHostView *)responder).isSliderThumb));
        if (!covered && [responder isKindOfClass:NshEditor.class] && [(NshEditor *)responder completionEvent:event]) return nil;
        if (matchKey(s, root, event, editing && !covered, control && !covered, covered) & 1) return nil;
        if (!covered && raw_key(s,root,responder_view(window),event,NO,NULL,NULL)) return nil;
        if (root.activeDialog && event.keyCode == 48 &&
            !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) {
            modal_focus(root, (event.modifierFlags & NSEventModifierFlagShift) != 0, NO);
            return nil;
        }
        return event;
    }];
}

// Exercise NSEvent conversion and mounted bindings inside the hidden panel.
// Never post the event to AppKit, change first responder or install a monitor.
uint64_t macos_test_key(NshMacSurface *s, uint32_t root_id, uint8_t key, uint8_t mods, uint8_t editing, uint8_t control, uint8_t covered, uint8_t repeat, uint32_t focused, NshKeyTransition *out,uint32_t *typed) {
    if (!s->offscreen || s->keyMonitor) return UINT64_MAX;
    NSWindow *window = s->views[@(root_id)].window;
    NshHostView *root = key_root(s, window);
    if (!root || root.nodeId != root_id || window.isKeyWindow || window.isVisible) return UINT64_MAX;
    uint16_t code = UINT16_MAX;
    if (key >= 128 && key < 128 + sizeof(namedCodes)/sizeof(*namedCodes)) code = namedCodes[key - 128];
    else if (key > 160 && key <= 160 + sizeof(functionCodes)/sizeof(*functionCodes)) code = functionCodes[key - 161];
    else if (key == ' ') code = 49;
    else for (size_t i = 0; i < sizeof(usKeys); i++) if (usKeys[i] == key) { code = (uint16_t)i; break; }
    if (code == UINT16_MAX) return UINT64_MAX;
    NSEventModifierFlags flags = ((mods & 1) ? NSEventModifierFlagControl : 0) |
        ((mods & 2) ? NSEventModifierFlagOption : 0) | ((mods & 4) ? NSEventModifierFlagShift : 0) |
        ((mods & 8) ? NSEventModifierFlagCommand : 0);
    NSString *text = key < 128 ? [NSString stringWithFormat:@"%c", key] : @"";
    if (mods & 4) text=text.uppercaseString;
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:flags timestamp:0 windowNumber:window.windowNumber context:nil characters:text
        charactersIgnoringModifiers:text isARepeat:repeat keyCode:code];
    if (!event) return UINT64_MAX;
    uint64_t binding=matchKey(s, root, event, editing, control, covered);
    if (s->keyObservers && !covered) {
        NshHostView *focus=focused ? s->views[@(focused)] : root;
        if (!(binding&1)) raw_key(s,root,focus,event,NO,out,typed);
        if (!repeat && !*typed) {
            NSEvent *up=[NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint
                modifierFlags:flags timestamp:0.01 windowNumber:window.windowNumber context:nil characters:text
                charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
            if (up) raw_key(s,root,focus,up,NO,out+1,NULL);
        }
    }
    return binding;
}

#include "device.inc"

void macos_observe_preferences(NshMacSurface *surface, NshMacPreferencesCb handler) {
    if (surface->offscreen || surface->on_preferences) return;
    surface->on_preferences = handler;
    [surface->delegate observeDevice:YES];
    [NSApp addObserver:surface->delegate forKeyPath:@"effectiveAppearance" options:0 context:&appearanceContext];
    [NSNotificationCenter.defaultCenter addObserver:surface->delegate selector:@selector(localeChanged:)
        name:NSCurrentLocaleDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:surface->delegate selector:@selector(localeChanged:)
        name:NSSystemTimeZoneDidChangeNotification object:nil];
}

uint8_t macos_observe_accessibility(NshMacSurface* surface, NshMacAccessibilityCb handler) {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    if (!surface->on_accessibility) {
        [workspace.notificationCenter addObserver:surface->delegate selector:@selector(accessibilityChanged:)
              name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
        [workspace addObserver:surface->delegate forKeyPath:@"voiceOverEnabled" options:0 context:&voiceOverContext];
    }
    surface->on_accessibility = handler;
    surface->accessibility = accessibilityFlags();
    return surface->accessibility;
}

#include "perf.inc"
#include "component.inc"
#include "video.inc"
#include "webview.inc"
#include "gpu.inc"
#include "canvas.inc"

// Runs on the main thread before engine shutdown. Keep the delegate
// object stable until the submitting thread has joined. Queued work owns
// the delegate, never the native surface or the Zig backend.
void macos_surface_disconnect(NshMacSurface *surface) {
    if (!surface || surface->disconnected) return;
    surface->disconnected = YES;
    surface->playing = NO;
    surface->held = nil;
    surface->delegate.surface = NULL;
    surface->window.delegate = nil;
    surface->drops.surface = NULL;
    surface->on_input = NULL;
    surface->on_press = NULL;
    surface->on_hover = NULL;
    surface->on_focus = NULL;
    surface->on_frame = NULL;
    surface->on_scroll = NULL;
    surface->on_resize = NULL;
    surface->userdata = NULL;
    surface->beforeTermination = NULL;
    surface->terminationContext = NULL;
    if (surface->childClose && !surface->offscreen) [surface->window orderOut:nil];
    surface->childClose = NULL;
    if (surface->on_displays) {
        [NSNotificationCenter.defaultCenter removeObserver:surface->delegate
            name:NSApplicationDidChangeScreenParametersNotification object:nil];
        surface->on_displays = NULL;
    }
    if (surface->on_preferences) {
        [surface->delegate observeDevice:NO];
        [NSNotificationCenter.defaultCenter removeObserver:surface->delegate name:NSCurrentLocaleDidChangeNotification object:nil];
        [NSNotificationCenter.defaultCenter removeObserver:surface->delegate name:NSSystemTimeZoneDidChangeNotification object:nil];
        [NSApp removeObserver:surface->delegate forKeyPath:@"effectiveAppearance" context:&appearanceContext];
        surface->on_preferences = NULL;
    }
    if (surface->on_accessibility) {
        NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
        [workspace.notificationCenter removeObserver:surface->delegate
              name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
        [workspace removeObserver:surface->delegate forKeyPath:@"voiceOverEnabled" context:&voiceOverContext];
        surface->on_accessibility = NULL;
    }
    surface->keyObservers = 0;
    macos_set_key_handler(surface, NULL);
    surface->displayLinkRunning = NO;
    if (@available(macOS 14.0,*)) {
        [surface->windowLink invalidate];
        surface->windowLink = nil;
    }
    if (surface->displayLink != NULL) {
        CVDisplayLinkStop(surface->displayLink);
        CVDisplayLinkRelease(surface->displayLink);
        surface->displayLink = NULL;
    }
}

void macos_surface_destroy(NshMacSurface* surface) {
    if (!surface) return;
    macos_surface_disconnect(surface);
    macos_perf_configure(surface,false,0);
    surface->mouse = nil;
    surface->held = nil;
    surface->preparedInput = nil;
    surface->animatedPins = nil;
    surface->pins = nil;
    [surface->selection clear];
    surface->selection = nil;
    for (NshHostView *view in surface->views.allValues) {
        component_remove(view);
        [view.editor detachHost];
        view.richView.host = nil;
        view.textField.delegate = nil;
        view.inputArea.delegate = nil;
        view.surfacePtr = NULL;
    }
    surface->drops = nil;
    surface->delegate = nil;
    [surface->animatingViews removeAllObjects];
    surface->animatingViews = nil;
    surface->exits = nil;
    [surface->activeScrollViews removeAllObjects];
    surface->activeScrollViews = nil;
    surface->dirtyEditors = nil;
    surface->dirtyInputs = nil;
    surface->dirtyCode = nil;
    surface->componentRegistry = nil;
    surface->componentQueue = nil;
    macos_gpu_clear(surface);
    surface->imageCache = nil;
    [surface->views removeAllObjects];
    surface->views = nil;
    surface->errorOverlay = nil;
    surface->shell = nil;
    surface->menus = nil;
    surface->eventRoot = nil;
    surface->pointerRoot = nil;
    surface->wheelRoot = nil;
    if (surface->embedded) [surface->root_view removeFromSuperview];
    surface->root_view = nil;
    surface->window = nil;
    free(surface);
}

void macos_view_create(NshMacSurface* surface, uint32_t node_id, uint8_t tag) {
    if (!surface || surface->views[@(node_id)] != nil) return;
    NshHostView* v = [[NshHostView alloc] initWithFrame:NSZeroRect];
    v.wantsLayer = YES;
    v.nodeId = node_id;
    v.tagKind = tag;
    v.surfacePtr = surface;

    if (tag == 10) {
        surface->popupCount++;
        v.layer.zPosition = 1500;

    }
    if (is_dialog(v)) {
        v.layer.zPosition = 2000;
        v.accessibilityElement = YES;
        v.accessibilityRole = NSAccessibilityGroupRole;
        v.accessibilitySubrole = tag == 9 ? @"AXSystemDialog" : NSAccessibilityDialogSubrole;
    }
    if (tag == 11) {
        create_editor(v);
    } else if (tag == 2) {
        NSTextField* tf = [[NshInputField alloc] initWithFrame:NSZeroRect];
        tf.accessibilityElement = YES;
        tf.accessibilityRole = NSAccessibilityTextFieldRole;
        tf.bordered = NO;
        tf.drawsBackground = NO;
        tf.focusRingType = NSFocusRingTypeNone;
        tf.font = [NSFont systemFontOfSize:14];
        tf.delegate = v;
        tf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [v addSubview:tf];
        v.textField = tf;
    } else if (tag == 3 || tag == 6) {
        v.layer.masksToBounds = YES;
        NshScrollContainerView* container = [[NshScrollContainerView alloc] initWithFrame:NSZeroRect];
        container.wantsLayer = YES;
        container.scrollOwner = v;
        container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [v addSubview:container];
        v.scrollContainer = container;
        v.scrollBoundsCommitted = YES;

        CALayer* sb = [CALayer layer];
        sb.zPosition = 500.0;
        sb.cornerRadius = 3.0;
        sb.opacity = 0.0f;
        sb.backgroundColor = [NSColor colorWithWhite:0.5 alpha:0.45].CGColor;
        sb.actions = @{
            @"position": [NSNull null],
            @"bounds": [NSNull null],
            @"opacity": [NSNull null],
            @"backgroundColor": [NSNull null]
        };
        [v.layer addSublayer:sb];
        v.scrollbarLayer = sb;
    } else if (tag == 4) {
        v.imageFit = 0;
    } else if (tag == 5) {
        surface->popupCount++;
        v.layer.zPosition = 1000.0;
    }

    surface->views[@(node_id)] = v;
}

static void insert_host(NshMacSurface* surface, uint32_t parent_id, NshHostView *child, uint32_t before_id, uint8_t has_before, uint32_t portal_root) {
    if (!surface) return;
    NshHostView* parent = surface->views[@(parent_id)];
    if (!parent || !child) return;

    if (surface->selection) selection_changed(surface,child);
    // A zIndex change only reorders siblings. Keep the same attached
    // views so AppKit retains the field editor and first responder.
    NSView *container = child.tagKind == 13 ? parent : (parent.scrollContainer ?: parent.gpuContent ?: (NSView *)parent);
    if (child.superview == container && child.tagKind != 5 && child.tagKind != 10 && !is_dialog(child)) {
        NSView *before = has_before ? surface->views[@(before_id)] : nil;
        if (before.superview != container) before = nil;
        NSArray<NSView *> *siblings = container.subviews;
        if (!before) {
            for (NSView *view in siblings) {
                if (view == surface->errorOverlay || is_dialog(view) ||
                    ([view isKindOfClass:NshHostView.class] && ((NshHostView *)view).tagKind == 10)) {
                    before = view;
                    break;
                }
            }
        }
        NSUInteger from = [siblings indexOfObjectIdenticalTo:child];
        NSUInteger to = before ? [siblings indexOfObjectIdenticalTo:before] : siblings.count;
        if (from < to) to--;
        if (from != to) {
            NSMutableArray *order = [siblings mutableCopy];
            [order removeObjectAtIndex:from];
            [order insertObject:child atIndex:to];
            container.subviews = order;
        }
        return;
    }
    if (child.superview != nil) {
        [child removeFromSuperview];
    }
    if (surface->selection) selection_changed(surface,parent);

    NshHostView *root = portal_root == 1 ? surface->root_view : surface->views[@(portal_root)];
    if (is_dialog(child)) {
        if (!surface->offscreen && owns_focus(surface)) {
            NSWindow *window = root.window;
            child.returnFocus = responder_view(window);
            child.needsModalFocus = YES;
            __weak NshWindowDelegate *owner = surface->delegate;
            __weak NshHostView *target = root;
            dispatch_async(dispatch_get_main_queue(), ^{ if (owner.surface) modal_focus(target, NO, YES); });
            if (window.isKeyWindow && !surface->embedded) [window makeFirstResponder:nil];
        }
        root.activeDialog = child;
    }
    NSView* targetParent = (child.tagKind == 5 || is_dialog(child))
        ? (NSView*)root
        : container;

    if (child.tagKind == 10 || child.tagKind == 5) {
        if (child.tagKind == 10) child.popupOwner = parent;
        if (!surface->offscreen && root.window && owns_focus(surface)) child.returnFocus = responder_view(root.window);
        targetParent = root.activeDialog ?: root;
        // A scroll without an app listener may have moved entirely on
        // the UI thread before the trigger opened this popup.
        if (!surface->offscreen && surface->on_scroll) {
            for (NSView *p = parent; p; p = p.superview) {
                if (![p isKindOfClass:NshHostView.class]) continue;
                NshHostView *v = (NshHostView *)p;
                if (v.tagKind == 3 && !v.listenScroll && v.lastReportedOffsetY != v.scrollOffsetY) {
                    v.lastReportedOffsetY = v.scrollOffsetY;
                    surface->on_scroll(surface->userdata,v.nodeId,v.scrollOffsetY,v.bounds.size.height,v.scrollContainer->zoom.x,v.scrollContainer->zoom.scale ?: 1);
                }
            }
        }
    }
    // Subtrees can finish mounting after their window-level children.
    // Keep page content below the first modal, Overlay or anchored popup.
    if (has_before != 0) {
        NshHostView* before_view = surface->views[@(before_id)];
        if (before_view != nil && before_view.superview == targetParent) {
            [targetParent addSubview:child positioned:NSWindowBelow relativeTo:before_view];
            return;
        }
    }
    if ([targetParent isKindOfClass:NshHostView.class] &&
        (((NshHostView *)targetParent).activeDialog ||
          (surface->popupCount && (targetParent == targetParent.window.contentView || is_dialog(targetParent)))) &&
        !is_dialog(child) && child.tagKind != 10 && child.tagKind != 5) {
        for (NSView *view in targetParent.subviews) {
            if (![view isKindOfClass:NshHostView.class]) continue;
            NshHostView *sibling = (NshHostView *)view;
            if (is_dialog(sibling) || sibling.tagKind == 10 || sibling.tagKind == 5) {
                [targetParent addSubview:child positioned:NSWindowBelow relativeTo:view];
                return;
            }
        }
    }
    if (targetParent == surface->root_view && surface->errorOverlay)
        [targetParent addSubview:child positioned:NSWindowBelow relativeTo:surface->errorOverlay];
    else
        [targetParent addSubview:child];
}

void macos_view_insert(NshMacSurface* surface, uint32_t parent_id, uint32_t child_id, uint32_t before_id, uint8_t has_before, uint32_t portal_root) {
    if (!surface) return;
    NshHostView *v = surface->views[@(child_id)];
    insert_host(surface,parent_id,v,before_id,has_before,portal_root);
    if (v.shadows) place_shadows(v,YES);
}

static void detach_view(NshMacSurface *surface, NshHostView *v) {
    [v.shadows.outer removeFromSuperlayer];
    if (surface->selection) selection_changed(surface,v);
    NSWindow *window = v.window;
    NshHostView *root = is_dialog(v) ? (NshHostView *)v.superview : nil;
    BOOL restore = v.tagKind == 10 && !surface->offscreen && window.isKeyWindow &&
                   [responder_view(window) isDescendantOf:v];
    [v removeFromSuperview];
    if (restore && v.returnFocus.window == window)
        [window makeFirstResponder:v.returnFocus];
    if (root.activeDialog != v) return;
    root.activeDialog = nil;
    for (NSView *layer in root.subviews.reverseObjectEnumerator) {
        if (is_dialog(layer)) { root.activeDialog = (NshHostView *)layer; break; }
    }
    if (!surface->offscreen && window.isKeyWindow && v.returnFocus.window == window && owns_focus(surface))
        [window makeFirstResponder:v.returnFocus];
}

void macos_view_remove(NshMacSurface* surface, uint32_t node_id) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (v) {
        cancel_touch(surface, v);
        detach_view(surface, v);
    }
}

void macos_view_delete(NshMacSurface* surface, uint32_t node_id) {
    if (!surface || node_id == 1) return;
    if (surface->gpuViews) gpu_remove(surface, node_id);
    if (surface->pins) macos_sticky(surface,node_id,NULL);
    if (surface->keyObservers) {
        macos_capture_keys(surface,node_id,0,NULL,0);
        macos_key_listeners(surface,node_id,0);
    }
    NshHostView* v = surface->views[@(node_id)];
    if (v) {
        if (v.listenDrop) invalidate_drop(v);
        component_remove(v);
        cancel_touch(surface, v);
        [surface->dirtyInputs removeObject:v];
        v.inputArea.delegate = nil;
        v.textField.delegate = nil;
        [v.editor detachHost];
        v.richView.host = nil;
        if (v.tagKind == 10 || v.tagKind == 5) surface->popupCount--;
        if (v.gestures) surface->gestureCount--;
        if (v.listenTouch || v.listenHint) surface->touchListeners--;
        if (v.listenWheel) surface->wheelListeners--;
        if (v.listenMouse) {
            [surface->mouse.path removeObjectIdenticalTo:v];
            if (!--surface->mouseListeners) surface->mouse = nil;
        }
        [surface->animatingViews removeObject:v];
        [surface->activeScrollViews removeObject:v];
        if (v.contentLayer != nil) {
            v.contentLayer.delegate = nil;
            [v.contentLayer removeFromSuperlayer];
            v.contentLayer = nil;
        }
        v.contentLayerDelegate = nil;
        if (v.imageLayer != nil) {
            v.imageLayer.delegate = nil;
            [v.imageLayer removeFromSuperlayer];
            v.imageLayer = nil;
        }
        v.imageLayerDelegate = nil;
        detach_view(surface, v);
        v.surfacePtr = NULL;
        [surface->views removeObjectForKey:@(node_id)];
    }
}

static void update_scrollbar_geometry(NshHostView* v, BOOL show_now) {
    if (!v.scrollbarLayer || v.scrollbarLayer.hidden) return;
    if ([v.superview isKindOfClass:NshHostView.class] && ((NshHostView *)v.superview).choice == 12) return;
    CGFloat viewW = v.bounds.size.width;
    CGFloat viewH = v.bounds.size.height;
    BOOL horizontal = v.scrollContainer->horizontal;
    CGFloat visible = horizontal ? viewW : viewH;
    CGFloat content = (horizontal ? v.scrollContentSize.width : v.scrollContentSize.height) * (v.scrollContainer->zoom.scale ?: 1);
    NshScrollPolicy policy = v.scrollContainer->policy;
    content += horizontal ? policy.inset.left+policy.inset.right : policy.inset.top+policy.inset.bottom;
    CGFloat range = content - visible;
    if (range <= 0.5 || viewW < 12.0 || viewH < 12.0) {
        v.scrollbarLayer.opacity = 0.0f;
        return;
    }
    CGFloat start = horizontal ? policy.bar.left : policy.bar.top;
    CGFloat end = horizontal ? policy.bar.right : policy.bar.bottom;
    CGFloat track = MAX(0.0, visible - start - end - 8.0);
    CGFloat thumb = MIN(track, MAX(24.0, (visible / content) * track));
    CGFloat offset = horizontal ? v.scrollContainer->zoom.x : v.scrollOffsetY;
    offset += horizontal ? policy.inset.left : policy.inset.top;
    CGFloat pos = start + 4.0 + MIN(1.0, MAX(0.0, offset / range)) * (track - thumb);
    v.scrollbarLayer.frame = horizontal ? CGRectMake(pos,viewH-9-policy.bar.bottom,thumb,5) : CGRectMake(viewW-9-policy.bar.right,pos,5,thumb);
    if (show_now) {
        v.scrollbarLayer.opacity = 1.0f;
    }
}

#include "zoom.inc"

static void apply_scroll_offset_fast(NshMacSurface* surface, NshHostView* v, CGFloat nextY) {
    if (!v || !v.scrollContainer) return;
    CGFloat clamped = MIN(scroll_max(v), MAX(-v.scrollContainer->policy.inset.top, nextY));
    v.scrollOffsetY = clamped;
    drive_scroll(v);
    v.lastScrollEventTime = CACurrentMediaTime();

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    pin_sticky(surface,v.scrollContainer);
    CGFloat deltaY = clamped - v.scrollContainer.bounds.origin.y;
    v.scrollContainer.layer.sublayerTransform = CATransform3DMakeTranslation(0.0, -deltaY, 0.0);
    update_scrollbar_geometry(v, YES);
    [CATransaction commit];

    v.scrollBoundsCommitted = NO;
    v.scrollDirtyReport = YES;
    if (surface && !surface->offscreen) {
        [surface->activeScrollViews addObject:v];
        ensure_display_link_running(surface);
    }
}

static void commit_scroll_bounds(NshHostView* v) {
    if (!v || !v.scrollContainer || v.scrollBoundsCommitted) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    v.scrollContainer.layer.sublayerTransform = CATransform3DIdentity;
    [v.scrollContainer setBoundsOrigin:NSMakePoint(-v.scrollContainer->policy.inset.left, v.scrollOffsetY)];
    [CATransaction commit];
    v.scrollBoundsCommitted = YES;
}

// rounded-full is a logical radius. An oversized radius can draw beyond
// the view during AppKit bitmap caching, especially on a zero-sized thumb.
static CGFloat cornerRadiusForSize(CGFloat radius, NSSize size) {
    return MAX(0, MIN(radius, MIN(size.width, size.height) * 0.5));
}

#include "outline.inc"
#include "borders.inc"
#include "clip.inc"
#include "filters.inc"
#include "gradients.inc"
#include "backdrop.inc"

static void apply_frame_immediate(NshHostView* v, NSRect rect) {
    // Invalid geometry raises a fatal AppKit exception, including on
    // intermediate animation frames. Keep the last valid frame instead.
    if (!isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
        !isfinite(rect.size.width) || !isfinite(rect.size.height)) return;
    v.frame = rect;
    if (v.component) v.component.control.frame = v.bounds;
    if (v.paint.radius > 0 && !(v.borderLayer && v.borderLayer->spec.corner_mask)) v.layer.cornerRadius = cornerRadiusForSize(v.paint.radius, rect.size);
    if (v.outlineLayer) outline_geometry(v);
    if (v.borderLayer) border_geometry(v);
    if (v.insetMask) inset_geometry(v);
    if (v.backdrop) backdrop_geometry(v);
    if (v.gradients || v.gradientMask) gradient_geometry(v);
    if (v.shadows) shadow_geometry(v);
    CGFloat w = rect.size.width;
    CGFloat h = rect.size.height;
    if (v.editor) {
        [v.editor layoutEditor];
    }
    if (v.textField != nil) {
        layout_input(v);
    }
    if (v.gpuContent) v.gpuContent.frame = v.bounds;
    if (v.imageLayer != nil && !v.gpuEffect) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        // A paused renderer still owes a new frame at the new resolution.
        // Keep the old layer visible during interactive resize only.
        if (v.tagKind != 4 && v.surfacePtr && v.surfacePtr->offscreen &&
            !NSEqualSizes(v.imageLayer.bounds.size, v.bounds.size)) v.imageLayer.contents = nil;
        v.imageLayer.frame = v.bounds;
        v.imageLayer.mask.frame = v.imageLayer.bounds;
        if (v.tagKind == 4) fit_image(v);
        [CATransaction commit];
    }
    if (v.scrollContainer != nil) {
        v.scrollContainer.frame = v.bounds;
        if (v.scrollContainer->pull.visible) paint_pull(v);
        if (v.scrollContainer->horizontal || v.scrollContainer->zoom.max > v.scrollContainer->zoom.min) {
            apply_zoom_bounds(v,NO);
            return;
        }
        CGFloat maxScroll = scroll_max(v);
        if (v.scrollOffsetY > maxScroll) {
            v.scrollOffsetY = maxScroll;
            v.scrollDirtyReport = YES;
            if (v.surfacePtr) {
                [v.surfacePtr->activeScrollViews addObject:v];
                ensure_display_link_running(v.surfacePtr);
            }
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (v.scrollBoundsCommitted) {
            [v.scrollContainer setBoundsOrigin:NSMakePoint(-v.scrollContainer->policy.inset.left, v.scrollOffsetY)];
        } else {
            CGFloat deltaY = v.scrollOffsetY - v.scrollContainer.bounds.origin.y;
            v.scrollContainer.layer.sublayerTransform = CATransform3DMakeTranslation(0.0, -deltaY, 0.0);
        }
        update_scrollbar_geometry(v, NO);
        [CATransaction commit];
    }
}

static void apply_visual_immediate(NshHostView* v, NshPaint paint) {
    BOOL clipChanged=NO;
    if (v.insetMask || paint.inset.enabled) {
        NshClipInset before=v.paint.inset;
        clipChanged=memcmp(&before,&paint.inset,sizeof(paint.inset))!=0;
    }
    float priorBlur = v.paint.blur;
    v.paint = paint;
    if (!v.layer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (paint.blur >= 0 && priorBlur != paint.blur) {
        CIFilter *blur = foreground_blur(paint.blur);
        v.layer.filters = blur ? @[blur] : nil;
        if (priorBlur < 0) set_content_shadow(v, NULL);
    }
    CALayer *fill = v.backdrop ? v.backdrop.fill : v.layer;
    if (paint.has_bg) {
        NSColor* c = [NSColor colorWithSRGBRed:paint.bg[0] green:paint.bg[1] blue:paint.bg[2] alpha:paint.bg[3]];
        fill.backgroundColor = c.CGColor;
    } else {
        fill.backgroundColor = NULL;
    }
    if (!v.borderLayer && paint.has_bc && paint.width > 0.0f) {
        NSColor* bc = [NSColor colorWithSRGBRed:paint.bc[0] green:paint.bc[1] blue:paint.bc[2] alpha:paint.bc[3]];
        v.layer.borderColor = bc.CGColor;
        v.layer.borderWidth = (CGFloat)paint.width;
    } else {
        v.layer.borderWidth = 0.0;
    }
    CGFloat radius = v.borderLayer && v.borderLayer->spec.corner_mask ? 0 : cornerRadiusForSize(paint.radius, v.bounds.size);
    BOOL changed = v.layer.cornerRadius != radius;
    v.layer.cornerRadius = radius;
    if (changed && v.backdrop) backdrop_geometry(v);
    if (changed && v.gradients) gradient_geometry(v);
    if (changed && v.outlineLayer) outline_geometry(v);
    if (v.borderLayer) {
        border_geometry(v);
        corner_layers(v,v.borderLayer);
    }
    if (clipChanged) inset_geometry(v);
    else if (v.insetMask || v.gradientMask) attach_inset_mask(v);
    outline_clip(v);
    v.layer.opacity = paint.opacity;
    if (v.shadows) shadow_geometry(v);
    [CATransaction commit];
}

static void sample_visual(NshHostView *view, double now, BOOL reduced) {
    NshVisualMotion *motion = view.motion;
    if (!motion) return;
    NshPaint paint;
    if (reduced) paint = motion->track.to;
    else nsh_transition_sample(&motion->track,now,&paint);
    apply_visual_immediate(view,paint);
    if (reduced || !motion->track.active) view.motion = nil;
}

// A preference change may arrive without any new style or frame items.
void macos_finish_transitions(NshMacSurface *surface) {
    if (!surface || !surface->animatingViews.count) return;
    for (NshHostView *v in [surface->animatingViews copy]) {
        if (v.animFrameActive) {
            v.animFrameActive = NO;
            apply_frame_immediate(v,v.toFrame);
        }
        sample_visual(v,0,YES);
    }
    [surface->animatingViews removeAllObjects];
}

bool macos_test_advance_visual(NshMacSurface *surface,uint64_t delta_ns) {
    if (!surface || !surface->offscreen || surface->window.visible || surface->window.keyWindow) return false;
    surface->visualTestNs += delta_ns;
    for (NshHostView *v in [surface->activeScrollViews copy]) {
        double now = surface->visualTestNs / 1e6;
        if (v.scrollContainer->recoverFrom) sample_zoom(v,now);
        wheel_tick(v,now);
        report_scroll(surface,v);
        if (!v.scrollContainer->recoverFrom && !v.scrollContainer->motion.kind && !v.scrollContainer->wheel)
            [surface->activeScrollViews removeObject:v];
    }
    if (surface->animatingViews.count) {
        for (NshHostView *v in [surface->animatingViews copy]) {
            sample_visual(v,surface->visualTestNs / 1e6,surface->accessibility & 1);
            if (!v.motion && !v.animFrameActive) [surface->animatingViews removeObject:v];
        }
    }
    return true;
}

bool macos_test_preferences(NshMacSurface *surface,uint8_t flags) {
    if (!surface || !surface->offscreen || surface->window.visible || surface->window.keyWindow) return false;
    surface->accessibility = flags;
    if (flags & 1) return macos_test_advance_visual(surface,0);
    return true;
}

static float lerpf(float a, float b, float t) {
    return a + (b - a) * t;
}

#include "animation.inc"
extern bool nsh_macos_tick(void *userdata,float *rate);

// The link follows the window. Scroll, mouse, JS frames, GPU rendering
// and native transitions have no cap. Reevaluate when the display changes.
static void update_surface_rate(NshMacSurface *s) API_AVAILABLE(macos(14.0)) {
    if (!s->windowLink) return;
    float maximum = (s->root_view.window.screen ?: NSScreen.mainScreen).maximumFramesPerSecond;
    if (maximum <= 0) maximum = 60;
    float target = maximum;
    if (s->playing && s->graphRate > 0 && !s->on_frame && !s->mouse.pending && !s->gpuPending &&
        !s->activeScrollViews.count && !s->animatingViews.count && !s->tracePending)
        target = MIN(maximum,MAX(1,s->graphRate));
    if (s->preferredRate == target) return;
    s->preferredRate = target;
    s->windowLink.preferredFrameRateRange = CAFrameRateRangeMake(MIN(80,target),target,target);
}

// Inspect an unscheduled link. No AppKit run loop, key window or
// display callback is needed to verify the actual range setter.
bool macos_test_frame_rate(NshMacSurface *surface, float rate) {
    if (!surface || !surface->offscreen || surface->window.visible || surface->window.keyWindow ||
        surface->displayLinkRunning || surface->windowLink) return false;
    if (@available(macOS 14.0,*)) {
        surface->windowLink = [surface->window displayLinkWithTarget:surface->delegate selector:@selector(displayTick:)];
        if (!surface->windowLink) return false;
        surface->windowLink.paused = YES;
        surface->playing = YES;
        surface->graphRate = rate;
        update_surface_rate(surface);
        CAFrameRateRange actual = surface->windowLink.preferredFrameRateRange;
        float expected = surface->preferredRate;
        [surface->windowLink invalidate];
        surface->windowLink = nil;
        surface->playing = NO;
        surface->graphRate = surface->preferredRate = 0;
        return actual.preferred == expected && actual.maximum == expected && actual.minimum == MIN(80,expected)
            && !surface->window.visible && !surface->window.keyWindow;
    }
    return true;
}

void macos_start_animation(NshMacSurface *surface,float rate) {
    if (!surface || surface->offscreen) return;
    surface->graphRate = rate;
    surface->playing = YES;
    ensure_display_link_running(surface);
}

static void step_surface_animations(NshMacSurface* surface, CFTimeInterval tick, double period) {
    if (!surface || !surface->displayLinkRunning) return;
    BOOL changed = surface->perf && (surface->playing || surface->gpuPending ||
        surface->animatingViews.count || surface->mouse.pending || surface->activeScrollViews.count);
    CFTimeInterval now = CACurrentMediaTime();
    // A tick queued before the last mount cannot describe that mount.
    if (surface->tracePending && tick >= surface->traceMounted) {
        fprintf(stderr, "[trace] display_tick=%llu mounts=%u since_mount_us=%.0f main_queue_us=%.0f\n",
                (unsigned long long)surface->traceId, surface->tracePending,
                (tick - surface->traceMounted) * 1e6, (now - tick) * 1e6);
        surface->tracePending = 0;
    }
    NSMutableArray<NshHostView*>* finished = nil;

    for (NshHostView* v in [surface->animatingViews copy]) {
        if (v.animFrameActive) {
            double raw = (surface->accessibility & 1) ? 1.0 : (now - v.animFrameStart) / MAX(0.001, v.animFrameDur);
            double t = raw >= 1.0 ? 1.0 : (1.0 - pow(1.0 - raw, 3.0));
            if (v.choice == 6 && raw < 1.0) {
                const double phase = 2.0 * M_PI * raw;
                const double freq = sqrt(1.0 - 0.85 * 0.85);
                t = 1.0 - exp(-0.85 * phase) * (cos(freq * phase) + 0.85 / freq * sin(freq * phase));
            }
            NSRect r = NSMakeRect(
                lerpf((float)v.fromFrame.origin.x, (float)v.toFrame.origin.x, (float)t),
                lerpf((float)v.fromFrame.origin.y, (float)v.toFrame.origin.y, (float)t),
                lerpf((float)v.fromFrame.size.width, (float)v.toFrame.size.width, (float)t),
                lerpf((float)v.fromFrame.size.height, (float)v.toFrame.size.height, (float)t)
            );
            if (raw >= 1.0) v.animFrameActive = NO;
            apply_frame_immediate(v, r);
        }
        sample_visual(v,now * 1000,surface->accessibility & 1);
        if (!v.animFrameActive && !v.motion) {
            if (!finished) finished = [NSMutableArray array];
            [finished addObject:v];
        }
    }

    if (finished) {
        for (NshHostView* v in finished) {
            [surface->animatingViews removeObject:v];
        }
    }

    NSMutableArray<NshHostView*>* idleScrolls = nil;
    for (NshHostView* v in [surface->activeScrollViews copy]) {
        if (v.scrollContainer->recoverFrom) sample_zoom(v,now * 1000);
        wheel_tick(v,now*1000);
        report_scroll(surface,v);
        if (!v.scrollBoundsCommitted && (now - v.lastScrollEventTime) >= 0.12) {
            commit_scroll_bounds(v);
        }
        if ((now - v.lastScrollEventTime) >= 0.65) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (v.scrollbarLayer) v.scrollbarLayer.opacity = 0.0f;
            [CATransaction commit];
            if (!idleScrolls) idleScrolls = [NSMutableArray array];
            [idleScrolls addObject:v];
        }
    }
    if (idleScrolls) {
        for (NshHostView* v in idleScrolls) {
            [surface->activeScrollViews removeObject:v];
        }
    }

    // Allow the next move to share this link during continuous motion.
    BOOL moved = surface->mouse.pending;
    if (moved) flush_mouse(surface);
    if (surface->playing) surface->playing = nsh_macos_tick(surface->userdata,&surface->graphRate);
    surface->gpuPending = surface->gpuViews.count && gpu_tick(surface);
    if (@available(macOS 14.0,*)) update_surface_rate(surface);
    if (surface->on_frame) {
        NshMacMainFn frame = surface->on_frame;
        surface->on_frame = NULL;
        frame(surface->userdata);
        if (surface->perf) perf_tick(surface, now, period, changed);
        // Allow the engine to request another frame without stopping and
        // restarting CoreVideo between consecutive overscan batches.
        return;
    }
    if (surface->perf) perf_tick(surface, now, period, changed);
    if (!moved && !surface->playing && !surface->gpuPending && surface->animatingViews.count == 0 &&
        surface->activeScrollViews.count == 0 && surface->tracePending == 0 &&
        surface->displayLinkRunning) {
        surface->displayLinkRunning = NO;
        if (@available(macOS 14.0,*)) surface->windowLink.paused = YES;
        if (surface->displayLink) CVDisplayLinkStop(surface->displayLink);
    }
}

static CVReturn macos_display_link_cb(
    CVDisplayLinkRef displayLink,
    const CVTimeStamp* inNow,
    const CVTimeStamp* inOutputTime,
    CVOptionFlags flagsIn,
    CVOptionFlags* flagsOut,
    void* displayLinkContext
) {
    (void)displayLink; (void)inNow; (void)inOutputTime; (void)flagsIn; (void)flagsOut;
    NshWindowDelegate* delegate = (__bridge NshWindowDelegate*)displayLinkContext;
    CFTimeInterval tick = CACurrentMediaTime();
    double period = inOutputTime->videoTimeScale > 0 ? (double)inOutputTime->videoRefreshPeriod / inOutputTime->videoTimeScale : 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        surface_tick(delegate.surface, tick, period);
    });
    return kCVReturnSuccess;
}

static void ensure_display_link_running(NshMacSurface* surface) {
    if (!surface || surface->offscreen) return;
    if (@available(macOS 14.0,*)) {
        if (!surface->windowLink && !surface->displayLink) {
            surface->windowLink = surface->embedded
                ? [surface->root_view displayLinkWithTarget:surface->delegate selector:@selector(displayTick:)]
                : [surface->window displayLinkWithTarget:surface->delegate selector:@selector(displayTick:)];
            [surface->windowLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
        if (surface->windowLink) {
            update_surface_rate(surface);
            if (!surface->displayLinkRunning) {
                surface->displayLinkRunning = YES;
                surface->windowLink.paused = NO;
            }
            return;
        }
    }
    if (surface->displayLink == NULL) {
        CVDisplayLinkCreateWithActiveCGDisplays(&surface->displayLink);
        if (surface->displayLink != NULL) {
            CVDisplayLinkSetOutputCallback(surface->displayLink, macos_display_link_cb, (__bridge void*)surface->delegate);
        }
    }
    if (surface->displayLink != NULL && !surface->displayLinkRunning) {
        surface->displayLinkRunning = YES;
        CVDisplayLinkStart(surface->displayLink);
    }
}

static NSWindow *sheet_parent(NshMacSurface *s);
#include "picker.inc"
#include "alert.inc"
static NSImage *data_image(NSString *key) {
    NSRange comma = [key rangeOfString:@","];
    if (comma.location != NSNotFound) {
        NSString* type = [[key substringToIndex:comma.location] lowercaseString];
        NSString* payload = [key substringFromIndex:NSMaxRange(comma)];
        NSData* data = nil;
        if ([type hasSuffix:@";base64"]) {
            data = [[NSData alloc] initWithBase64EncodedString:payload options:0];
        } else if ([[[type componentsSeparatedByString:@";"] firstObject] isEqualToString:@"data:image/svg+xml"]) {
            // encodeURIComponent(svg) keeps '+' literal. Decode once on a cache miss.
            data = [[payload stringByRemovingPercentEncoding] dataUsingEncoding:NSUTF8StringEncoding];
        }
        if (data) return [[NSImage alloc] initWithData:data];
    }
    return nil;
}

#include "menu.inc"
#include "tray.inc"
#include "hotkeys.inc"
#include "shell.inc"
#include "slider.inc"

void macos_view_set_frame(NshMacSurface* surface, uint32_t node_id, float x, float y, float w, float h, uint16_t transition_ms) {
    if (!surface || node_id == 1) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v) return;
    NshSlider *owner = v.sliderPart;
    if (owner && owner->drag.active) return;
    if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h)) return;
    if (surface->selection) selection_changed(surface,v);
    NSRect target = NSMakeRect((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
    if (!surface->offscreen && !(surface->accessibility & 1) && transition_ms > 0 && v.hasInitialFrame) {
        v.fromFrame = v.frame;
        v.toFrame = target;
        v.animFrameStart = CACurrentMediaTime();
        v.animFrameDur = (double)transition_ms / 1000.0;
        v.animFrameActive = YES;
        [surface->animatingViews addObject:v];
        ensure_display_link_running(surface);
        return;
    }
    v.hasInitialFrame = YES;
    v.animFrameActive = NO;
    apply_frame_immediate(v, target);
}

void macos_view_set_visual(
    NshMacSurface* surface,
    uint32_t node_id,
    uint8_t has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
    uint8_t has_border, float bc_r, float bc_g, float bc_b, float bc_a,
    float border_width,
    float corner_radius,
    float opacity,
    uint8_t pointer_events, uint8_t cursor, bool hidden,
    uint8_t overflow,
    uint8_t user_select, bool selectable, bool selection_listener,
    const NshBorderSides *sides,
    const NshOutline *outline,
    const NshBackdrop *backdrop,
    float blur,const NshFilter *filters,size_t filterCount,
    const NshClipInset *inset,
    const NshTransition *transition,
    uint16_t transition_ms
) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.layer) return;

    if (v.styleCursor != cursor) {
        v.styleCursor=cursor;
        [v.window invalidateCursorRectsForView:v];
    }
    if (v.styleHidden != hidden) {
        v.styleHidden=hidden;
        macos_view_set_hidden(surface,node_id,v.mountHidden);
    }
    v.pointerEvents = pointer_events;
    if (surface->selection && (v.userSelect != user_select || v.selectableArea != selectable))
        selection_changed(surface,v);
    v.userSelect = user_select;
    v.selectableArea = selectable;
    v.listenSelection = selection_listener;
    if (v.overflowMode != overflow) {
        v.overflowMode = overflow;
        outline_clip(v);
    }
    if (v.blendMode != backdrop->blend) {
        v.blendMode = backdrop->blend;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        v.layer.compositingFilter = blend_filters[v.blendMode];
        [CATransaction commit];
    }
    if (backdrop->material || backdrop->glass || backdrop->blur > 0 || v.backdrop) set_backdrop(v,*backdrop);
    // Keep shared radii on the native fast path, including square corners.
    CACornerMask corners = 15;
    NshBorderSides uniform;
    if (sides->corner_mask && !sides->width_mask && !sides->color_mask && sides->pattern < 2) {
        float common=0;
        unsigned mask=0;
        BOOL shared=YES;
        for (int i=0;i<4;i++) {
            float r=sides->corner_mask & (1<<i) ? sides->radii[i] : corner_radius;
            if (r<=0) continue;
            mask |= 1<<i;
            if (common && common!=r) shared=NO;
            common=r;
        }
        if (shared) {
            corner_radius=common;
            corners=mask ?: 15;
            uniform=*sides;
            uniform.corner_mask=0;
            sides=&uniform;
        }
    }
    if (v.layer.maskedCorners != corners) v.layer.maskedCorners = corners;
    if (@available(macOS 10.15,*)) {
        CALayerCornerCurve curve=sides->curve==2 ? kCACornerCurveContinuous : kCACornerCurveCircular;
        if (v.layer.cornerCurve!=curve) v.layer.cornerCurve=curve;
    }
    if (sides->width_mask || sides->color_mask || sides->corner_mask || sides->pattern>=2 || v.borderLayer)
        set_border_sides(v,sides);
    if (outline->width > 0 || v.outlineLayer) set_outline(v,outline);
    NshPaint target = { {bg_r,bg_g,bg_b,bg_a}, {bc_r,bc_g,bc_b,bc_a},
                        border_width,corner_radius,opacity,has_bg,has_border,*inset,blur };
    if (filterCount) set_chain(v,filters,filterCount);
    // The older transitionMs shorthand also drives frame changes. Its
    // offscreen contract is synchronous, unlike timed NSH paint changes.
    NshTransition spec = *transition;
    if (!spec.specified && !surface->offscreen && transition_ms)
        spec = (NshTransition){ .duration=transition_ms, .mask=NSH_TRANSITION_ALL, .mode=NSH_LEGACY };
    if (v.hasInitialVisual && !(surface->accessibility & 1) && spec.mask &&
        (spec.duration > 0 || spec.mode == NSH_SPRING)) {
        double now = surface->offscreen ? surface->visualTestNs / 1e6 : CACurrentMediaTime() * 1000;
        NshVisualMotion *motion = v.motion;
        NshTransitionTrack initial = {0};
        NshTransitionTrack *track = motion ? &motion->track : &initial;
        NshPaint current = v.paint;
        if (motion) nsh_transition_sample(track,now,&current);
        nsh_transition_start(track,&spec,&current,&target,now);
        if (track->active) {
            if (!motion) {
                motion = [NshVisualMotion new];
                motion->track = initial;
                v.motion = motion;
                [surface->animatingViews addObject:v];
            }
            sample_visual(v,now,NO);
            if (!surface->offscreen) ensure_display_link_running(surface);
            return;
        }
    }
    v.hasInitialVisual = YES;
    if (v.motion) {
        v.motion = nil;
        if (!v.animFrameActive) [surface->animatingViews removeObject:v];
    }
    apply_visual_immediate(v,target);
}

float macos_surface_scale(NshMacSurface* surface) {
    return (float)(surface->root_view.window.backingScaleFactor ?: 1.0);
}

// nsh-platform-macos decor::fit_contents uses a clipping layer and a
// fitted picture. Position, sampling and resize never touch the decoder.
static CGFloat image_origin(NshObjectPosition p, int axis, CGFloat space) {
    if (!p.specified) return space/2;
    CGFloat n=p.xy[axis];
    if (p.percent & (1<<axis)) n=space*(n/100);
    return p.from_end & (1<<axis) ? space-n : n;
}

static void fit_image(NshHostView *v) {
    CALayer *picture=v.imagePicture;
    if (!picture) return;
    CGSize box=v.imageLayer.bounds.size, natural=v.imageObj.size;
    CGFloat w=box.width, h=box.height;
    if (v.imageFit!=2 && natural.width>0 && natural.height>0) {
        CGFloat sx=w/natural.width, sy=h/natural.height;
        CGFloat k=MIN(sx,sy);
        switch (v.imageFit) {
            case 1: k=MAX(sx,sy); break;
            case 3: k=1; break;
            case 4: k=MIN(1,k); break;
        }
        w=natural.width*k;
        h=natural.height*k;
    }
    NshObjectPosition p=v.imagePosition;
    CGRect frame=CGRectMake(image_origin(p,0,box.width-w),image_origin(p,1,box.height-h),w,h);
    if (!CGRectEqualToRect(picture.frame,frame)) picture.frame=frame;
    if (picture.mask) picture.mask.frame=picture.bounds;
    CALayerContentsFilter filter=p.rendering==2 ? kCAFilterNearest : kCAFilterLinear;
    if (picture.magnificationFilter!=filter) picture.magnificationFilter=filter;
    if (picture.mask) picture.mask.magnificationFilter=filter;
}

void macos_image_position(NshMacSurface *surface,uint32_t id,uint8_t fit,const NshObjectPosition *spec) {
    NshHostView *v=surface->views[@(id)];
    if (!v || v.tagKind!=4) return;
    v.imageFit=fit;
    v.imagePosition=*spec;
    if (!v.imagePicture) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    fit_image(v);
    [CATransaction commit];
}

static NSImage *resolve_image(NshMacSurface *surface, const char *src, size_t len,
                              const uint8_t *bytes, size_t count, uint64_t hash) {
    NSString* key = (src && len > 0) ? [[NSString alloc] initWithBytes:src length:len encoding:NSUTF8StringEncoding] : @"";
    NSImage* img = nil;
    if (key.length > 0) {
        // Include the content identity so a watched file can be replaced
        // under the same URL without showing an old bitmap.
        if (bytes) key = [key stringByAppendingFormat:@"#%llx", (unsigned long long)hash];
        img = [surface->imageCache objectForKey:key];
        if (!img) {
            if (bytes) {
                img = [[NSImage alloc] initWithData:[NSData dataWithBytes:bytes length:count]];
            } else if ([key hasPrefix:@"data:image/"]) {
                img = data_image(key);
            } else if ([key hasPrefix:@"sf:"]) {
                NSString* sym = [key substringFromIndex:3];
                if (@available(macOS 11.0, *)) {
                    img = [NSImage imageWithSystemSymbolName:sym accessibilityDescription:nil];
                    if (img) {
                        NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:16.0 weight:NSFontWeightSemibold];
                        if (@available(macOS 12.0, *)) {
                            NSImageSymbolConfiguration* colorCfg = [NSImageSymbolConfiguration configurationWithHierarchicalColor:[NSColor colorWithSRGBRed:0.145 green:0.388 blue:0.922 alpha:1.0]];
                            cfg = [cfg configurationByApplyingConfiguration:colorCfg];
                        }
                        img = [img imageWithSymbolConfiguration:cfg] ?: img;
                    }
                }
            }
            if (img) {
                NSUInteger cost = (NSUInteger)(MAX(1, img.size.width) * MAX(1, img.size.height) * 4);
                [surface->imageCache setObject:img forKey:key cost:cost];
            }
        }
    }
    return img;
}

void macos_view_set_image(NshMacSurface* surface, uint32_t node_id, const char* src, size_t len, uint8_t fit, const uint8_t* bytes, size_t count, uint64_t hash, const float* tint, double* pixels, const char *fallback, size_t fallbackLen, const uint8_t *preview, size_t previewLen, uint64_t previewHash, float blur, float fade) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || v.tagKind != 4) return;

    NSImage *img = resolve_image(surface, src, len, bytes, count, hash);
    BOOL loaded = img != nil;
    if (!loaded && fallbackLen) img = resolve_image(surface, fallback, fallbackLen, preview, previewLen, previewHash);
    if (pixels && loaded) {
        // Raster dimensions describe the variant actually loaded. Keep SVG
        // and system vector symbols in points, independent of display scale.
        pixels[0] = img.size.width;
        pixels[1] = img.size.height;
        for (NSImageRep *rep in img.representations) {
            if (![rep isKindOfClass:NSBitmapImageRep.class]) continue;
            pixels[0] = rep.pixelsWide;
            pixels[1] = rep.pixelsHigh;
            break;
        }
    }
    v.imageObj = img;
    v.imageFit = fit;

    if (v.layer != nil) {
        if (v.imageLayer == nil) {
            NshContentLayerDelegate* del = [[NshContentLayerDelegate alloc] init];
            del.hostView = v;
            CALayer* il = [CALayer layer];
            il.delegate = del;
            il.zPosition = 0.25;
            il.masksToBounds = YES;
            [v.layer addSublayer:il];
            v.imageLayerDelegate = del;
            v.imageLayer = il;
            v.imagePicture = [CALayer layer];
            [il addSublayer:v.imagePicture];
        }
        CGFloat scale = v.window ? v.window.backingScaleFactor : ([NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        v.imageLayer.frame = v.bounds;
        v.imageLayer.contentsScale = scale;
        v.imagePicture.contentsScale = scale;
        CALayer* target = v.imagePicture;
        if (img && tint) {
            // Keep one source image across theme changes and tint only
            // its alpha mask, including SVG icons and transparent PNGs.
            v.imagePicture.contents = nil;
            if (!v.imagePicture.mask) v.imagePicture.mask = [CALayer layer];
            target = v.imagePicture.mask;
            target.frame = v.imagePicture.bounds;
            target.contentsScale = scale;
            v.imagePicture.backgroundColor = [NSColor colorWithSRGBRed:tint[0] green:tint[1] blue:tint[2] alpha:tint[3]].CGColor;
        } else {
            v.imagePicture.mask = nil;
            v.imagePicture.backgroundColor = nil;
        }
        target.contents = img ? [img layerContentsForContentsScale:scale] : nil;
        fit_image(v);
        if (blur > 0 && img) {
            CIFilter *filter = [CIFilter filterWithName:@"CIGaussianBlur"];
            [filter setValue:@(blur) forKey:kCIInputRadiusKey];
            v.imageLayer.filters = filter ? @[filter] : nil;
        } else v.imageLayer.filters = nil;
        [v.imageLayer removeAnimationForKey:@"nshImageFade"];
        if (loaded && fade > 0 && !surface->offscreen) {
            CABasicAnimation *in = [CABasicAnimation animationWithKeyPath:@"opacity"];
            in.fromValue = @0;
            in.toValue = @1;
            in.duration = fade / 1000.0;
            [v.imageLayer addAnimation:in forKey:@"nshImageFade"];
        }
        [CATransaction commit];
    }
}

// Use the glyph layer as the alpha mask, never a view's background or
// border. Like the CoreText path, positive y points down. Leave ordinary
// labels on their existing fast path, including unlayered rich text.
static void text_shadow(CALayer *layer, const NshShadow *shadow, BOOL offscreen) {
    if (!layer || (!shadow && !layer.shadowOpacity)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (shadow) {
        const uint8_t *c = shadow->rgba;
        layer.shadowColor = [NSColor colorWithSRGBRed:c[0]/255.0 green:c[1]/255.0 blue:c[2]/255.0 alpha:1].CGColor;
        layer.shadowOffset = CGSizeMake(shadow->x,offscreen ? -shadow->y : shadow->y);
        layer.shadowRadius = shadow->blur;
        layer.shadowOpacity = shadow->rgba[3]/255.f;
    } else {
        layer.shadowOpacity = 0;
        layer.shadowColor = nil;
    }
    [CATransaction commit];
}

void macos_view_set_text(
    NshMacSurface* surface,
    uint32_t node_id,
    void* ct_frame_retained,
    bool rich,
    const char *content,
    size_t len,
    float content_x,
    float content_y,
    float content_w,
    float content_h,
    const NshShadow *shadow,
    const NshDecoration *decoration
) {
    if (!surface) {
        if (ct_frame_retained) CFRelease((CFTypeRef)ct_frame_retained);
        return;
    }
    NshHostView* v = surface->views[@(node_id)];
    if (!v) {
        if (ct_frame_retained) CFRelease((CFTypeRef)ct_frame_retained);
        return;
    }
    if (v.ctFrame != NULL) {
        CFRelease(v.ctFrame);
        v.ctFrame = NULL;
    }
    if (surface->selection) selection_changed(surface,v);
    v.contentRect = CGRectMake(content_x, content_y, content_w, content_h);
    if (rich) v.axText = nil;
    else {
        NSString *previous = v.axText;
        v.axText = len ? [[NSString alloc] initWithBytes:content length:len encoding:NSUTF8StringEncoding] : nil;
        if (!v.axRole) apply_access(v,v.access);
        if (previous && ![previous isEqual:v.axText] && !surface->offscreen && v.axText.length && !v.isHiddenOrHasHiddenAncestor) {
            for (NSView *view = v; view; view = view.superview) {
                if (![view isKindOfClass:NshHostView.class]) continue;
                NshAccessibility access = ((NshHostView *)view).access;
                if (access.hidden) break;
                if (!access.live_region) continue;
                NSAccessibilityPostNotificationWithUserInfo(v.window, NSAccessibilityAnnouncementRequestedNotification,
                    @{NSAccessibilityAnnouncementKey:v.axText, NSAccessibilityPriorityKey:
                        @(access.live_region == 2 ? NSAccessibilityPriorityHigh : NSAccessibilityPriorityMedium)});
                break;
            }
        }
    }
    if (rich) {
        v.contentLayer.contents = nil;
        set_rich_text(v, CFBridgingRelease(ct_frame_retained), v.contentRect);
        if (shadow) v.richView.wantsLayer = YES;
        text_shadow(v.richView.layer, shadow, surface->offscreen);
        return;
    }
    v.richView.host = nil;
    [v.richView removeFromSuperview];
    v.richView = nil;
    v.ctFrame = ct_frame_retained;

    if (v.layer != nil) {
        if (v.contentLayer == nil && v.ctFrame != NULL) {
            NshContentLayerDelegate* del = [[NshContentLayerDelegate alloc] init];
            del.hostView = v;
            CALayer* cl = [CALayer layer];
            cl.delegate = del;
            cl.zPosition = 0.5;
            [v.layer addSublayer:cl];
            v.contentLayerDelegate = del;
            v.contentLayer = cl;
        }
        if (v.contentLayer != nil) {
            CGFloat scale = v.window ? v.window.backingScaleFactor : ([NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0);
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            v.contentLayer.contentsScale = scale;
            v.contentLayer.frame = v.contentRect;
            v.contentLayerDelegate.decoration = *decoration;
            text_shadow(v.contentLayer, shadow, surface->offscreen);
            if (v.ctFrame == NULL) {
                v.contentLayer.contents = nil;
            }
            [CATransaction commit];
            if (v.ctFrame != NULL) {
                [v.contentLayer setNeedsDisplay];
            }
        }
    }
}

void macos_hit_overflow(NshMacSurface *surface, uint32_t id, float x, float y, float w, float h) {
    if (surface) surface->views[@(id)].hitOverflow = NSMakeRect(x,y,w,h);
}

bool macos_view_hit_slop(NshMacSurface *surface, uint32_t node_id, float *sides, bool set) {
    NshHostView *v = surface->views[@(node_id)];
    if (!v) return false;
    if (set) v.hitSlop = NSEdgeInsetsMake(sides[0],sides[3],sides[2],sides[1]);
    else {
        NSEdgeInsets e = v.hitSlop;
        sides[0] = e.top; sides[1] = e.right; sides[2] = e.bottom; sides[3] = e.left;
    }
    return true;
}

void macos_view_set_label(NshMacSurface *surface, uint32_t node_id, const char *label, size_t len) {
    NshHostView *v = surface->views[@(node_id)];
    NSString *name = len ? [[NSString alloc] initWithBytes:label length:len encoding:NSUTF8StringEncoding] : nil;
    if (v.editor) v.editor.accessibilityLabel = name;
    if (v.inputArea) v.inputArea.accessibilityLabel = name;
    if (v.textField) v.textField.accessibilityLabel = name;
    else v.accessibilityLabel = name;
}

void macos_view_set_description(NshMacSurface *surface, uint32_t node_id, const char *text, size_t len) {
    NshHostView *v = surface->views[@(node_id)];
    NSView *element = (NSView *)v.inputArea ?: v.textField ?: (NSView *)v.editor ?: v;
    element.accessibilityHelp = len ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : nil;
}

uint8_t macos_test_dialog(NshMacSurface *surface, uint32_t root, const uint8_t *bytes, size_t len) {
    if (!surface || !surface->offscreen) return 0;
    NshHostView *content = surface->views[@(root)];
    if (!content || content.window.contentView != content) return 0;
    NshHostView *v = content.activeDialog;
    NSDictionary *expected = alert_json(bytes, len);
    if (!expected) return 0;
    if ([expected[@"role"] isEqual:@"none"]) return !v;
    if (!v.isAccessibilityElement || ![v.accessibilityRole isEqual:NSAccessibilityGroupRole]) return 0;
    NSString *role = [v.accessibilitySubrole isEqual:@"AXSystemDialog"] ? @"alertdialog" :
                     [v.accessibilitySubrole isEqual:NSAccessibilityDialogSubrole] ? @"dialog" : nil;
    return [role isEqual:expected[@"role"]] &&
           (!expected[@"label"] || [(v.accessibilityLabel ?: @"") isEqual:expected[@"label"]]) &&
           (!expected[@"description"] || [(v.accessibilityHelp ?: @"") isEqual:expected[@"description"]]);
}

uint8_t macos_test_label(NshMacSurface *surface, uint32_t node_id, const char *label, size_t len) {
    if (!surface || !surface->offscreen) return 0;
    NshHostView *v = surface->views[@(node_id)];
    if (!v) return 0;
    NSString *name = v.textField ? v.textField.accessibilityLabel : v.accessibilityLabel;
    return [(name ?: @"") isEqualToString:[[NSString alloc] initWithBytes:label length:len encoding:NSUTF8StringEncoding]];
}

uint32_t macos_test_choice(NshMacSurface *surface, uint32_t node_id, uint8_t key) {
    if (!surface || !surface->offscreen) return 0;
    return [surface->views[@(node_id)] choiceTarget:key rtl:NO];
}

void macos_splitter(NshMacSurface *s, uint32_t node, bool vertical, double min, double max, double value) {
    NshHostView *v = s->views[@(node)];
    if (!v) return;
    uint8_t axis = vertical ? 2 : 1;
    if (axis != v.splitterAxis) {
        v.splitterAxis = axis;
        v.accessibilityElement = YES;
        v.accessibilityRole = NSAccessibilitySliderRole;
        v.accessibilityOrientation = vertical ? NSAccessibilityOrientationVertical : NSAccessibilityOrientationHorizontal;
        v.accessibilityEnabled = !v.disabled;
        [v updateTrackingAreas];
        [v.window invalidateCursorRectsForView:v];
    }
    v.accessibilityMinValue = @(min);
    v.accessibilityMaxValue = @(max);
    v.accessibilityValue = @(value);
}

// Direct AX calls exercise the mounted control without moving the mouse,
// opening VoiceOver, selecting a window or posting system events.
void macos_test_hover(NshMacSurface *s, uint32_t node, uint8_t entered) {
    if (!s || !s->offscreen) return;
    NshHostView *v = s->views[@(node)];
    if (!v.window || v.isHiddenOrHasHiddenAncestor) return;
    if (entered) [v mouseEntered:nil];
    else [v mouseExited:nil];
}

double macos_test_splitter(NshMacSurface *s, uint32_t node, uint8_t action) {
    if (!s || !s->offscreen) return NAN;
    NshHostView *v = s->views[@(node)];
    if (!v.splitterAxis || !v.isAccessibilityElement || ![v.accessibilityRole isEqual:NSAccessibilitySliderRole] ||
        [v isAccessibilityEnabled] == v.disabled) return NAN;
    if (action == 0) [v accessibilityPerformIncrement];
    if (action == 1) [v accessibilityPerformDecrement];
    if (action == 2) [v mouseEntered:nil];
    if (action == 3) [v mouseExited:nil];
    return [v.accessibilityValue doubleValue];
}

void macos_view_set_events(
    NshMacSurface* surface,
    uint32_t node_id,
    uint8_t listen_press,
    uint8_t listen_touch,
    uint8_t listen_hint,
    uint8_t listen_context,
    uint8_t listen_mouse,
    uint8_t file_drop,
    uint16_t input_flags,
    uint8_t listen_input,
    uint8_t submit,
    uint8_t keep_focus,
    uint8_t auto_focus,
    uint8_t listen_scroll,
    uint8_t scroll_phases,
    const NshScrollConfig *config,
    uint8_t track_hover,
    uint8_t track_active,
    bool tap,
    float long_delay,
    uint8_t track_focus,
    uint8_t disabled,
    uint8_t choice,
    uint8_t window_parts,
    const NshAccessibility *access,
    const NshChoiceLinks *links
) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v) return;
    v.windowParts = surface->embedded ? 0 : window_parts;
    v.listenPress = (listen_press != 0);
    v.listenContext = listen_context != 0;
    BOOL wheel = (input_flags & (1 << 10)) != 0; // InputObservers.wheel
    if (v.listenWheel != wheel) {
        if (wheel) ++surface->wheelListeners;
        else --surface->wheelListeners;
        v.listenWheel = wheel;
    }
    if (v.listenMouse != listen_mouse) {
        if (!v.listenMouse) surface->mouseListeners++;
        if (!listen_mouse) {
            [surface->mouse.path removeObjectIdenticalTo:v];
            if (!--surface->mouseListeners) surface->mouse = nil;
        }
        v.listenMouse = listen_mouse;
        if (listen_mouse && !surface->offscreen && !surface->embedded) v.window.acceptsMouseMovedEvents = YES;
    }
    if (v.listenDrop != !!file_drop) {
        if (!file_drop) invalidate_drop(v);
        v.listenDrop = !!file_drop;
        if (file_drop) [v registerForDraggedTypes:drop_kinds()];
        else [v unregisterDraggedTypes];
    }
    BOOL wasListening = v.listenTouch || v.listenHint;
    v.listenTouch = listen_touch != 0;
    v.listenHint = listen_hint != 0;
    if (wasListening != (v.listenTouch || v.listenHint)) {
        if (wasListening) surface->touchListeners--;
        else surface->touchListeners++;
    }
    v.listenInput = (listen_input != 0);
    v.listenSubmit = submit != 0;
    v.keepFocus = keep_focus != 0;
    if (!surface->offscreen && auto_focus && !v.autoFocus && v.textField) {
        // DOM insertion and layout finish later in this mount transaction.
        // Only change first responder inside an already active key window.
        __weak NshHostView *target = v;
        __weak NshWindowDelegate *owner = surface->delegate;
        dispatch_async(dispatch_get_main_queue(), ^{
            NshHostView *host = target;
            if (!owner.surface || host.surfacePtr != owner.surface || !host.autoFocus) return;
            NSView *input = (NSView *)host.inputArea ?: host.textField;
            if (host.textField.enabled && input.window.isKeyWindow && owns_focus(owner.surface) && !input.isHiddenOrHasHiddenAncestor)
                [input.window makeFirstResponder:input];
        });
    }
    v.autoFocus = auto_focus != 0;
    v.listenScroll = (listen_scroll & 1) != 0;
    if (v.scrollContainer) {
        v.scrollContainer->horizontal = (listen_scroll & 2) != 0;
        v.scrollContainer->phaseMask = scroll_phases;
        if (!scroll_phases && !v.scrollContainer->motion.kind) v.scrollContainer->wheel = 0;
        configure_pull(v,config);
        v.scrollbarLayer.hidden = (listen_scroll & 4) != 0;
    }
    v.trackHover = (track_hover != 0);
    v.trackActive = (track_active != 0);
    v.listenTap = tap;
    v.listenLong = long_delay >= 0;
    v.longDelay = long_delay;
    if (surface->held.source == v && (!v.listenLong || disabled)) cancel_hold(surface,v);
    v.trackFocus = (track_focus != 0);
    if (disabled && !v.disabled) cancel_gestures(surface,v);
    v.disabled = (disabled != 0);
    if (v.editor) v.editor.editable = !v.disabled && !v.editor.readOnly;
    if (v.splitterAxis) v.accessibilityEnabled = !v.disabled;
    if (choice >= 30 && choice <= 36) {
        // Bars share choice routing but preserve button/link semantics.
        v.links = *links;
        v.choice = choice;
        if (choice <= 34) v.accessibilityOrientation = choice == 30 ? NSAccessibilityOrientationUnknown :
            (choice == 31 || choice == 33 ? NSAccessibilityOrientationHorizontal : NSAccessibilityOrientationVertical);
    } else if (choice >= 19) {
        v.links = *links;
        v.choice = choice;
        v.accessibilityElement = YES;
        v.accessibilityEnabled = !disabled;
        if (choice <= 20) {
            v.accessibilityRole = NSAccessibilityPopUpButtonRole;
            v.accessibilityExpanded = choice == 20;
        } else if (choice == 28 || choice == 29) {
            v.accessibilityRole = NSAccessibilityCheckBoxRole;
            v.accessibilityValue = @(choice == 29);
        } else if (choice == 21 || choice == 27) {
            v.accessibilityRole = NSAccessibilityListRole;
        } else if (choice == 25 || choice == 26) {
            v.accessibilityRole = choice == 25 ? NSAccessibilityHeadingRole : NSAccessibilityGroupRole;
        } else {
            v.accessibilityRole = NSAccessibilityRowRole;
            v.accessibilitySelected = choice == 23;
            v.accessibilityValue = choice == 24 ? @YES : nil;
        }
    } else if (choice >= 12 && choice <= 18) {
        v.links = *links;
        v.choice = choice;
        v.accessibilityElement = YES;
        v.accessibilityRole = choice == 12 ? NSAccessibilityMenuRole :
            choice == 18 ? NSAccessibilitySplitterRole : NSAccessibilityMenuItemRole;
        v.accessibilityEnabled = !disabled && choice != 18;
        if (choice == 13) v.accessibilityExpanded = (access->state & NshAxExpanded) != 0;
        v.accessibilityValue = choice >= 14 && choice <= 17 ? @(choice == 15 || choice == 17) : nil;
    } else if (choice || v.choice) {
        // Roles mirror ops.Choice. AppKit represents tabs as radio buttons in a tab group.
        const BOOL member = choice == 4 || choice == 5 || choice == 10 || choice == 11;
        v.links = *links;
        v.choice = choice;
        v.accessibilityElement = choice && choice != 6;
        if (member) {
            v.accessibilityRole = NSAccessibilityRadioButtonRole;
            v.accessibilitySubrole = choice <= 5 ? NSAccessibilityTabButtonSubrole : nil;
            v.accessibilitySelected = choice == 5;
            v.accessibilityValue = @(choice == 5 || choice == 11);
            v.accessibilityEnabled = !disabled;
        } else if (choice && choice != 6) {
            v.accessibilityRole = choice <= 3 ? NSAccessibilityTabGroupRole : NSAccessibilityRadioGroupRole;
        }
    }
    if (v.textField != nil) {
        v.inputFlags = input_flags;
        v.textField.enabled = (disabled == 0);
        v.textField.editable = !(input_flags & NshReadOnly);
        v.textField.selectable = YES;
        configure_input_area(v);
        v.inputArea.enclosingScrollView.hasVerticalScroller = !(listen_scroll & 4);
        if (!v.listenScroll || !v.inputArea) v.lastReportedViewportH = 0;
    }
    BOOL mayLoseFocus = v.access.focusable != access->focusable || v.access.state != access->state;
    apply_access(v,*access);
    if (!surface->offscreen && mayLoseFocus && !v.acceptsFirstResponder &&
        v.window.isKeyWindow && v.window.firstResponder == v) [v.window makeFirstResponder:nil];
    [v updateTrackingAreas];
    if (v.window) {
        [v.window invalidateCursorRectsForView:v];
    }
}

void macos_view_set_input_max_length(NshMacSurface* surface, uint32_t node_id, uint32_t max_length) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v) return;
    v.maxLength = max_length;
}

void macos_view_set_input_style(NshMacSurface* surface, uint32_t node_id, float r, float g, float b, float a, float font_size, bool bold, bool semibold, bool mono, uint32_t family, float top, float right, float bottom, float left) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    v.textField.textColor = [NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
    if (font_size > 0.0f) {
        CGFloat weight = semibold ? NSFontWeightSemibold : bold ? NSFontWeightBold : NSFontWeightRegular;
        NSFont *named = family ? CFBridgingRelease(nsh_copy_family_font(family,font_size,bold)) : nil;
        v.textField.font = named ?: mono ? [NSFont monospacedSystemFontOfSize:font_size weight:weight] :
            [NSFont systemFontOfSize:font_size weight:weight];
    }
    ((NshInputCell *)v.textField.cell).padding = NSEdgeInsetsMake(top,left,bottom,right);
    v.inputArea.font = v.textField.font;
    v.inputArea.textColor = v.textField.textColor;
    layout_input(v);
}

void macos_choice_value(NshMacSurface *surface, uint32_t node_id, const char *text, size_t len) {
    surface->views[@(node_id)].accessibilityValue = len ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : nil;
}

void macos_module_action(NshMacSurface *surface, bool announce, const uint8_t *text, size_t len) {
    if (!surface || surface->offscreen) return;
    NSWindow *window = surface->window;
    if (!window.isKeyWindow) return;
    if (!announce) {
        [window makeFirstResponder:nil];
        return;
    }
    NSString *message = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    if (message.length) NSAccessibilityPostNotificationWithUserInfo(NSApp,
        NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey: message, NSAccessibilityPriorityKey: @(NSAccessibilityPriorityMedium)});
}

void macos_haptic(NshMacSurface *surface, uint8_t pattern) {
    if (!surface || surface->offscreen || !surface->window) return;
    NSHapticFeedbackPattern feedback = pattern == 1 ? NSHapticFeedbackPatternAlignment :
        pattern == 2 ? NSHapticFeedbackPatternLevelChange : NSHapticFeedbackPatternGeneric;
    [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:feedback
        performanceTime:NSHapticFeedbackPerformanceTimeNow];
}

void macos_ref_command(NshMacSurface *surface, uint32_t node_id, uint8_t action) {
    NshHostView *v = surface->views[@(node_id)];
    if (!v || !v.window) return;
    if (action == 2) {
        NshHostView *area = surface->selection.area;
        if (area && (area == v || [area isDescendantOf:v] || [v isDescendantOf:area]))
            [surface->selection clear];
        return;
    }
    if (v.isHiddenOrHasHiddenAncestor) return;
    if (action == 1) {
        NshHostView *area = nil;
        for (NSView *p=v; p; p=p.superview) {
            if ([p isKindOfClass:NshHostView.class] && ((NshHostView *)p).selectableArea)
                area = (NshHostView *)p;
        }
        if (area) [selection_begin(area) selectAll:nil];
        return;
    }
    if (surface->offscreen || !v.window.isKeyWindow || !owns_focus(surface) || !modal_allows(v.window,v)) return;
    NSView *element = (NSView *)v.inputArea ?: v.textField ?: (NSView *)v.editor ?: v;
    if (!v.disabled && v.access.focusable != 2 && element.acceptsFirstResponder)
        [v.window makeFirstResponder:element];
    NSAccessibilityPostNotificationWithUserInfo(v,NSAccessibilityLayoutChangedNotification,
        @{ NSAccessibilityUIElementsKey: @[element] });
}

void macos_request_focus(NshMacSurface *surface, uint32_t node_id, bool focused) {
    if (!surface || surface->offscreen) return;
    __weak NshHostView *target = surface->views[@(node_id)];
    __weak NshWindowDelegate *owner = surface->delegate;
    dispatch_async(dispatch_get_main_queue(), ^{
        NshHostView *v = target;
        if (!owns_focus(owner.surface) || v.surfacePtr != owner.surface) return;
        if (!focused) {
            // Run in the same queue as focus. A delayed ref.blur() cannot
            // end a different field's editing, even with a shared field editor.
            NSWindow *window = NSApp.keyWindow;
            NshMacSurface *s = owner.surface;
            if (!s || !window || !key_root(s, window) || s->errorOverlay) return;
            NSView *editor = responder_view(window);
            if (!editor) return;
            if (node_id == 1) {
                if (![window.firstResponder isKindOfClass:NSTextView.class] &&
                    ![window.firstResponder isKindOfClass:NSTextField.class]) return;
            } else if (!v || (editor != v && editor != v.textField && editor != v.inputArea && editor != v.editor)) return;
            [window makeFirstResponder:nil];
            return;
        }
        if (v && v.window.isKeyWindow && !v.disabled && v.access.focusable != 2 && !v.isHiddenOrHasHiddenAncestor)
            [v.window makeFirstResponder:(NSView *)v.inputArea ?: v.textField ?: (NSView *)v.editor ?: (NSView *)v];
    });
}

void macos_scroll_policy(NshMacSurface *surface,uint32_t id,const NshScrollPolicy *policy,const float *points,size_t count) {
    NshHostView *v = surface->views[@(id)];
    NshScrollContainerView *c = v.scrollContainer;
    if (!c) return;
    CGFloat previous = c->policy.inset.top;
    c->policy = *policy;
    c->snapPoints = count ? [NSData dataWithBytes:points length:count*sizeof(float)] : nil;
    c->motion.kind = 0;
    c->travel = c->speed = 0;
    if (policy->disabled) c->wheel = 0;
    if (!c->horizontal && c->zoom.max <= c->zoom.min) {
        if (v.scrollOffsetY == -previous && !v.scrollContentSize.height) v.scrollOffsetY = -policy->inset.top;
        v.scrollBoundsCommitted = NO;
        commit_scroll_bounds(v);
    }
    update_scrollbar_geometry(v,NO);
}

void macos_view_set_scroll_offset(NshMacSurface* surface, uint32_t node_id, float y) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (v.inputArea) {
        CGFloat maxY = MAX(0, NSHeight(v.inputArea.frame) - NSHeight(v.inputArea.enclosingScrollView.contentView.bounds));
        [v.inputArea scrollPoint:NSMakePoint(0, MIN(maxY, MAX(0,y)))];
        return;
    }
    if (!v.scrollContainer) return;
    if (v.scrollContainer->motion.kind) {
        v.scrollContainer->motion.kind = 0;
        wheel_phase(v,WheelFinish);
    }
    if (v.scrollContainer->horizontal || v.scrollContainer->zoom.max > v.scrollContainer->zoom.min) {
        v.scrollContainer->zoom.y = y;
        apply_zoom_bounds(v,NO);
        return;
    }
    v.scrollOffsetY = MIN(MAX(-v.scrollContainer->policy.inset.top, y),scroll_max(v));
    drive_scroll(v);
    pin_sticky(surface,v.scrollContainer);
    // Core already knows this offset. A wheel return to the old origin is
    // still a real event, even if it happens before the next display tick.
    v.lastReportedOffsetY = v.scrollOffsetY;
    v.lastReportedViewportH = v.bounds.size.height;
    v.scrollDirtyReport = NO;
    v.scrollBoundsCommitted = NO;
    commit_scroll_bounds(v);
    update_scrollbar_geometry(v, NO);
}

void macos_view_set_scroll_content_size(NshMacSurface* surface, uint32_t node_id, float w, float h) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.scrollContainer) return;
    v.scrollContentSize = NSMakeSize((CGFloat)w, (CGFloat)h);
    CGFloat maxScroll = scroll_max(v);
    if (v.scrollOffsetY > maxScroll) {
        v.scrollOffsetY = maxScroll;
        v.scrollDirtyReport = YES;
        [surface->activeScrollViews addObject:v];
        ensure_display_link_running(surface);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (v.scrollBoundsCommitted) {
        [v.scrollContainer setBoundsOrigin:NSMakePoint(-v.scrollContainer->policy.inset.left, v.scrollOffsetY)];
    } else {
        CGFloat deltaY = v.scrollOffsetY - v.scrollContainer.bounds.origin.y;
        v.scrollContainer.layer.sublayerTransform = CATransform3DMakeTranslation(0.0, -deltaY, 0.0);
    }
    update_scrollbar_geometry(v, NO);
    [CATransaction commit];
}

void macos_view_set_hidden(NshMacSurface* surface, uint32_t node_id, uint8_t hidden) {
    if (!surface || node_id == 1) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v) return;
    if (surface->selection) selection_changed(surface,v);
    // Pool recycling and portal placement are independent of CSS visibility.
    v.mountHidden=hidden;
    BOOL next=v.styleHidden || v.mountHidden;
    if (next) cancel_touch(surface,v);
    v.hidden=next;
    if (v.shadows) place_shadows(v,NO);
}

void macos_view_set_input_value(NshMacSurface* surface, uint32_t node_id, const char* text, size_t len) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    NSString* s = (text && len > 0) ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : @"";
    NshFieldEditor *editor = field_editor(v);
    if (editor.hasMarkedText) {
        editor.pendingValue = s;
        return;
    }
    if (editor && ![editor.string isEqualToString:s]) {
        v.updatingInputFromCore = YES;
        editor.string = s;
        v.updatingInputFromCore = NO;
    }
    if (editor && ([(NshInputCell *)v.textField.cell options]&InputSelectedRange)) apply_input_range(v,editor,NO);
    queue_input_layout(v);
    if (![v.textField.stringValue isEqualToString:s]) {
        v.updatingInputFromCore = YES;
        v.textField.stringValue = s ?: @"";
        v.updatingInputFromCore = NO;
    }
}

void macos_view_set_input_placeholder(NshMacSurface* surface, uint32_t node_id, const char* text, size_t len) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    NSString* s = (text && len > 0) ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : @"";
    set_placeholder(v,s ?: @"");
    v.inputArea.needsDisplay = YES;
}

void macos_trace_begin(NshMacSurface* surface, uint64_t id) {
    surface->traceId = id;
    if (surface->offscreen) return;
    CFTimeInterval start = CACurrentMediaTime();
    [CATransaction begin];
    // The asynchronous completion must not retain or read a C surface.
    [CATransaction setCompletionBlock:^{
        fprintf(stderr, "[trace] ca_complete=%llu since_begin_us=%.0f\n",
                (unsigned long long)id, (CACurrentMediaTime() - start) * 1e6);
    }];
}

void macos_trace_end(NshMacSurface* surface) {
    if (surface->offscreen) return;
    [CATransaction commit];
    surface->traceMounted = CACurrentMediaTime();
    surface->tracePending++;
    ensure_display_link_running(surface);
}

void macos_request_frame(NshMacSurface* surface, NshMacMainFn callback) {
    surface->on_frame = callback;
    ensure_display_link_running(surface);
}

void macos_stop_dev(void) { stop_app_loop_cleanly(); }

void macos_dispatch_main(NshMacSurface* surface, NshMacMainFn fn) {
    NshWindowDelegate *owner = surface->delegate;
    dispatch_async(dispatch_get_main_queue(), ^{
        NshMacSurface *live = owner.surface;
        if (!live || !live->userdata) return;
        if (!live->embedded) return fn(live->userdata);
        if (live->applying) {
            live->deferredDrain = fn;
            return;
        }
        live->applying = YES;
        fn(live->userdata);
        finish_embedded_pass(live);
    });
}

// Test surfaces never enter the application event loop. Capture the actual
// view hierarchy synchronously once all requested commits have been applied.
// A native sibling of the mounted content, independent of the JS owner tree.
@interface NshErrorOverlay : NSView
@property (nonatomic, copy) NSString* report;
@end

@implementation NshErrorOverlay
- (BOOL)isFlipped { return YES; }
- (void)copyReport:(id)sender {
    NSPasteboard* pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    [pasteboard setString:self.report forType:NSPasteboardTypeString];
    [sender setTitle:@"Copied"];
}
- (void)dismiss:(id)sender { [self removeFromSuperview]; }
- (void)mouseDown:(NSEvent*)event {}
- (void)scrollWheel:(NSEvent*)event {}

- (instancetype)initWithFrame:(NSRect)frame title:(NSString*)title detail:(NSString*)detail {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.report = [NSString stringWithFormat:@"%@\n%@", title, detail];
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.wantsLayer = YES;
    self.layer.zPosition = 2000;
    self.layer.backgroundColor = [NSColor colorWithSRGBRed:0.084 green:0.094 blue:0.12 alpha:1].CGColor;
    NSColor* accent = [NSColor colorWithSRGBRed:1 green:0.48 blue:0.45 alpha:1];

    NSTextField* heading = [NSTextField labelWithString:title];
    heading.font = [NSFont systemFontOfSize:21 weight:NSFontWeightSemibold];
    heading.textColor = accent;
    heading.frame = NSMakeRect(22, 21, frame.size.width-252, 28);
    heading.autoresizingMask = NSViewWidthSizable;
    [self addSubview:heading];

    NSButton* copy = [NSButton buttonWithTitle:@"Copy report" target:self action:@selector(copyReport:)];
    NSButton* dismiss = [NSButton buttonWithTitle:@"Dismiss" target:self action:@selector(dismiss:)];
    copy.frame = NSMakeRect(frame.size.width-226, 19, 108, 32);
    dismiss.frame = NSMakeRect(frame.size.width-114, 19, 94, 32);
    copy.autoresizingMask = dismiss.autoresizingMask = NSViewMinXMargin;
    [self addSubview:copy];
    [self addSubview:dismiss];

    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 68, frame.size.width-40, frame.size.height-88)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.wantsLayer = YES;
    scroll.layer.cornerRadius = 8;
    scroll.layer.masksToBounds = YES;
    NSTextView* text = [[NSTextView alloc] initWithFrame:(NSRect){NSZeroPoint,scroll.contentSize}];
    text.backgroundColor = [NSColor colorWithSRGBRed:0.125 green:0.14 blue:0.175 alpha:1];
    text.editable = NO;
    text.selectable = YES;
    text.textContainerInset = NSMakeSize(11,18);
    text.autoresizingMask = NSViewWidthSizable;
    text.verticallyResizable = YES;
    text.horizontallyResizable = NO;
    text.textContainer.widthTracksTextView = YES;
    text.minSize = NSMakeSize(0,scroll.contentSize.height);
    text.maxSize = NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    NSMutableParagraphStyle* style = [[NSMutableParagraphStyle alloc] init];
    style.lineSpacing = 5;
    NSDictionary* attrs = @{ NSFontAttributeName:[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular],
                              NSForegroundColorAttributeName:[NSColor colorWithWhite:0.92 alpha:1],
                              NSParagraphStyleAttributeName:style };
    NSMutableAttributedString* body = [[NSMutableAttributedString alloc] initWithString:detail attributes:attrs];
    [detail enumerateSubstringsInRange:NSMakeRange(0,detail.length) options:NSStringEnumerationByLines
        usingBlock:^(NSString* line, NSRange range, NSRange full, BOOL* stop) {
            if ([line hasPrefix:@">"] || [line hasSuffix:@"^"])
                [body addAttribute:NSForegroundColorAttributeName value:accent range:range];
            else if ([line hasPrefix:@"    at "] || [line hasSuffix:@" callback"])
                [body addAttribute:NSForegroundColorAttributeName value:[NSColor colorWithWhite:0.69 alpha:1] range:range];
        }];
    [text.textStorage setAttributedString:body];
    scroll.documentView = text;
    [self addSubview:scroll];
    return self;
}
@end

void macos_show_error(NshMacSurface* surface, const char* title, const uint8_t* text, size_t len) {
    [surface->errorOverlay removeFromSuperview];
    surface->errorOverlay = nil;
    if (!title[0]) return;
    NSString* detail = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    NshHostView* root = surface->root_view;
    NshErrorOverlay* overlay = [[NshErrorOverlay alloc] initWithFrame:root.bounds
        title:[NSString stringWithUTF8String:title] detail:detail ?: @"Unable to decode exception"];
    [root addSubview:overlay];
    surface->errorOverlay = overlay;
}

uint32_t macos_test_hit(NshMacSurface *surface, uint32_t id, float x, float y) {
    NshHostView *root = test_root(surface,id);
    return root ? host_at_root(surface, root, NSMakePoint(x, y)).nodeId : 0;
}

uint8_t macos_finish_test(NshMacSurface* surface, const char* screenshot_path) {
    if (!surface || !surface->offscreen) return 0;
    if (surface->views.count <= 1 && !surface->errorOverlay) {
        fprintf(stderr, "[offscreen] no mounted content\n");
        return 0;
    }
    @autoreleasepool {
        if (!macos_gpu_snapshot(surface)) {
            fprintf(stderr, "[offscreen] GPU snapshot failed\n");
            return 0;
        }
        if (screenshot_path) {
            const BOOL trace = surface->traceId != 0;
            CFTimeInterval start = trace ? CACurrentMediaTime() : 0;
            for (NshHostView* view in surface->views.allValues) commit_scroll_bounds(view);
            NshHostView* root = surface->root_view;
            [root layoutSubtreeIfNeeded];
            [CATransaction flush];
            [root displayIfNeeded];
            CFTimeInterval displayed = trace ? CACurrentMediaTime() : 0;
            NSBitmapImageRep* rep = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
            if (!rep) return 0;
            [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
            CFTimeInterval cached = trace ? CACurrentMediaTime() : 0;
            NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            if (trace) {
                fprintf(stderr, "[trace] snapshot=%llu backend=offscreen display_us=%.0f bitmap_us=%.0f png_us=%.0f\n",
                        (unsigned long long)surface->traceId, (displayed - start) * 1e6,
                        (cached - displayed) * 1e6, (CACurrentMediaTime() - cached) * 1e6);
            }
            NSString* path = [NSString stringWithUTF8String:screenshot_path];
            if (!path || ![png writeToFile:path atomically:YES]) return 0;
        }
        for (NshScene *scene in surface->shell.scenes.allValues) {
            NSWindow *panel = scene.window;
            if (panel.visible || panel.mainWindow || panel.keyWindow || !panel.ignoresMouseEvents ||
                !(panel.styleMask & NSWindowStyleMaskNonactivatingPanel)) {
                fprintf(stderr, "[offscreen] secondary panel is visible or can take input\n");
                return 0;
            }
        }
        if (NSApp.activationPolicy != NSApplicationActivationPolicyProhibited ||
            NSApp.active || NSApp.keyWindow || surface->window.visible ||
            surface->window.keyWindow || surface->window.mainWindow) {
            fprintf(stderr, "[offscreen] policy=%ld active=%d appKey=%d visible=%d key=%d main=%d\n",
                    (long)NSApp.activationPolicy, NSApp.active, NSApp.keyWindow != nil,
                    surface->window.visible, surface->window.keyWindow, surface->window.mainWindow);
            return 0;
        }
        return 1;
    }
}

float macos_titlebar_inset(NshMacSurface* surface) {
    NSButton* button = [surface->window standardWindowButton:NSWindowZoomButton];
    return button ? NSMaxX([button convertRect:button.bounds toView:nil]) : 0;
}

uint8_t macos_title_matches(NshMacSurface* surface, const char* title, size_t len) {
    NSString* expected = [[NSString alloc] initWithBytes:title length:len encoding:NSUTF8StringEncoding];
    return [surface->window.title isEqualToString:expected];
}

void macos_configure_window(NshMacSurface* surface, const char* title, size_t len,
    float w, float h, float minW, float minH, float barHeight, uint8_t activate,
    uint64_t project, const char* restore, size_t restoreLen) {
    surface->root_view.dragStripHeight = barHeight;
    surface->projectID = project;
    NSWindow* window = surface->window;
    if (title) window.title = [[NSString alloc] initWithBytes:title length:len encoding:NSUTF8StringEncoding] ?: @"";
    if (!surface->offscreen) {
        surface->activate = activate;
        const BOOL hidden = barHeight > 0;
        if (hidden != (surface->barHeight > 0)) {
            if (hidden) window.styleMask |= NSWindowStyleMaskFullSizeContentView;
            else window.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
            window.titleVisibility = hidden ? NSWindowTitleHidden : NSWindowTitleVisible;
            window.titlebarAppearsTransparent = hidden;
        }
        surface->barHeight = barHeight;
        if (minW > 0 || minH > 0) window.contentMinSize = NSMakeSize(minW, minH);
    }
    if (w > 0 && h > 0) {
        [window setContentSize:NSMakeSize(w,h)];
        if (!surface->offscreen && !surface->presented) [window center];
    }
    if (restoreLen && !surface->offscreen && !surface->presented) {
        NSString* name = [[NSString alloc] initWithBytes:restore length:restoreLen encoding:NSUTF8StringEncoding];
        [window setFrameAutosaveName:[NSString stringWithFormat:@"mini-nsh.%llx.%@", (unsigned long long)project, name]];
    }
}

// Independent engines keep their own content and key bindings but use the
// primary application's menu, activation policy and termination delegate.
void macos_child_visibility(NshMacSurface *s, uint8_t visible, const char *title, uint64_t project) {
    if (!s || !s->childClose) return;
    s->childVisible = visible;
    if (visible) s->window.title = [NSString stringWithUTF8String:title] ?: @"";
    if (s->offscreen) return;
    if (!visible) { [s->window orderOut:nil]; return; }
    if (!s->presented) {
        s->projectID = project;
        return;
    }
    if (s->window.miniaturized) [s->window deminiaturize:nil];
    [s->window makeKeyAndOrderFront:nil];
}

void macos_show_initial_window(NshMacSurface* surface) {
    if (!surface || surface->offscreen || surface->presented) return;
    surface->presented = YES;
    if (surface->childClose) {
        if (!surface->window.frameAutosaveName.length)
            [surface->window setFrameAutosaveName:[NSString stringWithFormat:@"mini-nsh.%llx.secondary", (unsigned long long)surface->projectID]];
        if (surface->childVisible) [surface->window makeKeyAndOrderFront:nil];
        return;
    }
    if (surface->activate) {
        [surface->window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    } else {
        [surface->window orderFront:nil];
    }
}

void macos_run_loop(NshMacSurface* surface, NshMacMainFn before_termination, void* ctx) {
    if (!surface || surface->offscreen) return;
    surface->beforeTermination = before_termination;
    surface->terminationContext = ctx;
    NshLaunchOpens *launch = nil;
    if (!NSApp.delegate && !surface->childClose) {
        launch = [NshLaunchOpens new];
        NSApp.delegate = launch;
    }
    [NSApp run];
    if (launch && NSApp.delegate == launch) NSApp.delegate = nil;
    surface->beforeTermination = NULL;
    surface->terminationContext = NULL;
}
