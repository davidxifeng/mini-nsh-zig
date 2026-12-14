// AppKit gives the deepest registered view first refusal. A field editor
// handles text drags, but Finder URLs over a composer belong to its host.
static void report_input_size(NshHostView *host);
enum { InputMasked=1, InputSelectAll=2, InputHideCaret=4, InputSelectedRange=8 };
// AppKit can address the field, its cell or the editing text view. Keep
// confirmation on the main thread and share one live eligibility check.
static BOOL input_confirm(id receiver, BOOL perform);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#define NSH_CONFIRM_ACTIONS \
- (BOOL)accessibilityPerformConfirm { return input_confirm(self, YES); } \
- (void)accessibilityPerformAction:(NSAccessibilityActionName)action { \
    if ([action isEqual:NSAccessibilityConfirmAction]) input_confirm(self, YES); \
    else [super accessibilityPerformAction:action]; \
}
#define NSH_CONFIRM \
NSH_CONFIRM_ACTIONS \
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector { \
    if (selector == @selector(accessibilityPerformConfirm)) return input_confirm(self, NO); \
    return [super isAccessibilitySelectorAllowed:selector]; \
}
#define NSH_CONFIRM_CELL \
NSH_CONFIRM \
- (NSArray *)accessibilityActionNames { \
    NSMutableArray *actions = [[super accessibilityActionNames] mutableCopy] ?: [NSMutableArray array]; \
    [actions removeObject:NSAccessibilityConfirmAction]; \
    if (input_confirm(self, NO)) [actions addObject:NSAccessibilityConfirmAction]; \
    return actions; \
}

// A field can have the first responder for an entire Tab visit without
// NSControlTextDidBeginEditing ever firing. Match AppKit's responder and
// end-editing callbacks for both plain and secure single-line inputs.
#define NSH_FIELD_FOCUS \
- (BOOL)becomeFirstResponder { \
    if (![super becomeFirstResponder]) return NO; \
    if ([self.delegate isKindOfClass:NshHostView.class]) \
        [(NshHostView *)self.delegate controlTextDidBeginEditing:nil]; \
    return YES; \
} \
- (void)textDidEndEditing:(NSNotification *)note { \
    [super textDidEndEditing:note]; \
    if ([self.delegate isKindOfClass:NshHostView.class]) \
        [(NshHostView *)self.delegate controlTextDidEndEditing:nil]; \
}

@interface NshSecureCell : NSSecureTextFieldCell
@property(nonatomic) NSEdgeInsets padding;
@property(nonatomic) NSSize reportedSize;
@property(nonatomic) uint8_t options;
@property(nonatomic) NSRange requested;
@end
@implementation NshSecureCell
NSH_CONFIRM_CELL
@end
@interface NshSecureField : NSSecureTextField
@property(nonatomic) BOOL invalid;
@end
@implementation NshSecureField
NSH_FIELD_FOCUS
NSH_CONFIRM
+ (Class)cellClass {return NshSecureCell.class;}
@end
static void apply_input_range(NshHostView *host,NSTextView *editor,BOOL focus);
@interface NshFieldEditor : NSTextView
@property(nonatomic, weak) NshHostView *host;
@property(nonatomic) BOOL routingDrop;
@property(nonatomic) NSUInteger changingMark;
@property(nonatomic, copy) NSString *lastMark, *pendingValue, *beforeMark;
@property(nonatomic) NSUInteger markStart;
@property(nonatomic) NSRange reportedSelection;
@property(nonatomic) NSRect reportedCaret, reportedPageCaret;
@property(nonatomic) BOOL reportingCaret, applyingLimit;
- (void)reportInputSelection;
@end

static NSDictionary *input_bounds(NSRect rect) {
    return @{@"origin":@{@"x":@(NSMinX(rect)),@"y":@(NSMinY(rect))},
        @"size":@{@"width":@(NSWidth(rect)),@"height":@(NSHeight(rect))}};
}

static void input_key(NshHostView *v,NSString *text) {
    if (v.inputFlags & NshObserveKey)
        send_input_event(v,NshKeyPress,@{@"key":text});
}

