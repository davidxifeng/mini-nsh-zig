// AppKit gives the deepest registered view first refusal. A field editor
// handles text drags, but Finder URLs over a composer belong to its host.
@interface NshFieldEditor : NSTextView
@property(nonatomic, weak) NshHostView *host;
@property(nonatomic) BOOL routingDrop;
@end

@implementation NshFieldEditor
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
