// Materialize the selection model only on interaction. Default labels keep
// their existing CoreText layout, including the positioned/truncated lines.
static NshHostView *host_at_root(NshMacSurface *, NshHostView *, NSPoint);

static NshHostView *selection_area(NshHostView *text) {
    if (text.tagKind != 1) return nil;
    NshHostView *area = nil;
    uint8_t mode = 0;
    for (NSView *p = text; p; p = p.superview) {
        if (![p isKindOfClass:NshHostView.class]) continue;
        NshHostView *host = (NshHostView *)p;
        if (!mode && host.userSelect >= 2) mode = host.userSelect;
        if (host.selectableArea) area = host;
    }
    if (mode == 2) return nil; // userSelect: none
    return area ?: (mode == 3 ? text : nil);
}

void macos_inline_copy(NshMacSurface *surface, uint32_t node_id, const char *text, size_t len) {
    NshHostView *host = surface->views[@(node_id)];
    host.attachmentText = len ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : nil;
}

static NSString *selection_string(NshHostView *v) {
    return v.richView.string ?: v.axText ?: @"";
}

@interface NshSelectionPart : NSObject
@property(nonatomic,weak) NshHostView *host;
@property(nonatomic) NSRect box;
@property(nonatomic) uint32_t cell;
@property(nonatomic) NSRange range;
@end
@implementation NshSelectionPart
@end

static void selection_collect(NSView *v, NshHostView *area, NSMutableArray *parts) {
    if (v.hidden) return;
    if ([v isKindOfClass:NshHostView.class]) {
        NshHostView *host = (NshHostView *)v;
        if (host.tagKind == 1) {
            if (selection_area(host) == area) {
                NshSelectionPart *part = [NshSelectionPart new];
                part.host = host;
                NshHostView *child = host;
                for (NSView *p = host.superview; p; p = p.superview) {
                    if (![p isKindOfClass:NshHostView.class]) continue;
                    NshHostView *parent = (NshHostView *)p;
                    if (parent.tagKind == 6) { part.cell = child.nodeId; break; }
                    child = parent;
                }
                part.box = [host convertRect:host.contentRect toView:area];
                [parts addObject:part];
            }
            return;
        }
        if (host.editor || host.textField) return;
    }
    for (NSView *child in v.subviews) selection_collect(child,area,parts);
}

static BOOL same_text_row(NSRect a, NSRect b) {
    return NSMinY(a) < NSMaxY(b) && NSMinY(b) < NSMaxY(a);
}

// The same UTF-16 offsets drive hit testing, highlight ranges and copy.
// Like nsh, join columns with tabs and separate spaced paragraphs twice.
static NSString *selection_document(NSArray<NshSelectionPart *> *parts) {
    NSMutableString *string = [NSMutableString string];
    BOOL joined = NO;
    for (NSUInteger i = 0; i < parts.count; i++) {
        NshSelectionPart *part = parts[i];
        if (i) {
            NSRect prev = parts[i-1].box;
            BOOL same = same_text_row(prev,part.box);
            BOOL next = i+1 < parts.count && same_text_row(part.box,parts[i+1].box);
            BOOL gap = !joined && !next && NSMinY(part.box)-NSMaxY(prev) >= 8;
            [string appendString:same ? @"\t" : gap ? @"\n\n" : @"\n"];
            joined = same;
        }
        NSString *value = selection_string(part.host);
        part.range = NSMakeRange(string.length,value.length);
        [string appendString:value];
    }
    return string;
}

static void selection_lines(NshHostView *host, void (^visit)(CTLineRef,CGPoint)) {
    CFTypeRef layout = host.ctFrame;
    if (!layout) return;
    BOOL frame = CFGetTypeID(layout) == CTFrameGetTypeID();
    CFArrayRef lines = frame ? CTFrameGetLines(layout) : layout;
    CFIndex count = CFArrayGetCount(lines) - !frame;
    const CGPoint *packed = frame ? NULL : (const CGPoint *)CFDataGetBytePtr(CFArrayGetValueAtIndex(lines,count));
    for (CFIndex i = 0; i < count; i++) {
        CGPoint origin;
        if (frame) CTFrameGetLineOrigins(layout, CFRangeMake(i,1), &origin);
        else origin = packed[i];
        origin.y = host.contentRect.size.height - origin.y;
        visit(CFArrayGetValueAtIndex(lines,i),origin);
    }
}

