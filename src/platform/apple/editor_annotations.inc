// TextKit keeps the original UTF-16 store. A visible label reserves one
// control glyph's width, and suppresses the other glyphs in its range.
static NSColor *editor_color(id hex) {
    if (![hex isKindOfClass:NSString.class] || ![hex hasPrefix:@"#"] ||
        ([hex length] != 7 && [hex length] != 9)) return nil;
    unsigned int rgba;
    if (![[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgba]) return nil;
    if ([hex length] == 7) rgba = (rgba << 8) | 255;
    return [NSColor colorWithSRGBRed:(rgba>>24)/255.0 green:((rgba>>16)&255)/255.0
                               blue:((rgba>>8)&255)/255.0 alpha:(rgba&255)/255.0];
}

- (void)applyAnnotations:(NSArray *)runs {
    NSTextStorage *store = self.textStorage;
    NSRange all = NSMakeRange(0,store.length);
    [store beginEditing];
    // Reset only previously annotated spans. Search uses temporary attributes
    // and stays independent of provider colors, warnings and label visibility.
    if (self.annotations.count) {
        [store enumerateAttribute:@"NshAnnotated" inRange:all options:NSAttributedStringEnumerationReverse
                       usingBlock:^(id value,NSRange r,BOOL *stop) {
            if (value) [store setAttributes:self.baseAttributes range:r];
        }];
    }
    self.annotations = runs;
    BOOL badges = NO;
    for (NSDictionary *run in runs) {
        NSRange r = editor_range(run[@"range"],store.length);
        if (r.location == NSNotFound) continue;
        NSString *severity = run[@"severity"];
        if (!r.length && severity && store.length) {
            NSUInteger at = r.location;
            if (at && (at == store.length || [store.string characterAtIndex:at] == '\n')) --at;
            r = [store.string rangeOfComposedCharacterSequenceAtIndex:at];
        }
        if (!r.length) continue;
        NSMutableDictionary *attrs = [@{@"NshAnnotated":@YES} mutableCopy];
        NSDictionary *style = run[@"style"];
        NSColor *fg = editor_color(style[@"color"]), *bg = editor_color(style[@"backgroundColor"]);
        if (!fg && run[@"token"]) fg = syntax_color([syntax_names() indexOfObject:run[@"token"]],self.syntaxDark);
        if (fg) attrs[NSForegroundColorAttributeName] = fg;
        if (bg) attrs[NSBackgroundColorAttributeName] = bg;
        if (severity) {
            NSColor *color = [severity isEqual:@"warning"] ? NSColor.systemOrangeColor :
                [severity isEqual:@"info"] ? NSColor.systemBlueColor :
                [severity isEqual:@"hint"] ? NSColor.secondaryLabelColor : NSColor.systemRedColor;
            attrs[@"NshDiagnostic"] = @{@"severity":severity,@"start":@(r.location)};
            attrs[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle|NSUnderlinePatternDot);
            attrs[NSUnderlineColorAttributeName] = color;
            attrs[NSToolTipAttributeName] = run[@"message"];
            if ([run[@"deprecated"] boolValue]) attrs[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
            if (!fg && [run[@"unnecessary"] boolValue]) attrs[NSForegroundColorAttributeName] = NSColor.secondaryLabelColor;
        }
        if (attrs[NSForegroundColorAttributeName]) attrs[@"NshInk"] = @YES;
        NSFont *base = self.baseAttributes[NSFontAttributeName];
        BOOL bold = [style[@"bold"] boolValue] || [style[@"fontWeight"] integerValue] >= 600 ||
            [style[@"fontWeight"] isEqual:@"bold"];
        BOOL italic = [style[@"fontStyle"] isEqual:@"italic"];
        if (run[@"family"] || run[@"size"] || bold || italic) {
            CGFloat size = run[@"size"] ? MAX(1,MIN(512,[run[@"size"] doubleValue])) : base.pointSize;
            NSFont *font = run[@"family"] || run[@"size"] ?
                [NSFont fontWithName:run[@"family"] ?: base.fontName size:size] ?: base : base;
            NSFontManager *manager = NSFontManager.sharedFontManager;
            if (bold) font = [manager convertFont:font toHaveTrait:NSBoldFontMask];
            if (italic) {
                font = [manager convertFont:font toHaveTrait:NSItalicFontMask];
                if (!([manager traitsOfFont:font] & NSItalicFontMask)) attrs[NSObliquenessAttributeName] = @0.2;
            }
            attrs[NSFontAttributeName] = font;
        }
        if (run[@"label"] && [store.string rangeOfString:@"\n" options:0 range:r].location == NSNotFound) {
            NSRange clear;
            if (![store attribute:@"NshBadge" atIndex:r.location longestEffectiveRange:&clear inRange:r] &&
                NSEqualRanges(clear,r)) {
                NSDictionary *box = run[@"box"];
                CGFloat pad = MAX(0,[box[@"paddingHorizontal"] ?: box[@"padding"] doubleValue]);
                NSFont *font = [NSFont systemFontOfSize:base.pointSize weight:NSFontWeightMedium];
                NSDictionary *ink = @{NSFontAttributeName:font,NSForegroundColorAttributeName:
                    editor_color(box[@"color"]) ?: self.baseAttributes[NSForegroundColorAttributeName]};
                NSAttributedString *label = [[NSAttributedString alloc] initWithString:run[@"label"] attributes:ink];
                attrs[@"NshBadge"] = @{@"text":label,@"width":@(ceil(label.size.width)+2*pad),@"pad":@(pad),
                    @"bg":editor_color(box[@"backgroundColor"]) ?: NSColor.clearColor,@"radius":box[@"borderRadius"] ?: @0,
                    @"start":@(r.location)};
                badges = YES;
            }
        }
        [store addAttributes:attrs range:r];
    }
    self.revealedSelections = badges && self.editingLabels ? self.selectedRanges : nil;
    self.hasBadges = badges;
    self.layoutManager.delegate = badges || self.syntax || self.hiddenRows.count ? self : nil;
    [store endEditing];
    self.typingAttributes = self.baseAttributes;
    [self invalidateEditor];
    [self setNeedsDisplay:YES];
}

- (BOOL)showBadge:(NSRange)range {
    for (NSValue *value in self.revealedSelections) {
        NSRange r = value.rangeValue;
        if (r.location <= NSMaxRange(range) && NSMaxRange(r) >= range.location) return NO;
    }
    return YES;
}
- (void)revealLabels {
    if (!self.hasBadges) return;
    NSArray *old = self.revealedSelections;
    self.revealedSelections = self.editingLabels ? self.selectedRanges : nil;
    if ([old isEqual:self.revealedSelections]) return;
    // Visit only spans touched by the old or new selection.
    for (NSArray *ranges in @[old ?: @[],self.revealedSelections ?: @[]]) {
        for (NSValue *v in ranges) {
            NSRange r = v.rangeValue;
            NSUInteger a = r.location ? r.location-1 : 0, b = MIN(self.string.length,NSMaxRange(r)+1);
            if (a >= b) continue;
            for (NSUInteger i = a; i < b;) {
                NSRange span;
                id badge = [self.textStorage attribute:@"NshBadge" atIndex:i longestEffectiveRange:&span
                                               inRange:NSMakeRange(0,self.string.length)];
                if (badge) {
                    [self.layoutManager invalidateGlyphsForCharacterRange:span changeInLength:0 actualCharacterRange:NULL];
                    [self invalidateEditor];
                    [self setNeedsDisplay:YES];
                }
                i = NSMaxRange(span);
            }
        }
    }
}
- (NSUInteger)layoutManager:(NSLayoutManager *)manager shouldGenerateGlyphs:(const CGGlyph *)glyphs
                 properties:(const NSGlyphProperty *)props characterIndexes:(const NSUInteger *)indexes
                       font:(NSFont *)font forGlyphRange:(NSRange)glyphRange {
    if (!self.hasBadges && !self.hiddenRows.count) return 0;
    NSGlyphProperty *modified = NULL;
    NSRange span = NSMakeRange(0,0);
    BOOL replace = NO, hidden = NO;
    NSUInteger nextLine = 0;
    for (NSUInteger i = 0; i < glyphRange.length; ++i) {
        NSUInteger at = indexes[i];
        if (self.hiddenRows.count && self.lines && at >= nextLine) {
            NSUInteger row = nsh_lines_row(self.lines,at);
            hidden = [self.hiddenRows containsIndex:row];
            nextLine = row+1 < nsh_lines_count(self.lines) ? nsh_lines_start(self.lines,row+1) : NSUIntegerMax;
        }
        if (!hidden && self.hasBadges && !NSLocationInRange(at,span)) {
            id badge = [self.textStorage attribute:@"NshBadge" atIndex:at longestEffectiveRange:&span
                                           inRange:NSMakeRange(0,self.string.length)];
            replace = badge && [self showBadge:span];
        }
        if (hidden ? [self.string characterAtIndex:at] == '\n' : !replace) continue;
        if (!modified) {
            modified = malloc(glyphRange.length*sizeof(*modified));
            if (!modified) return 0;
            memcpy(modified,props,glyphRange.length*sizeof(*modified));
        }
        modified[i] = !hidden && at == span.location && (!i || indexes[i-1] != at) ? NSGlyphPropertyControlCharacter : NSGlyphPropertyNull;
    }
    if (!modified) return 0;
    [manager setGlyphs:glyphs properties:modified characterIndexes:indexes font:font forGlyphRange:glyphRange];
    free(modified);
    return glyphRange.length;
}
- (NSControlCharacterAction)layoutManager:(NSLayoutManager *)manager shouldUseAction:(NSControlCharacterAction)action
               forControlCharacterAtIndex:(NSUInteger)at {
    if (!self.hasBadges) return action;
    NSRange span;
    id badge = [self.textStorage attribute:@"NshBadge" atIndex:at longestEffectiveRange:&span inRange:NSMakeRange(0,self.string.length)];
    return badge && [self showBadge:span] ? NSControlCharacterActionWhitespace : action;
}
- (NSRect)layoutManager:(NSLayoutManager *)manager boundingBoxForControlGlyphAtIndex:(NSUInteger)glyph
       forTextContainer:(NSTextContainer *)container proposedLineFragment:(NSRect)line
          glyphPosition:(NSPoint)point characterIndex:(NSUInteger)at {
    NSDictionary *badge = [self.textStorage attribute:@"NshBadge" atIndex:at effectiveRange:NULL];
    return NSMakeRect(0,0,[badge[@"width"] doubleValue],0);
}
- (void)drawBadges:(NSRect)dirty {
    NSLayoutManager *manager = self.layoutManager;
    if (!self.hasBadges) return;
    NSPoint origin = self.textContainerOrigin;
    NSRange glyphs = [manager glyphRangeForBoundingRect:NSOffsetRect(dirty,-origin.x,-origin.y) inTextContainer:self.textContainer];
    NSRange visible = [manager characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    [self.textStorage enumerateAttribute:@"NshBadge" inRange:visible options:0 usingBlock:^(NSDictionary *badge,NSRange r,BOOL *stop) {
        if (!badge || [self hiddenAt:r.location] || ![self showBadge:r]) return;
        NSAttributedString *text = badge[@"text"];
        NSRect caret = [self caretRect:r.location];
        CGFloat radius = [badge[@"radius"] doubleValue];
        NSRect rect = NSMakeRect(NSMinX(caret),NSMidY(caret)-text.size.height/2+1,[badge[@"width"] doubleValue],text.size.height);
        [badge[@"bg"] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
        [text drawAtPoint:NSMakePoint(rect.origin.x+[badge[@"pad"] doubleValue],rect.origin.y)];
    }];
}
