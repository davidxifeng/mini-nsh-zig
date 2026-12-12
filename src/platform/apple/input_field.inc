// AppKit gives the deepest registered view first refusal. A field editor
// handles text drags, but Finder URLs over a composer belong to its host.
@interface NshFieldEditor : NSTextView
@property(nonatomic, weak) NshHostView *host;
@property(nonatomic) BOOL routingDrop;
@property(nonatomic) NSUInteger changingMark;
@property(nonatomic, copy) NSString *lastMark, *pendingValue, *beforeMark;
@property(nonatomic) NSUInteger markStart;
@end

@implementation NshFieldEditor
// NSTextView may unmark from inside insertText: or setMarkedText:. Publish
// one transition for the outer edit, after the native selection has settled.
- (void)finishMark {
    if (--_changingMark) return;
    NSRange range = self.markedRange;
    NshHostView *v = self.host;
    if (range.location != NSNotFound && range.length && NSMaxRange(range) <= self.string.length) {
        NSString *marked = [self.string substringWithRange:range];
        if (_markStart == range.location && [_lastMark isEqual:marked]) return;
        self.markStart = range.location;
        self.lastMark = marked;
        if (v.inputFlags & NshObserveComposition)
            send_input_event(v,NshComposition,@{@"composing":@YES,@"text":marked,@"start":@(range.location)});
        return;
    }
    BOOL hadMark = _lastMark != nil;
    self.lastMark = nil;
    // An edit that changed the text wins over an earlier controlled value.
    if (_beforeMark && ![_beforeMark isEqual:self.string]) {
        if (v.surfacePtr && v.surfacePtr->offscreen) v.textField.stringValue = self.string;
        [v controlTextDidChange:nil];
    } else if (_pendingValue) {
        self.string = _pendingValue;
        v.textField.stringValue = _pendingValue;
    }
    self.pendingValue = nil;
    self.beforeMark = nil;
    if (hadMark && (v.inputFlags & NshObserveComposition))
        send_input_event(v,NshComposition,@{@"composing":@NO,@"text":@""});
}
- (void)setMarkedText:(id)value selectedRange:(NSRange)selection replacementRange:(NSRange)range {
    if (!self.editable) return;
    if (!_changingMark && !_lastMark) self.beforeMark = self.string;
    _changingMark++;
    [super setMarkedText:value selectedRange:selection replacementRange:range];
    [self finishMark];
}
- (void)unmarkText {
    _changingMark++;
    [super unmarkText];
    [self finishMark];
}
- (void)insertText:(id)value replacementRange:(NSRange)range {
    if (!self.editable) return;
    NshMacSurface *s = self.host.surfacePtr;
    if (!_changingMark && !_lastMark && !self.hasMarkedText && s && !s->offscreen) {
        [super insertText:value replacementRange:range];
        return;
    }
    if (!_changingMark && !_lastMark) self.beforeMark = self.string;
    _changingMark++;
    [super insertText:value replacementRange:range];
    [self finishMark];
}

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item {
    if (item.action == @selector(paste:) && (self.host.inputFlags & NshObservePaste) && self.editable) {
        NshMacSurface *s = self.host.surfacePtr;
        return s && !s->offscreen && NSPasteboard.generalPasteboard.types.count != 0;
    }
    return [super validateUserInterfaceItem:item];
}
- (void)paste:(id)sender {
    NshHostView *host = self.host;
    NshMacSurface *s = host.surfacePtr;
    if (!s || s->offscreen || !self.editable || host.disabled) return;
    if (!(host.inputFlags & (NshObservePaste | NshReportPaste))) {
        [super paste:sender];
        return;
    }
    if (!(host.inputFlags & NshObservePaste)) return;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    paste_into(host,self,[board stringForType:NSPasteboardTypeString],
               [board stringForType:NSPasteboardTypeHTML],board.pasteboardItems);
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSDragOperation op = update_drop(self,sender,YES);
    self.routingDrop = op != NSDragOperationNone;
    if (self.routingDrop) return op;
    clear_drop(drop_root(self));
    return [super draggingEntered:sender];
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return self.routingDrop ? update_drop(self,sender,NO) : [super draggingUpdated:sender];
}
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return self.routingDrop ? update_drop(self,sender,NO) != NSDragOperationNone : [super prepareForDragOperation:sender];
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (!self.routingDrop) return [super performDragOperation:sender];
    NshHostView *root = drop_root(self);
    return perform_drop(root,[root convertPoint:sender.draggingLocation fromView:nil]);
}
- (void)draggingExited:(id<NSDraggingInfo>)sender {
    if (self.routingDrop) clear_drop(drop_root(self));
    else [super draggingExited:sender];
    self.routingDrop = NO;
}
- (void)draggingEnded:(id<NSDraggingInfo>)sender {
    if (self.routingDrop) clear_drop(drop_root(self));
    else [super draggingEnded:sender];
    self.routingDrop = NO;
}
@end