static NSUInteger selection_offset(NshHostView *host, NSPoint p) {
    NshRichView *rich = host.richView;
    NSUInteger n = selection_string(host).length;
    if (rich) return MIN(n,[rich characterIndexForInsertionAtPoint:[rich convertPoint:p fromView:host]]);
    p.x -= host.contentRect.origin.x;
    p.y -= host.contentRect.origin.y;
    __block CGFloat nearest = CGFLOAT_MAX;
    __block NSUInteger index = 0;
    selection_lines(host, ^(CTLineRef line, CGPoint origin) {
        CGFloat asc, desc;
        CTLineGetTypographicBounds(line,&asc,&desc,NULL);
        CGFloat d = fabs(p.y - (origin.y + (desc-asc)*0.5));
        if (d >= nearest) return;
        nearest = d;
        CFIndex i = CTLineGetStringIndexForPosition(line,CGPointMake(p.x-origin.x,0));
        if (i != kCFNotFound) index = MIN(n,(NSUInteger)i);
    });
    return index;
}

static void selection_rects(NshHostView *v, NSRange local, void (^add)(NSRect)) {
    NshRichView *rich = v.richView;
    if (rich) {
        NSLayoutManager *manager = rich.layoutManager;
        NSRange glyphs = [manager glyphRangeForCharacterRange:local actualCharacterRange:NULL];
        [manager enumerateEnclosingRectsForGlyphRange:glyphs withinSelectedGlyphRange:glyphs
            inTextContainer:rich.textContainer usingBlock:^(NSRect r,BOOL *stop) {
                add(NSOffsetRect(r,rich.textContainerOrigin.x,rich.textContainerOrigin.y));
            }];
        return;
    }
    selection_lines(v, ^(CTLineRef line, CGPoint origin) {
        CFRange r = CTLineGetStringRange(line);
        NSRange hit = NSIntersectionRange(local,NSMakeRange(r.location,r.length));
        if (!hit.length) return;
        CGFloat asc,desc;
        CTLineGetTypographicBounds(line,&asc,&desc,NULL);
        CGFloat a = CTLineGetOffsetForStringIndex(line,hit.location,NULL);
        CGFloat b = CTLineGetOffsetForStringIndex(line,NSMaxRange(hit),NULL);
        add(NSMakeRect(origin.x+MIN(a,b),origin.y-asc,MAX(1,fabs(b-a)),asc+desc));
    });
}

static NSDictionary *selection_bounds(NSRect r) {
    return @{@"origin":@{@"x":@(r.origin.x),@"y":@(r.origin.y)},
             @"size":@{@"width":@(r.size.width),@"height":@(r.size.height)}};
}

// Keep native view IDs private. The engine thread owns the item source
// and keyExtractor, so the surface reports only the cell and copy offset.
static NSArray *selection_cell(NSArray<NshSelectionPart *> *parts, NSUInteger index, NSUInteger position) {
    NshHostView *cell = nil;
    for (NSView *v = parts[index].host; v; v = v.superview) {
        if (![v isKindOfClass:NshHostView.class]) continue;
        NshHostView *host = (NshHostView *)v;
        if (host.tagKind == 6 && cell) {
            while (index && [parts[index-1].host isDescendantOf:cell]) index--;
            return @[@(host.nodeId),@(cell.nodeId),@(position-parts[index].range.location)];
        }
        cell = host;
    }
    return nil;
}

