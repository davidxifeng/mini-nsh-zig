#import "macos_shim.h"
#import "apple_text.h"
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>

@interface NshScrollDocView : NSView
@end

@implementation NshScrollDocView
- (BOOL)isFlipped { return YES; }
@end

@interface NshHostView : NSView <NSTextFieldDelegate>
@property (nonatomic, assign) uint32_t nodeId;
@property (nonatomic, assign) uint8_t tagKind;
@property (nonatomic, weak) NshHostView* rootSurface;
@property (nonatomic, assign) NshMacSurface* surfacePtr;

@property (nonatomic, assign) CTFrameRef ctFrame;
@property (nonatomic, assign) CGRect contentRect;

@property (nonatomic, assign) BOOL listenPress;
@property (nonatomic, assign) BOOL listenInput;
@property (nonatomic, assign) BOOL trackHover;
@property (nonatomic, assign) BOOL trackActive;
@property (nonatomic, assign) BOOL trackFocus;
@property (nonatomic, assign) BOOL disabled;
@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) uint32_t maxLength;
@property (nonatomic, strong) NSTrackingArea* trackingArea;
@property (nonatomic, strong) NSTextField* textField;
@property (nonatomic, assign) BOOL updatingInputFromCore;
@property (nonatomic, strong) NSScrollView* scrollView;
@property (nonatomic, strong) NSView* scrollDocView;
@property (nonatomic, assign) CGSize scrollContentSize;
@end

struct NshMacSurface {
    NSWindow* window;
    NshHostView* root_view;
    NSMutableDictionary<NSNumber*, NshHostView*>* views;
    void* userdata;
    NshMacPressCb on_press;
    NshMacHoverCb on_hover;
    NshMacActiveCb on_active;
    NshMacFocusCb on_focus;
    NshMacInputCb on_input;
    NshMacResizeCb on_resize;
};

@interface NshWindowDelegate : NSObject <NSWindowDelegate>
@property (nonatomic, assign) NshMacSurface* surface;
@end

@implementation NshWindowDelegate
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
    stop_app_loop_cleanly();
    return YES;
}
@end

@implementation NshHostView

- (BOOL)isFlipped {
    return YES;
}

- (void)dealloc {
    if (_ctFrame != NULL) {
        CFRelease(_ctFrame);
        _ctFrame = NULL;
    }
}

- (void)resetCursorRects {
    [super resetCursorRects];
    if (self.listenPress && !self.disabled) {
        [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.trackingArea != nil) {
        [self removeTrackingArea:self.trackingArea];
        self.trackingArea = nil;
    }
    if (self.trackHover && !self.disabled) {
        NSTrackingAreaOptions opts = NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect;
        self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds options:opts owner:self userInfo:nil];
        [self addTrackingArea:self.trackingArea];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (self.ctFrame == NULL) return;

    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    if (!ctx) return;

    /* Flip Quartz CTM locally because NshHostView is flipped (top-left origin)
     * while CoreText CTFrameDraw draws in bottom-left Quartz coordinates. */
    CGContextSaveGState(ctx);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextTranslateCTM(ctx, self.contentRect.origin.x, self.contentRect.origin.y + self.contentRect.size.height);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CTFrameDraw(self.ctFrame, ctx);
    CGContextRestoreGState(ctx);
}

- (void)mouseEntered:(NSEvent*)event {
    (void)event;
    if (self.disabled) return;
    if (self.trackHover && self.surfacePtr && self.surfacePtr->on_hover) {
        self.surfacePtr->on_hover(self.surfacePtr->userdata, self.nodeId, 1);
    }
}

- (void)mouseExited:(NSEvent*)event {
    (void)event;
    if (self.disabled) return;
    if (self.trackHover && self.surfacePtr && self.surfacePtr->on_hover) {
        self.surfacePtr->on_hover(self.surfacePtr->userdata, self.nodeId, 0);
    }
}

- (void)mouseDown:(NSEvent*)event {
    if (self.disabled) return;
    if (!self.listenPress && !self.trackActive) {
        [super mouseDown:event];
        return;
    }
    self.isPressed = YES;
    if (self.trackActive && self.surfacePtr && self.surfacePtr->on_active) {
        self.surfacePtr->on_active(self.surfacePtr->userdata, self.nodeId, 1);
    }
}

- (void)mouseUp:(NSEvent*)event {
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
    if (self.trackActive && self.surfacePtr && self.surfacePtr->on_active) {
        self.surfacePtr->on_active(self.surfacePtr->userdata, self.nodeId, 0);
    }
    if (wasPressed && self.listenPress && self.surfacePtr && self.surfacePtr->on_press) {
        NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
        if (NSPointInRect(pt, self.bounds)) {
            self.surfacePtr->on_press(self.surfacePtr->userdata, self.nodeId);
        }
    }
}

- (void)controlTextDidBeginEditing:(NSNotification*)obj {
    (void)obj;
    if (self.trackFocus && self.surfacePtr && self.surfacePtr->on_focus) {
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, 1);
    }
}