@implementation NshFieldEditor
NSH_CONFIRM
- (void)reportInputSelection {
    NshHostView *v=self.host;
    if ((!v.listenSelection && !(v.inputFlags & NshObserveCaret)) ||
        v.updatingInputFromCore || !v.surfacePtr || self.reportingCaret) return;
    BOOL offscreen=v.surfacePtr->offscreen;
    if (!offscreen && self.window.firstResponder!=self) return;
    NSRange range=self.selectedRange;
    if (range.location==NSNotFound || NSMaxRange(range)>self.string.length) return;
    if (v.listenSelection && !NSEqualRanges(range,_reportedSelection)) {
        _reportedSelection=range;
        send_input_event(v,NshSelectionChange,@{@"start":@(range.location),@"end":@(NSMaxRange(range))});
    }
    if (!(v.inputFlags & NshObserveCaret) || !self.window || (offscreen && self!=v.inputArea)) return;
    _reportingCaret=YES;
    NSRect screen=[self firstRectForCharacterRange:NSMakeRange(NSMaxRange(range),0) actualRange:NULL];
    _reportingCaret=NO;
    if (NSHeight(screen)<=0) return;
    NSRect window=[self.window convertRectFromScreen:screen];
    NSRect bounds=[v convertRect:window fromView:nil], page=[drop_root(v) convertRect:window fromView:nil];
    if (NSEqualRects(bounds,_reportedCaret) && NSEqualRects(page,_reportedPageCaret)) return;
    _reportedCaret=bounds;
    _reportedPageCaret=page;
    send_input_event(v,NshCaretMove,@{@"bounds":input_bounds(bounds),@"pageBounds":input_bounds(page)});
}
- (void)setSelectedRange:(NSRange)range affinity:(NSSelectionAffinity)affinity stillSelecting:(BOOL)flag {
    [super setSelectedRange:range affinity:affinity stillSelecting:flag];
    if (!flag && !_changingMark) [self reportInputSelection];
}
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)replacement {
    NshHostView *v=self.host;
    if (!_applyingLimit && replacement && v && !v.updatingInputFromCore && NSMaxRange(range)<=self.string.length) {
        if (!replacement.length && range.length) input_key(v,@"Backspace");
        if (replacement.length) {
            NSString *fit=replacement;
            if (!v.inputArea && [replacement rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location!=NSNotFound)
                fit=[[[fit stringByReplacingOccurrencesOfString:@"\r\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
            if (v.maxLength && !_changingMark && !self.hasMarkedText) {
                NSUInteger rest=self.string.length-range.length, room=v.maxLength>rest ? v.maxLength-rest : 0;
                if (fit.length>room) {
                    if (room && CFStringIsSurrogateHighCharacter([fit characterAtIndex:room-1])) --room;
                    fit=[fit substringToIndex:room];
                }
            }
            if (fit.length) input_key(v,[fit isEqual:@"\n"] || [fit isEqual:@"\r"] ? @"Enter" : fit);
            if (fit!=replacement) {
                _applyingLimit=YES;
                if (fit.length) [self insertText:fit replacementRange:range];
                _applyingLimit=NO;
                return NO;
            }
        }
    }
    return [super shouldChangeTextInRange:range replacementString:replacement];
}
- (BOOL)becomeFirstResponder {
    if (![super becomeFirstResponder]) return NO;
    if (self.host.inputArea == self) [self.host controlTextDidBeginEditing:nil];
    apply_input_range(self.host,self,YES);
    return YES;
}
- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    if (self.host.inputArea == self) [self.host controlTextDidEndEditing:nil];
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    if (self.host.inputArea != self || self.string.length) return;
    NSString *placeholder = self.host.textField.placeholderString;
    if (placeholder.length) [placeholder drawInRect:self.bounds withAttributes:@{
        NSFontAttributeName:self.font ?: [NSFont systemFontOfSize:14],
        NSForegroundColorAttributeName:palette(self.host).placeholder ?: NSColor.placeholderTextColor}];
}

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
        report_input_size(v);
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
    [self reportInputSelection];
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
    return finish_drop(self,sender);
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

static void apply_corrections(NshHostView *host, NSTextView *editor) {
    if (!editor) return;
    set_text_corrections(editor, !(host.inputFlags & NshNoCorrect));
}
static void set_text_corrections(NSTextView *editor, BOOL correct) {
    editor.continuousSpellCheckingEnabled = correct;
    editor.automaticSpellingCorrectionEnabled = correct;
    editor.automaticQuoteSubstitutionEnabled = correct && NSSpellChecker.isAutomaticQuoteSubstitutionEnabled;
    editor.automaticDashSubstitutionEnabled = correct && NSSpellChecker.isAutomaticDashSubstitutionEnabled;
    editor.automaticTextReplacementEnabled = correct && NSSpellChecker.isAutomaticTextReplacementEnabled;
}

@interface NshInputCell : NSTextFieldCell
@property(nonatomic, strong) NshFieldEditor *editor;
- (NshFieldEditor *)editorForHost:(NshHostView *)host;
@property(nonatomic) uint8_t options;
@property(nonatomic) NSRange requested;
@property(nonatomic) NSEdgeInsets padding;
@property(nonatomic) NSSize reportedSize;
@end

@implementation NshInputCell
NSH_CONFIRM_CELL
- (NSTextView *)fieldEditorForView:(NSView *)view {
    if (![view.superview isKindOfClass:NshHostView.class]) return nil;
    NshHostView *host = (NshHostView *)view.superview;
    // AppKit asks for a field editor even while just attaching an idle
    // control. A hidden window has no editing session. Synthetic input
    // obtains its private editor explicitly when editing actually starts.
    if (host.surfacePtr && host.surfacePtr->offscreen) return _editor;
    return [self editorForHost:host];
}
- (NshFieldEditor *)editorForHost:(NshHostView *)host {
    if (!_editor) {
        _editor = [[NshFieldEditor alloc] initWithFrame:NSZeroRect];
        _editor.fieldEditor = YES;
        _editor.richText = NO;
        if (host.surfacePtr && host.surfacePtr->offscreen) {
            _editor.string = host.textField.stringValue;
            _editor.selectedRange = NSMakeRange(_editor.string.length,0);
            apply_input_range(host,_editor,NO);
        }
    }
    _editor.host = host;
    apply_corrections(_editor.host,_editor);
    return _editor;
}
@end

#pragma clang diagnostic pop
#undef NSH_CONFIRM_CELL
#undef NSH_CONFIRM

static NshFieldEditor *field_editor(NshHostView *v) {
    if (v.inputArea) return (NshFieldEditor *)v.inputArea;
    if ([v.textField isKindOfClass:NSSecureTextField.class]) return nil;
    if (v.surfacePtr && v.surfacePtr->offscreen)
        return [(NshInputCell *)v.textField.cell editor];
    NSTextView *editor = (NSTextView *)v.textField.currentEditor;
    return [editor isKindOfClass:NshFieldEditor.class] ? (NshFieldEditor *)editor : nil;
}

static void style_input_editor(NshHostView *v,NSTextView *editor) {
    if (!editor) return;
    NshEditPalette *colors=palette(v);
    NshInputCell *cell=(NshInputCell *)v.textField.cell;
    editor.insertionPointColor=(cell.options & InputHideCaret) ? NSColor.clearColor : (colors.caret ?: NSColor.textColor);
    NSColor *selection=colors.selection ?: NSColor.selectedTextBackgroundColor;
    if (![editor.selectedTextAttributes[NSBackgroundColorAttributeName] isEqual:selection]) {
        NSMutableDictionary *attrs=[editor.selectedTextAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        attrs[NSBackgroundColorAttributeName]=selection;
        editor.selectedTextAttributes=attrs;
    }
}

static void set_placeholder(NshHostView *v,NSString *str) {
    NSColor *color=palette(v).placeholder;
    if (color) v.textField.placeholderAttributedString=[[NSAttributedString alloc] initWithString:str
        attributes:@{NSForegroundColorAttributeName:color}];
    else v.textField.placeholderString=str;
}

static NSColor *editing_color(const NshEditColors *colors,int i) {
    if (!(colors->mask & (1<<i))) return nil;
    uint32_t c=colors->colors[i];
    return [NSColor colorWithSRGBRed:(c>>24)/255.0 green:((c>>16)&255)/255.0 blue:((c>>8)&255)/255.0 alpha:(c&255)/255.0];
}

void macos_edit_colors(NshMacSurface *s,uint32_t id,const NshEditColors *colors) {
    NshHostView *v=s->views[@(id)];
    if (!v) return;
    NshEditPalette *p=colors->mask ? [NshEditPalette new] : nil;
    p.selection=editing_color(colors,0);
    p.caret=editing_color(colors,1);
    p.placeholder=editing_color(colors,2);
    objc_setAssociatedObject(v,&paletteKey,p,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (v.textField) {
        NSTextView *editor=field_editor(v) ?: (NSTextView *)v.textField.currentEditor;
        style_input_editor(v,editor);
        if (!editor.hasMarkedText && v.textField.placeholderString.length)
            set_placeholder(v,v.textField.placeholderString);
        v.inputArea.needsDisplay=YES;
    }
    if (s->selection) selection_changed(s,v);
}

// Both cell classes retain the same sparse editing options. A secure
// field always keeps AppKit's own editor, including secure keyboard entry.
static void apply_input_range(NshHostView *host,NSTextView *editor,BOOL focus) {
    if (!editor || editor.hasMarkedText) return;
    NshInputCell *cell=(NshInputCell *)host.textField.cell;
    style_input_editor(host,editor);
    if (focus && (cell.options & InputSelectAll)) {
        [editor selectAll:nil];
    } else if (cell.options & InputSelectedRange) {
        NSString *s=editor.string;
        NSRange range=cell.requested;
        NSUInteger start=MIN(range.location,s.length),end=MIN(NSMaxRange(range),s.length);
        if (start && start<s.length && CFStringIsSurrogateLowCharacter([s characterAtIndex:start])) --start;
        if (end && end<s.length && CFStringIsSurrogateLowCharacter([s characterAtIndex:end])) --end;
        editor.selectedRange=NSMakeRange(start,end-start);
    }
}

static NshFieldEditor *editing_input(NshHostView *host) {
    NshFieldEditor *editor = field_editor(host);
    if (!editor && host.surfacePtr && host.surfacePtr->offscreen &&
        [host.textField.cell isKindOfClass:NshInputCell.class])
        editor = [(NshInputCell *)host.textField.cell editorForHost:host];
    return editor;
}

static void submit_input(NshHostView *host, NSTextView *editor) {
    NshMacSurface *s = host.surfacePtr;
    if (!s) return;
    if (host.listenSubmit && s->on_input) {
        NSString *value = editor.string ?: host.textField.stringValue;
        s->on_input(s->userdata, host.nodeId, value.UTF8String,
                    [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 1);
    }
    if (host.keepFocus) return;
    if (s->offscreen) {
        if (s->testInputFocus == host.nodeId && s->on_focus)
            s->on_focus(s->userdata,host.nodeId,0);
    } else if (editor && host.window.firstResponder == editor) {
        [host.window makeFirstResponder:nil];
    }
}

static BOOL input_confirm(id receiver, BOOL perform) {
    BOOL isEditor = [receiver isKindOfClass:NshFieldEditor.class];
    BOOL isCell = [receiver isKindOfClass:NSCell.class];
    NSTextField *field = isEditor ? [(NshFieldEditor *)receiver host].textField :
                         isCell ? [(NSCell *)receiver controlView] : receiver;
    if (![field.superview isKindOfClass:NshHostView.class]) return NO;
    NshHostView *host = (NshHostView *)field.superview;
    NshMacSurface *s = host.surfacePtr;
    NSWindow *window = host.window;
    if (!s || !window || host.textField != field || (isCell && field.cell != receiver) ||
        !field.enabled || !field.editable || host.disabled || (host.access.state & NshAxDisabled) ||
        host.isHiddenOrHasHiddenAncestor || window.attachedSheet || !modal_allows(window,host)) return NO;
    NSTextView *editor = host.inputArea ?: (s->offscreen ? field_editor(host) : (NSTextView *)field.currentEditor);
    if (isEditor && editor != receiver) return NO;
    if (host.inputArea) {
        if (!isEditor || !editor.editable || editor.isHiddenOrHasHiddenAncestor ||
            (!host.keepFocus && !(host.inputFlags & NshBlurSubmit))) return NO;
    } else if (field.hidden) return NO;
    if (host.keepFocus && !host.listenSubmit) return NO;
    if (s->offscreen ? s->testInputFocus != host.nodeId : (!editor || window.firstResponder != editor)) return NO;
    if (perform) {
        if (editor.hasMarkedText) [editor unmarkText];
        else submit_input(host,editor);
    }
    return YES;
}

static void insert_input_text(NshHostView *host, NSString *text) {
    NshFieldEditor *editor = editing_input(host);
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
    if (cmd[@"confirm"]) {
        NSString *target = cmd[@"confirm"];
        id element = [target isEqual:@"cell"] ? field.cell :
                     [target isEqual:@"field"] ? field :
                     [target isEqual:@"editor"] ? editing_input(host) : nil;
        if (!element || ![element respondsToSelector:@selector(accessibilityPerformConfirm)]) return NO;
        BOOL expected = ![cmd[@"reject"] boolValue];
        if ([element isAccessibilitySelectorAllowed:@selector(accessibilityPerformConfirm)] != expected) return NO;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        NSUInteger count = 0;
        for (NSString *name in [element accessibilityActionNames])
            if ([name isEqual:NSAccessibilityConfirmAction]) ++count;
        if ([target isEqual:@"cell"] && count != (NSUInteger)expected) return NO;
        if ([cmd[@"legacy"] boolValue]) {
            [element accessibilityPerformAction:NSAccessibilityConfirmAction];
            return YES;
        }
#pragma clang diagnostic pop
        return [element accessibilityPerformConfirm] == expected;
    }
    if (cmd[@"secure"]) {
        if (![cmd[@"secure"] isEqual:@([field isKindOfClass:NSSecureTextField.class])] || cmd.count!=1) return NO;
        return YES;
    }
    if (![field.cell isKindOfClass:NshInputCell.class]) return NO;
    NshFieldEditor *v = editing_input(host);
    if (!v) return NO;
    v.editable = field.isEnabled && field.isEditable;
    NSRange automatic = NSMakeRange(NSNotFound,0);
    for (NSString *key in cmd) {
        id value = cmd[key];
        if ([key isEqual:@"colors"]) {
            style_input_editor(host,v);
            NSAttributedString *hint=field.placeholderAttributedString;
            NSArray *colors=@[v.insertionPointColor,v.selectedTextAttributes[NSBackgroundColorAttributeName] ?: NSNull.null,
                (hint.length ? [hint attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] : nil) ?: NSNull.null];
            if (![value isKindOfClass:NSArray.class] || [value count]!=3) return NO;
            for (NSUInteger i=0;i<3;++i) {
                if (![colors[i] isKindOfClass:NSColor.class]) return NO;
                NSColor *color=[colors[i] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                if ((lround(color.redComponent*255)<<16 | lround(color.greenComponent*255)<<8 | lround(color.blueComponent*255)) != [value[i] integerValue]) return NO;
            }
        } else if ([key isEqual:@"focusOptions"]) {
            apply_input_range(host,v,YES);
            if (![value isEqual:@[@(v.selectedRange.location),@(NSMaxRange(v.selectedRange)),@(v.insertionPointColor.alphaComponent>0)]]) return NO;
        } else if ([key isEqual:@"multiline"]) {
            if (![value isEqual:@(v == host.inputArea)]) return NO;
        } else if ([key isEqual:@"scrollEdge"]) {
            NSClipView *clip = v.enclosingScrollView.contentView;
            CGFloat last = NSHeight(v.frame) - NSHeight(clip.bounds);
            if (v != host.inputArea || last <= 0 || !([value isEqual:@"bottom"] || [value isEqual:@"top"])) return NO;
            if (fabs(NSMinY(clip.bounds) - ([value isEqual:@"bottom"] ? last : 0)) > 1) return NO;
        } else if ([key isEqual:@"scroller"]) {
            if (v != host.inputArea || ![value isEqual:@(v.enclosingScrollView.hasVerticalScroller)]) return NO;
        } else if ([key isEqual:@"autoCorrect"]) {
            if (![value isEqual:@(v.automaticSpellingCorrectionEnabled)]) return NO;
        } else if ([key isEqual:@"paste"]) {
            if (!test_paste(host,v,value)) return NO;
        } else if ([key isEqual:@"mark"] && [value isKindOfClass:NSString.class])
            [v setMarkedText:value selectedRange:NSMakeRange([value length],0) replacementRange:automatic];
        else if ([key isEqual:@"insert"] && [value isKindOfClass:NSString.class])
            [v insertText:value replacementRange:automatic];
        else if ([key isEqual:@"unmark"] && [value isEqual:@YES]) [v unmarkText];
        else if ([key isEqual:@"return"] && ([value isEqual:@YES] || [value isEqual:@"shift"] || [value isEqual:@"option"])) {
            if ((![value isEqual:@YES] || ![host control:field textView:v doCommandBySelector:@selector(insertNewline:)]) && host.inputArea && !v.hasMarkedText)
                [v insertText:@"\n" replacementRange:automatic];
        }
        else if ([key isEqual:@"expect"]) {
            if (![v.string isEqual:value]) return NO;
        } else if ([key isEqual:@"marked"]) {
            if (![(v.lastMark ?: @"") isEqual:value]) return NO;
        } else return NO;
    }
    return YES;
}

extern void nsh_input_scroll(void *, uint32_t, float, float, float);

static void report_input_scroll(NshHostView *v) {
    if (!v.listenScroll || !v.surfacePtr || !v.surfacePtr->userdata || !v.inputArea) return;
    NSClipView *clip = v.inputArea.enclosingScrollView.contentView;
    CGFloat height = NSHeight(clip.bounds);
    if (height <= 0) return;
    CGFloat content = MAX(height, NSHeight(v.inputArea.frame));
    CGFloat y = MIN(content-height, MAX(0, NSMinY(clip.bounds)));
    if (v.lastReportedViewportH == height && v.lastReportedOffsetY == y &&
        v.scrollContentSize.height == content) return;
    v.lastReportedOffsetY = y;
    v.lastReportedViewportH = height;
    v.scrollContentSize = NSMakeSize(NSWidth(clip.bounds),content);
    nsh_input_scroll(v.surfacePtr->userdata, v.nodeId, y, height, content);
}

@interface NshInputScroll : NshEditorScroll
@end
@implementation NshInputScroll
- (void)reflectScrolledClipView:(NSClipView *)clip {
    [super reflectScrolledClipView:clip];
    NshFieldEditor *area = self.documentView;
    if (area && area.host.inputArea == area) {
        report_input_scroll(area.host);
        if (area.host.inputFlags & NshObserveCaret) [area reportInputSelection];
    }
}
@end

// Size observers and themed multiline scrollbars share one text measurement.
// Coalesce changes to font, value, mode and width within the mount batch.
static void queue_input_layout(NshHostView *v) {
    NshMacSurface *s = v.surfacePtr;
    if (!s || (!(v.inputFlags & NshObserveSize) && !(v.listenScroll && v.inputArea))) return;
    if (!s->dirtyInputs) s->dirtyInputs = [NSMutableSet set];
    [s->dirtyInputs addObject:v];
}

static void report_input_size(NshHostView *v) {
    if (!(v.inputFlags & NshObserveSize) && !(v.listenScroll && v.inputArea)) return;
    NshInputCell *cell = (NshInputCell *)v.textField.cell;
    NSTextView *area = v.inputArea;
    NSSize size;
    if (area) {
        NSTextContainer *container = area.textContainer;
        NSLayoutManager *manager = area.layoutManager;
        [manager ensureLayoutForTextContainer:container];
        report_input_scroll(v);
        if (!(v.inputFlags & NshObserveSize)) return;
        NSRect used = [manager usedRectForTextContainer:container];
        CGFloat bottom = MAX(NSMaxY(used), NSMaxY(manager.extraLineFragmentRect));
        size = NSMakeSize(ceil(NSWidth(used)), ceil(MAX(bottom,[manager defaultLineHeightForFont:area.font])));
    } else {
        NSString *text = field_editor(v).string ?: v.textField.stringValue;
        NSSize line = [text sizeWithAttributes:@{NSFontAttributeName:v.textField.font}];
        size = NSMakeSize(ceil(line.width),ceil(MAX(line.height,v.textField.font.ascender-v.textField.font.descender)));
    }
    if (NSEqualSizes(cell.reportedSize,size)) return;
    cell.reportedSize = size;
    send_input_event(v,NshContentSize,@{@"size":@{@"width":@(size.width),@"height":@(size.height)}});
}

static void flush_input_layouts(NshMacSurface *s) {
    NSSet *pending = s->dirtyInputs;
    s->dirtyInputs = nil;
    for (NshHostView *host in pending) report_input_size(host);
}

static void layout_input(NshHostView *v) {
    NshInputCell *cell = (NshInputCell *)v.textField.cell;
    NSEdgeInsets pad = cell.padding;
    CGFloat w = MAX(0,NSWidth(v.bounds)-pad.left-pad.right);
    CGFloat h = MAX(0,NSHeight(v.bounds)-pad.top-pad.bottom);
    NSTextView *area = v.inputArea;
    if (area) {
        NSScrollView *scroll = area.enclosingScrollView;
        scroll.frame = NSMakeRect(pad.left,pad.top,w,h);
        area.minSize = NSMakeSize(0,h);
        [area setFrameSize:NSMakeSize(MAX(1,w),MAX(h,NSHeight(area.frame)))];
        area.textContainer.containerSize = NSMakeSize(MAX(1,w),CGFLOAT_MAX);
        area.textContainer.widthTracksTextView = YES;
    } else {
        CGFloat fieldHeight = MAX(22,v.textField.font.pointSize+6);
        v.textField.frame = NSMakeRect(pad.left,pad.top+MAX(0,(h-fieldHeight)*0.5),w,fieldHeight);
    }
    queue_input_layout(v);
    if (v.inputFlags & NshObserveCaret) [field_editor(v) reportInputSelection];
}

static NSScrollView *new_input_area(NSRect bounds) {
    NSScrollView *scroll = [[NshInputScroll alloc] initWithFrame:bounds];
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    scroll.automaticallyAdjustsContentInsets = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    NshFieldEditor *area = [[NshFieldEditor alloc] initWithFrame:scroll.bounds];
    area.richText = NO;
    area.importsGraphics = NO;
    area.drawsBackground = NO;
    area.allowsUndo = YES;
    area.verticallyResizable = YES;
    area.horizontallyResizable = NO;
    area.maxSize = NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    area.autoresizingMask = NSViewWidthSizable;
    area.textContainer.lineFragmentPadding = 0;
    area.textContainerInset = NSZeroSize;
    scroll.documentView = area;
    return scroll;
}

// The detached control has no text, delegate, window or first responder.
// It is consumed by a multiline field or released after the initial batch.
void macos_prepare_multiline(NshMacSurface *s) {
    s->preparedInput = new_input_area(NSMakeRect(0,0,100,40));
}

bool macos_discard_multiline(NshMacSurface *s) {
    BOOL unused = s->preparedInput != nil;
    s->preparedInput = nil;
    return unused;
}

static void configure_input_area(NshHostView *v) {
    NSTextField *field = v.textField;
    BOOL multi = v.inputFlags & NshMultiline;
    if (multi && !v.inputArea) {
        NSScrollView *scroll = v.surfacePtr->preparedInput ?: new_input_area(v.bounds);
        v.surfacePtr->preparedInput = nil;
        NshFieldEditor *area = scroll.documentView;
        area.host = v;
        area.font = field.font;
        area.textColor = field.textColor;
        // The new editor already has empty storage and a caret at zero.
        // Replacing an empty string still enters TextKit's full edit path.
        NSString *initial = field.stringValue;
        if (initial.length) {
            area.string = initial;
            area.selectedRange = NSMakeRange(initial.length,0);
        }
        area.accessibilityLabel = field.accessibilityLabel;
        area.accessibilityHelp = field.accessibilityHelp;
        area.delegate = v;
        field.hidden = YES;
        v.inputArea = area;
        [v addSubview:scroll positioned:NSWindowBelow relativeTo:nil];
    } else if (!multi && v.inputArea) {
        field.stringValue = v.inputArea.string;
        field.accessibilityHelp = v.inputArea.accessibilityHelp;
        v.inputArea.delegate = nil;
        [v.inputArea.enclosingScrollView removeFromSuperview];
        v.inputArea = nil;
        field.hidden = NO;
    }
    apply_corrections(v,field_editor(v));
    if (palette(v)) style_input_editor(v,field_editor(v));
    v.inputArea.editable = field.enabled && field.editable;
    v.inputArea.selectable = field.enabled;
    if (!(v.inputFlags & NshObserveSize)) ((NshInputCell *)field.cell).reportedSize = NSZeroSize;
    layout_input(v);
}
