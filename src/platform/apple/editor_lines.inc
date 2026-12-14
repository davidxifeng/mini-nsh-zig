// The gutter is a sibling of the clip view, so horizontal scrolling never
// moves it. Use TextKit's actual fragments for both columns, including wraps.
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_hoverTimer invalidate];
    nsh_lines_free(_lines);
}
- (void)indexRange:(NSRange)range removed:(NSUInteger)removed {
    if (!self.lines) return;
    unichar local[512], *buf = local;
    if (range.length > 512) buf = malloc(range.length*sizeof(unichar));
    if (buf) [self.string getCharacters:buf range:range];
    BOOL ok = buf && nsh_lines_edit(self.lines,range.location,removed,buf,range.length);
    if (buf != local) free(buf);
    if (!ok) {
        nsh_lines_free(self.lines);
        self.lines = NULL;
    }
    [self.gutter setNeedsDisplay:YES];
}
- (void)updateLineIndex:(BOOL)blocks {
    if (self.numbers || self.guides || self.highlightRow || self.folding || blocks || self.edgeMarks.count) {
        if (!self.lines) {
            self.lines = nsh_lines_create();
            [self indexRange:NSMakeRange(0,self.string.length) removed:0];
        }
    } else {
        nsh_lines_free(self.lines);
        self.lines = NULL;
    }
}
- (CGFloat)strip { return self.hasStrip ? self.stripWidth : 0; }
- (CGFloat)numberX { return 12+self.strip; }
- (CGFloat)foldWidth { return self.folding ? self.defaultParagraphStyle.minimumLineHeight : 0; }
- (CGFloat)gutterWidth {
    if (!self.lines || !(self.numbers || self.folding || self.strip>0)) return 0;
    CGFloat width=self.numberX+4+self.foldWidth;
    if (!self.numbers) return width;
    NSUInteger digits = 2;
    for (NSUInteger n = nsh_lines_count(self.lines); n >= 100; n /= 10) digits++;
    CGFloat zero=self.digitWidth>0 ? self.digitWidth : [@"0" sizeWithAttributes:self.baseAttributes].width;
    return ceil(digits*zero)+width;
}
- (void)syncGutter {
    if (!self.gutter || self.gutterClip.hidden) return;
    NSPoint p=NSMakePoint(0,self.enclosingScrollView.contentView.bounds.origin.y);
    if (!NSEqualPoints(p,self.gutterClip.bounds.origin)) [self.gutterClip scrollToPoint:p];
}
- (void)updateGutter {
    CGFloat w = MIN([self gutterWidth],MAX(0,self.host.bounds.size.width-1));
    if (w > 0 && !self.gutter) {
        self.gutter = [NshGutter new];
        self.gutter.editor = self;
        self.gutterClip = [NSClipView new];
        self.gutterClip.drawsBackground=NO;
        self.gutterClip.documentView=self.gutter;
        [self.host addSubview:self.gutterClip];
    }
    self.gutterClip.frame = NSMakeRect(0,0,w,self.host.bounds.size.height);
    self.gutterClip.hidden = w == 0;
    NSRect frame = self.host.bounds;
    frame.origin.x += w;
    frame.size.width -= w;
    NSScrollView *scroll=self.enclosingScrollView;
    NSEdgeInsets bar=self.barInsets;
    bar.left=MAX(0,bar.left-w);
    if (!NSEdgeInsetsEqual(scroll.scrollerInsets,bar)) scroll.scrollerInsets=bar;
    if (!NSEqualRects(scroll.frame,frame)) scroll.frame=frame;
    [self.gutter setNeedsDisplay:YES];
}
- (NSUInteger)indentAt:(NSUInteger)row {
    NSString *text = self.string;
    NSUInteger columns = 0;
    for (NSUInteger at = nsh_lines_start(self.lines,row); at < text.length; at++) {
        unichar c = [text characterAtIndex:at];
        if (c == ' ') columns++;
        else if (c == '\t') columns += self.tabSize-columns%self.tabSize;
        else return c == '\n' ? NSNotFound : columns;
    }
    return NSNotFound;
}
- (NSUInteger)guideCount:(NSUInteger)row {
    if (!self.guides) return 0;
    NSUInteger columns = [self indentAt:row];
    if (columns == NSNotFound) {
        NSUInteger before = row, after = row, left = NSNotFound, right = NSNotFound;
        while (before && left == NSNotFound) left = [self indentAt:--before];
        if (!left || left == NSNotFound) return 0;
        while (++after < nsh_lines_count(self.lines) && right == NSNotFound) right = [self indentAt:after];
        columns = right == NSNotFound ? 0 : MIN(left,right);
    }
    return columns/self.tabSize;
}
- (void)visitRows:(NSRect)area block:(void (^)(NSUInteger,NSRect,BOOL,BOOL))visit {
    if (!self.lines || NSIsEmptyRect(area)) return;
    NSLayoutManager *lm = self.layoutManager;
    NSPoint origin = self.textContainerOrigin;
    NSRect rect = NSOffsetRect(area,-origin.x,-origin.y);
    NSRange glyphs = [lm glyphRangeForBoundingRect:rect inTextContainer:self.textContainer];
    NSMutableIndexSet *active = [NSMutableIndexSet indexSet];
    for (NSValue *value in self.editorRanges)
        [active addIndex:nsh_lines_row(self.lines,NSMaxRange(value.rangeValue))];
    if (glyphs.length) [lm enumerateLineFragmentsForGlyphRange:glyphs
        usingBlock:^(NSRect line,NSRect used,NSTextContainer *container,NSRange range,BOOL *stop) {
            if (!range.length || !NSIntersectsRect(line,rect)) return;
            NSUInteger at = [lm characterIndexForGlyphAtIndex:range.location];
            NSUInteger row = nsh_lines_row(self.lines,at);
            if ([self.hiddenRows containsIndex:row]) return;
            visit(row,NSOffsetRect(line,origin.x,origin.y),at == nsh_lines_start(self.lines,row),[active containsIndex:row]);
        }];
    NSRect extra = lm.extraLineFragmentRect;
    if (NSIntersectsRect(extra,rect)) {
        NSUInteger row = nsh_lines_count(self.lines)-1;
        if ([self.hiddenRows containsIndex:row]) return;
        visit(row,NSOffsetRect(extra,origin.x,origin.y),YES,[active containsIndex:row]);
    }
}
- (void)drawRowBackgrounds:(NSRect)dirty {
    if (!self.highlightRow && !self.guides) return;
    NSColor *bg = editor_color(self.parts[@"activeLine"][@"backgroundColor"]) ?: [NSColor.labelColor colorWithAlphaComponent:.045];
    NSColor *guide = editor_color(self.parts[@"indentGuide"][@"backgroundColor"]) ?: NSColor.separatorColor;
    CGFloat step = self.defaultParagraphStyle.defaultTabInterval;
    NSRect visible = NSIntersectionRect(self.visibleRect,dirty);
    [self visitRows:visible block:^(NSUInteger row,NSRect line,BOOL first,BOOL active) {
        if (active && self.highlightRow) {
            [bg setFill];
            NSRectFillUsingOperation(NSMakeRect(visible.origin.x,line.origin.y,visible.size.width,line.size.height),NSCompositingOperationSourceOver);
        }
        NSUInteger levels = [self guideCount:row];
        if (!levels || step <= 0) return;
        [guide setFill];
        for (NSUInteger i = MAX(0,floor((NSMinX(visible)-line.origin.x)/step)); i < levels; i++) {
            CGFloat x = floor(line.origin.x+i*step);
            if (x >= NSMaxX(visible)) break;
            NSRectFillUsingOperation(NSMakeRect(x,line.origin.y,1,line.size.height),NSCompositingOperationSourceOver);
        }
    }];
}
- (void)paintGutter {
    NSView *g = self.gutter;
    NSColor *bg = editor_color(self.parts[@"gutter"][@"backgroundColor"]);
    if (bg) { [bg setFill]; NSRectFill(g.bounds); }
    editor_fill_paths(self.stripPaths);
    NSFont *font = self.baseAttributes[NSFontAttributeName];
    NSColor *muted = editor_color(self.parts[@"lineNumber"][@"color"]) ?: NSColor.secondaryLabelColor;
    NSColor *ink = editor_color(self.parts[@"activeLineNumber"][@"color"]) ?: self.baseAttributes[NSForegroundColorAttributeName];
    [self visitRows:self.visibleRect block:^(NSUInteger row,NSRect line,BOOL first,BOOL active) {
        if (!first) return;
        CGFloat y = [self convertPoint:line.origin toView:g].y;
        if ([self canFold:row]) {
            NSString *marker = [self.foldHeaders containsIndex:row] ? @"›" : @"⌄";
            NSColor *tint = editor_color(self.parts[@"foldMarker"][@"color"]) ?: muted;
            [marker drawAtPoint:NSMakePoint(g.bounds.size.width-4-(self.foldWidth+[marker sizeWithAttributes:self.baseAttributes].width)/2,y)
                 withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:tint}];
        }
        if (!self.numbers) return;
        NSString *s = [NSString stringWithFormat:@"%lu",(unsigned long)row+1];
        NSDictionary *attrs = @{NSFontAttributeName:font,NSForegroundColorAttributeName:active ? ink : muted};
        NSSize size = [s sizeWithAttributes:attrs];
        [s drawAtPoint:NSMakePoint(g.bounds.size.width-size.width-4-self.foldWidth,y+floor((line.size.height-size.height)/2)) withAttributes:attrs];
    }];
}

