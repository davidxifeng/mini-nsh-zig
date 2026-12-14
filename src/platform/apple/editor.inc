// A single TextKit store per editor. Ordinary typing sends a UTF-16 range
// and its replacement. Marked text stays local to AppKit until committed.
static void post_paste(NshHostView *,NSString *,NSString *,NSArray<NSPasteboardItem *> *);
static BOOL test_paste(NshHostView *,NSTextView *,NSDictionary *);
@class NshCompletionList, NshSyntaxSession, NshGutter, NshOverview;
typedef struct { double scroll, viewport, at, size; } NshEditorAxis;
extern double nsh_editor_past_end(int64_t,double,double);
extern double nsh_editor_reveal_y(NshEditorAxis,double,int64_t,bool);
extern double nsh_editor_reveal_x(NshEditorAxis,double);
typedef struct NshLines NshLines;
extern NshLines *nsh_lines_create(void);
extern void nsh_lines_free(NshLines *);
extern NSUInteger nsh_lines_count(const NshLines *);
extern NSUInteger nsh_lines_start(const NshLines *,NSUInteger);
extern NSUInteger nsh_lines_row(const NshLines *,NSUInteger);
extern bool nsh_lines_edit(NshLines *,NSUInteger,NSUInteger,const unichar *,NSUInteger);
@interface NshEditor : NSTextView <NSTextViewDelegate,NSTextStorageDelegate,NshSyntaxClient>
@property(nonatomic,weak) NshHostView *host;
@property(nonatomic) NshLines *lines;
@property(nonatomic,strong) NshGutter *gutter;
@property(nonatomic,strong) NSClipView *gutterClip;
@property(nonatomic,strong) NshOverview *overview;
@property(nonatomic,copy) NSArray *edgeMarks, *stripPaths;
@property(nonatomic) CGFloat digitWidth, stripWidth;
@property(nonatomic) BOOL hasStrip, hasOverview;
@property(nonatomic) NSEdgeInsets barInsets;
@property(nonatomic) BOOL numbers, guides, highlightRow, whitespaces;
@property(nonatomic) NSUInteger tabSize;
@property(nonatomic) BOOL pairs, closerIndent, pasting, pasteFiles;
@property(nonatomic) uint8_t quotes;
@property(nonatomic,copy) NSCharacterSet *wordExtras;
@property(nonatomic,copy) NSDictionary *parts;
@property(nonatomic,strong) NSTrackingArea *tracker;
@property(nonatomic,strong) NSTimer *hoverTimer;
@property(nonatomic) NSRange hoverWord;
@property(nonatomic) NSPoint hoverPoint;
@property(nonatomic) NSEventModifierFlags hoverFlags;
@property(nonatomic) BOOL wantsHover, wantsPress, wantsDefinitions, wantsActions, wantsContext;
@property(nonatomic) NSRange definitionWord, definitionLink;
- (void)endHover;
- (void)detachHost;
@property(nonatomic) BOOL folding;
@property(nonatomic,copy) NSIndexSet *foldStarts,*foldHeaders,*hiddenRows;
- (BOOL)hiddenAt:(NSUInteger)at;
- (BOOL)canFold:(NSUInteger)row;
- (BOOL)clickGutter:(NSPoint)point;
- (void)paintGutter;
@property(nonatomic,copy) NSString *placeholder;
@property(nonatomic,copy) NSDictionary *baseAttributes;
@property(nonatomic,copy) NSArray *reportedSelection, *caretRanges;
- (NSArray *)editorRanges;
- (void)publishNativeSelection;
@property(nonatomic) BOOL applying, composing, restoreCompositionFont, readOnly, wrapLines;
@property(nonatomic) NSUInteger transactions, changes, oldLength;
@property(nonatomic) NSRange changed;
@property(nonatomic) BOOL needsMetrics, observeMetrics, richGeometry;
@property(nonatomic) int64_t pastEnd, surrounding;
@property(nonatomic) NSRect lastViewport;
@property(nonatomic) NSSize lastContent;
@property(nonatomic) CGFloat naturalHeight, lastNatural;
@property(nonatomic,copy) NSArray *blockRows, *blockBoxes;
@property(nonatomic,copy) NSDictionary *blockGaps;
@property(nonatomic,strong) NSMutableArray *queries;
@property(nonatomic,strong) NshCompletionList *suggestions;
@property(nonatomic,copy) NSString *ghost;
@property(nonatomic,copy) NSArray *annotations, *revealedSelections;
@property(nonatomic) BOOL annotationEdited, paintOverrides, baseOverride, scaledRows;
@property(nonatomic) NSInteger annotationDelta;
@property(nonatomic) NSRange annotationChange;
@property(nonatomic) NSUInteger refreshedRuns;
@property(nonatomic) BOOL editingLabels, hasBadges, syntaxDark;
@property(nonatomic,copy) NSString *syntaxLanguage;
@property(nonatomic,strong) NshSyntaxSession *syntax;
- (NSRect)caretRect:(NSUInteger)index;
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

// Draw rows in the existing surface. No child panel, event tracking loop,
// or responder change (including while accepting by mouse).
@interface NshCompletionList : NSView
@property(nonatomic,weak) NshEditor *editor;
@property(nonatomic,copy) NSDictionary *model;
@property(nonatomic) CGFloat rowHeight;
@end

@implementation NshCompletionList
- (BOOL)isFlipped { return YES; }
- (BOOL)chooseRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)[self.model[@"rows"] count] || self.hidden || !self.superview) return NO;
    [self.editor send:@{@"key":@"click",@"revision":self.model[@"revision"],@"index":@(row)}];
    return YES;
}
- (void)mouseDown:(NSEvent *)event {
    [self chooseRow:floor(([self convertPoint:event.locationInWindow fromView:nil].y-3)/self.rowHeight)];
}
- (void)scrollWheel:(NSEvent *)event {
    if (event.scrollingDeltaY) [self.editor send:@{@"key":event.scrollingDeltaY > 0 ? @"up" : @"down"}];
}
- (void)drawRect:(NSRect)dirty {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,.5,.5) xRadius:6 yRadius:6];
    [NSColor.controlBackgroundColor setFill];
    [path fill];
    [NSColor.separatorColor setStroke];
    [path stroke];
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSArray *rows = self.model[@"rows"];
    CGFloat w = self.bounds.size.width, y = 3, h = self.rowHeight;
    for (NSUInteger i = 0; i < rows.count; i++, y+=h) {
        NSArray *row = rows[i];
        BOOL active = i == [self.model[@"index"] unsignedIntegerValue];
        if (active) {
            [NSColor.selectedContentBackgroundColor setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(3,y,w-6,h) xRadius:4 yRadius:4] fill];
        }
        NSDictionary *attrs = @{NSFontAttributeName:[NSFont systemFontOfSize:13],
            NSForegroundColorAttributeName:active ? NSColor.alternateSelectedControlTextColor : NSColor.labelColor,
            NSParagraphStyleAttributeName:style};
        NSDictionary *muted = @{NSFontAttributeName:[NSFont systemFontOfSize:11],
            NSForegroundColorAttributeName:active ? NSColor.alternateSelectedControlTextColor : NSColor.secondaryLabelColor,
            NSParagraphStyleAttributeName:style};
        CGFloat x = 10, detail = [row[2] length] ? MIN(w/3,ceil([row[2] sizeWithAttributes:muted].width)+6) : 0;
        if ([row[1] length] && w >= 200) {
            [row[1] drawInRect:NSMakeRect(x,y+4,60,h-4) withAttributes:muted];
            x += 64;
        }
        [row[0] drawInRect:NSMakeRect(x,y+3,MAX(0,w-x-detail-10),h-3) withAttributes:attrs];
        if (detail) [row[2] drawInRect:NSMakeRect(w-detail-6,y+4,detail,h-4) withAttributes:muted];
    }
    if ([self.model[@"documentation"] length])
        [self.model[@"documentation"] drawInRect:NSMakeRect(10,y+4,w-20,h-4)
            withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:11],NSParagraphStyleAttributeName:style,
                             NSForegroundColorAttributeName:NSColor.secondaryLabelColor}];
}
@end

@interface NshGutter : NSView
@property(nonatomic,weak) NshEditor *editor;
@end
@implementation NshGutter
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty { [self.editor paintGutter]; }
- (void)mouseDown:(NSEvent *)event {
    [self.editor clickGutter:[self convertPoint:event.locationInWindow fromView:nil]];
}
- (void)scrollWheel:(NSEvent *)event { [self.editor.enclosingScrollView scrollWheel:event]; }
@end

@interface NshOverview : NSView
@property(nonatomic,copy) NSArray *paths;
@property(nonatomic,strong) NSColor *background;
@end
static void editor_fill_paths(NSArray *paths) {
    for (NSArray *entry in paths) {
        [entry[0] setFill];
        [(NSBezierPath *)entry[1] fill];
    }
}
@implementation NshOverview
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirty {
    if (self.background) { [self.background setFill]; NSRectFill(dirty); }
    editor_fill_paths(self.paths);
}
@end

#include "editor_layout.inc"

