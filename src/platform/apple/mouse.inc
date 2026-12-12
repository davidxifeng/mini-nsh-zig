// One hit test per sample. Reuse both paths and retain only the latest
// move until the display link ticks. Crossing a boundary flushes it first.
enum { MouseMoveMask = 1 << (NshMouseMove - NshMouseEnter) };

@interface NshMouseTracker : NSObject
@property(nonatomic,strong) NSMutableArray<NshHostView *> *path, *scratch;
@property(nonatomic,weak) NshHostView *root;
@property(nonatomic) NshTouchEvent sample;
@property(nonatomic) BOOL pending;
@end
@implementation NshMouseTracker
- (instancetype)init {
    if ((self = [super init])) {
        _path = [NSMutableArray array];
        _scratch = [NSMutableArray array];
    }
    return self;
}
@end

static void emit_mouse(NshMacSurface *s,NshHostView *root,NshHostView *v,NshTouchEvent e,uint8_t phase) {
    if (!root || !v.window || v.window != root.window || v.disabled ||
        !(v.listenMouse & (1 << (phase-NshMouseEnter)))) return;
    NSPoint local = [v convertPoint:NSMakePoint(e.page_x,e.page_y) fromView:root];
    e.local_x = local.x;
    e.local_y = local.y;
    e.target = v.nodeId;
    e.phase = phase;
    if (phase != NshMouseUp) e.button = 0;
    nsh_macos_touch(s->userdata,&e);
}

static void flush_mouse(NshMacSurface *s) {
    NshMouseTracker *m = s->mouse;
    if (!m.pending) return;
    m.pending = NO;
    for (NshHostView *v in m.path) emit_mouse(s,m.root,v,m.sample,NshMouseMove);
}

static void sample_mouse(NshMacSurface *s,NshHostView *root,NshTouchEvent e) {
    if (!s->mouseListeners) return;
    if (!s->mouse) s->mouse = [NshMouseTracker new];
    NshMouseTracker *m = s->mouse;
    NSMutableArray *next = m.scratch, *old = m.path;
    BOOL move = NO;
    if (e.phase != NshMouseLeave) {
        NSPoint p = NSMakePoint(e.page_x,e.page_y);
        for (NSView *view = host_at_root(s,root,p); view; view = view.superview) {
            if (![view isKindOfClass:NshHostView.class]) continue;
            NshHostView *host = (NshHostView *)view;
            if (!host.listenMouse || host.disabled) continue;
            [next addObject:host];
            if (host.listenMouse & MouseMoveMask) move = YES;
        }
    }
    NSUInteger out = old.count, inCount = next.count;
    while (out && inCount && old[out-1] == next[inCount-1]) { out--; inCount--; }
    if (out || inCount || e.phase == NshMouseUp) flush_mouse(s);
    NshTouchEvent previous = root == m.root ? e : m.sample;
    for (NSUInteger i = 0; i < out; i++) emit_mouse(s,m.root,old[i],previous,NshMouseLeave);
    while (inCount) emit_mouse(s,root,next[--inCount],e,NshMouseEnter);
    m.path = next;
    m.scratch = old;
    [old removeAllObjects];
    m.root = root;
    m.sample = e;
    if (e.phase == NshMouseUp) {
        for (NshHostView *v in next) emit_mouse(s,root,v,e,NshMouseUp);
    } else if (move && e.phase == NshMouseMove) {
        m.pending = YES;
        if (!s->offscreen) {
            ensure_display_link_running(s);
            if (!s->displayLinkRunning) flush_mouse(s);
        }
    }
}

static void leave_mouse(NshMacSurface *s,NshHostView *root) {
    if (!s || s->mouse.root != root || !s->mouse.path.count) return;
    NshTouchEvent e = s->mouse.sample;
    e.phase = NshMouseLeave;
    sample_mouse(s,root,e);
}

static void route_mouse(NshMacSurface *s,NshHostView *root,NSEvent *event) {
    if (!s || !s->mouseListeners || s->offscreen) return;
    uint8_t phase = NshMouseMove, button = 0;
    NSPoint p;
    switch (event.type) {
        case NSEventTypeFlagsChanged:
            if (s->mouse.root != root || !s->mouse.path.count || NSEvent.pressedMouseButtons) return;
            p = NSMakePoint(s->mouse.sample.page_x,s->mouse.sample.page_y);
            break;
        case NSEventTypeLeftMouseUp: case NSEventTypeRightMouseUp: case NSEventTypeOtherMouseUp:
            phase = NshMouseUp;
            button = event.buttonNumber < 5 ? event.buttonNumber+1 : 0;
            p = [root convertPoint:event.locationInWindow fromView:nil];
            break;
        case NSEventTypeMouseMoved: case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDragged: case NSEventTypeOtherMouseDragged:
        case NSEventTypeMouseExited: case NSEventTypeMouseEntered:
            p = [root convertPoint:event.locationInWindow fromView:nil];
            if (event.type == NSEventTypeMouseExited) phase = NshMouseEnter; // repick only
            break;
        case NSEventTypeLeftMouseDown: case NSEventTypeRightMouseDown: case NSEventTypeOtherMouseDown:
        case NSEventTypeScrollWheel: case NSEventTypeKeyDown: case NSEventTypeKeyUp:
            if (s->mouse.pending) flush_mouse(s);
            return;
        default: return;
    }
    NSUInteger held = NSEvent.pressedMouseButtons & 31;
    NshTouchEvent e = {.phase=phase,.mods=modifier_bits(event.modifierFlags),
        .timestamp=event.timestamp*1000,.page_x=p.x,.page_y=p.y,
        .pressed_button=held ? __builtin_ctzl(held)+1 : 0,.button=button};
    sample_mouse(s,root,e);
}

bool macos_test_mouse(NshMacSurface *s,uint32_t id,NshTouchEvent e,bool defer) {
    NshHostView *root = test_root(s,id);
    if (!root) return false;
    NSResponder *before = root.window.firstResponder;
    sample_mouse(s,root,e);
    if (!defer) flush_mouse(s);
    return before == root.window.firstResponder && !root.window.isKeyWindow && !root.window.visible;
}
