// Decorations outside the text store. Keep paint order and batch adjacent
// rectangles with identical ink. Scrolling only moves the gutter clip.
static void editor_mark(NSMutableArray *paths, NSDictionary *mark, NSRect rect) {
    if (NSIsEmptyRect(rect)) return;
    NSColor *ink=editor_color(mark[@"color"]) ?: NSColor.labelColor;
    NSArray *last=paths.lastObject;
    if (![last[0] isEqual:ink]) {
        last=@[ink,[NSBezierPath bezierPath]];
        [paths addObject:last];
    }
    [last[1] appendBezierPathWithRect:rect];
}
- (void)setMarks:(NSArray *)marks {
    if ([self.edgeMarks isEqual:marks]) return;
    self.edgeMarks=marks;
    BOOL strip=NO, ruler=NO;
    for (NSDictionary *m in marks) {
        strip |= m[@"gutter"]!=nil;
        ruler |= m[@"ruler"]!=nil;
    }
    self.hasStrip=strip;
    self.hasOverview=ruler;
    if (!ruler) { [self.overview removeFromSuperview]; self.overview=nil; }
    if (!strip) self.stripPaths=nil;
    [self updateLineIndex:self.blockRows!=nil];
    [self layoutEditor];
}
- (NSUInteger)visibleLine:(NSUInteger)line {
    if (![self.hiddenRows containsIndex:line]) return line;
    // Adjacent/nested folded ranges may hide another header.
    do {
        line=[self.foldHeaders indexLessThanIndex:line];
        if (line==NSNotFound) return 0;
    } while ([self.hiddenRows containsIndex:line]);
    return line;
}
- (void)layoutMarks {
    if (!self.lines) return;
    NSEdgeInsets inset=self.enclosingScrollView.scrollerInsets;
    CGFloat track=MAX(0,self.host.bounds.size.height-inset.top-inset.bottom);
    CGFloat scale=track/MAX(1,MAX(track,self.frame.size.height));
    NSDictionary *style=self.parts[@"overviewRuler"];
    CGFloat width=style[@"width"] ? MAX(0,[style[@"width"] doubleValue]) : 14;
    NSMutableArray *strip=[NSMutableArray array], *ruler=[NSMutableArray array];
    NSUInteger count=nsh_lines_count(self.lines);
    for (NSDictionary *m in self.edgeMarks) {
        NSUInteger a=MIN(self.string.length,[m[@"start"] unsignedIntegerValue]);
        NSUInteger b=MIN(self.string.length,[m[@"end"] unsignedIntegerValue]);
        NSUInteger first=nsh_lines_row(self.lines,a);
        NSUInteger start=[self visibleLine:first], end=[self visibleLine:nsh_lines_row(self.lines,b>a?b-1:a)];
        NSUInteger head=nsh_lines_start(self.lines,start);
        NSUInteger tail=end+1<count ? nsh_lines_start(self.lines,end+1)-1 : self.string.length;
        CGFloat top=NSMinY([self caretRect:head]), bottom=NSMaxY([self caretRect:tail]);
        if (m[@"gutter"]) {
            NSRect box=NSMakeRect(12,top,self.strip,bottom-top);
            if ([m[@"gutter"][@"before"] boolValue] && first==start) {
                NSUInteger last=start+1<count ? nsh_lines_start(self.lines,start+1)-1 : self.string.length;
                box.origin.y=(head==a?top:NSMaxY([self caretRect:last]))-1;
                box.size.height=2;
            }
            editor_mark(strip,m[@"gutter"],box);
        }
        if (m[@"ruler"]) {
            NSString *lane=m[@"ruler"][@"lane"];
            CGFloat w=[lane isEqual:@"full"]?width:width/3;
            CGFloat x=[lane isEqual:@"right"]?2*w:([lane isEqual:@"left"] || [lane isEqual:@"full"]?0:w);
            CGFloat h=MAX(6,(bottom-top)*scale);
            editor_mark(ruler,m[@"ruler"],NSMakeRect(x,MIN(top*scale,MAX(0,track-h)),w,h));
        }
    }
    self.stripPaths=strip;
    [self.gutter setNeedsDisplay:YES];
    if (!self.hasOverview) return;
    if (!self.overview) {
        self.overview=[NshOverview new];
        self.overview.clipsToBounds=YES;
        [self.host addSubview:self.overview];
    }
    self.overview.frame=NSMakeRect(self.host.bounds.size.width-width-inset.right,inset.top,width,track);
    self.overview.background=editor_color(style[@"backgroundColor"]);
    self.overview.paths=ruler;
    [self.overview setNeedsDisplay:YES];
}