@implementation NshEditor
- (void)detachHost {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self.hoverTimer invalidate];
    self.hoverTimer = nil;
    self.delegate = nil;
    self.textStorage.delegate = nil;
    NshMacSurface *s = self.host.surfacePtr;
    if (s) [s->dirtyEditors removeObject:self];
    self.host = nil;
}
#include "editor_annotations.inc"
#include "editor_lines.inc"
#include "editor_marks.inc"
#include "editor_blocks.inc"
#include "editor_folds.inc"
#include "editor_pointer.inc"
#include "editor_pairs.inc"
- (BOOL)syntaxSuspended { return self.composing || self.transactions || self.hasMarkedText; }
- (void)configureSyntax:(NSDictionary *)spec {
    BOOL dark = [spec[@"dark"] boolValue];
    NSString *language = spec[@"language"];
    if (![language isKindOfClass:NSString.class]) language = @"";
    if (![language isEqual:self.syntaxLanguage]) {
        self.syntaxLanguage = language;
        self.syntax = language.length ? [[NshSyntaxSession alloc] initWithLanguage:language] : nil;
        [self.layoutManager removeTemporaryAttribute:@"NshSyntax" forCharacterRange:NSMakeRange(0,self.string.length)];
        [self updatePaintDelegate];
        if (self.syntax) [self invalidateEditor];
    }
    if (dark != self.syntaxDark) {
        self.syntaxDark = dark;
        for (NSDictionary *run in self.annotations) {
            if (run[@"token"]) {
                [self applyAnnotations:self.annotations];
                break;
            }
        }
    }
    [self setNeedsDisplay:YES];
}
// Resolve the palette at paint time. A theme change needs no reparse.
// Keep the app's explicit decorations, search matches and IME marks.
- (NSDictionary *)layoutManager:(NSLayoutManager *)manager shouldUseTemporaryAttributes:(NSDictionary *)attrs
             forDrawingToScreen:(BOOL)screen atCharacterIndex:(NSUInteger)at effectiveRange:(NSRangePointer)range {
    NSDictionary *resolved = syntax_attributes(self,attrs,at,range);
    NSDictionary *paint = attrs[@"NshPaint"];
    if ((!paint && !self.baseOverride) || at >= self.string.length) return resolved;
    NSRange span;
    NSDictionary *base = [self.textStorage attributesAtIndex:at effectiveRange:&span];
    if (range) *range = NSIntersectionRange(*range,span);
    NSColor *fg = nil, *bg = nil;
    if (base[@"NshAnnotated"]) {
        fg = paint[NSForegroundColorAttributeName];
        bg = paint[NSBackgroundColorAttributeName];
    }
    if (!fg && self.baseOverride && !base[@"NshInk"] && !base[@"NshBadge"])
        fg = self.baseAttributes[NSForegroundColorAttributeName];
    if (!fg && !bg) return resolved;
    NSMutableDictionary *result = [resolved mutableCopy];
    if (fg && !result[NSForegroundColorAttributeName]) result[NSForegroundColorAttributeName] = fg;
    if (bg && !result[NSBackgroundColorAttributeName]) result[NSBackgroundColorAttributeName] = bg;
    return result;
}

- (void)clearSuggestions {
    [self.suggestions removeFromSuperview];
    self.suggestions = nil;
    if (self.ghost.length) [self setNeedsDisplay:YES];
    self.ghost = nil;
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (!window) { [self clearSuggestions]; [self endHover]; }
    [super viewWillMoveToWindow:window];
}
- (void)positionSuggestions {
    NshCompletionList *list = self.suggestions;
    NSView *root = key_root(self.host.surfacePtr,self.window);
    if (!list || !root || !self.host) return;
    NSRect local = [self caretRect:MIN(self.selectedRange.location,self.string.length)];
    NSRect caret = [self convertRect:local toView:root];
    CGFloat below = NSMaxY(root.bounds)-NSMaxY(caret)-4, above = NSMinY(caret)-4;
    CGFloat width = MIN(348,root.bounds.size.width-8);
    CGFloat height = 6+list.rowHeight*([list.model[@"rows"] count]+([list.model[@"documentation"] length] ? 1 : 0));
    list.hidden = self.isHiddenOrHasHiddenAncestor || !NSIntersectsRect(NSInsetRect(local,-1,0),self.interactionRect)
        || width < 40 || MAX(above,below) < list.rowHeight;
    if (list.hidden) return;
    BOOL down = height <= below || below >= above;
    CGFloat room = down ? below : above;
    CGFloat visible = MIN(root.bounds.size.height-4,MIN(room,height));
    CGFloat y = down ? NSMaxY(caret)+2 : NSMinY(caret)-visible-2;
    y=MAX(2,MIN(y,NSMaxY(root.bounds)-visible-2));
    CGFloat offset = 0;
    // In small windows keep the selected row visible even when the list is clipped.
    if (height > visible) {
        CGFloat active = 3+[list.model[@"index"] unsignedIntegerValue]*list.rowHeight;
        offset = MIN(height-visible,MAX(0,active+list.rowHeight-visible));
    }
    list.frame = NSMakeRect(MAX(4,MIN(caret.origin.x,root.bounds.size.width-width-4)),y,width,visible);
    list.clipsToBounds = YES;
    [list setBoundsOrigin:NSMakePoint(0,offset)];
    if (list.superview != root) [root addSubview:list];
    [list setNeedsDisplay:YES];
}
- (BOOL)completionKey:(NSString *)key {
    if (self.hasMarkedText || !self.editable) return NO;
    if (self.suggestions && !self.suggestions.hidden) {
        if (![@[@"up",@"down",@"pageUp",@"pageDown",@"enter",@"tab",@"escape"] containsObject:key]) return NO;
    } else if (!self.ghost.length || (![key isEqual:@"tab"] && ![key isEqual:@"escape"])) return NO;
    [self send:@{@"key":key}];
    return YES;
}
// Let the completion menu consume Enter/Tab first. Commands use the
// buffer's selection offsets and share its undo transaction with ref.run.
- (BOOL)editingKey:(NSString *)key {
    if (!self.editable || self.composing || self.hasMarkedText) return NO;
    if ([self completionKey:key]) return YES;
    if ([key isEqual:@"undo"] || [key isEqual:@"redo"]) {
        [self send:@{@"command":key}];
        return YES;
    }
    if ([key isEqual:@"backspace"]) {
        [self deleteBackward:nil];
        return YES;
    }
    NSString *command = nil;
    if ([key isEqual:@"enter"]) command = @"newline";
    else if ([key isEqual:@"tab"]) command = @"indent";
    else if ([key isEqual:@"shiftTab"]) command = @"outdent";
    if (!command) return NO;
    [self send:@{@"command":command}];
    return YES;
}
- (void)insertNewline:(id)sender {
    if (![self editingKey:@"enter"]) [super insertNewline:sender];
}
- (void)insertTab:(id)sender {
    if (![self editingKey:@"tab"]) [super insertTab:sender];
}
- (void)insertBacktab:(id)sender {
    if (![self editingKey:@"shiftTab"]) [super insertBacktab:sender];
}
- (BOOL)completionEvent:(NSEvent *)event {
    if ((!self.suggestions && !self.ghost.length) || event.modifierFlags &
        (NSEventModifierFlagShift|NSEventModifierFlagCommand|NSEventModifierFlagControl|NSEventModifierFlagOption)) return NO;
    switch (event.keyCode) {
        case 125: return [self completionKey:@"down"];
        case 126: return [self completionKey:@"up"];
        case 116: return [self completionKey:@"pageUp"];
        case 121: return [self completionKey:@"pageDown"];
        case 36: case 76: return [self completionKey:@"enter"];
        case 48: return [self completionKey:@"tab"];
        case 53: return [self completionKey:@"escape"];
        default: return NO;
    }
}
- (void)keyDown:(NSEvent *)event {
    if (self.wantsDefinitions && event.keyCode == 111 && !self.hasMarkedText) {
        [self send:@{@"command":@"goToDefinition"}];
        return;
    }
    if (self.richGeometry && self.readOnly && !self.host.disabled &&
        !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) &&
        event.characters.length && [event.characters characterAtIndex:0] >= 32 &&
        [event.characters characterAtIndex:0] < 0xf700) {
        [self interpretKeyEvents:@[event]];
        return;
    }
    if (![self completionEvent:event]) [super keyDown:event];
}