- (void)controlTextDidEndEditing:(NSNotification*)obj {
    (void)obj;
    if (self.trackFocus && self.surfacePtr && self.surfacePtr->on_focus) {
        self.surfacePtr->on_focus(self.surfacePtr->userdata, self.nodeId, 0);
    }
}

- (void)controlTextDidChange:(NSNotification*)obj {
    (void)obj;
    if (self.updatingInputFromCore || !self.textField) return;
    NSString* str = self.textField.stringValue ?: @"";
    /* Pre-mounted maxLength decision: clamp synchronously on main thread, never wait for JS. */
    if (self.maxLength > 0 && str.length > self.maxLength) {
        str = [str substringToIndex:self.maxLength];
        self.updatingInputFromCore = YES;
        self.textField.stringValue = str;
        self.updatingInputFromCore = NO;
    }
    if (self.listenInput && self.surfacePtr && self.surfacePtr->on_input) {
        const char* utf8 = str.UTF8String;
        self.surfacePtr->on_input(self.surfacePtr->userdata, self.nodeId, utf8, utf8 ? strlen(utf8) : 0);
    }
}

@end

static NshWindowDelegate* g_win_delegate = nil;

static void install_standard_menus(void) {
    if ([NSApp mainMenu] != nil) return;
    NSMenu* menubar = [[NSMenu alloc] init];

    NSMenuItem* appItem = [[NSMenuItem alloc] init];
    [menubar addItem:appItem];
    NSMenu* appMenu = [[NSMenu alloc] init];
    [appMenu addItemWithTitle:@"Quit Mini NSH" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;

    NSMenuItem* editItem = [[NSMenuItem alloc] init];
    [menubar addItem:editItem];
    NSMenu* editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [editMenu addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;

    [NSApp setMainMenu:menubar];
}

NshMacSurface* macos_surface_create(
    const char* title,
    float width,
    float height,
    void* userdata,
    NshMacPressCb on_press,
    NshMacHoverCb on_hover,
    NshMacActiveCb on_active,
    NshMacFocusCb on_focus,
    NshMacInputCb on_input,
    NshMacResizeCb on_resize
) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    install_standard_menus();

    NshMacSurface* s = (NshMacSurface*)calloc(1, sizeof(NshMacSurface));
    s->userdata = userdata;
    s->on_press = on_press;
    s->on_hover = on_hover;
    s->on_active = on_active;
    s->on_focus = on_focus;
    s->on_input = on_input;
    s->on_resize = on_resize;
    s->views = [[NSMutableDictionary alloc] init];

    NSRect frame = NSMakeRect(0, 0, (CGFloat)width, (CGFloat)height);
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    NSWindow* window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:style
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = title ? [NSString stringWithUTF8String:title] : @"Mini NSH (Zig)";
    [window setMinSize:NSMakeSize(420, 420)];
    [window center];

    NshHostView* root = [[NshHostView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    root.wantsLayer = YES;
    root.nodeId = 1;
    root.surfacePtr = s;
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    window.contentView = root;

    g_win_delegate = [[NshWindowDelegate alloc] init];
    g_win_delegate.surface = s;
    window.delegate = g_win_delegate;

    s->window = window;
    s->root_view = root;
    s->views[@(1)] = root;

    return s;
}

void macos_surface_destroy(NshMacSurface* surface) {
    if (!surface) return;
    [surface->views removeAllObjects];
    surface->views = nil;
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

    if (tag == 2) {
        NSTextField* tf = [[NSTextField alloc] initWithFrame:NSZeroRect];
        tf.bordered = NO;
        tf.drawsBackground = NO;
        tf.focusRingType = NSFocusRingTypeNone;
        tf.font = [NSFont systemFontOfSize:14];
        tf.delegate = v;
        tf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [v addSubview:tf];
        v.textField = tf;
    } else if (tag == 3) {
        NSScrollView* sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
        sv.hasVerticalScroller = YES;
        sv.hasHorizontalScroller = NO;
        sv.autohidesScrollers = YES;
        sv.drawsBackground = NO;
        sv.borderType = NSNoBorder;
        sv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        NshScrollDocView* doc = [[NshScrollDocView alloc] initWithFrame:NSZeroRect];
        sv.documentView = doc;
        [v addSubview:sv];
        v.scrollView = sv;
        v.scrollDocView = doc;
    }

    surface->views[@(node_id)] = v;
}

void macos_view_insert(NshMacSurface* surface, uint32_t parent_id, uint32_t child_id, uint32_t before_id, uint8_t has_before) {
    if (!surface) return;
    NshHostView* parent = surface->views[@(parent_id)];
    NshHostView* child = surface->views[@(child_id)];
    if (!parent || !child) return;

    if (child.superview != nil) {
        [child removeFromSuperview];
    }

    NSView* targetParent = (parent.scrollDocView != nil) ? parent.scrollDocView : parent;

    if (has_before != 0) {
        NshHostView* before_view = surface->views[@(before_id)];
        if (before_view != nil && before_view.superview == targetParent) {
            [targetParent addSubview:child positioned:NSWindowBelow relativeTo:before_view];
            return;
        }
    }
    [targetParent addSubview:child];
}

void macos_view_remove(NshMacSurface* surface, uint32_t node_id) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (v) {
        [v removeFromSuperview];
    }
}

void macos_view_delete(NshMacSurface* surface, uint32_t node_id) {
    if (!surface || node_id == 1) return;
    NshHostView* v = surface->views[@(node_id)];
    if (v) {
        [v removeFromSuperview];
        [surface->views removeObjectForKey:@(node_id)];
    }
}

void macos_view_set_frame(NshMacSurface* surface, uint32_t node_id, float x, float y, float w, float h) {
    if (!surface || node_id == 1) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v) return;
    v.frame = NSMakeRect((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
    if (v.textField != nil) {
        CGFloat padX = 10.0;
        CGFloat tfH = 22.0;
        CGFloat tfY = MAX(0.0, ((CGFloat)h - tfH) * 0.5);
        v.textField.frame = NSMakeRect(padX, tfY, MAX(0.0, (CGFloat)w - padX * 2.0), tfH);
    }
    if (v.scrollView != nil) {
        v.scrollView.frame = v.bounds;
        if (v.scrollDocView != nil) {
            CGFloat docW = MAX((CGFloat)w, v.scrollContentSize.width);
            CGFloat docH = MAX((CGFloat)h, v.scrollContentSize.height);
            v.scrollDocView.frame = NSMakeRect(0.0, 0.0, docW, docH);
        }
    }
    [v setNeedsDisplay:YES];
}

void macos_view_set_visual(
    NshMacSurface* surface,
    uint32_t node_id,
    uint8_t has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
    uint8_t has_border, float bc_r, float bc_g, float bc_b, float bc_a,
    float border_width,
    float corner_radius,
    float opacity
) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.layer) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (has_bg) {
        NSColor* c = [NSColor colorWithSRGBRed:bg_r green:bg_g blue:bg_b alpha:bg_a];
        v.layer.backgroundColor = c.CGColor;
    } else {
        v.layer.backgroundColor = NULL;
    }
    if (has_border && border_width > 0.0f) {
        NSColor* bc = [NSColor colorWithSRGBRed:bc_r green:bc_g blue:bc_b alpha:bc_a];
        v.layer.borderColor = bc.CGColor;
        v.layer.borderWidth = (CGFloat)border_width;
    } else {
        v.layer.borderWidth = 0.0;
    }
    v.layer.cornerRadius = (CGFloat)corner_radius;
    v.layer.masksToBounds = (corner_radius > 0.0f);
    v.layer.opacity = opacity;
    [CATransaction commit];
}

void macos_view_set_text(
    NshMacSurface* surface,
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
    NshHostView* v = surface->views[@(node_id)];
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
    [v setNeedsDisplay:YES];
}

void macos_view_set_events(
    NshMacSurface* surface,
    uint32_t node_id,
    uint8_t listen_press,
    uint8_t listen_input,
    uint8_t track_hover,
    uint8_t track_active,
    uint8_t track_focus,
    uint8_t disabled
) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v) return;
    v.listenPress = (listen_press != 0);
    v.listenInput = (listen_input != 0);
    v.trackHover = (track_hover != 0);
    v.trackActive = (track_active != 0);
    v.trackFocus = (track_focus != 0);
    v.disabled = (disabled != 0);
    if (v.textField != nil) {
        v.textField.enabled = (disabled == 0);
    }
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

