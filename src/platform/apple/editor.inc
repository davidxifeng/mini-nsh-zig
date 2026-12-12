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
@property(nonatomic) BOOL needsMetrics, observeMetrics;
@property(nonatomic) NSRect lastViewport;
@property(nonatomic) NSSize lastContent;
@property(nonatomic) CGFloat naturalHeight, lastNatural;
@property(nonatomic,strong) NSMutableArray *queries;
- (void)invalidateEditor;
- (void)finishLayout;
- (void)send:(NSDictionary *)event;
- (void)flushEdit;
- (void)layoutEditor;
- (void)apply:(NSDictionary *)command;
@end

static NSRange editor_range(NSArray *pair, NSUInteger length) {
    if (![pair isKindOfClass:NSArray.class] || pair.count != 2 ||
        ![pair[0] isKindOfClass:NSNumber.class] || ![pair[1] isKindOfClass:NSNumber.class]) return NSMakeRange(NSNotFound,0);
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
    [self invalidateEditor];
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
- (void)invalidateEditor {
    NshMacSurface *s = self.host.surfacePtr;
    if (!s) return;
    if (!s->dirtyEditors) s->dirtyEditors = [NSMutableSet set];
    [s->dirtyEditors addObject:self];
    self.needsMetrics = YES;
}
- (void)layoutEditor {
    NSScrollView *scroll = self.enclosingScrollView;
    NSSize area = scroll.contentSize;
    if (area.width <= 0 || area.height <= 0) return;
    [self invalidateEditor];
    self.minSize = area;
    self.maxSize = NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    self.horizontallyResizable = !self.wrapLines;
    self.textContainer.widthTracksTextView = self.wrapLines;
    [self setFrameSize:NSMakeSize(area.width,MAX(area.height,self.frame.size.height))];
    self.textContainer.containerSize = NSMakeSize(self.wrapLines ? MAX(1,area.width-2*self.textContainerInset.width) : CGFLOAT_MAX,CGFLOAT_MAX);
}
- (void)scrolled:(NSNotification *)note {
    if (!self.needsMetrics && !self.applying) [self reportMetrics];
}
- (void)reportMetrics {
    if (!self.observeMetrics) return;
    NSClipView *clip = self.enclosingScrollView.contentView;
    NSPoint p = clip.bounds.origin;
    NSSize size = clip.bounds.size, content = self.frame.size;
    if (size.width <= 0 || size.height <= 0) return;
    if (NSEqualRects(self.lastViewport,clip.bounds) && NSEqualSizes(content,self.lastContent) &&
        self.lastNatural == self.naturalHeight) return;
    self.lastViewport = clip.bounds;
    self.lastContent = content;
    self.lastNatural = self.naturalHeight;
    [self send:@{@"metrics":@[@(p.x),@(p.y),@(size.width),@(size.height),
                               @(content.width),@(content.height),@(self.naturalHeight)]}];
}
- (NSRect)caretRect:(NSUInteger)index {
    NSLayoutManager *manager = self.layoutManager;
    NSRect line;
    CGFloat x = 0;
    if (!self.string.length || (index >= self.string.length && [self.string hasSuffix:@"\n"])) {
        line = manager.extraLineFragmentRect;
        if (line.size.height <= 0) line.size.height = self.defaultParagraphStyle.minimumLineHeight;
    } else {
        NSUInteger glyph = [manager glyphIndexForCharacterAtIndex:MIN(index,self.string.length-1)];
        line = [manager lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL];
        x = [manager locationForGlyphAtIndex:glyph].x;
        if (index >= self.string.length)
            x = NSMaxX([manager lineFragmentUsedRectForGlyphAtIndex:glyph effectiveRange:NULL]);
    }
    return NSMakeRect(self.textContainerOrigin.x+x,self.textContainerOrigin.y+line.origin.y,0,line.size.height);
}
- (NSDictionary *)box:(NSRect)rect {
    NSPoint p = [self convertPoint:rect.origin toView:self.host];
    NSPoint page = [self convertPoint:rect.origin toView:self.host.surfacePtr->root_view];
    NSDictionary *size = @{@"width":@(rect.size.width),@"height":@(rect.size.height)};
    return @{@"bounds":@{@"origin":@{@"x":@(p.x),@"y":@(p.y)},@"size":size},
             @"pageBounds":@{@"origin":@{@"x":@(page.x),@"y":@(page.y)},@"size":size}};
}
- (id)geometry:(NSDictionary *)cmd {
    NSString *key = cmd[@"read"];
    NSClipView *clip = self.enclosingScrollView.contentView;
    if ([key isEqual:@"offset"]) return @{@"x":@(clip.bounds.origin.x),@"y":@(clip.bounds.origin.y)};
    if ([key isEqual:@"caret"]) return [self box:[self caretRect:MIN([cmd[@"at"] unsignedIntegerValue],self.string.length)]];
    NSLayoutManager *manager = self.layoutManager;
    if ([key isEqual:@"visible"]) {
        NSRect visible = NSOffsetRect(clip.bounds,-self.textContainerOrigin.x,-self.textContainerOrigin.y);
        NSRange glyphs = [manager glyphRangeForBoundingRect:visible inTextContainer:self.textContainer];
        if (!glyphs.length) return @[@(self.string.length),@(self.string.length)];
        NSUInteger first = glyphs.location, last = NSMaxRange(glyphs)-1;
        NSRange head,tail;
        [manager lineFragmentRectForGlyphAtIndex:first effectiveRange:&head];
        [manager lineFragmentRectForGlyphAtIndex:last effectiveRange:&tail];
        NSRange range = [manager characterRangeForGlyphRange:NSUnionRange(head,tail) actualGlyphRange:NULL];
        return @[@(range.location),@(NSMaxRange(range))];
    }
    NSRange r = editor_range(cmd[@"range"],self.string.length);
    if (r.location == NSNotFound) return @[];
    if (!r.length) return @[[self box:[self caretRect:r.location]]];
    NSRange glyphs = [manager glyphRangeForCharacterRange:r actualCharacterRange:NULL];
    NSMutableArray *boxes = [NSMutableArray array];
    for (NSUInteger i = glyphs.location; i < NSMaxRange(glyphs); ) {
        NSRange row;
        [manager lineFragmentRectForGlyphAtIndex:i effectiveRange:&row];
        NSRange part = NSIntersectionRange(row,glyphs);
        if (!part.length) break;
        NSRect rect = [manager boundingRectForGlyphRange:part inTextContainer:self.textContainer];
        [boxes addObject:[self box:NSOffsetRect(rect,self.textContainerOrigin.x,self.textContainerOrigin.y)]];
        i = NSMaxRange(part);
    }
    return boxes;
}
- (void)finishLayout {
    if (!self.host) return;
    NSScrollView *scroll = self.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    if (self.needsMetrics && clip.bounds.size.width > 0) {
        NSLayoutManager *manager = self.layoutManager;
        [manager ensureLayoutForTextContainer:self.textContainer];
        NSRect used = [manager usedRectForTextContainer:self.textContainer];
        self.naturalHeight = ceil(MAX(NSMaxY(used),NSMaxY(manager.extraLineFragmentRect)));
        NSSize area = clip.bounds.size;
        CGFloat width = self.wrapLines ? area.width : MAX(area.width,ceil(NSMaxX(used))+2*self.textContainerInset.width);
        [self setFrameSize:NSMakeSize(width,MAX(area.height,self.naturalHeight+2*self.textContainerInset.height))];
        if (!NSEqualPoints(self.frame.origin,NSZeroPoint)) [self setFrameOrigin:NSZeroPoint];
    }
    // Insets or a resize can leave a short document at a negative origin.
    // Clamp only during layout, preserving normal trackpad overscroll.
    if (self.needsMetrics) {
        NSPoint p = clip.bounds.origin;
        p.x = MAX(0,MIN(p.x,self.frame.size.width-clip.bounds.size.width));
        p.y = MAX(0,MIN(p.y,self.frame.size.height-clip.bounds.size.height));
        if (!NSEqualPoints(p,clip.bounds.origin)) [clip scrollToPoint:p];
    }
    for (NSDictionary *cmd in self.queries) {
        if (cmd[@"read"]) {
            [self send:@{@"reply":cmd[@"id"],@"value":[self geometry:cmd]}];
            continue;
        }
        NSPoint p = clip.bounds.origin;
        if (cmd[@"scroll"]) {
            p.x = [cmd[@"scroll"][0] doubleValue];
            p.y = [cmd[@"scroll"][1] doubleValue];
        } else {
            NSRect caret = [self caretRect:MIN(self.string.length,[cmd[@"reveal"] unsignedIntegerValue])];
            if ([cmd[@"center"] boolValue]) p.y = NSMidY(caret)-clip.bounds.size.height/2;
            else if (NSMinY(caret)<p.y) p.y = NSMinY(caret);
            else if (NSMaxY(caret)>NSMaxY(clip.bounds)) p.y = NSMaxY(caret)-clip.bounds.size.height;
            if (caret.origin.x < p.x) p.x = caret.origin.x;
            else if (caret.origin.x > NSMaxX(clip.bounds)) p.x = caret.origin.x-clip.bounds.size.width;
        }
        p.x = MAX(0,MIN(p.x,self.frame.size.width-clip.bounds.size.width));
        p.y = MAX(0,MIN(p.y,self.frame.size.height-clip.bounds.size.height));
        [clip scrollToPoint:p];
        [scroll reflectScrolledClipView:clip];
    }
    [self.queries removeAllObjects];
    self.needsMetrics = NO;
    [self reportMetrics];
}
- (void)configure:(NSDictionary *)spec {
    self.observeMetrics = [spec[@"metrics"] boolValue];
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
    if (cmd[@"read"] || cmd[@"scroll"] || cmd[@"reveal"]) {
        if (!self.queries) self.queries = [NSMutableArray array];
        [self.queries addObject:cmd];
        NshMacSurface *s = self.host.surfacePtr;
        if (!s->dirtyEditors) s->dirtyEditors = [NSMutableSet set];
        [s->dirtyEditors addObject:self];
        return;
    }
    if (self.hasMarkedText) return;
    if (cmd[@"patch"]) {
        [self invalidateEditor];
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
    scroll.borderType = NSNoBorder;
    scroll.automaticallyAdjustsContentInsets = NO;
    scroll.contentInsets = NSEdgeInsetsMake(0,0,0,0);
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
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
    scroll.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:editor selector:@selector(scrolled:)
        name:NSViewBoundsDidChangeNotification object:scroll.contentView];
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
            [editor invalidateEditor];
            [editor.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text attributes:editor.baseAttributes]];
            editor.typingAttributes = editor.baseAttributes;
            // NSTextStorage moves a caret to the end of inserted text.
            // Match the initial JS selection before publishing the ref.
            editor.selectedRange = NSMakeRange(0,0);
            editor.reportedSelection = [editor selectionOffsets];
            [editor setNeedsDisplay:YES];
        }
    } else {
        NSDictionary *cmd = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil];
        if ([cmd isKindOfClass:NSDictionary.class]) [editor apply:cmd];
    }
    editor.applying = NO;
}

