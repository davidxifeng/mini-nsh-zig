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

// Ordered, non-overlapping provider spans can be reused after an edit.
// TextKit has already moved attributes outside the replacement. Match
// unchanged runs from either end in the old and new UTF-16 coordinates.
static BOOL editor_ordered_marks(NSArray *runs,NSUInteger length) {
    NSUInteger last = 0;
    for (NSDictionary *run in runs) {
        if (run[@"label"] || run[@"severity"]) return NO;
        NSRange r = editor_range(run[@"range"],length);
        if (!r.length || r.location < last) return NO;
        last = NSMaxRange(r);
    }
    return YES;
}
static BOOL editor_same_mark(NSDictionary *a,NSDictionary *b) {
    if (![a[@"style"] isEqual:b[@"style"]]) return NO;
    for (NSString *name in @[@"token",@"size",@"family"]) {
        if (a[name] != b[name] && ![a[name] isEqual:b[name]]) return NO;
    }
    return YES;
}
- (void)recordAnnotationChange:(NSRange)range delta:(NSInteger)delta {
    if (!self.annotations.count) return;
    if (self.annotationEdited) {
        NSUInteger start = MIN(range.location,self.annotationChange.location);
        NSInteger end = MAX((NSInteger)NSMaxRange(range),(NSInteger)NSMaxRange(self.annotationChange)+delta);
        self.annotationChange = NSMakeRange(start,end-start);
    } else {
        self.annotationEdited = YES;
        self.annotationChange = range;
    }
    self.annotationDelta += delta;
}
- (void)updatePaintDelegate {
    id<NSLayoutManagerDelegate> delegate = self.syntax || self.hasBadges || self.paintOverrides || self.baseOverride ? self : nil;
    if (self.layoutManager.delegate != delegate) self.layoutManager.delegate = delegate;
}