@interface NshSelection : NSResponder
@property(nonatomic,weak) NshHostView *area;
@property(nonatomic,copy) NSArray<NshSelectionPart *> *parts;
@property(nonatomic,copy) NSString *document;
@property(nonatomic,strong) NSMutableArray<CAShapeLayer *> *marks;
@property(nonatomic) NSUInteger anchor, focus;
@property(nonatomic) uint32_t keptStart, keptEnd;
@property(nonatomic) BOOL tracking, dirty;
@property(nonatomic,copy) NSDictionary *reported;
- (void)report;
@property(nonatomic,weak) NshHostView *pressTarget;
- (void)clear;
- (void)refresh;
- (NSString *)selectedText;
- (void)showFrom:(NSUInteger)a to:(NSUInteger)b;
- (NSUInteger)indexAt:(NSPoint)point;
@end

@implementation NshSelection
- (NSResponder *)nextResponder { return self.area; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)resignFirstResponder {
    [self clear];
    return YES;
}
- (void)unpaint {
    for (NshSelectionPart *part in self.parts) {
        NshRichView *rich = part.host.richView;
        if (rich.selectable && rich.selectedRange.length) rich.selectedRange = NSMakeRange(0,0);
    }
    for (CALayer *mark in self.marks) [mark removeFromSuperlayer];
    [self.marks removeAllObjects];
}
// Send only endpoint changes, including for selectable areas without JS listeners.
- (void)keepStart:(uint32_t)start end:(uint32_t)end {
    if (start == self.keptStart && end == self.keptEnd) return;
    NshMacSurface *s = self.area.surfacePtr;
    if (s && s->on_input) {
        uint32_t before[] = {self.keptStart,self.keptEnd}, after[] = {start,end};
        for (int i=0; i<2; ++i) {
            if (before[i] == after[i]) continue;
            if (before[i]) s->on_input(s->userdata,before[i],NULL,0,NshReleaseCell);
            if (after[i]) s->on_input(s->userdata,after[i],NULL,0,NshKeepCell);
        }
    }
    self.keptStart = start;
    self.keptEnd = end;
}
- (void)clear {
    [self keepStart:0 end:0];
    [self unpaint];
    self.tracking = self.dirty = NO;
    self.pressTarget = nil;
    self.anchor = self.focus = 0;
    self.document = nil;
    self.parts = nil;
    [self report];
    self.reported = nil;
}
- (NSRange)range {
    return NSMakeRange(MIN(self.anchor,self.focus),MAX(self.anchor,self.focus)-MIN(self.anchor,self.focus));
}
- (NSString *)selectedText {
    NSRange selected = self.range;
    NSString *text = [self.document substringWithRange:selected] ?: @"";
    if (![text containsString:@"\uFFFC"]) return text;
    // Keep hit testing, selection events and painting in original UTF-16
    // coordinates. Only expand the placeholders as we read the selection.
    NSMutableString *out = [NSMutableString stringWithCapacity:text.length];
    NSUInteger cursor = 0, partIndex = 0;
    while (cursor < text.length) {
        NSRange next = [text rangeOfString:@"\uFFFC" options:NSLiteralSearch range:NSMakeRange(cursor,text.length-cursor)];
        if (next.location == NSNotFound) break;
        [out appendString:[text substringWithRange:NSMakeRange(cursor,next.location-cursor)]];
        NSUInteger at = selected.location + next.location;
        while (partIndex < self.parts.count && NSMaxRange(self.parts[partIndex].range) <= at) ++partIndex;
        if (partIndex < self.parts.count) {
            NshSelectionPart *part = self.parts[partIndex];
            NSTextStorage *storage = part.host.richView.textStorage;
            NSUInteger index = at - part.range.location;
            if (index < storage.length) {
                NSTextAttachment *attachment = [storage attribute:NSAttachmentAttributeName atIndex:index effectiveRange:NULL];
                NshInlineBox *box = (NshInlineBox *)attachment.attachmentCell;
                if ([box isKindOfClass:NshInlineBox.class] && box.nodeId && part.host.surfacePtr) {
                    NshHostView *node = part.host.surfacePtr->views[@(box.nodeId)];
                    if (node.attachmentText) [out appendString:node.attachmentText];
                }
            }
        }
        cursor = NSMaxRange(next);
    }
    [out appendString:[text substringFromIndex:cursor]];
    return out;
}
- (void)report {
    NshHostView *area = self.area;
    if (!area.listenSelection) { self.reported = nil; return; }
    NSRange selected = self.range;
    if (!selected.length && !self.reported) return;
    NSMutableDictionary *event = [@{@"text":self.selectedText,@"start":@(selected.length ? selected.location : 0),
        @"dragging":@(selected.length && self.tracking)} mutableCopy];
    if (selected.length) {
        __block NSRect bounds = NSZeroRect;
        NSArray *first = nil, *last = nil;
        BOOL hasStart = NO;
        NSUInteger endPart = 0;
        for (NSUInteger i=0; i<self.parts.count; i++) {
            NshSelectionPart *part = self.parts[i];
            NSRange r = NSIntersectionRange(part.range,selected);
            if (!r.length || !part.host) continue;
            if (!hasStart) {
                first = selection_cell(self.parts,i,r.location);
                hasStart = YES;
            }
            endPart = i;
            r.location -= part.range.location;
            selection_rects(part.host,r,^(NSRect rect) {
                bounds = NSUnionRect(bounds,NSOffsetRect(rect,part.box.origin.x,part.box.origin.y));
            });
        }
        if (hasStart) last = selection_cell(self.parts,endPart,MIN(NSMaxRange(self.parts[endPart].range),NSMaxRange(selected)));
        BOOL reverse = self.anchor > self.focus;
        if (first) event[reverse ? @"_focus" : @"_anchor"] = first;
        if (last) event[reverse ? @"_anchor" : @"_focus"] = last;
        if (!NSIsEmptyRect(bounds)) {
            event[@"bounds"] = selection_bounds(bounds);
            event[@"pageBounds"] = selection_bounds([area convertRect:bounds toView:key_root(area.surfacePtr,area.window)]);
        }
    }
    if ([event isEqual:self.reported]) return;
    self.reported = selected.length ? event : nil;
    send_input_event(area,NshSelectionChange,event);
}
- (void)showFrom:(NSUInteger)a to:(NSUInteger)b {
    [self unpaint];
    self.anchor = MIN(a,self.document.length);
    self.focus = MIN(b,self.document.length);
    if (self.anchor == self.focus) {
        uint32_t cell = 0;
        if (self.tracking) for (NshSelectionPart *part in self.parts) {
            if (part.range.location <= self.anchor && self.anchor <= NSMaxRange(part.range)) { cell = part.cell; break; }
        }
        [self keepStart:cell end:0];
        [self report];
        return;
    }
    // Selection boundaries must never split a surrogate pair or a grapheme.
    NSRange whole = [self.document rangeOfComposedCharacterSequencesForRange:self.range];
    BOOL reverse = self.anchor > self.focus;
    self.anchor = reverse ? NSMaxRange(whole) : whole.location;
    self.focus = reverse ? whole.location : NSMaxRange(whole);
    NshSelectionPart *first = nil, *last = nil;
    for (NshSelectionPart *part in self.parts) {
        NSRange r = NSIntersectionRange(part.range,self.range);
        NshHostView *v = part.host;
        if (!r.length || !v) continue;
        if (!first) first = part;
        last = part;
        r.location -= part.range.location;
        if (v.richView.selectable) {
            v.richView.selectedRange = r;
            continue;
        }
        CGMutablePathRef path = CGPathCreateMutable();
        selection_rects(v,r,^(NSRect rect){
            NSRect box = NSIntersectionRect(v.contentRect,NSOffsetRect(rect,v.contentRect.origin.x,v.contentRect.origin.y));
            if (!NSIsEmptyRect(box)) CGPathAddRect(path,NULL,box);
        });
        if (CGPathIsEmpty(path)) { CGPathRelease(path); continue; }
        CAShapeLayer *mark = [CAShapeLayer layer];
        mark.frame = v.bounds;
        mark.zPosition = 2;
        NSColor *selection=palette(v).selection ?: palette(self.area).selection;
        mark.fillColor = (selection ?: [NSColor.selectedTextBackgroundColor colorWithAlphaComponent:0.48]).CGColor;
        mark.path = path;
        CGPathRelease(path);
        [v.layer addSublayer:mark];
        if (!self.marks) self.marks = [NSMutableArray array];
        [self.marks addObject:mark];
    }
    [self keepStart:first.cell end:last.cell == first.cell ? 0 : last.cell];
    [self report];
}
// Selection offsets are local to a mounted text, never a cell's pool position.
- (NSUInteger)relocate:(NSUInteger)pos trailing:(BOOL)trailing in:(NSArray<NshSelectionPart *> *)parts {
    for (NshSelectionPart *old in self.parts) {
        if (!NSLocationInRange(trailing && pos ? pos-1 : pos,old.range)) continue;
        for (NshSelectionPart *part in parts) {
            if (part.host == old.host) return part.range.location + MIN(pos-old.range.location,part.range.length);
        }
        break;
    }
    return NSNotFound;
}
- (void)refresh {
    if (!self.dirty || !self.document) return;
    self.dirty = NO;
    NshHostView *area = self.area;
    if (!area.window || area.isHiddenOrHasHiddenAncestor) { [self clear]; return; }
    NSMutableArray *parts = [NSMutableArray array];
    selection_collect(area,area,parts);
    // Recycled rows mount in pool order. Only sort a vertically disordered list.
    NshSelectionPart *prev = nil;
    for (NshSelectionPart *part in parts) {
        if (prev && part.cell && prev.cell && part.cell != prev.cell && NSMaxY(part.box) <= NSMinY(prev.box)) {
            [parts sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NshSelectionPart *a,NshSelectionPart *b) {
                CGFloat d = NSMinY(a.box)-NSMinY(b.box);
                return d < 0 ? NSOrderedAscending : d > 0 ? NSOrderedDescending : NSOrderedSame;
            }];
            break;
        }
        prev = part;
    }
    NSString *next = selection_document(parts);
    if (self.keptStart || self.keptEnd) {
        NSUInteger a = [self relocate:self.anchor trailing:self.anchor > self.focus in:parts];
        NSUInteger b = [self relocate:self.focus trailing:self.focus > self.anchor in:parts];
        if (a == NSNotFound || b == NSNotFound) { [self clear]; return; }
        self.anchor = a;
        self.focus = b;
    } else {
        if (self.document.length && ![next hasPrefix:self.document]) { [self clear]; return; }
        for (NSUInteger i = 0; i < self.parts.count; i++) {
            if (i >= parts.count || self.parts[i].host != ((NshSelectionPart *)parts[i]).host) { [self clear]; return; }
        }
    }
    self.document = next;
    self.parts = parts;
    [self showFrom:self.anchor to:self.focus];
}
- (NSUInteger)indexAt:(NSPoint)point {
    CGFloat best = CGFLOAT_MAX;
    NshSelectionPart *found = nil;
    for (NshSelectionPart *part in self.parts) {
        NSRect box = part.box;
        CGFloat dx = MAX(0,MAX(NSMinX(box)-point.x,point.x-NSMaxX(box)));
        CGFloat dy = MAX(0,MAX(NSMinY(box)-point.y,point.y-NSMaxY(box)));
        CGFloat distance = dx*dx + dy*dy;
        if (distance < best) { found = part; best = distance; }
    }
    if (!found) return 0;
    NSPoint local = [found.host convertPoint:point fromView:self.area];
    return found.range.location + MIN(found.range.length,selection_offset(found.host,local));
}
- (void)selectAll:(id)sender { [self showFrom:0 to:self.document.length]; }
- (void)copy:(id)sender {
    NshMacSurface *s = self.area.surfacePtr;
    if (!s || s->offscreen || !self.area.window.isKeyWindow || !self.range.length) return;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    [board setString:self.selectedText forType:NSPasteboardTypeString];
}
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53) { [self clear]; return; }
    if ((event.modifierFlags & NSEventModifierFlagShift) && (event.keyCode == 123 || event.keyCode == 124)) {
        NSUInteger i = self.focus;
        if (event.keyCode == 123 && i) i = [self.document rangeOfComposedCharacterSequenceAtIndex:i-1].location;
        if (event.keyCode == 124 && i < self.document.length) i = NSMaxRange([self.document rangeOfComposedCharacterSequenceAtIndex:i]);
        [self showFrom:self.anchor to:i];
        return;
    }
    [super keyDown:event];
}
@end

