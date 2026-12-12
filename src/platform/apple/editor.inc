// A single TextKit store per editor. Ordinary typing sends a UTF-16 range
// and its replacement. Marked text stays local to AppKit until committed.
@interface NshEditor : NSTextView <NSTextViewDelegate,NSTextStorageDelegate>
@property(nonatomic,weak) NshHostView *host;
@property(nonatomic,copy) NSString *placeholder;
@property(nonatomic,copy) NSDictionary *baseAttributes;
@property(nonatomic,copy) NSArray *reportedSelection;
@property(nonatomic) BOOL applying, composing, readOnly, wrapLines;
@property(nonatomic) NSUInteger transactions, changes, oldLength;
@property(nonatomic) NSRange changed;
- (void)send:(NSDictionary *)event;
- (void)flushEdit;
- (void)layoutEditor;
- (void)apply:(NSDictionary *)command;
@end

static NSRange editor_range(NSArray *pair, NSUInteger length) {
    if (![pair isKindOfClass:NSArray.class] || pair.count != 2) return NSMakeRange(NSNotFound,0);
    NSUInteger a = [pair[0] unsignedIntegerValue], b = [pair[1] unsignedIntegerValue];
    if (MAX(a,b) > length) return NSMakeRange(NSNotFound,0);
    return NSMakeRange(MIN(a,b),MAX(a,b)-MIN(a,b));
}