- (void)send:(NSDictionary *)event {
    NshHostView *host = self.host;
    NshMacSurface *s = host.surfacePtr;
    if (!s || !s->on_input || self.applying) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (json) s->on_input(s->userdata,host.nodeId,json.bytes,json.length,0);
}
- (NSArray *)selectionOffsets {
    NSMutableArray *ranges = [NSMutableArray array];
    for (NSValue *v in self.editorRanges) {
        NSRange r = v.rangeValue;
        if (r.location != NSNotFound) [ranges addObject:@[@(r.location),@(NSMaxRange(r))]];
    }
    return ranges;
}
- (void)textStorage:(NSTextStorage *)storage didProcessEditing:(NSTextStorageEditActions)mask
              range:(NSRange)range changeInLength:(NSInteger)delta {
    if (!(mask & NSTextStorageEditedCharacters)) return;
    [self endHover];
    // Coordinate arrays from the previous document are stale until
    // this transaction installs its post-edit selections.
    self.caretRanges = nil;
    [self recordAnnotationChange:range delta:delta];
    [self indexRange:range removed:range.length-delta];
    [self.syntax edit:range delta:delta];
    if (self.applying) return;
    if (self.changes++ == 0) {
        self.changed = range;
        self.oldLength = storage.length - delta;
    } else {
        // Compose overlapping or disjoint replacements in post-edit
        // coordinates. Only the gap between touched spans travels with them.
        NSUInteger start = MIN(self.changed.location,range.location);
        NSInteger previousEnd = (NSInteger)NSMaxRange(self.changed)+delta;
        NSUInteger end = MAX((NSInteger)NSMaxRange(range),previousEnd);
        self.changed = NSMakeRange(start,end-start);
    }
}
- (void)flushEdit {
    if (self.applying || self.composing || self.transactions || self.hasMarkedText || !self.changes) return;
    NSUInteger length = self.string.length;
    NSRange range = self.changed;
    // A compound replacement or an IME may touch several disjoint ranges.
    // Send one consistent state and one undo transaction for the whole edit.
    if (NSMaxRange(range) > length) range = NSMakeRange(0,length);
    NSUInteger end = self.oldLength - (length - NSMaxRange(range));
    self.changes = 0;
    if (self.restoreCompositionFont) {
        // A marked glyph may have selected a fallback face. Committed
        // text must resolve its own font, even after a no-op composition.
        self.restoreCompositionFont = NO;
        if (range.length) [self.textStorage addAttribute:NSFontAttributeName
            value:self.baseAttributes[NSFontAttributeName] range:range];
        self.typingAttributes = self.baseAttributes;
    }
    [self revealLabels];
    [self invalidateEditor];
    self.reportedSelection = [self selectionOffsets];
    if (self.window.firstResponder == self && self.reportedSelection.count)
        [self apply:@{@"reveal":self.reportedSelection.lastObject[1]}];
    [self send:@{@"edit":@[@(range.location),@(end),[self.string substringWithRange:range]],
                 @"pasting":@(self.pasting),@"selection":self.reportedSelection}];
    [self setNeedsDisplay:YES];
}
- (void)textDidChange:(NSNotification *)note { [self flushEdit]; }
- (void)textViewDidChangeSelection:(NSNotification *)note {
    [self.gutter setNeedsDisplay:YES];
    if (self.highlightRow) [self setNeedsDisplay:YES];
    if (self.applying || self.composing || self.transactions || self.changes || self.hasMarkedText) return;
    self.caretRanges = nil;
    [self publishNativeSelection];
}
- (void)publishNativeSelection {
    NSArray *ranges = [self selectionOffsets];
    if ([ranges isEqual:self.reportedSelection]) return;
    [self revealLabels];
    self.reportedSelection = ranges;
    if (self.window.firstResponder == self && !NSEvent.pressedMouseButtons && ranges.count)
        [self apply:@{@"reveal":ranges.lastObject[1]}];
    [self send:@{@"selection":ranges}];
}
- (void)setMarkedText:(id)value selectedRange:(NSRange)selected replacementRange:(NSRange)range {
    if (!self.editable) return;
    if (!self.composing) {
        [self clearSuggestions];
        if (self.richGeometry) [self send:@{@"composing":@YES}];
        [self send:@{@"key":@"escape"}];
    }
    self.caretRanges = nil;
    self.restoreCompositionFont = YES;
    self.composing = YES;
    self.transactions++;
    [super setMarkedText:value selectedRange:selected replacementRange:range];
    self.transactions--;
    self.composing = self.hasMarkedText;
    [self flushEdit];
    if (self.richGeometry && !self.composing) [self send:@{@"composing":@NO}];
}
- (void)unmarkText {
    self.transactions++;
    [super unmarkText];
    self.transactions--;
    if (self.transactions) return;
    BOOL ended = self.composing;
    self.composing = NO;
    [self flushEdit];
    if (self.richGeometry && ended) [self send:@{@"composing":@NO}];
}
- (void)insertText:(id)value replacementRange:(NSRange)range {
    NSString *str = [value isKindOfClass:NSAttributedString.class] ? [value string] : value;
    if (!self.editable) {
        if (str.length && self.richGeometry && !self.host.disabled) [self send:@{@"readonlyInput":@YES}];
        return;
    }
    if ([str containsString:@"\r"]) str = [[str stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                                             stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    if (!self.composing && !self.hasMarkedText && range.location == NSNotFound) {
        BOOL pair = !self.pasting && str.length == 1 && [@"()[]{}'\"`" containsString:str];
        if ((pair || self.caretRanges) && [self editTyping:str literal:!pair]) return;
    }
    self.caretRanges = nil;
    self.transactions++;
    [super insertText:str replacementRange:range];
    self.transactions--;
    BOOL ended = self.composing && !self.hasMarkedText;
    self.composing = self.hasMarkedText;
    [self flushEdit];
    if (self.richGeometry && ended) [self send:@{@"composing":@NO}];
}
- (BOOL)becomeFirstResponder {
    if (![super becomeFirstResponder]) return NO;
    self.editingLabels = YES;
    [self revealLabels];
    NshMacSurface *s = self.host.surfacePtr;
    if (s && s->on_focus) s->on_focus(s->userdata,self.host.nodeId,1);
    return YES;
}
- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    self.editingLabels = NO;
    [self revealLabels];
    [self clearSuggestions];
    [self send:@{@"key":@"escape"}];
    NshMacSurface *s = self.host.surfacePtr;
    if (s && s->on_focus) s->on_focus(s->userdata,self.host.nodeId,0);
    return YES;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.editable && self.window.firstResponder == self && !self.hasMarkedText &&
        (event.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagOption|NSEventModifierFlagControl)) == NSEventModifierFlagCommand) {
        BOOL shift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
        NSString *command = nil;
        if (event.keyCode == 36 || event.keyCode == 76) command = shift ? @"newlineAbove" : @"newlineBelow";
        else if (!shift && [event.charactersIgnoringModifiers isEqual:@"["]) command = @"outdent";
        else if (!shift && [event.charactersIgnoringModifiers isEqual:@"]"]) command = @"indent";
        if (command) {
            [self send:@{@"command":command}];
            return YES;
        }
    }
    if (self.wantsActions && self.window.firstResponder == self && !self.hasMarkedText &&
        (event.modifierFlags & NSEventModifierFlagCommand) && [event.charactersIgnoringModifiers isEqual:@"."]) {
        [self send:@{@"command":@"showCodeActions"}];
        return YES;
    }
    if (self.window.firstResponder == self && (event.modifierFlags & NSEventModifierFlagCommand) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"z"] && !self.hasMarkedText) {
        [self send:@{@"command":event.modifierFlags & NSEventModifierFlagShift ? @"redo" : @"undo"}];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
// Keep AppKit's blink timer and IME insertion point. Code editor carets
// use the same two-point geometry for every selection.
- (BOOL)nativeCaret { return self.richGeometry || self.hasMarkedText; }
- (NSColor *)caretInk {
    return editor_color(self.parts[@"caret"][@"backgroundColor"]) ?: self.insertionPointColor;
}
- (NSRect)editorCaret:(NSRect)r {
    r.origin.x=MAX(0,r.origin.x-1);
    r.size.width=2;
    return r;
}
- (void)drawInsertionPointInRect:(NSRect)rect color:(NSColor *)color turnedOn:(BOOL)on {
    if (!self.nativeCaret) {
        rect=[self editorCaret:rect];
        if (on) color=self.caretInk;
    }
    [super drawInsertionPointInRect:rect color:color turnedOn:on];
}
- (void)drawRect:(NSRect)dirty {
    [self drawRowBackgrounds:dirty];
    [self drawDefinition];
    [super drawRect:dirty];
    if (self.whitespaces) [self drawWhitespaces:dirty];
    [self drawBadges:dirty];
    if (self.caretRanges && self.window.firstResponder == self) {
        [self.caretInk setFill];
        for (NSValue *v in self.caretRanges) {
            NSRange r = v.rangeValue;
            if (r.length || NSEqualRanges(r,self.selectedRange) || r.location > self.string.length) continue;
            NSRect caret = [self editorCaret:[self caretRect:r.location]];
            if (NSIntersectsRect(dirty,caret)) NSRectFill(caret);
        }
    }
    [self drawFoldPlaceholders:dirty];
    if (self.ghost.length && !self.hasMarkedText) {
        NSMutableDictionary *attrs = [self.baseAttributes mutableCopy];
        attrs[NSForegroundColorAttributeName] = NSColor.placeholderTextColor;
        [self.ghost drawAtPoint:[self caretRect:MIN(self.selectedRange.location,self.string.length)].origin withAttributes:attrs];
    } else if (!self.string.length && self.placeholder.length) {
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
    // An edit can move every following character offset at identical bounds.
    if (self.richGeometry || self.blockRows.count) self.lastViewport = NSZeroRect;
}
- (void)layoutEditor {
    [self updateGutter];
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
    if (!self.host.surfacePtr) return;
    [self syncGutter];
    [self endHover];
    [self.gutter setNeedsDisplay:YES];
    if (!self.needsMetrics && !self.applying) {
        [self positionSuggestions];
        [self.syntax update:self];
        [self reportMetrics];
    }
}
- (void)reportMetrics {
    if (!self.host.surfacePtr || !self.observeMetrics) return;
    NSClipView *clip = self.enclosingScrollView.contentView;
    NSPoint p = clip.bounds.origin;
    NSSize size = clip.bounds.size, content = self.frame.size;
    if (size.width <= 0 || size.height <= 0) return;
    if (NSEqualRects(self.lastViewport,clip.bounds) && NSEqualSizes(content,self.lastContent) &&
        self.lastNatural == self.naturalHeight) return;
    self.lastViewport = clip.bounds;
    self.lastContent = content;
    self.lastNatural = self.naturalHeight;
    // A short document can be smaller than its clip view. Its frame
    // stays large enough for clicks below the last row.
    CGFloat beyond = nsh_editor_past_end(self.pastEnd,size.height,self.defaultParagraphStyle.minimumLineHeight);
    content.height = self.naturalHeight+2*self.textContainerInset.height+beyond;
    NSArray *metrics = @[@(p.x),@(p.y),@(size.width+self.gutter.frame.size.width),@(size.height),
                         @(content.width+self.gutter.frame.size.width),@(content.height),@(self.naturalHeight)];
    if (self.blockRows) {
        [self send:@{@"metrics":metrics,@"blocks":[self blocksIn:clip.bounds],@"gutter":@(self.gutter.frame.size.width)}];
        return;
    }
    if (!self.richGeometry) { [self send:@{@"metrics":metrics}]; return; }
    // Keep synchronous rich document hit testing on the JS thread. Send
    // only glyph positions in the visible fragments, in content points.
    NSMutableArray *rows = [NSMutableArray array];
    NSLayoutManager *lm = self.layoutManager;
    NSPoint origin = self.textContainerOrigin;
    NSRect area = NSOffsetRect(clip.bounds,-origin.x,-origin.y);
    NSRange glyphs = [lm glyphRangeForBoundingRect:area inTextContainer:self.textContainer];
    if (glyphs.length) [lm enumerateLineFragmentsForGlyphRange:glyphs
        usingBlock:^(NSRect line,NSRect used,NSTextContainer *container,NSRange range,BOOL *stop) {
            if (!range.length || !NSIntersectsRect(line,area)) return;
            NSMutableArray *row = [@[@(NSMinY(line)+origin.y),@(NSMaxY(line)+origin.y),
                                     @([lm characterIndexForGlyphAtIndex:range.location])] mutableCopy];
            for (NSUInteger i=range.location; i<NSMaxRange(range); ++i) {
                [row addObject:@([lm locationForGlyphAtIndex:i].x+origin.x)];
                [row addObject:@([lm characterIndexForGlyphAtIndex:i])];
            }
            if (NSMaxRange(range) == lm.numberOfGlyphs && ![self.string hasSuffix:@"\n"]) {
                [row addObject:@(NSMaxX(used)+origin.x)];
                [row addObject:@(self.string.length)];
            }
            [rows addObject:row];
        }];
    NSPoint page = [self convertPoint:NSZeroPoint toView:self.host.surfacePtr->root_view];
    [self send:@{@"metrics":metrics,@"fragments":rows,@"page":@[@(page.x),@(page.y)]}];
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
    if (!self.host.surfacePtr) return @{};
    NSPoint p = [self convertPoint:rect.origin toView:self.host];
    NSPoint page = [self convertPoint:rect.origin toView:self.host.surfacePtr->root_view];
    NSDictionary *size = @{@"width":@(rect.size.width),@"height":@(rect.size.height)};
    return @{@"bounds":@{@"origin":@{@"x":@(p.x),@"y":@(p.y)},@"size":size},
             @"pageBounds":@{@"origin":@{@"x":@(page.x),@"y":@(page.y)},@"size":size}};
}
// A numeric scrollBeyondLastLine can move the viewport entirely beyond
// the source. NSH still returns the final displayed row in that case.
- (NSArray *)lastVisibleRow {
    NSUInteger end = self.string.length;
    if ([self hiddenAt:end]) end = nsh_lines_start(self.lines,[self.foldHeaders indexLessThanIndex:nsh_lines_count(self.lines)-1]+1)-1;
    else if (!end || [self.string hasSuffix:@"\n"]) return @[@(end),@(end)];
    NSLayoutManager *manager = self.layoutManager;
    NSUInteger glyph = [manager glyphIndexForCharacterAtIndex:MIN(end,self.string.length-1)];
    NSRange row;
    [manager lineFragmentRectForGlyphAtIndex:glyph effectiveRange:&row];
    return @[@([manager characterIndexForGlyphAtIndex:row.location]),@(end)];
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
        if (!glyphs.length) return [self lastVisibleRow];
        __block NSUInteger start = NSNotFound, end = 0;
        [manager enumerateLineFragmentsForGlyphRange:glyphs
            usingBlock:^(NSRect line,NSRect used,NSTextContainer *container,NSRange row,BOOL *stop) {
                if (!row.length || !NSIntersectsRect(line,visible)) return;
                if (start == NSNotFound) start = row.location;
                end = NSMaxRange(row);
            }];
        if (start == NSNotFound) return [self lastVisibleRow];
        NSRange range = [manager characterRangeForGlyphRange:NSMakeRange(start,end-start) actualGlyphRange:NULL];
        NSUInteger last = NSMaxRange(range);
        if (NSIntersectsRect(manager.extraLineFragmentRect,visible) && ![self hiddenAt:self.string.length])
            last = self.string.length;
        else if (last > range.location && [self.string characterAtIndex:last-1] == '\n') last--;
        return @[@(range.location),@(last)];
    }
    NSRange r = editor_range(cmd[@"range"],self.string.length);
    if (r.location == NSNotFound) return @[];
    if (!r.length && [self hiddenAt:r.location]) return @[];
    if (!r.length) return @[[self box:[self caretRect:r.location]]];
    NSRange glyphs = [manager glyphRangeForCharacterRange:r actualCharacterRange:NULL];
    NSMutableArray *boxes = [NSMutableArray array];
    for (NSUInteger i = glyphs.location; i < NSMaxRange(glyphs); ) {
        NSRange row;
        [manager lineFragmentRectForGlyphAtIndex:i effectiveRange:&row];
        NSRange part = NSIntersectionRange(row,glyphs);
        if (!part.length) break;
        if ([self hiddenAt:[manager characterIndexForGlyphAtIndex:i]]) {
            i = NSMaxRange(part);
            continue;
        }
        i = NSMaxRange(part);
        // TextKit extends selected newlines to the container edge, which
        // is effectively infinite without wrap. NSH rangeBounds describes
        // the text itself and omits rows containing only the separator.
        NSUInteger last = [manager characterIndexForGlyphAtIndex:i-1];
        if (last < self.string.length && [self.string characterAtIndex:last] == '\n') part.length--;
        if (!part.length) continue;
        NSRect rect = [manager boundingRectForGlyphRange:part inTextContainer:self.textContainer];
        if (rect.size.width > 0)
            [boxes addObject:[self box:NSOffsetRect(rect,self.textContainerOrigin.x,self.textContainerOrigin.y)]];
    }
    return boxes;
}
- (void)finishLayout {
    if (!self.host) return;
    NSScrollView *scroll = self.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    if (self.needsMetrics && self.host.bounds.size.width > [self gutterWidth] &&
        self.gutter.frame.size.width != [self gutterWidth]) [self layoutEditor];
    if (self.needsMetrics && clip.bounds.size.width > 0) {
        NSLayoutManager *manager = self.layoutManager;
        [manager ensureLayoutForTextContainer:self.textContainer];
        NSRect used = [manager usedRectForTextContainer:self.textContainer];
        if ([self hiddenAt:self.string.length]) {
            // usedRect includes TextKit's extra caret row even when the
            // final newline is inside a fold. Stop at the header instead.
            NSUInteger end = nsh_lines_start(self.lines,[self.foldHeaders indexLessThanIndex:nsh_lines_count(self.lines)-1]+1)-1;
            self.naturalHeight = ceil(NSMaxY([self caretRect:end])-self.textContainerOrigin.y);
        } else self.naturalHeight = ceil(MAX(NSMaxY(used),NSMaxY(manager.extraLineFragmentRect)));
        if (self.blockRows) self.naturalHeight=[self layoutBlocks:self.naturalHeight];
        NSSize area = clip.bounds.size;
        CGFloat width = self.wrapLines ? area.width : MAX(area.width,ceil(NSMaxX(used))+2*self.textContainerInset.width);
        CGFloat beyond = nsh_editor_past_end(self.pastEnd,area.height,self.defaultParagraphStyle.minimumLineHeight);
        [self setFrameSize:NSMakeSize(width,MAX(area.height,self.naturalHeight+2*self.textContainerInset.height+beyond))];
        if (!NSEqualPoints(self.frame.origin,NSZeroPoint)) [self setFrameOrigin:NSZeroPoint];
        [self.gutter setFrameSize:NSMakeSize(self.gutterClip.frame.size.width,self.frame.size.height)];
        [self syncGutter];
        if (self.edgeMarks.count) [self layoutMarks];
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
            CGFloat line = self.defaultParagraphStyle.minimumLineHeight;
            NshEditorAxis y = {p.y,clip.bounds.size.height,NSMinY(caret),caret.size.height};
            NshEditorAxis x = {p.x,clip.bounds.size.width,NSMinX(caret),0};
            p.y = [cmd[@"start"] boolValue] ? NSMinY(caret) : nsh_editor_reveal_y(y,line,self.surrounding,[cmd[@"center"] boolValue]);
            p.x = self.wrapLines ? 0 : nsh_editor_reveal_x(x,line);
        }
        p.x = MAX(0,MIN(p.x,self.frame.size.width-clip.bounds.size.width));
        p.y = MAX(0,MIN(p.y,self.frame.size.height-clip.bounds.size.height));
        [clip scrollToPoint:p];
        [scroll reflectScrolledClipView:clip];
    }
    [self.queries removeAllObjects];
    self.needsMetrics = NO;
    [self.syntax update:self];
    [self positionSuggestions];
    [self reportMetrics];
}
- (void)configure:(NSDictionary *)spec {
    [self configurePointer:spec];
    self.richGeometry = [spec[@"rich"] boolValue];
    if (self.richGeometry) {
        set_text_corrections(self,[spec[@"autoCorrect"] boolValue]);
        self.host.pasteMaxSize = spec[@"pasteMaxSize"];
        self.pasteFiles = [spec[@"pasteFiles"] boolValue];
    }
    self.observeMetrics = [spec[@"metrics"] boolValue];
    self.readOnly = [spec[@"readOnly"] boolValue];
    self.editable = !self.readOnly && !self.host.disabled;
    self.placeholder = spec[@"placeholder"];
    self.wrapLines = [spec[@"wrap"] boolValue];
    CGFloat size = MAX(1,MIN(512,[spec[@"size"] doubleValue]));
    NSString *family = spec[@"family"];
    NSFont *font = family.length ? [NSFont fontWithName:family size:size] : nil;
    if (!font) font = self.richGeometry ? [NSFont systemFontOfSize:size weight:NSFontWeightRegular] :
        [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.minimumLineHeight = MAX(1,MIN(2048,[spec[@"lineHeight"] doubleValue]));
    para.lineBreakMode = NSLineBreakByWordWrapping;
    self.pairs = [spec[@"pairs"] boolValue];
    self.closerIndent = [spec[@"closerIndent"] boolValue];
    self.quotes = [spec[@"quotes"] unsignedCharValue];
    self.wordExtras = [spec[@"word"] length] ? [NSCharacterSet characterSetWithCharactersInString:spec[@"word"]] : nil;
    self.tabSize = MAX(1,MIN(256,[spec[@"tab"] integerValue]));
    para.tabStops = @[];
    para.defaultTabInterval = [@" " sizeWithAttributes:@{NSFontAttributeName:font}].width*self.tabSize;
    NshEditorTypesetter *typesetter = self.layoutManager.typesetter;
    typesetter.cell = !family.length && font.isFixedPitch ? para.defaultTabInterval/self.tabSize : 0;
    CGFloat natural = [self.layoutManager defaultLineHeightForFont:font];
    typesetter.rowHeight = MAX(natural,para.minimumLineHeight);
    typesetter.baseline = [self.layoutManager defaultBaselineOffsetForFont:font]+typesetter.rowHeight-natural;
    self.folding = [spec[@"folding"] boolValue];
    if (!self.folding && self.hiddenRows.count) [self showFolds:@[]];
    self.digitWidth = [spec[@"digit"] doubleValue];
    self.stripWidth = MAX(0,[spec[@"strip"] doubleValue]);
    NSDictionary *bar=[spec[@"inset"] isKindOfClass:NSDictionary.class] ? spec[@"inset"] : nil;
    self.barInsets=NSEdgeInsetsMake(MAX(0,[bar[@"top"] doubleValue]),MAX(0,[bar[@"left"] doubleValue]),
                                    MAX(0,[bar[@"bottom"] doubleValue]),MAX(0,[bar[@"right"] doubleValue]));
    self.whitespaces = [spec[@"whitespaces"] boolValue];
    self.numbers = [spec[@"numbers"] boolValue];
    self.guides = [spec[@"guides"] boolValue];
    self.highlightRow = [spec[@"highlightRow"] boolValue];
    self.parts = spec[@"parts"];
    [self updateLineIndex:[spec[@"hasBlocks"] boolValue]];
    self.textContainerInset = NSMakeSize([spec[@"padX"] doubleValue],[spec[@"padY"] doubleValue]);
    NSColor *ink = editor_color(spec[@"color"]) ?: NSColor.textColor;
    NSDictionary *old = self.baseAttributes;
    self.baseAttributes = @{NSFontAttributeName:font,NSForegroundColorAttributeName:ink,NSParagraphStyleAttributeName:para};
    if ([font isEqual:old[NSFontAttributeName]] && [para isEqual:old[NSParagraphStyleAttributeName]] &&
        !self.hasBadges && !self.hasMarkedText) {
        if (![ink isEqual:old[NSForegroundColorAttributeName]]) {
            self.baseOverride = YES;
            [self updatePaintDelegate];
            self.insertionPointColor = ink;
            self.typingAttributes = self.baseAttributes;
        }
        [self layoutEditor];
        [self setNeedsDisplay:YES];
        return;
    }
    self.baseOverride = NO;
    [self updatePaintDelegate];
    self.font = font;
    self.textColor = ink;
    self.insertionPointColor = ink;
    self.defaultParagraphStyle = para;
    self.typingAttributes = self.baseAttributes;
    if (!self.hasMarkedText) [self.textStorage setAttributes:self.baseAttributes range:NSMakeRange(0,self.string.length)];
    if (self.annotations.count && !self.hasMarkedText) [self applyAnnotations:self.annotations];
    [self layoutEditor];
    [self setNeedsDisplay:YES];
}
- (void)apply:(NSDictionary *)cmd {
    if (cmd[@"pastEnd"]) {
        int64_t beyond = [cmd[@"pastEnd"] longLongValue];
        if (beyond != self.pastEnd) [self invalidateEditor];
        self.pastEnd = beyond;
        self.surrounding = [cmd[@"surrounding"] longLongValue];
    }
    if (cmd[@"link"]) [self presentLink:cmd[@"link"]];
    if (cmd[@"config"]) [self configure:cmd[@"config"]];
    if (cmd[@"blocks"]) [self setBlocks:cmd[@"blocks"]];
    if (cmd[@"edgeMarks"]) [self setMarks:cmd[@"edgeMarks"]];
    if (cmd[@"foldStarts"]) {
        NSMutableIndexSet *starts = nil;
        if ([cmd[@"foldStarts"] isKindOfClass:NSArray.class]) {
            starts = [NSMutableIndexSet indexSet];
            for (NSNumber *n in cmd[@"foldStarts"]) [starts addIndex:n.unsignedIntegerValue];
        }
        self.foldStarts = starts;
        [self.gutter setNeedsDisplay:YES];
    }
    if (cmd[@"folds"]) [self showFolds:cmd[@"folds"]];
    if (cmd[@"syntax"]) [self configureSyntax:cmd[@"syntax"]];
    if (cmd[@"focus"] && self.host.surfacePtr && !self.host.surfacePtr->offscreen) {
        __weak NshWindowDelegate *owner = self.host.surfacePtr->delegate;
        __weak NshEditor *weak = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            NshEditor *v = weak;
            if (owns_focus(owner.surface) && v.host.surfacePtr == owner.surface && v.window.isKeyWindow && !v.host.disabled && !v.isHiddenOrHasHiddenAncestor)
                [v.window makeFirstResponder:v];
        });
    }
    if (cmd[@"read"] || cmd[@"scroll"] || cmd[@"reveal"]) {
        if (!self.queries) self.queries = [NSMutableArray array];
        [self.queries addObject:cmd];
        NshMacSurface *s = self.host.surfacePtr;
        if (!s) return;
        if (!s->dirtyEditors) s->dirtyEditors = [NSMutableSet set];
        [s->dirtyEditors addObject:self];
        return;
    }
    if (self.hasMarkedText) return;
    if (cmd[@"annotations"]) [self refreshAnnotations:cmd[@"annotations"]];
    if (cmd[@"menu"]) {
        if ([cmd[@"menu"] isKindOfClass:NSDictionary.class]) {
            if (!self.suggestions) self.suggestions = [NshCompletionList new];
            self.suggestions.editor = self;
            self.suggestions.model = cmd[@"menu"];
            self.suggestions.rowHeight = 22;
            [self positionSuggestions];
        } else {
            [self.suggestions removeFromSuperview];
            self.suggestions = nil;
        }
    }
    if (cmd[@"ghost"]) {
        self.ghost = cmd[@"ghost"];
        [self setNeedsDisplay:YES];
    }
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
            [self setEditorRanges:ranges];
            [self revealLabels];
            self.reportedSelection = [self selectionOffsets];
            // NSTextView normalizes a reversed range. Reveal the original
            // primary head after this batch's size and fold changes settle.
            NSArray *primary = [cmd[@"selection"] lastObject];
            if (self.window && primary.count == 2 && ![cmd[@"preserveScroll"] boolValue])
                [self apply:@{@"reveal":primary[1]}];
        }
    }
}
@end