static NshSelection *selection_begin(NshHostView *area) {
    if (!area) return nil;
    NshMacSurface *s = area.surfacePtr;
    if (!s) return nil;
    NshSelection *sel = s->selection;
    if (!sel) s->selection = sel = [NshSelection new];
    if (sel.area != area) [sel clear];
    sel.area = area;
    if (!sel.document) { sel.document = @""; sel.dirty = YES; }
    [sel refresh];
    return sel;
}

// Invalidate only for a change in or above the selected subtree. In
// particular, unrelated animation frames don't rebuild the document.
static void selection_changed(NshMacSurface *s, NshHostView *host) {
    NshSelection *sel = s->selection;
    if (!sel.document || sel.dirty) return;
    NshHostView *area = sel.area;
    if (!area || host == area || [host isDescendantOf:area] || [area isDescendantOf:host]) sel.dirty = YES;
}

static BOOL route_selection(NshMacSurface *s,NshHostView *root,NSEvent *event) {
    NshSelection *sel = s->selection;
    if (event.type == NSEventTypeLeftMouseDown) {
        if (event.modifierFlags & NSEventModifierFlagControl) return NO;
        NshHostView *hit = host_at_root(s,root,s->lastPointer);
        NshHostView *area = selection_area(hit);
        if (!area || hit.disabled || [hit.richView linkAt:[hit.richView convertPoint:event.locationInWindow fromView:nil]]) {
            [sel clear];
            return NO;
        }
        NshHostView *pressTarget = nil;
        for (NSView *v = hit; v; v = v.superview) {
            if (![v isKindOfClass:NshHostView.class]) continue;
            NshHostView *host = (NshHostView *)v;
            if (host.disabled || host.listenTouch || host.slider) { [sel clear]; return NO; }
            if (!pressTarget && host.listenPress) pressTarget = host;
        }
        BOOL extend = (event.modifierFlags & NSEventModifierFlagShift) && sel.area == area && sel.document;
        sel = selection_begin(area);
        if (!sel.document.length) return NO;
        NSPoint p = [area convertPoint:event.locationInWindow fromView:nil];
        NSUInteger i = [sel indexAt:p];
        if (!s->offscreen && area.window.isKeyWindow) [area.window makeFirstResponder:sel];
        sel.tracking = YES;
        sel.pressTarget = !extend && event.clickCount == 1 ? pressTarget : nil;
        if (sel.pressTarget) press_begin(sel.pressTarget,event);
        if (event.clickCount >= 2) {
            NSRange range = event.clickCount == 2 ? [[[NSAttributedString alloc] initWithString:sel.document] doubleClickAtIndex:MIN(i,sel.document.length-1)] :
                [sel.document paragraphRangeForRange:NSMakeRange(i,0)];
            [sel showFrom:range.location to:NSMaxRange(range)];
        } else [sel showFrom:extend ? sel.anchor : i to:i];
        return YES;
    }
    if (!sel.tracking || (event.type != NSEventTypeLeftMouseDragged && event.type != NSEventTypeLeftMouseUp)) return NO;
    if (event.type == NSEventTypeLeftMouseUp) {
        sel.tracking = NO;
        if (sel.anchor == sel.focus) [sel keepStart:0 end:0];
        [sel report];
        NshHostView *press = sel.pressTarget;
        sel.pressTarget = nil;
        if (press && !press.disabled && press.listenPress && s->on_press &&
            [host_at_root(s,root,s->lastPointer) isDescendantOf:press]) send_press(press,event,NshActivate);
    } else {
        NSUInteger focus = [sel indexAt:[sel.area convertPoint:event.locationInWindow fromView:nil]];
        if (sel.focus != focus) {
            sel.pressTarget = nil;
            [sel showFrom:sel.anchor to:focus];
        }
    }
    return YES;
}

