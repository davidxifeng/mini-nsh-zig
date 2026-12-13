// Keep source, IME, syntax attributes and undo in the same coordinate space.
// A folded paragraph retains its newline but occupies no vertical space.
- (BOOL)hiddenAt:(NSUInteger)at {
    return self.hiddenRows.count && self.lines && [self.hiddenRows containsIndex:nsh_lines_row(self.lines,at)];
}
- (void)showFolds:(NSArray *)ranges {
    NSMutableIndexSet *headers = [NSMutableIndexSet indexSet], *hidden = [NSMutableIndexSet indexSet];
    if (self.folding && self.lines) for (NSArray *range in ranges) {
        NSUInteger a = [range[0] unsignedIntegerValue], b = [range[1] unsignedIntegerValue];
        if (a >= b || b >= nsh_lines_count(self.lines)) continue;
        [headers addIndex:a];
        [hidden addIndexesInRange:NSMakeRange(a+1,b-a)];
    }
    if ([hidden isEqual:self.hiddenRows]) return;
    // Folding changes the display map, never the source glyphs. Reuse
    // existing runs, and leave unchanged nested blocks out of the update.
    NSMutableIndexSet *dirty = [self.hiddenRows mutableCopy] ?: [NSMutableIndexSet indexSet];
    [dirty removeIndexes:hidden];
    NSMutableIndexSet *added = [hidden mutableCopy];
    if (self.hiddenRows) [added removeIndexes:self.hiddenRows];
    [dirty addIndexes:added];
    self.foldHeaders = headers;
    self.hiddenRows = hidden;
    NSLayoutManager *lm = self.layoutManager;
    // Coalesce a dense foldAll into one layout invalidation, while a
    // local toggle still affects only its changed paragraphs.
    if (dirty.count && dirty.lastIndex-dirty.firstIndex < dirty.count*2)
        [dirty addIndexesInRange:NSMakeRange(dirty.firstIndex,dirty.lastIndex-dirty.firstIndex+1)];
    if (self.lines) [dirty enumerateRangesUsingBlock:^(NSRange r,BOOL *stop) {
        NSUInteger count = nsh_lines_count(self.lines);
        if (r.location >= count) return;
        NSUInteger start = nsh_lines_start(self.lines,r.location);
        NSUInteger end = NSMaxRange(r) >= count ? self.string.length : nsh_lines_start(self.lines,NSMaxRange(r));
        [lm invalidateLayoutForCharacterRange:NSMakeRange(start,end-start) actualCharacterRange:NULL];
    }];
    [self invalidateEditor];
    [self.gutter setNeedsDisplay:YES];
    [self setNeedsDisplay:YES];
}
- (BOOL)canFold:(NSUInteger)row {
    if (!self.folding || !self.lines) return NO;
    if ([self.foldHeaders containsIndex:row]) return YES;
    if (self.foldStarts) return [self.foldStarts containsIndex:row];
    NSUInteger depth = [self indentAt:row];
    if (depth == NSNotFound) return NO;
    while (++row < nsh_lines_count(self.lines)) {
        NSUInteger next = [self indentAt:row];
        if (next != NSNotFound) return next > depth;
    }
    return NO;
}
- (BOOL)clickGutter:(NSPoint)point {
    if (!self.lines || self.host.disabled || self.hasMarkedText) return NO;
    if (point.x<self.numberX || point.x>=self.gutter.bounds.size.width-4) return NO;
    BOOL marker = self.folding && point.x >= self.gutter.bounds.size.width-4-self.foldWidth;
    if (!marker && !self.numbers) return NO;
    __block NSUInteger target = NSNotFound;
    [self visitRows:self.visibleRect block:^(NSUInteger row,NSRect line,BOOL first,BOOL active) {
        CGFloat y = [self convertPoint:line.origin toView:self.gutter].y;
        if (first && point.y >= y && point.y < y+line.size.height && (!marker || [self canFold:row])) target = row;
    }];
    if (target == NSNotFound) return NO;
    [self send:marker ? @{@"toggleFold":@(target)} : @{@"lineNumber":@(target)}];
    return YES;
}
- (void)drawFoldPlaceholders:(NSRect)dirty {
    if (!self.foldHeaders.count || !self.lines) return;
    NSColor *color = editor_color(self.parts[@"foldPlaceholder"][@"color"]) ?: NSColor.secondaryLabelColor;
    NSDictionary *attrs = @{NSFontAttributeName:self.font,NSForegroundColorAttributeName:color};
    [self visitRows:NSIntersectionRect(self.visibleRect,dirty) block:^(NSUInteger row,NSRect line,BOOL first,BOOL active) {
        if (![self.foldHeaders containsIndex:row] || row+1 >= nsh_lines_count(self.lines)) return;
        NSRect caret = [self caretRect:nsh_lines_start(self.lines,row+1)-1];
        if (NSMinY(caret) == NSMinY(line))
            [@" …" drawAtPoint:caret.origin withAttributes:attrs];
    }];
}
