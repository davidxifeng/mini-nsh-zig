// Only install a tracker for an editor with pointer callbacks. Hit testing
// is in the document, while popups anchor in the surface's root view.
- (void)configurePointer:(NSDictionary *)spec {
    self.wantsPress = [spec[@"press"] boolValue];
    self.wantsHover = [spec[@"hover"] boolValue];
    if (self.wantsHover && !self.tracker) {
        self.tracker = [[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseMoved|NSTrackingMouseEnteredAndExited|NSTrackingInVisibleRect|NSTrackingActiveInKeyWindow
            owner:self userInfo:nil];
        [self addTrackingArea:self.tracker];
    } else if (!self.wantsHover && self.tracker) {
        [self removeTrackingArea:self.tracker];
        self.tracker = nil;
        [self endHover];
    }
}
static int editor_char_kind(NSString *text,NSRange r) {
    unichar c = [text characterAtIndex:r.location];
    if (c == '\n') return -1;
    if (c == '_' || [NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) return 1;
    return [NSCharacterSet.whitespaceCharacterSet characterIsMember:c] ? 2 : 3;
}
- (NSRange)wordAt:(NSRange)cluster {
    NSString *text = self.string;
    int kind = editor_char_kind(text,cluster);
    NSUInteger a = cluster.location, b = NSMaxRange(cluster);
    while (a) {
        NSRange prev = [text rangeOfComposedCharacterSequenceAtIndex:a-1];
        if (editor_char_kind(text,prev) != kind) break;
        a = prev.location;
    }
    while (b < text.length) {
        NSRange next = [text rangeOfComposedCharacterSequenceAtIndex:b];
        if (editor_char_kind(text,next) != kind) break;
        b = NSMaxRange(next);
    }
    return NSMakeRange(a,b-a);
}
- (NSUInteger)characterUnder:(NSPoint)p {
    if (!self.host || self.host.disabled || self.hasMarkedText || !NSPointInRect(p,self.visibleRect) || !self.string.length) return NSNotFound;
    NSPoint origin = self.textContainerOrigin;
    NSPoint local = NSMakePoint(p.x-origin.x,p.y-origin.y);
    NSLayoutManager *lm = self.layoutManager;
    NSUInteger glyph = [lm glyphIndexForPoint:local inTextContainer:self.textContainer];
    if (glyph >= lm.numberOfGlyphs) return NSNotFound;
    NSRange row;
    NSRect used = [lm lineFragmentUsedRectForGlyphAtIndex:glyph effectiveRange:&row];
    if (!NSPointInRect(local,used)) return NSNotFound;
    NSUInteger at = [lm characterIndexForGlyphAtIndex:glyph];
    if (at >= self.string.length || [self.string characterAtIndex:at] == '\n' || [self hiddenAt:at]) return NSNotFound;
    return at;
}
- (NSDictionary *)hitText:(NSPoint)p flags:(NSEventModifierFlags)flags {
    NSUInteger at = [self characterUnder:p];
    if (at == NSNotFound) return nil;
    NSPoint origin = self.textContainerOrigin;
    NSLayoutManager *lm = self.layoutManager;
    NSRange row;
    [lm lineFragmentRectForGlyphAtIndex:[lm glyphIndexForCharacterAtIndex:at] effectiveRange:&row];
    NSRange cluster = [self.string rangeOfComposedCharacterSequenceAtIndex:at];
    NSRange word = [self wordAt:cluster];
    NSRange part = NSIntersectionRange(row,[lm glyphRangeForCharacterRange:word actualCharacterRange:NULL]);
    NSRect rect = [lm boundingRectForGlyphRange:part inTextContainer:self.textContainer];
    NSDictionary *box = [self box:NSOffsetRect(rect,origin.x,origin.y)];
    NSPoint page = [self convertPoint:p toView:self.host.surfacePtr->root_view];
    return @{@"offset":@(cluster.location),@"after":@(NSMaxRange(cluster)),@"word":@[@(word.location),@(NSMaxRange(word))],
        @"pagePosition":@{@"x":@(page.x),@"y":@(page.y)},@"pageBounds":box[@"pageBounds"],
        @"modifiers":@{@"shift":@((BOOL)((flags & NSEventModifierFlagShift)!=0)),@"platform":@((BOOL)((flags & NSEventModifierFlagCommand)!=0)),
            @"control":@((BOOL)((flags & NSEventModifierFlagControl)!=0)),@"alt":@((BOOL)((flags & NSEventModifierFlagOption)!=0)),@"altGraph":@NO}};
}
- (void)endHover {
    [self.hoverTimer invalidate];
    self.hoverTimer = nil;
    if (self.hoverWord.length) [self send:@{@"leave":@YES}];
    self.hoverWord = NSMakeRange(0,0);
}
- (void)reportHover {
    self.hoverTimer = nil;
    NSDictionary *hit = [self hitText:self.hoverPoint flags:self.hoverFlags];
    if (!hit) { [self endHover]; return; }
    self.hoverWord = editor_range(hit[@"word"],self.string.length);
    [self send:@{@"hover":hit}];
}
- (void)pointerMoved:(NSPoint)p flags:(NSEventModifierFlags)flags {
    if (!self.wantsHover) return;
    BOOL same = self.hoverFlags == flags;
    self.hoverPoint = p;
    self.hoverFlags = flags;
    if (self.hoverWord.length) {
        if (same && NSLocationInRange([self characterUnder:p],self.hoverWord)) return;
        [self reportHover];
    } else if (self.hoverTimer) {
        self.hoverTimer.fireDate = [NSDate dateWithTimeIntervalSinceNow:.15];
    } else {
        __weak NshEditor *weak = self;
        self.hoverTimer = [NSTimer scheduledTimerWithTimeInterval:.15 repeats:NO block:^(NSTimer *timer) {
            [weak reportHover];
        }];
    }
}
- (void)mouseMoved:(NSEvent *)event {
    [super mouseMoved:event];
    [self pointerMoved:[self convertPoint:event.locationInWindow fromView:nil] flags:event.modifierFlags];
}
- (void)mouseExited:(NSEvent *)event {
    [super mouseExited:event];
    if (event.trackingArea == self.tracker) [self endHover];
}
- (void)mouseDown:(NSEvent *)event {
    [self endHover];
    NSDictionary *hit = self.wantsPress ? [self hitText:[self convertPoint:event.locationInWindow fromView:nil]
        flags:event.modifierFlags] : nil;
    [super mouseDown:event];
    if (hit) [self send:@{@"press":hit,@"clicks":@(event.clickCount)}];
}
