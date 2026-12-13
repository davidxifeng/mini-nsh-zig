// A block contributes space outside the glyph fragments. Do not insert
// synthetic characters into the storage or the IME's UTF-16 ranges.
- (void)setBlocks:(NSArray *)rows {
    if ([_blockRows isEqual:rows]) return;
    _blockRows = rows;
    NSMutableDictionary *gaps = [NSMutableDictionary dictionaryWithCapacity:rows.count];
    for (NSArray *r in rows) gaps[r[0]]=r;
    _blockGaps = gaps;
    [self.layoutManager invalidateLayoutForCharacterRange:NSMakeRange(0,self.string.length) actualCharacterRange:NULL];
    [self invalidateEditor];
    self.lastViewport = NSZeroRect;
}

// Resolve anchors only after TextKit has wrapped and folded the document.
// Store sorted intervals once. Scrolling transmits only intersecting groups.
- (CGFloat)layoutBlocks:(CGFloat)height {
    NSMutableArray *boxes=[NSMutableArray arrayWithCapacity:self.blockRows.count];
    NSUInteger count=self.lines?nsh_lines_count(self.lines):0;
    for (NSArray *r in self.blockRows) {
        NSUInteger row=[r[0] unsignedIntegerValue];
        if (row>=count || [self.hiddenRows containsIndex:row]) continue;
        NSUInteger start=nsh_lines_start(self.lines,row);
        NSUInteger end=row+1<count ? nsh_lines_start(self.lines,row+1)-1 : self.string.length;
        CGFloat before=[r[1] doubleValue],after=[r[2] doubleValue];
        if (before>0) {
            CGFloat top=NSMinY([self caretRect:start])-before;
            [boxes addObject:@[r[0],@YES,@(top),@(top+before)]];
        }
        if (after>0) {
            CGFloat top=NSMaxY([self caretRect:end]);
            [boxes addObject:@[r[0],@NO,@(top),@(top+after)]];
            height=MAX(height,top+after-self.textContainerOrigin.y);
        }
    }
    self.blockBoxes=boxes;
    return height;
}
- (NSArray *)blocksIn:(NSRect)viewport {
    NSArray *boxes=self.blockBoxes;
    NSUInteger lo=0,hi=boxes.count;
    while (lo<hi) {
        NSUInteger mid=lo+(hi-lo)/2;
        if ([boxes[mid][3] doubleValue]<=NSMinY(viewport)) lo=mid+1;
        else hi=mid;
    }
    NSMutableArray *visible=[NSMutableArray array];
    for (;lo<boxes.count && [boxes[lo][2] doubleValue]<NSMaxY(viewport);lo++)
        [visible addObject:boxes[lo]];
    return visible;
}
