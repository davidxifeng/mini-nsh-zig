// Only install a tracker for an editor with pointer callbacks. Hit testing
// is in the document, while popups anchor in the surface's root view.
- (void)configurePointer:(NSDictionary *)spec {
    self.wantsContext = [spec[@"context"] boolValue];
    self.wantsActions = [spec[@"actions"] boolValue];
    self.wantsDefinitions = [spec[@"definitions"] boolValue];
    if (!self.wantsDefinitions) [self clearDefinition];
    self.wantsPress = [spec[@"press"] boolValue] || self.wantsDefinitions;
    self.wantsHover = [spec[@"hover"] boolValue];
    BOOL track = self.wantsHover || self.wantsDefinitions;
    if (track && !self.tracker) {
        self.tracker = [[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseMoved|NSTrackingMouseEnteredAndExited|NSTrackingInVisibleRect|NSTrackingActiveInKeyWindow
            owner:self userInfo:nil];
        [self addTrackingArea:self.tracker];
    } else if (!track && self.tracker) {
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
// Offscreen scripts can target an editor outside its ancestor's viewport.
// A live window must also clip interactions and popups to the ancestor.
- (NSRect)interactionRect {
    NshMacSurface *s=self.host.surfacePtr;
    return s && s->offscreen ? self.enclosingScrollView.contentView.bounds : self.visibleRect;
}
- (NSUInteger)characterUnder:(NSPoint)p {
    if (!self.host || self.host.disabled || self.hasMarkedText || !NSPointInRect(p,self.interactionRect) || !self.string.length) return NSNotFound;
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
    if (!self.host.surfacePtr) return nil;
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
- (void)presentLink:(id)pair {
    NSLayoutManager *lm = self.layoutManager;
    NSRange old = self.definitionLink;
    if (old.length) {
        NSRange range = NSIntersectionRange(old,NSMakeRange(0,self.string.length));
        if (range.length) [lm removeTemporaryAttribute:NSUnderlineStyleAttributeName forCharacterRange:range];
    }
    NSRange link = editor_range(pair,self.string.length);
    if (!link.length) {
        self.definitionWord = self.definitionLink = NSMakeRange(0,0);
    } else if (self.definitionWord.length) {
        self.definitionLink = link;
        [lm addTemporaryAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) forCharacterRange:link];
    }
    [self setNeedsDisplay:YES];
}
- (void)drawDefinition {
    if (!self.definitionLink.length || NSMaxRange(self.definitionLink) > self.string.length) return;
    NSColor *color = editor_color(self.parts[@"definitionLink"][@"backgroundColor"]);
    if (!color) return;
    [color setFill];
    NSRange glyphs = [self.layoutManager glyphRangeForCharacterRange:self.definitionLink actualCharacterRange:NULL];
    [self.layoutManager enumerateEnclosingRectsForGlyphRange:glyphs withinSelectedGlyphRange:NSMakeRange(NSNotFound,0)
        inTextContainer:self.textContainer usingBlock:^(NSRect rect,BOOL *stop) {
            NSRectFillUsingOperation(NSOffsetRect(rect,self.textContainerOrigin.x,self.textContainerOrigin.y),NSCompositingOperationSourceOver);
        }];
}
- (void)clearDefinition {
    if (!self.definitionWord.length) return;
    [self presentLink:nil];
    [self send:@{@"cancelDefinition":@YES}];
}
- (void)checkDefinition:(NSPoint)p flags:(NSEventModifierFlags)flags {
    if (!(flags & NSEventModifierFlagCommand) || (flags & NSEventModifierFlagOption)) {
        [self clearDefinition];
        return;
    }
    NSUInteger at = [self characterUnder:p];
    if (NSLocationInRange(at,self.definitionLink.length ? self.definitionLink : self.definitionWord)) return;
    [self clearDefinition];
    if (at == NSNotFound) return;
    NSRange cluster = [self.string rangeOfComposedCharacterSequenceAtIndex:at];
    if (editor_char_kind(self.string,cluster) != 1) return;
    NSRange word = [self wordAt:cluster];
    self.definitionWord = word;
    [self send:@{@"definition":@{@"offset":@(cluster.location),@"word":@[@(word.location),@(NSMaxRange(word))]}}];
}
- (BOOL)keepCaret:(NSDictionary *)hit clicks:(NSUInteger)count {
    return count == 1 && [hit[@"modifiers"][@"platform"] boolValue] && ![hit[@"modifiers"][@"alt"] boolValue] &&
        NSLocationInRange([hit[@"offset"] unsignedIntegerValue],self.definitionLink);
}
- (void)endHover {
    [self clearDefinition];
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
    if (self.wantsDefinitions) [self checkDefinition:p flags:flags];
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
- (BOOL)requestContextAt:(NSPoint)p {
    if (!self.host.surfacePtr || !self.wantsContext || self.host.disabled || self.hasMarkedText) return NO;
    NSUInteger offset=[self characterIndexForInsertionAtPoint:p];
    if (offset==NSNotFound) return NO;
    NSPoint page=[self convertPoint:p toView:self.host.surfacePtr->root_view];
    [self send:@{@"context":@{@"offset":@(offset),@"x":@(page.x),@"y":@(page.y)}}];
    return YES;
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    if ([self requestContextAt:[self convertPoint:event.locationInWindow fromView:nil]]) return nil;
    return [super menuForEvent:event];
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
    NSDictionary *hit = self.wantsPress ? [self hitText:[self convertPoint:event.locationInWindow fromView:nil]
        flags:event.modifierFlags] : nil;
    BOOL keep = [self keepCaret:hit clicks:event.clickCount];
    [self endHover];
    if (!keep) [super mouseDown:event];
    if (hit) [self send:@{@"press":hit,@"clicks":@(event.clickCount)}];
}