@interface NshInputCell : NSTextFieldCell
@property(nonatomic, strong) NshFieldEditor *editor;
@end

@implementation NshInputCell
- (NSTextView *)fieldEditorForView:(NSView *)view {
    if (![view.superview isKindOfClass:NshHostView.class]) return nil;
    if (!_editor) {
        _editor = [[NshFieldEditor alloc] initWithFrame:NSZeroRect];
        _editor.fieldEditor = YES;
        _editor.richText = NO;
    }
    _editor.host = (NshHostView *)view.superview;
    return _editor;
}
@end

static NshFieldEditor *field_editor(NshHostView *v) {
    if (v.surfacePtr && v.surfacePtr->offscreen)
        return [(NshInputCell *)v.textField.cell editor];
    NSTextView *editor = (NSTextView *)v.textField.currentEditor;
    return [editor isKindOfClass:NshFieldEditor.class] ? (NshFieldEditor *)editor : nil;
}

static void insert_input_text(NshHostView *host, NSString *text) {
    NshFieldEditor *editor = field_editor(host);
    if (!editor || host.disabled || (host.inputFlags & NshReadOnly)) return;
    [editor insertText:text replacementRange:NSMakeRange(NSNotFound,0)];
}

static void commit_input_composition(NshHostView *host) {
    NshFieldEditor *editor = field_editor(host);
    if (editor.hasMarkedText) [editor unmarkText];
}

// Drive the same NSTextInputClient in isolation. Never install the field
// editor as first responder or start an input context on the user's window.
static BOOL test_input(NshHostView *host, NSDictionary *cmd) {
    if (!test_root(host.surfacePtr,drop_root(host).nodeId)) return NO;
    NSTextField *field = host.textField;
    if (![field.cell isKindOfClass:NshInputCell.class]) return NO;
    NshFieldEditor *v = field_editor(host);
    if (!v) {
        v = (NshFieldEditor *)[field.cell fieldEditorForView:field];
        v.string = field.stringValue;
        v.selectedRange = NSMakeRange(v.string.length,0);
    }
    v.editable = field.isEnabled && field.isEditable;
    NSRange automatic = NSMakeRange(NSNotFound,0);
    for (NSString *key in cmd) {
        id value = cmd[key];
        if ([key isEqual:@"paste"]) {
            if (!test_paste(host,v,value)) return NO;
        } else if ([key isEqual:@"mark"] && [value isKindOfClass:NSString.class])
            [v setMarkedText:value selectedRange:NSMakeRange([value length],0) replacementRange:automatic];
        else if ([key isEqual:@"insert"] && [value isKindOfClass:NSString.class])
            [v insertText:value replacementRange:automatic];
        else if ([key isEqual:@"unmark"] && [value isEqual:@YES]) [v unmarkText];
        else if ([key isEqual:@"return"] && [value isEqual:@YES])
            [host control:field textView:v doCommandBySelector:@selector(insertNewline:)];
        else if ([key isEqual:@"expect"]) {
            if (![v.string isEqual:value]) return NO;
        } else if ([key isEqual:@"marked"]) {
            if (![(v.lastMark ?: @"") isEqual:value]) return NO;
        } else return NO;
    }
    return YES;
}
