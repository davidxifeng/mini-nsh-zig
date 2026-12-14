// Traverse the mounted controls only when focus moves. Tab and the
// offscreen assertions use the same resolver without posting NSEvents.
static BOOL modal_button(NshHostView *v) {
    if (!v.listenPress || v.choice || !v.surfacePtr) return NO;
    NshHostView *dialog = key_root(v.surfacePtr, v.window).activeDialog;
    // A backdrop is a direct child of the modal layer.
    return dialog && !is_dialog(v.superview) && [v isDescendantOf:dialog];
}

typedef struct {
    BOOL inDialog;
    __unsafe_unretained NshHostView *from, *first, *last, *before, *after;
} NshFocusWalk;

static void modal_visit(NSView *view, NshFocusWalk *walk) {
    if (view.hidden) return;
    if ([view isKindOfClass:NshHostView.class]) {
        NshHostView *v = (NshHostView *)view;
        if (v.disabled) return;
        if (!NSIsEmptyRect(v.bounds) && v.access.focusable != 2 && !(v.access.state & NshAxDisabled) &&
            (v.access.focusable == 1 || v.textField || v.links.entry || v.isSliderThumb ||
             (walk->inDialog ? modal_button(v) : (!v.choice && v.acceptsFirstResponder)))) {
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
    NshFocusWalk walk = {.inDialog = is_dialog(dialog), .from = from};
    modal_visit(dialog, &walk);
    return reverse ? (walk.before ?: walk.last) : (walk.after ?: walk.first);
}

static NSView *responder_view(NSWindow *window) {
    id value = window.firstResponder;
    if ([value isKindOfClass:NSTextView.class] && [value isFieldEditor]) value = [value delegate];
    return [value isKindOfClass:NSView.class] ? value : nil;
}

BOOL nsh_macos_contains_responder(NSView *root) {
    return [responder_view(root.window) isDescendantOf:root];
}

// A shared key window alone is insufficient. A queued command or a new
// mount must never take focus from the host or a sibling embedded app.
static BOOL owns_focus(NshMacSurface *s) {
    return s && (!s->embedded || nsh_macos_contains_responder(s->root_view));
}

static BOOL modal_allows(NSWindow *window, NSResponder *responder) {
    NshHostView *root = (NshHostView *)window.contentView;
    if (![root isKindOfClass:NshHostView.class] || !root.activeDialog) return YES;
    id view = responder;
    if ([view isKindOfClass:NSTextView.class] && [view isFieldEditor]) view = [view delegate];
    return ![view isKindOfClass:NSView.class] || [view isDescendantOf:root.activeDialog];
}

static void modal_focus(NshHostView *root, BOOL reverse, BOOL initial) {
    NSWindow *window = root.window;
    NshHostView *dialog = root.activeDialog;
    if (!dialog || !window.isKeyWindow || window.attachedSheet || !root.surfacePtr || root.surfacePtr->offscreen) return;
    if (!owns_focus(root.surfacePtr)) return;
    if (initial) {
        if (!dialog.needsModalFocus) return;
        dialog.needsModalFocus = NO;
        if (!dialog.autoFocus) return;
    }
    NSView *view = responder_view(window);
    if (initial && [view isDescendantOf:dialog]) return;
    while (view && ![view isKindOfClass:NshHostView.class]) view = view.superview;
    NshHostView *target = modal_stop(dialog,(NshHostView *)view,reverse);
    if (target) [window makeFirstResponder:(NSView *)target.inputArea ?: (NSView *)target.textField ?: target];
}

uint8_t macos_test_covered(NshMacSurface *s, uint32_t node) {
    if (!s || !s->offscreen) return 0;
    NshHostView *view = s->views[@(node)];
    return !modal_allows(view.window, view);
}

uint32_t macos_test_modal_stop(NshMacSurface *s, uint32_t root, uint32_t from, uint8_t reverse, uint8_t initial) {
    if (!s || !s->offscreen) return UINT32_MAX;
    NshHostView *host = s->views[@(root)];
    if (!host || (from && s->views[@(from)].window != host.window)) return UINT32_MAX;
    if (initial && !host.activeDialog) return UINT32_MAX;
    if (initial && !host.activeDialog.autoFocus) return 0;
    return modal_stop(host.activeDialog ?: host, s->views[@(from)], reverse).nodeId;
}
