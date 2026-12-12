// Traverse the mounted controls only when focus moves. Tab and the
// offscreen assertions use the same resolver without posting NSEvents.
static BOOL modal_button(NshHostView *v) {
    if (!v.listenPress || v.choice || !v.surfacePtr || !v.surfacePtr->dialog) return NO;
    // A backdrop is a direct child of the modal layer.
    return !is_dialog(v.superview) && [v isDescendantOf:v.surfacePtr->dialog];
}

typedef struct {
    __unsafe_unretained NshHostView *from, *first, *last, *before, *after;
} NshFocusWalk;

static void modal_visit(NSView *view, NshFocusWalk *walk) {
    if (view.hidden) return;
    if ([view isKindOfClass:NshHostView.class]) {
        NshHostView *v = (NshHostView *)view;
        if (v.disabled) return;
        if (!NSIsEmptyRect(v.bounds) && (v.textField || v.links.entry || v.isSliderThumb || modal_button(v))) {
            if (!walk->first) walk->first = v;
            if (v == walk->from) walk->before = walk->last;
            if (walk->last == walk->from && walk->from) walk->after = v;
            walk->last = v;
        }
        if (v.textField) return;
    }
    for (NSView *child in view.subviews) modal_visit(child, walk);
}

static NshHostView *modal_stop(NshHostView *dialog, NshHostView *from, BOOL reverse) {
    if (!dialog) return nil;
    NshFocusWalk walk = {.from = from};
    modal_visit(dialog, &walk);
    return reverse ? (walk.before ?: walk.last) : (walk.after ?: walk.first);
}

static NSView *responder_view(NSWindow *window) {
    id value = window.firstResponder;
    if ([value isKindOfClass:NSTextView.class] && [value isFieldEditor]) value = [value delegate];
    return [value isKindOfClass:NSView.class] ? value : nil;
}

static void modal_focus(NshMacSurface *s, BOOL reverse, BOOL initial) {
    if (!s || s->offscreen || !s->dialog || !s->window.isKeyWindow || s->window.attachedSheet) return;
    NshHostView *dialog = s->dialog;
    if (initial) {
        if (!dialog.needsModalFocus) return;
        dialog.needsModalFocus = NO;
        if (!dialog.autoFocus) return;
    }
    NSView *view = responder_view(s->window);
    if (initial && [view isDescendantOf:dialog]) return;
    while (view && ![view isKindOfClass:NshHostView.class]) view = view.superview;
    NshHostView *target = modal_stop(dialog,(NshHostView *)view,reverse);
    if (target) [s->window makeFirstResponder:target.textField ? (NSView *)target.textField : target];
}

uint32_t macos_test_modal_stop(NshMacSurface *s, uint32_t from, uint8_t reverse, uint8_t initial) {
    if (!s || !s->offscreen || !s->dialog) return UINT32_MAX;
    NshHostView *dialog = s->dialog;
    if (initial && !dialog.autoFocus) return 0;
    return modal_stop(dialog, s->views[@(from)], reverse).nodeId;
}