// Validate the whole slice before writing. A changed weight, a disappearing
// color or a moved range needs normal attribute installation. Temporary
// attributes follow edits in TextKit, independently of the JS provider.
- (BOOL)repaintAnnotations:(NSArray *)runs slice:(NSRange)slice {
    NSMutableDictionary *colors = [NSMutableDictionary dictionary];
    for (NSUInteger i = slice.location; i < NSMaxRange(slice); i++) {
        NSDictionary *a = self.annotations[i], *b = runs[i];
        if ([a isEqual:b]) continue;
        if (![a[@"range"] isEqual:b[@"range"]] || a[@"token"] || b[@"token"] ||
            a[@"family"] || b[@"family"] || a[@"size"] || b[@"size"]) return NO;
        NSDictionary *old = a[@"style"], *style = b[@"style"];
        if (old.count != style.count) return NO;
        for (NSString *key in old) {
            if (!style[key]) return NO;
            if (![key isEqual:@"color"] && ![key isEqual:@"backgroundColor"] && ![old[key] isEqual:style[key]]) return NO;
        }
        // Syntax suppression depends on the original foreground being valid.
        if (old[@"color"] && ![self.textStorage attribute:@"NshInk"
                atIndex:editor_range(a[@"range"],self.string.length).location effectiveRange:NULL]) return NO;
        if (colors[style]) continue;
        NSColor *fg = editor_color(style[@"color"]), *bg = editor_color(style[@"backgroundColor"]);
        if ((style[@"color"] && !fg) || (style[@"backgroundColor"] && !bg)) return NO;
        NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
        if (fg) attrs[NSForegroundColorAttributeName] = fg;
        if (bg) attrs[NSBackgroundColorAttributeName] = bg;
        colors[style] = attrs;
    }
    self.paintOverrides = YES;
    [self updatePaintDelegate];
    for (NSUInteger i = slice.location; i < NSMaxRange(slice); i++) {
        NSDictionary *run = runs[i];
        if ([self.annotations[i] isEqual:run]) continue;
        NSRange r = editor_range(run[@"range"],self.string.length);
        [self.layoutManager addTemporaryAttribute:@"NshPaint" value:colors[run[@"style"]] forCharacterRange:r];
    }
    self.annotations = runs;
    self.refreshedRuns = 0;
    [self setNeedsDisplay:YES];
    return YES;
}
- (void)refreshAnnotations:(NSArray *)runs {
    NSArray *old = self.annotations;
    NSUInteger length = self.string.length, before = length-self.annotationDelta;
    if (!old.count || !runs.count || !editor_ordered_marks(old,before) || !editor_ordered_marks(runs,length)) {
        [self applyAnnotations:runs];
        return;
    }
    NSUInteger left = 0, right = length, first = 0, next = runs.count, prior = old.count;
    while (first < next && first < prior) {
        NSRange r = editor_range(runs[first][@"range"],length);
        if ((self.annotationEdited && NSMaxRange(r) > self.annotationChange.location) ||
            ![runs[first] isEqual:old[first]]) break;
        left = NSMaxRange(r);
        ++first;
    }
    while (next > first && prior > first) {
        NSDictionary *a = old[prior-1], *b = runs[next-1];
        NSRange r = editor_range(b[@"range"],length), previous = editor_range(a[@"range"],before);
        if ((self.annotationEdited && r.location < NSMaxRange(self.annotationChange)) ||
            previous.location+self.annotationDelta != r.location || r.length != previous.length ||
            !editor_same_mark(a,b)) break;
        right = r.location;
        --next;
        --prior;
    }
    if (!self.annotationEdited && first == runs.count && first == old.count) {
        self.refreshedRuns = 0;
        return;
    }
    NSRange slice = NSMakeRange(first,next-first);
    if (!self.annotationEdited && next == prior && [self repaintAnnotations:runs slice:slice]) return;
    [self installAnnotations:runs slice:slice clear:NSMakeRange(left,right-left)];
}
- (void)applyAnnotations:(NSArray *)runs {
    [self installAnnotations:runs slice:NSMakeRange(0,runs.count) clear:NSMakeRange(0,self.string.length)];
}
- (void)installAnnotations:(NSArray *)runs slice:(NSRange)slice clear:(NSRange)clear {
    self.annotationEdited = NO;
    self.annotationDelta = 0;
    self.refreshedRuns = slice.length;
    NSTextStorage *store = self.textStorage;
    if (self.paintOverrides) {
        if (clear.length) [self.layoutManager removeTemporaryAttribute:@"NshPaint" forCharacterRange:clear];
        if (clear.length == store.length) self.paintOverrides = NO;
    }
    [store beginEditing];
    // Reset only previously annotated spans. Search uses temporary attributes
    // and stays independent of provider colors, warnings and label visibility.
    if (self.annotations.count && clear.length) {
        [store enumerateAttribute:@"NshAnnotated" inRange:clear options:NSAttributedStringEnumerationReverse
                       usingBlock:^(id value,NSRange r,BOOL *stop) {
            if (value) [store setAttributes:self.baseAttributes range:r];
        }];
    }
    self.annotations = runs;
    if (clear.length == store.length) self.scaledRows = NO;
    BOOL badges = NO;
    NSMutableDictionary *styles = [NSMutableDictionary dictionary];
    for (NSUInteger i = slice.location; i < NSMaxRange(slice); i++) {
        NSDictionary *run = runs[i];
        NSRange r = editor_range(run[@"range"],store.length);
        if (r.location == NSNotFound) continue;
        NSString *severity = run[@"severity"];
        if (!r.length && severity && store.length) {
            NSUInteger at = r.location;
            if (at && (at == store.length || [store.string characterAtIndex:at] == '\n')) --at;
            r = [store.string rangeOfComposedCharacterSequenceAtIndex:at];
        }
        if (!r.length) continue;
        NSDictionary *style = run[@"style"];
        BOOL reusable = style && !severity && !run[@"token"] && !run[@"label"] && !run[@"size"] && !run[@"family"];
        NSDictionary *prior = reusable ? styles[style] : nil;
        if (prior) {
            [store addAttributes:prior range:r];
            continue;
        }
        NSMutableDictionary *attrs = [@{@"NshAnnotated":@YES} mutableCopy];
        NSColor *fg = editor_color(style[@"color"]), *bg = editor_color(style[@"backgroundColor"]);
        if (!fg && run[@"token"]) fg = syntax_color([syntax_names() indexOfObject:run[@"token"]],self.syntaxDark);
        if (fg) attrs[NSForegroundColorAttributeName] = fg;
        if (bg) attrs[NSBackgroundColorAttributeName] = bg;
        NSArray *extent = style[@"__richSize"];
        if (self.richGeometry && [extent isKindOfClass:NSArray.class] && extent.count == 2 &&
            r.length == 1 && [store.string characterAtIndex:r.location] == NSAttachmentCharacter) {
            NshInlineBox *box = [NshInlineBox new];
            box.extent = NSMakeSize(MAX(1,MIN(32768,[extent[0] doubleValue])),MAX(1,MIN(32768,[extent[1] doubleValue])));
            NSTextAttachment *attachment = [[NSTextAttachment alloc] initWithFileWrapper:nil];
            attachment.attachmentCell = box;
            attrs[NSAttachmentAttributeName] = attachment;
        }
        if ([style[@"textDecorationLine"] isEqual:@"line-through"]) attrs[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
        if ([style[@"textDecorationLine"] isEqual:@"underline"]) attrs[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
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
            if (size > base.pointSize && base.pointSize > 0) {
                attrs[@"NshRowHeight"] = @(ceil(self.defaultParagraphStyle.minimumLineHeight*size/base.pointSize));
                self.scaledRows = YES;
            }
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
        if (reusable && styles.count < 128) styles[style] = attrs;
        [store addAttributes:attrs range:r];
    }
    self.revealedSelections = badges && self.editingLabels ? self.editorRanges : nil;
    self.hasBadges = badges;
    [self updatePaintDelegate];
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
    self.revealedSelections = self.editingLabels ? self.editorRanges : nil;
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
    if (!self.hasBadges) return 0;
    NSGlyphProperty *modified = NULL;
    NSRange span = NSMakeRange(0,0);
    BOOL replace = NO;
    for (NSUInteger i = 0; i < glyphRange.length; ++i) {
        NSUInteger at = indexes[i];
        if (!NSLocationInRange(at,span)) {
            id badge = [self.textStorage attribute:@"NshBadge" atIndex:at longestEffectiveRange:&span
                                           inRange:NSMakeRange(0,self.string.length)];
            replace = badge && [self showBadge:span];
        }
        if (!replace) continue;
        if (!modified) {
            modified = malloc(glyphRange.length*sizeof(*modified));
            if (!modified) return 0;
            memcpy(modified,props,glyphRange.length*sizeof(*modified));
        }
        modified[i] = at == span.location && (!i || indexes[i-1] != at) ? NSGlyphPropertyControlCharacter : NSGlyphPropertyNull;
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