// Enumerate the laid out portion only. Tabs occupy the width TextKit
// assigned at this stop. Never insert the display glyphs into storage.
- (BOOL)visitWhitespace:(NSRect)area block:(BOOL (^)(NSString *,NSRect))visit {
    if (NSIsEmptyRect(area) || !self.string.length) return NO;
    NSLayoutManager *lm=self.layoutManager;
    NSPoint origin=self.textContainerOrigin;
    NSRect local=NSOffsetRect(area,-origin.x,-origin.y);
    NSRange glyphs=[lm glyphRangeForBoundingRect:local inTextContainer:self.textContainer];
    NSString *text=self.string;
    NSRange marked=self.markedRange;
    for (NSUInteger g=glyphs.location;g<NSMaxRange(glyphs);) {
        NSRange row;
        NSRect line=[lm lineFragmentRectForGlyphAtIndex:g effectiveRange:&row];
        NSUInteger end=MIN(NSMaxRange(row),NSMaxRange(glyphs));
        if (!NSIntersectsRect(local,line) || [self hiddenAt:[lm characterIndexForGlyphAtIndex:g]]) {
            g=end;
            continue;
        }
        while (g<end) {
            NSUInteger first=g, at=[lm characterIndexForGlyphAtIndex:g++];
            unichar c=[text characterAtIndex:at];
            if ((c!=' ' && c!='\t') || NSLocationInRange(at,marked)) continue;
            if (c==' ') while (g<end) {
                NSUInteger next=[lm characterIndexForGlyphAtIndex:g];
                if ([text characterAtIndex:next]!=' ' || NSLocationInRange(next,marked)) break;
                ++g;
            }
            NSRange run=NSMakeRange(first,g-first);
            NSRect box=[lm boundingRectForGlyphRange:run inTextContainer:self.textContainer];
            if (!NSIntersectsRect(box,local)) continue;
            NSString *mark=c=='\t' ? @"→" : [@"" stringByPaddingToLength:run.length withString:@"·" startingAtIndex:0];
            if (visit(mark,NSOffsetRect(box,origin.x,origin.y))) return YES;
        }
    }
    return NO;
}
- (void)drawWhitespaces:(NSRect)dirty {
    NSColor *ink=editor_color(self.parts[@"whitespace"][@"color"]) ?: [NSColor.secondaryLabelColor colorWithAlphaComponent:.6];
    NSDictionary *attrs=@{NSFontAttributeName:self.baseAttributes[NSFontAttributeName],NSForegroundColorAttributeName:ink};
    [self visitWhitespace:NSIntersectionRect(self.visibleRect,dirty) block:^BOOL(NSString *mark,NSRect rect) {
        [mark drawWithRect:rect options:0 attributes:attrs];
        return NO;
    }];
}