@implementation NshEditor
- (void)send:(NSDictionary *)event {
    NshHostView *host = self.host;
    NshMacSurface *s = host.surfacePtr;
    if (!s || !s->on_input || self.applying) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (json) s->on_input(s->userdata,host.nodeId,json.bytes,json.length,0);
}
- (NSArray *)selectionOffsets {
    NSMutableArray *ranges = [NSMutableArray array];
    for (NSValue *v in self.selectedRanges) {
        NSRange r = v.rangeValue;
        if (r.location != NSNotFound) [ranges addObject:@[@(r.location),@(NSMaxRange(r))]];
    }
    return ranges;
}
- (void)textStorage:(NSTextStorage *)storage didProcessEditing:(NSTextStorageEditActions)mask
              range:(NSRange)range changeInLength:(NSInteger)delta {
    if (self.applying || !(mask & NSTextStorageEditedCharacters)) return;
    if (self.changes++ == 0) {
        self.changed = range;
        self.oldLength = storage.length - delta;
    }
}
- (void)flushEdit {
    if (self.applying || self.composing || self.transactions || self.hasMarkedText || !self.changes) return;
    NSUInteger length = self.string.length;
    NSRange range = self.changed;
    // A compound replacement or an IME may touch several disjoint ranges.
    // Send one consistent state and one undo transaction for the whole edit.
    if (self.changes != 1 || NSMaxRange(range) > length) range = NSMakeRange(0,length);
    NSUInteger end = self.oldLength - (length - NSMaxRange(range));
    self.changes = 0;
    self.reportedSelection = [self selectionOffsets];
    [self send:@{@"edit":@[@(range.location),@(end),[self.string substringWithRange:range]],
                 @"selection":self.reportedSelection}];
    [self setNeedsDisplay:YES];
}
- (void)textDidChange:(NSNotification *)note { [self flushEdit]; }
- (void)textViewDidChangeSelection:(NSNotification *)note {
    if (self.applying || self.composing || self.transactions || self.changes || self.hasMarkedText) return;
    NSArray *ranges = [self selectionOffsets];
    if ([ranges isEqual:self.reportedSelection]) return;
    self.reportedSelection = ranges;
    [self send:@{@"selection":ranges}];
}
- (void)setMarkedText:(id)value selectedRange:(NSRange)selected replacementRange:(NSRange)range {
    if (!self.editable) return;
    self.composing = YES;
    self.transactions++;
    [super setMarkedText:value selectedRange:selected replacementRange:range];
    self.transactions--;
    self.composing = self.hasMarkedText;
    [self flushEdit];
}
- (void)unmarkText {
    self.transactions++;
    [super unmarkText];
    self.transactions--;
    self.composing = NO;
    [self flushEdit];
}
- (void)insertText:(id)value replacementRange:(NSRange)range {
    if (!self.editable) return;
    self.transactions++;
    NSString *str = [value isKindOfClass:NSAttributedString.class] ? [value string] : value;
    if ([str containsString:@"\r"]) str = [[str stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                                             stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    [super insertText:str replacementRange:range];
    self.transactions--;
    self.composing = self.hasMarkedText;
    [self flushEdit];
}
- (BOOL)becomeFirstResponder {
    if (![super becomeFirstResponder]) return NO;
    NshMacSurface *s = self.host.surfacePtr;
    if (s && s->on_focus) s->on_focus(s->userdata,self.host.nodeId,1);
    return YES;
}
- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    NshMacSurface *s = self.host.surfacePtr;
    if (s && s->on_focus) s->on_focus(s->userdata,self.host.nodeId,0);
    return YES;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.window.firstResponder == self && (event.modifierFlags & NSEventModifierFlagCommand) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"z"] && !self.hasMarkedText) {
        [self send:@{@"command":event.modifierFlags & NSEventModifierFlagShift ? @"redo" : @"undo"}];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    if (!self.string.length && self.placeholder.length) {
        NSMutableDictionary *attrs = [self.baseAttributes mutableCopy];
        attrs[NSForegroundColorAttributeName] = NSColor.placeholderTextColor;
        [self.placeholder drawAtPoint:self.textContainerOrigin withAttributes:attrs];
    }
}
- (void)layoutEditor {
    NSScrollView *scroll = self.enclosingScrollView;
    NSSize area = scroll.contentSize;
    if (area.width <= 0 || area.height <= 0) return;
    self.minSize = NSMakeSize(area.width,area.height);
    self.maxSize = NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    self.horizontallyResizable = !self.wrapLines;
    self.textContainer.widthTracksTextView = self.wrapLines;
    [self setFrameSize:NSMakeSize(area.width,MAX(area.height,self.frame.size.height))];
    self.textContainer.containerSize = NSMakeSize(self.wrapLines ? MAX(1,area.width-2*self.textContainerInset.width) : CGFLOAT_MAX, CGFLOAT_MAX);
    [self sizeToFit];
}
- (void)configure:(NSDictionary *)spec {
    self.readOnly = [spec[@"readOnly"] boolValue];
    self.editable = !self.readOnly && !self.host.disabled;
    self.placeholder = spec[@"placeholder"];
    self.wrapLines = [spec[@"wrap"] boolValue];
    CGFloat size = MAX(1,MIN(512,[spec[@"size"] doubleValue]));
    NSString *family = spec[@"family"];
    NSFont *font = family.length ? [NSFont fontWithName:family size:size] : nil;
    if (!font) font = [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.minimumLineHeight = MAX(1,MIN(2048,[spec[@"lineHeight"] doubleValue]));
    para.lineBreakMode = NSLineBreakByWordWrapping;
    self.textContainerInset = NSMakeSize([spec[@"padX"] doubleValue],[spec[@"padY"] doubleValue]);
    NSColor *ink = NSColor.textColor;
    NSString *hex = spec[@"color"];
    if ([hex isKindOfClass:NSString.class] && [hex hasPrefix:@"#"] && (hex.length==7 || hex.length==9)) {
        unsigned int rgba = 0;
        if ([[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgba]) {
            if (hex.length==7) rgba = (rgba << 8) | 255;
            ink = [NSColor colorWithSRGBRed:(rgba>>24)/255.0 green:((rgba>>16)&255)/255.0
                                     blue:((rgba>>8)&255)/255.0 alpha:(rgba&255)/255.0];
        }
    }
    self.baseAttributes = @{NSFontAttributeName:font,NSForegroundColorAttributeName:ink,NSParagraphStyleAttributeName:para};
    self.font = font;
    self.textColor = ink;
    self.insertionPointColor = ink;
    self.defaultParagraphStyle = para;
    self.typingAttributes = self.baseAttributes;
    if (!self.hasMarkedText) [self.textStorage setAttributes:self.baseAttributes range:NSMakeRange(0,self.string.length)];
    [self layoutEditor];
    [self setNeedsDisplay:YES];
}
- (void)apply:(NSDictionary *)cmd {
    if (cmd[@"config"]) [self configure:cmd[@"config"]];
    if (cmd[@"focus"] && !self.host.surfacePtr->offscreen) {
        __weak NshEditor *weak = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            NshEditor *v = weak;
            if (v.host && v.window.isKeyWindow && !v.host.disabled && !v.isHiddenOrHasHiddenAncestor)
                [v.window makeFirstResponder:v];
        });
    }
    if (self.hasMarkedText) return;
    if (cmd[@"patch"]) {
        [self.textStorage beginEditing];
        for (NSArray *op in cmd[@"patch"]) {
            NSUInteger a = [op[0] unsignedIntegerValue], b = [op[1] unsignedIntegerValue];
            if (a>b || b>self.string.length) continue;
            NSAttributedString *insert = [[NSAttributedString alloc] initWithString:op[2] attributes:self.baseAttributes];
            [self.textStorage replaceCharactersInRange:NSMakeRange(a,b-a) withAttributedString:insert];
        }
        [self.textStorage endEditing];
        self.typingAttributes = self.baseAttributes;
        [self setNeedsDisplay:YES];
    }
    if (cmd[@"matches"]) {
        NSLayoutManager *layout = self.layoutManager;
        [layout removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:NSMakeRange(0,self.string.length)];
        for (NSArray *match in cmd[@"matches"]) {
            NSRange range = editor_range(match,self.string.length);
            if (range.location != NSNotFound && range.length)
                [layout addTemporaryAttribute:NSBackgroundColorAttributeName
                     value:[NSColor.systemYellowColor colorWithAlphaComponent:0.46] forCharacterRange:range];
        }
    }
    if (cmd[@"selection"]) {
        NSMutableArray *ranges = [NSMutableArray array];
        for (NSArray *pair in cmd[@"selection"]) {
            NSRange range = editor_range(pair,self.string.length);
            if (range.location != NSNotFound) [ranges addObject:[NSValue valueWithRange:range]];
        }
        if (ranges.count) {
            self.selectedRanges = ranges;
            self.reportedSelection = [self selectionOffsets];
            if (self.window) [self scrollRangeToVisible:[ranges.lastObject rangeValue]];
        }
    }
}
@end