void macos_view_set_input_style(NshMacSurface* surface, uint32_t node_id, float r, float g, float b, float a, float font_size) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    v.textField.textColor = [NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
    if (font_size > 0.0f) {
        v.textField.font = [NSFont systemFontOfSize:(CGFloat)font_size];
    }
}

void macos_view_set_scroll_content_size(NshMacSurface* surface, uint32_t node_id, float w, float h) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.scrollDocView) return;
    v.scrollContentSize = NSMakeSize((CGFloat)w, (CGFloat)h);
    CGFloat docW = MAX(v.bounds.size.width, (CGFloat)w);
    CGFloat docH = MAX(v.bounds.size.height, (CGFloat)h);
    v.scrollDocView.frame = NSMakeRect(0.0, 0.0, docW, docH);
}

void macos_view_set_input_value(NshMacSurface* surface, uint32_t node_id, const char* text, size_t len) {
    if (!surface) return;
    NshHostView* v = surface->views[@(node_id)];
    if (!v || !v.textField) return;
    NSString* s = (text && len > 0) ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : @"";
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
    v.textField.placeholderString = s ?: @"";
}

void macos_dispatch_main(NshMacMainFn fn, void* ctx) {
    dispatch_async_f(dispatch_get_main_queue(), ctx, fn);
}

void macos_schedule_quit_after_ms(uint32_t ms) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        stop_app_loop_cleanly();
    });
}

void macos_schedule_screenshot_and_quit(NshMacSurface* surface, const char* path, uint32_t delay_ms) {
    if (!surface || !path) return;
    NSString* outPath = [NSString stringWithUTF8String:path];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay_ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        NshHostView* root = surface->root_view;
        [root displayIfNeeded];
        NSBitmapImageRep* rep = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
        if (rep) {
            [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
            NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            [png writeToFile:outPath atomically:YES];
        }
        stop_app_loop_cleanly();
    });
}

void macos_run_loop(NshMacSurface* surface) {
    if (!surface) return;
    [surface->window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp run];
}