// AppKit can restore the system scroller preference during a run-loop
// turn. NSH draws scrollbars over the text and never reserves a column.
@interface NshEditorScroll : NSScrollView
@end
@implementation NshEditorScroll
- (void)setScrollerStyle:(NSScrollerStyle)style { [super setScrollerStyle:NSScrollerStyleOverlay]; }
@end

static void create_editor(NshHostView *host) {
    NSScrollView *scroll = [[NshEditorScroll alloc] initWithFrame:NSMakeRect(0,0,1,1)];
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    scroll.automaticallyAdjustsContentInsets = NO;
    scroll.contentInsets = NSEdgeInsetsMake(0,0,0,0);
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NshEditor *editor = [[NshEditor alloc] initWithFrame:scroll.bounds];
    NshEditorTypesetter *typesetter = [NshEditorTypesetter new];
    typesetter.editor = editor;
    editor.layoutManager.typesetter = typesetter;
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
    if (!editor) {
        // Rich text and its grammar can arrive in either order in a mount.
        NshHostView *host = s->views[@(id)];
        if (!value && host) {
            NSDictionary *spec = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil];
            if (host.textField && [spec isKindOfClass:NSDictionary.class]) {
                if ([spec[@"pasteMaxSize"] isKindOfClass:NSNumber.class]) host.pasteMaxSize = spec[@"pasteMaxSize"];
                if ([spec[@"insertText"] isKindOfClass:NSString.class]) insert_input_text(host,spec[@"insertText"]);
            }
            if (host.textField && [spec isKindOfClass:NSDictionary.class] && [spec[@"commitComposition"] boolValue])
                commit_input_composition(host);
            if (host.textField && !s->offscreen && [spec isKindOfClass:NSDictionary.class] &&
                [spec[@"inputSelection"] isKindOfClass:NSArray.class] && [spec[@"inputSelection"] count] == 2) {
                // Queue behind focus and value changes in the same mount.
                __weak NshWindowDelegate *windowOwner = s->delegate;
                __weak NshHostView *target = host;
                __weak NSTextField *original = host.textField;
                NSArray *pair = spec[@"inputSelection"];
                dispatch_async(dispatch_get_main_queue(), ^{
                    NshHostView *owner = target;
                    NSTextField *field = original;
                    if (!windowOwner.surface || owner.surfacePtr != windowOwner.surface || !field || owner.textField != field) return;
                    NSTextView *editor = owner.inputArea ?: (NSTextView *)field.currentEditor;
                    if (!field.window.isKeyWindow || !field.enabled || !editor || editor.hasMarkedText) return;
                    NSString *text = editor.string;
                    NSUInteger ends[2];
                    for (int i=0; i<2; i++) {
                        NSUInteger at = MIN((NSUInteger)MAX(0,[pair[i] integerValue]),text.length);
                        if (at && at < text.length && CFStringIsSurrogateLowCharacter([text characterAtIndex:at])) --at;
                        ends[i] = at;
                    }
                    NSUInteger start = MIN(ends[0],ends[1]);
                    editor.selectedRange = NSMakeRange(start,MAX(ends[0],ends[1])-start);
                });
            }
            if ([spec isKindOfClass:NSDictionary.class] && [spec[@"codeSyntax"] isKindOfClass:NSDictionary.class]) {
                NSDictionary *syntax = spec[@"codeSyntax"];
                if (![syntax[@"language"] isKindOfClass:NSString.class]) return;
                host.codeSyntax = [syntax[@"language"] length] ? syntax : nil;
                [host.richView queueSyntax];
            }
        }
        return;
    }
    editor.applying = YES;
    if (value) {
        NSString *text = [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
        if (text && ![text isEqualToString:editor.string]) {
            if (editor.hasMarkedText) [editor unmarkText];
            editor.changes = 0;
            editor.restoreCompositionFont = NO;
            [editor invalidateEditor];
            [editor.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text attributes:editor.baseAttributes]];
            editor.typingAttributes = editor.baseAttributes;
            // NSTextStorage moves a caret to the end of inserted text.
            // Match the initial JS selection before publishing the ref.
            editor.caretRanges = nil;
            editor.selectedRange = NSMakeRange(0,0);
            if (editor.annotations.count) [editor applyAnnotations:editor.annotations];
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
    flush_input_layouts(s);
    [s->selection refresh];
    if (s->dirtyCode.count) {
        NSSet *code = s->dirtyCode;
        s->dirtyCode = nil;
        for (NshRichView *v in code) [v finishSyntax];
    }
    if (!s->dirtyEditors.count) return;
    NSSet *dirty = s->dirtyEditors;
    s->dirtyEditors = nil;
    for (NshEditor *v in dirty) [v finishLayout];
}

static BOOL editor_check_span(NSTextView<NshSyntaxClient> *v, NSDictionary *spec) {
    if (![spec[@"at"] isKindOfClass:NSNumber.class] || spec.count < 2) return NO;
    NSUInteger at = [spec[@"at"] unsignedIntegerValue];
    if (at >= v.string.length) return NO;
    NSMutableDictionary *attrs = [[v.textStorage attributesAtIndex:at effectiveRange:NULL] mutableCopy];
    NSDictionary *temp = [v.layoutManager temporaryAttributesAtCharacterIndex:at effectiveRange:NULL];
    [attrs addEntriesFromDictionary:[v layoutManager:v.layoutManager shouldUseTemporaryAttributes:temp
                                forDrawingToScreen:YES atCharacterIndex:at effectiveRange:NULL]];
    NSFontTraitMask traits = [NSFontManager.sharedFontManager traitsOfFont:attrs[NSFontAttributeName]];
    for (NSString *key in spec) {
        id expected = spec[key];
        if ([key isEqual:@"at"]) continue;
        if ([key isEqual:@"token"]) {
            NSUInteger kind = [attrs[@"NshSyntax"] unsignedIntegerValue];
            if (kind >= syntax_names().count || ![syntax_names()[kind] isEqual:expected]) return NO;
        } else if ([key isEqual:@"fontFamily"]) {
            NSFont *font = attrs[NSFontAttributeName];
            if (![font.familyName isEqual:expected] && ![font.fontName isEqual:expected]) return NO;
        } else if ([key isEqual:@"textDecorationLine"]) {
            NSMutableArray *lines=[NSMutableArray array];
            if ([attrs[NSUnderlineStyleAttributeName] integerValue]) [lines addObject:@"underline"];
            if ([attrs[NSStrikethroughStyleAttributeName] integerValue]) [lines addObject:@"line-through"];
            if (![[lines componentsJoinedByString:@" "] isEqual:expected]) return NO;
        } else if ([key isEqual:@"fontSize"]) {
            if (![expected isKindOfClass:NSNumber.class] ||
                fabs([attrs[NSFontAttributeName] pointSize] - [expected doubleValue]) > 0.001) return NO;
        } else if ([key isEqual:@"fontWeight"]) {
            NSFont *actual = attrs[NSFontAttributeName];
            if (!actual || ![@[@400,@600,@700] containsObject:expected]) return NO;
            CGFloat weight = [expected isEqual:@600] ? NSFontWeightSemibold :
                [expected isEqual:@700] ? NSFontWeightBold : NSFontWeightRegular;
            NSFont *ref = [NSFont systemFontOfSize:actual.pointSize weight:weight];
            NSNumber *traitsWeight = [actual.fontDescriptor objectForKey:NSFontTraitsAttribute][NSFontWeightTrait];
            if (![traitsWeight isEqual:[ref.fontDescriptor objectForKey:NSFontTraitsAttribute][NSFontWeightTrait]]) return NO;
        } else if ([key isEqual:@"baselineShift"]) {
            if (![expected isKindOfClass:NSNumber.class] ||
                fabs([attrs[NSBaselineOffsetAttributeName] doubleValue] - [expected doubleValue]) > 0.001) return NO;
        } else if ([key isEqual:@"alignment"]) {
            NSTextAlignment alignment = [attrs[NSParagraphStyleAttributeName] alignment];
            NSString *name = alignment == NSTextAlignmentCenter ? @"center" : alignment == NSTextAlignmentRight ?
                @"right" : alignment == NSTextAlignmentLeft ? @"left" : alignment == NSTextAlignmentJustified ? @"justify" : @"auto";
            if (![expected isEqual:name]) return NO;
        } else if ([key isEqual:@"underlinePattern"]) {
            NSNumber *line = attrs[NSUnderlineStyleAttributeName];
            if (!line || ![expected isEqual:line]) return NO;
        } else if ([key isEqual:@"customLine"]) {
            NSData *data = attrs[@"nsh.decoration"];
            if (!data || data.length!=sizeof(NshDecoration)) return NO;
            const NshDecoration *d=data.bytes;
            if (![expected isEqual:@[@(d->lines),@(d->pattern),@(d->thickness),@(d->offset)]]) return NO;
        } else if ([key isEqual:@"letterSpacing"]) {
            if (![expected isKindOfClass:NSNumber.class] ||
                fabs([attrs[NSKernAttributeName] doubleValue] - [expected doubleValue]) > 0.0001) return NO;
        } else if ([key isEqual:@"bold"] || [key isEqual:@"italic"]) {
            BOOL bold = (traits & NSBoldFontMask) != 0;
            BOOL italic = (traits & NSItalicFontMask) != 0 || [attrs[NSObliquenessAttributeName] doubleValue] > 0;
            if (![expected isEqual:@([key isEqual:@"bold"] ? bold : italic)]) return NO;
        } else if ([key isEqual:@"color"] || [key isEqual:@"backgroundColor"]) {
            NSColor *actual = attrs[[key isEqual:@"color"] ? NSForegroundColorAttributeName : NSBackgroundColorAttributeName];
            if (![actual isEqual:editor_color(expected)]) return NO;
        } else return NO;
    }
    return YES;
}

// The engine owns test IDs. Threaded tests can instead identify a unique
// mounted editor by its visible value and check the overlay on the UI thread.
uint32_t macos_find_test_editor(NshMacSurface *s, const uint8_t *bytes, size_t len, bool overlay,
                                const char *label, const char *showing) {
    if (!s || !s->offscreen || (s->errorOverlay != nil) != overlay) return 0;
    @autoreleasepool {
        NSString *expected = bytes ? [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] : nil;
        NSString *input = label ? @(label) : nil, *required = showing ? @(showing) : nil;
        BOOL present = !required;
        uint32_t match = 0;
        for (NshHostView *view in s->views.objectEnumerator) {
            if (!present && ([view.axText isEqualToString:required] || [view.richView.string isEqualToString:required]))
                present = YES;
            if (!bytes) {
                if (present) return view.nodeId;
                continue;
            }
            if (input) {
                if (!view.textField.editable || !view.textField.enabled ||
                    ![view.textField.accessibilityLabel isEqualToString:input] ||
                    ![(view.inputArea ? view.inputArea.string : view.textField.stringValue) isEqualToString:expected]) continue;
            } else if (!view.editor.editable || ![view.editor.string isEqualToString:expected]) continue;
            if (match) return 0;
            match = view.nodeId;
        }
        return present ? match : 0;
    }
}

// The native editor owns its rendered lines. Query the offscreen storage
// directly instead of maintaining a duplicate text tree for test selectors.
static NSRange editor_find_line(NshEditor *v, NSString *needle, BOOL trim, BOOL span) {
    NSString *text = v.string;
    if (text && needle.length) {
        NSRange search = NSMakeRange(0,text.length);
        while (search.length) {
            NSRange found = [text rangeOfString:needle options:NSLiteralSearch range:search];
            if (found.location == NSNotFound) break;
            NSUInteger start,end,contents;
            [text getLineStart:&start end:&end contentsEnd:&contents forRange:found];
            if (![v hiddenAt:found.location]) {
                if (span || (found.location == start && NSMaxRange(found) == contents)) return found;
                if (trim) {
                    NSString *line = [text substringWithRange:NSMakeRange(start,contents-start)];
                    if ([[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqual:needle])
                        return found;
                }
            }
            search = NSMakeRange(end,text.length-end);
        }
    }
    return NSMakeRange(NSNotFound,0);
}
// Match only the mounted completion rows and first fragments actually
// visited by the gutter. A tap goes through the same controls as a click.
static BOOL editor_part(NshEditor *v,NSString *text,BOOL tap) {
    if (!text.length || !v) return NO;
    if (v.suggestions.superview && !v.suggestions.hidden) {
        NSInteger i=0;
        for (NSArray *row in v.suggestions.model[@"rows"]) {
            if ([row[0] isEqual:text]) return !tap || [v.suggestions chooseRow:i];
            ++i;
        }
    }
    if (!tap && [v.ghost isEqual:text]) return YES;
    if (!tap && v.whitespaces && ([text isEqual:@"→"] || [text hasPrefix:@"·"])) {
        return [v visitWhitespace:v.interactionRect block:^BOOL(NSString *mark, NSRect rect) {
            return [mark isEqual:text];
        }];
    }
    if (!tap && v.hasBadges) {
        __block BOOL found=NO;
        [v.textStorage enumerateAttribute:@"NshBadge" inRange:NSMakeRange(0,v.string.length) options:0
                                usingBlock:^(NSDictionary *badge,NSRange r,BOOL *stop) {
            if ([[badge[@"text"] string] isEqual:text] && ![v hiddenAt:r.location]) *stop=found=YES;
        }];
        if (found) return YES;
    }
    if (!v.numbers || text.integerValue<=0 || ![@(text.integerValue).stringValue isEqual:text]) return NO;
    __block CGFloat y=-1;
    [v visitRows:v.visibleRect block:^(NSUInteger row,NSRect line,BOOL first,BOOL active) {
        if (first && row+1==(NSUInteger)text.integerValue)
            y=[v convertPoint:NSMakePoint(0,NSMidY(line)) toView:v.gutter].y;
    }];
    return y>=0 && (!tap || [v clickGutter:NSMakePoint(v.numberX,y)]);
}
// The shared scripts refer to the editor's two scroll axes separately.
// AppKit owns both axes in one scroll view, beside a vertical gutter clip.
bool macos_editor_parts(NshMacSurface *s,uint32_t id,float *out) {
    if (!s || !s->offscreen) return false;
    NshEditor *v=s->views[@(id)].editor;
    NSScrollView *scroll=v.enclosingScrollView;
    if (!scroll) return false;
    NSRect gutter=v.gutterClip.hidden ? NSZeroRect : v.gutter.frame;
    NSEdgeInsets bar=scroll.scrollerInsets;
    out[0]=gutter.origin.x; out[1]=gutter.origin.y;
    out[2]=gutter.size.width; out[3]=gutter.size.height;
    out[4]=bar.top; out[5]=bar.right; out[6]=bar.bottom; out[7]=bar.left;
    return true;
}
bool macos_editor_text(NshMacSurface *s, uint32_t node_id, const char *bytes, size_t len, bool trim, bool span) {
    if (!s || !s->offscreen) return false;
    @autoreleasepool {
        NshEditor *v = s->views[@(node_id)].editor;
        NSString *needle = [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
        return editor_find_line(v,needle,trim,span).location != NSNotFound || (!span && editor_part(v,needle,NO));
    }
}

// Drive the same NSTextInputClient entry points used by the IME. No event
// posting, key window, first responder request or system pasteboard access.
bool macos_test_editor(NshMacSurface *s, uint32_t node_id, const char *bytes, size_t len, bool focused) {
    if (!s || !s->offscreen) return false;
    NshEditor *v = s->views[@(node_id)].editor;
    NSDictionary *cmd = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil];
    if (![cmd isKindOfClass:NSDictionary.class] || !cmd.count) return false;
    if (!v) {
        NshHostView *host = s->views[@(node_id)];
        if (host.textField) {
            // Use the engine's per-window logical focus for this call only.
            s->testInputFocus = focused ? node_id : 0;
            BOOL ok = test_input(host,cmd);
            s->testInputFocus = 0;
            return ok;
        }
        if (cmd[@"selectionText"] || cmd[@"selectionEnabled"] || cmd[@"selectAll"] || cmd[@"dragText"] || cmd[@"extendTo"] || cmd[@"clearSelection"])
            return test_area_action(host,cmd);
        NSTextView *text = first_text_view(host);
        if (![text isKindOfClass:NshRichView.class]) return false;
        NshRichView *rich = (NshRichView *)text;
        for (NSString *key in cmd) {
            if ([key isEqual:@"span"]) {
                if (![cmd[key] isKindOfClass:NSDictionary.class] || !editor_check_span(rich,cmd[key])) return false;
            } else if ([key isEqual:@"holdSyntax"]) {
                if (![cmd[key] isKindOfClass:NSNumber.class] || !rich.syntax) return false;
                [rich.syntax holdDelivery:[cmd[key] boolValue] editor:rich];
            } else if ([key isEqual:@"parsed"]) {
                if (![cmd[key] isEqual:@(rich.syntax.parsed)]) return false;
            } else if ([key isEqual:@"selection"]) {
                if (!NSEqualRanges(rich.selectedRange,editor_range(cmd[key],rich.string.length))) return false;
            } else if ([key isEqual:@"expect"]) {
                if (![cmd[key] isEqual:rich.string]) return false;
            } else return false;
        }
        return !s->window.isKeyWindow;
    }
    if (cmd.count==1 && cmd[@"edgePaths"]) {
        NSArray *p=cmd[@"edgePaths"];
        return [p isEqual:@[@(v.stripPaths.count),@(v.overview.paths.count),@(v.overview.frame.size.width)]];
    }
    if (cmd.count==1 && cmd[@"multiline"]) return [cmd[@"multiline"] isEqual:@(v.textContainer.maximumNumberOfLines != 1)];
    if (cmd.count==1 && cmd[@"caret"]) return [cmd[@"caret"] isEqual:@(v.nativeCaret)];
    if (cmd.count==1 && [cmd[@"rowEvent"] isKindOfClass:NSArray.class]) {
        NSArray *spec=cmd[@"rowEvent"];
        if (spec.count!=5 || ![spec[0] isKindOfClass:NSString.class] || ![spec[1] isKindOfClass:NSString.class] ||
            ![spec[2] isKindOfClass:NSNumber.class] || ![spec[3] isKindOfClass:NSNumber.class] ||
            ![spec[4] isKindOfClass:NSNumber.class]) return false;
        NSRange row=editor_find_line(v,spec[0],NO,NO);
        if (row.location==NSNotFound) return false;
        NSPoint p=[v caretRect:row.location].origin;
        p.x+=[spec[2] doubleValue];
        p.y+=[spec[3] doubleValue];
        if ([spec[1] isEqual:@"onContextMenu"]) return [v requestContextAt:p];
        if (![spec[1] isEqual:@"onMouseMove"] && ![spec[1] isEqual:@"onMouseLeave"]) return false;
        if (!v.wantsHover && !v.wantsDefinitions) return false;
        if ([spec[1] isEqual:@"onMouseLeave"]) { [v endHover]; return true; }
        uint8_t m=[spec[4] unsignedCharValue];
        [v pointerMoved:p flags:((m&1)?NSEventModifierFlagControl:0)|((m&2)?NSEventModifierFlagOption:0)|
            ((m&4)?NSEventModifierFlagShift:0)|((m&8)?NSEventModifierFlagCommand:0)];
        NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:.5];
        while (v.hoverTimer && deadline.timeIntervalSinceNow>0)
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline];
        return !v.hoverTimer;
    }
    if (cmd.count==1 && [cmd[@"tapText"] isKindOfClass:NSString.class])
        return editor_part(v,cmd[@"tapText"],YES);
    if (cmd.count==1 && [cmd[@"textStyle"] isKindOfClass:NSArray.class]) {
        NSArray *spec=cmd[@"textStyle"];
        if (spec.count!=4 || ![spec[0] isKindOfClass:NSString.class] || ![spec[1] isKindOfClass:NSNumber.class] ||
            ![spec[2] isKindOfClass:NSString.class] || ![spec[3] isKindOfClass:NSString.class]) return false;
        NSRange r=editor_find_line(v,spec[0],NO,[spec[1] boolValue]);
        if (r.location==NSNotFound || [spec[2] isEqual:@"at"]) return false;
        id expected=spec[3];
        if ([spec[2] isEqual:@"fontSize"] || [spec[2] isEqual:@"fontWeight"]) {
            NSScanner *scan=[NSScanner scannerWithString:expected];
            double number;
            if (![scan scanDouble:&number] || !scan.isAtEnd || !isfinite(number)) return false;
            expected=@(number);
        }
        return editor_check_span(v,@{@"at":@(r.location),spec[2]:expected});
    }
    for (NSString *key in cmd) {
        id arg = cmd[key];
        if ([key isEqual:@"select"] || [key isEqual:@"selection"]) {
            if (editor_range(arg,NSUIntegerMax-1).location == NSNotFound) return false;
        } else if ([key isEqual:@"span"]) {
            if (![arg isKindOfClass:NSDictionary.class]) return false;
        } else if ([key isEqual:@"hover"] || [key isEqual:@"pressAt"]) {
            if (editor_range(arg,NSUIntegerMax-1).location == NSNotFound) return false;
        } else if ([key isEqual:@"platform"] || [key isEqual:@"leave"]) {
            if (![arg isKindOfClass:NSNumber.class]) return false;
        } else if ([key isEqual:@"link"] || [key isEqual:@"lines"] || [key isEqual:@"guides"] || [key isEqual:@"activeLines"] || [key isEqual:@"rows"] || [key isEqual:@"labels"] || [key isEqual:@"diagnostics"] || [key isEqual:@"messages"]) {
            if (![arg isKindOfClass:NSArray.class]) return false;
        } else if ([key isEqual:@"refreshedRuns"] || [key isEqual:@"batchRows"] || [key isEqual:@"simpleRows"] || [key isEqual:@"gutterY"] || [key isEqual:@"numberY"] || [key isEqual:@"holdSyntax"] || [key isEqual:@"parsed"] || [key isEqual:@"active"] || [key isEqual:@"choose"]) {
            if (![arg isKindOfClass:NSNumber.class]) return false;
        } else if ([key isEqual:@"paste"]) {
            if (!v.richGeometry || ![arg isKindOfClass:NSDictionary.class]) return false;
        } else if ([key isEqual:@"key"] || [key isEqual:@"ghost"] || [key isEqual:@"mark"] || [key isEqual:@"insert"] || [key isEqual:@"pasteText"] || [key isEqual:@"expect"]) {
            if (![arg isKindOfClass:NSString.class]) return false;
        } else if ([key isEqual:@"scrollY"] || [key isEqual:@"autoCorrect"] || [key isEqual:@"match"] || [key isEqual:@"marked"] || [key isEqual:@"unmark"]) {
            if (![arg isKindOfClass:NSNumber.class]) return false;
        } else return false;
    }
    NSResponder *before = s->window.firstResponder;
    if (cmd[@"scrollY"]) {
        [v apply:@{@"scroll":@[@0,cmd[@"scrollY"]]}];
        [v finishLayout];
    }
    if (cmd[@"autoCorrect"] && (![cmd[@"autoCorrect"] isEqual:@(v.automaticSpellingCorrectionEnabled)] ||
        ![cmd[@"autoCorrect"] isEqual:@(v.continuousSpellCheckingEnabled)])) return false;
    if (cmd[@"holdSyntax"]) {
        if (!v.syntax) return false;
        [v.syntax holdDelivery:[cmd[@"holdSyntax"] boolValue] editor:v];
    }
    NSRange automatic = NSMakeRange(NSNotFound,0);
    if (cmd[@"select"]) {
        NSRange range = editor_range(cmd[@"select"],v.string.length);
        if (range.location == NSNotFound) return false;
        v.editingLabels = YES;
        v.caretRanges = nil;
        v.selectedRange = range;
        [v revealLabels];
    }
    if (cmd[@"parsed"] && ![cmd[@"parsed"] isEqual:@(v.syntax.parsed)]) {
        fprintf(stderr,"[test] parsed %lu lines\n",(unsigned long)v.syntax.parsed);
        return false;
    }
    if (cmd[@"span"] && !editor_check_span(v,cmd[@"span"])) return false;
    if (cmd[@"choose"] && ![v.suggestions chooseRow:[cmd[@"choose"] integerValue]]) return false;
    if (cmd[@"key"] && ![v editingKey:cmd[@"key"]]) return false;
    if (cmd[@"link"]) {
        NSRange link = v.definitionLink;
        if (![cmd[@"link"] isEqual:link.length ? @[@(link.location),@(NSMaxRange(link))] : @[]]) return false;
        if (link.length && ![v.layoutManager temporaryAttribute:NSUnderlineStyleAttributeName
                atCharacterIndex:link.location effectiveRange:NULL]) return false;
    }
    if (cmd[@"leave"]) [v endHover];
    NSArray *pointer = cmd[@"hover"] ?: cmd[@"pressAt"];
    if (pointer) {
        NSPoint p = NSMakePoint(v.textContainerOrigin.x+[pointer[0] doubleValue],v.textContainerOrigin.y+[pointer[1] doubleValue]);
        NSEventModifierFlags flags = [cmd[@"platform"] boolValue] ? NSEventModifierFlagCommand : 0;
        if (cmd[@"hover"]) {
            if (!v.wantsHover && !v.wantsDefinitions) return false;
            [v pointerMoved:p flags:flags];
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:.5];
            while (v.hoverTimer && deadline.timeIntervalSinceNow > 0)
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline];
            if (v.hoverTimer) return false;
        } else {
            NSDictionary *hit = [v hitText:p flags:flags];
            if (!v.wantsPress || !hit) return false;
            BOOL keep = [v keepCaret:hit clicks:1];
            [v endHover];
            if (!keep) v.selectedRange = NSMakeRange([hit[@"offset"] unsignedIntegerValue],0);
            [v send:@{@"press":hit,@"clicks":@1}];
        }
    }
    if (cmd[@"refreshedRuns"] && ![cmd[@"refreshedRuns"] isEqual:@(v.refreshedRuns)]) {
        fprintf(stderr,"[test] refreshed %lu annotation runs\n",v.refreshedRuns);
        return false;
    }
    if (cmd[@"batchRows"] && ((NshEditorTypesetter *)v.layoutManager.typesetter).batchRows < [cmd[@"batchRows"] unsignedIntegerValue]) {
        fprintf(stderr,"[test] batched %lu rows\n",((NshEditorTypesetter *)v.layoutManager.typesetter).batchRows);
        return false;
    }
    if (cmd[@"simpleRows"] && [cmd[@"simpleRows"] boolValue] != (((NshEditorTypesetter *)v.layoutManager.typesetter).simpleRows > 0))
        return false;
    if (cmd[@"numberY"] && (!v.numbers || ![v clickGutter:NSMakePoint(v.numberX,v.gutterClip.bounds.origin.y+[cmd[@"numberY"] doubleValue])])) return false;
    if (cmd[@"gutterY"] && ![v clickGutter:NSMakePoint(v.gutter.bounds.size.width-8,v.gutterClip.bounds.origin.y+[cmd[@"gutterY"] doubleValue])]) return false;
    if (cmd[@"lines"] || cmd[@"guides"] || cmd[@"activeLines"]) {
        NSMutableArray *lines = [NSMutableArray array], *guides = [NSMutableArray array], *activeRows = [NSMutableArray array];
        [v visitRows:v.visibleRect block:^(NSUInteger row,NSRect line,BOOL first,BOOL active) {
            if (!first) return;
            if (v.numbers) [lines addObject:@(row+1)];
            if (active && v.highlightRow) [activeRows addObject:@(row+1)];
            [guides addObject:@([v guideCount:row])];
        }];
        if ((cmd[@"lines"] && ![lines isEqual:cmd[@"lines"]]) ||
            (cmd[@"guides"] && ![guides isEqual:cmd[@"guides"]]) ||
            (cmd[@"activeLines"] && ![activeRows isEqual:cmd[@"activeLines"]])) {
            fprintf(stderr,"[test] lines %s guides %s active %s\n",lines.description.UTF8String,
                guides.description.UTF8String,activeRows.description.UTF8String);
            return false;
        }
    }
    if (cmd[@"rows"]) {
        NSMutableArray *labels = [NSMutableArray array];
        if (v.suggestions.superview && !v.suggestions.hidden)
            for (NSArray *row in v.suggestions.model[@"rows"]) [labels addObject:row[0]];
        if (![labels isEqual:cmd[@"rows"]]) {
            fprintf(stderr,"[test] completion rows %s\n",labels.description.UTF8String);
            return false;
        }
    }
    if (cmd[@"active"] && ![v.suggestions.model[@"index"] isEqual:cmd[@"active"]]) return false;
    if (cmd[@"ghost"] && ![cmd[@"ghost"] isEqual:v.ghost ?: @""]) return false;
    if (cmd[@"mark"]) {
        NSString *str = cmd[@"mark"];
        [v setMarkedText:str selectedRange:NSMakeRange(str.length,0) replacementRange:automatic];
    }
    if (cmd[@"paste"] && !test_paste(v.host,v,cmd[@"paste"])) return false;
    if (cmd[@"pasteText"]) {
        v.pasting = YES;
        [v insertText:cmd[@"pasteText"] replacementRange:automatic];
        v.pasting = NO;
    }
    if (cmd[@"insert"]) [v insertText:cmd[@"insert"] replacementRange:automatic];
    if ([cmd[@"unmark"] boolValue]) [v unmarkText];
    if (cmd[@"expect"] && ![cmd[@"expect"] isEqual:v.string]) {
        fprintf(stderr,"[test] native text is %s\n",v.string.UTF8String);
        return false;
    }
    for (NSString *key in @[@"labels",@"diagnostics",@"messages"]) {
        if (!cmd[key]) continue;
        BOOL labels = [key isEqual:@"labels"];
        NSMutableArray *found = [NSMutableArray array];
        [v.textStorage enumerateAttribute:labels ? @"NshBadge" : @"NshDiagnostic" inRange:NSMakeRange(0,v.string.length)
            options:0 usingBlock:^(id obj,NSRange r,BOOL *stop) {
            if (!obj) return;
            NSUInteger glyph = [v.layoutManager glyphIndexForCharacterAtIndex:r.location];
            if (!labels) {
                if (![v.textStorage attribute:NSUnderlineStyleAttributeName atIndex:r.location effectiveRange:NULL]) return;
                id value = [key isEqual:@"diagnostics"] ? obj[@"severity"] :
                    [v.textStorage attribute:NSToolTipAttributeName atIndex:r.location effectiveRange:NULL];
                if (value) [found addObject:value];
            }
            else if ([v.layoutManager propertyForGlyphAtIndex:glyph] & NSGlyphPropertyControlCharacter)
                [found addObject:[obj[@"text"] string]];
        }];
        if (![found isEqual:cmd[key]]) {
            fprintf(stderr,"[test] %s %s\n",key.UTF8String,found.description.UTF8String);
            return false;
        }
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