static void create_editor(NshHostView *host) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,1,1)];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NshEditor *editor = [[NshEditor alloc] initWithFrame:scroll.bounds];
    editor.host = host;
    editor.delegate = editor;
    editor.richText = NO;
    editor.importsGraphics = NO;
    editor.drawsBackground = NO;
    editor.allowsUndo = NO;
    editor.verticallyResizable = YES;
    editor.automaticQuoteSubstitutionEnabled = NO;
    editor.automaticDashSubstitutionEnabled = NO;
    editor.automaticTextReplacementEnabled = NO;
    editor.automaticSpellingCorrectionEnabled = NO;
    editor.continuousSpellCheckingEnabled = NO;
    editor.textContainer.lineFragmentPadding = 0;
    editor.textStorage.delegate = editor;
    scroll.documentView = editor;
    [host addSubview:scroll];
    host.editor = editor;
}

void macos_editor_update(NshMacSurface *s, uint32_t id, bool value, const char *bytes, size_t len) {
    NshEditor *editor = s->views[@(id)].editor;
    if (!editor) return;
    editor.applying = YES;
    if (value) {
        NSString *text = [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
        if (text && ![text isEqualToString:editor.string]) {
            if (editor.hasMarkedText) [editor unmarkText];
            editor.changes = 0;
            [editor.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text attributes:editor.baseAttributes]];
            editor.typingAttributes = editor.baseAttributes;
            [editor setNeedsDisplay:YES];
        }
    } else {
        NSDictionary *cmd = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil];
        if ([cmd isKindOfClass:NSDictionary.class]) [editor apply:cmd];
    }
    editor.applying = NO;
}

// Drive the same NSTextInputClient entry points used by the IME. No event
// posting, key window, first responder request or system pasteboard access.
bool macos_test_editor(NshMacSurface *s, uint32_t id, const char *bytes, size_t len) {
    if (!s || !s->offscreen) return false;
    NshEditor *v = s->views[@(id)].editor;
    NSDictionary *cmd = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil];
    if (!v || ![cmd isKindOfClass:NSDictionary.class]) return false;
    NSResponder *before = s->window.firstResponder;
    NSRange automatic = NSMakeRange(NSNotFound,0);
    if (cmd[@"select"]) {
        NSRange range = editor_range(cmd[@"select"],v.string.length);
        if (range.location == NSNotFound) return false;
        v.selectedRange = range;
    }
    if (cmd[@"mark"]) {
        NSString *str = cmd[@"mark"];
        [v setMarkedText:str selectedRange:NSMakeRange(str.length,0) replacementRange:automatic];
    }
    if (cmd[@"insert"]) [v insertText:cmd[@"insert"] replacementRange:automatic];
    if (cmd[@"unmark"]) [v unmarkText];
    if (cmd[@"expect"] && ![cmd[@"expect"] isEqual:v.string]) {
        fprintf(stderr,"[test] native text is %s\n",v.string.UTF8String);
        return false;
    }
    if (cmd[@"match"]) {
        NSUInteger at = [cmd[@"match"] unsignedIntegerValue];
        if (at >= v.string.length || ![v.layoutManager temporaryAttribute:NSBackgroundColorAttributeName
                       atCharacterIndex:at effectiveRange:NULL]) return false;
    }
    if (cmd[@"marked"] && v.hasMarkedText != [cmd[@"marked"] boolValue]) return false;
    if (cmd[@"selection"] && !NSEqualRanges(v.selectedRange,editor_range(cmd[@"selection"],v.string.length))) return false;
    return before == s->window.firstResponder && !s->window.isKeyWindow;
}