static BOOL test_area_selection(NshHostView *host,uint32_t offset,NSString *expected) {
    NshHostView *area = host.selectableArea ? host : selection_area(host);
    NSWindow *w = area.window;
    if (!w || w.isVisible || w.isKeyWindow || !area.surfacePtr || !area.surfacePtr->offscreen || !expected.length) return NO;
    NSResponder *before = w.firstResponder;
    NshSelection *sel = selection_begin(area);
    if (host != area && host.tagKind == 1) {
        NshSelectionPart *target = nil;
        for (NshSelectionPart *part in sel.parts) if (part.host == host) { target = part; break; }
        if (!target || offset > target.range.length || expected.length > target.range.length-offset) return NO;
        offset += target.range.location;
    }
    if (offset > sel.document.length || expected.length > sel.document.length-offset) return NO;
    [sel showFrom:offset to:offset+expected.length];
    BOOL painted = sel.marks.count != 0;
    for (NshSelectionPart *part in sel.parts)
        if (part.host.richView.selectedRange.length) painted = YES;
    return [sel.selectedText isEqual:expected] && painted && w.firstResponder == before;
}
static BOOL test_area_action(NshHostView *host,NSDictionary *cmd) {
    for (NSString *key in cmd)
        if (![@[@"selectionEnabled",@"selectionText",@"selectAll",@"dragText",@"extendTo",@"clearSelection"] containsObject:key]) return NO;
    NSWindow *w = host.window;
    if (!w || w.isVisible || w.isKeyWindow || !host.surfacePtr || !host.surfacePtr->offscreen) return NO;
    NSResponder *before = w.firstResponder;
    NshHostView *area = host.selectableArea ? host : selection_area(host);
    NshSelection *sel = host.surfacePtr->selection;
    if (cmd[@"selectionEnabled"] && ![cmd[@"selectionEnabled"] isEqual:@(area != nil)]) return NO;
    if (cmd[@"clearSelection"] && sel.area == area) [sel clear];
    if (cmd[@"extendTo"]) {
        if (!area || sel.area != area || !sel.document) return NO;
        NSUInteger offset = [cmd[@"extendTo"] unsignedIntegerValue];
        NshSelectionPart *target = nil;
        for (NshSelectionPart *part in sel.parts) if (part.host == host) { target = part; break; }
        if (!target || offset > target.range.length) return NO;
        [sel showFrom:sel.anchor to:target.range.location+offset];
    }
    if (cmd[@"selectAll"] || cmd[@"dragText"]) {
        sel = selection_begin(area);
        if (!sel) return NO;
        if ([cmd[@"selectAll"] boolValue]) [sel selectAll:nil];
        NSArray *drag = cmd[@"dragText"];
        if (drag) {
            if (![drag isKindOfClass:NSArray.class] || drag.count != 4) return NO;
            sel.tracking = YES;
            [sel showFrom:[sel indexAt:NSMakePoint([drag[0] doubleValue],[drag[1] doubleValue])]
                       to:[sel indexAt:NSMakePoint([drag[2] doubleValue],[drag[3] doubleValue])]];
            sel.tracking = NO;
            [sel report];
        }
    }
    if (cmd[@"selectionText"]) {
        NSString *value = sel && sel.area == area ? sel.selectedText : @"";
        if (![cmd[@"selectionText"] isEqual:value]) return NO;
    }
    return w.firstResponder == before;
}