// Run after layout and generation changes. Selection and scroll queries in
// this batch now see the mounted width, including wrapped, hidden editors.
void macos_editor_flush(NshMacSurface *s) {
    if (!s->dirtyEditors.count) return;
    NSSet *dirty = s->dirtyEditors;
    s->dirtyEditors = nil;
    for (NshEditor *v in dirty) [v finishLayout];
}

// Drive the same NSTextInputClient entry points used by the IME. No event
// posting, key window, first responder request or system pasteboard access.
bool macos_test_editor(NshMacSurface *s, uint32_t node_id, const char *bytes, size_t len) {
    if (!s || !s->offscreen) return false;
    NshEditor *v = s->views[@(node_id)].editor;
    NSDictionary *cmd = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil];
    if (!v || ![cmd isKindOfClass:NSDictionary.class] || !cmd.count) return false;
    for (NSString *key in cmd) {
        id arg = cmd[key];
        if ([key isEqual:@"select"] || [key isEqual:@"selection"]) {
            if (editor_range(arg,NSUIntegerMax-1).location == NSNotFound) return false;
        } else if ([key isEqual:@"mark"] || [key isEqual:@"insert"] || [key isEqual:@"expect"]) {
            if (![arg isKindOfClass:NSString.class]) return false;
        } else if ([key isEqual:@"match"] || [key isEqual:@"marked"] || [key isEqual:@"unmark"]) {
            if (![arg isKindOfClass:NSNumber.class]) return false;
        } else return false;
    }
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
    if ([cmd[@"unmark"] boolValue]) [v unmarkText];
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
