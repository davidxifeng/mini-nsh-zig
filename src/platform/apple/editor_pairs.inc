// Work in original UTF-16 coordinates until every caret has a plan.
// AppKit owns normal typing, pastes and composition. Special edits are
// applied from the end and reported as one change to the JS undo stack.
extern unichar nsh_editor_pair(unichar,unichar,uint8_t,bool,bool,bool);
extern bool nsh_editor_empty_pair(unichar,unichar,uint8_t);
extern NSUInteger nsh_editor_find_open(const unichar *,NSUInteger,unichar,NSUInteger *);

// NSTextView drops additional zero-length selections. Preserve them for
// subsequent input and let AppKit draw the primary insertion point.
- (NSArray *)editorRanges { return self.caretRanges ?: self.selectedRanges; }
- (void)setEditorRanges:(NSArray *)ranges {
    self.caretRanges = nil;
    self.selectedRanges = ranges;
    if (ranges.count > 1 && ![self.selectedRanges isEqual:ranges]) {
        self.caretRanges = ranges;
        if (![ranges.lastObject rangeValue].length) self.selectedRange = [ranges.lastObject rangeValue];
        [self setNeedsDisplay:YES];
    }
}
- (NSUInteger)startOfLineAt:(NSUInteger)at {
    if (self.lines) return nsh_lines_start(self.lines,nsh_lines_row(self.lines,at));
    NSRange lf = [self.string rangeOfString:@"\n" options:NSBackwardsSearch range:NSMakeRange(0,at)];
    return lf.location == NSNotFound ? 0 : NSMaxRange(lf);
}
- (NSString *)indentForCloser:(unichar)close range:(NSRange *)range {
    NSString *s = self.string;
    NSUInteger at = range->location, start = [self startOfLineAt:at];
    if (at == start) return nil;
    for (NSUInteger i = start; i < at; ++i) {
        unichar c = [s characterAtIndex:i];
        if (c != ' ' && c != '\t') return nil;
    }
    // Match nsh's bounded lookbehind without copying the document.
    NSUInteger end = start, depth = 0, limit = start-MIN(start,100000);
    unichar chunk[512];
    while (end > limit) {
        NSUInteger n = MIN(end-limit,512);
        end -= n;
        [s getCharacters:chunk range:NSMakeRange(end,n)];
        NSUInteger match = nsh_editor_find_open(chunk,n,close,&depth);
        if (match == n) continue;
        NSUInteger line = [self startOfLineAt:end+match], i = line;
        while (i < end+match && ([s characterAtIndex:i] == ' ' || [s characterAtIndex:i] == '\t')) ++i;
        *range = NSMakeRange(start,at-start);
        return [s substringWithRange:NSMakeRange(line,i-line)];
    }
    NSUInteger spaces = 0;
    while (spaces < at-start && [s characterAtIndex:at-spaces-1] == ' ') ++spaces;
    NSUInteger remove = spaces ? (spaces-1)%self.tabSize+1 : 1;
    *range = NSMakeRange(at-remove,remove);
    return @"";
}
- (BOOL)previousWordAt:(NSUInteger)at {
    if (!at) return NO;
    NSString *s = self.string;
    unichar c = [s characterAtIndex:at-1];
    if (c == '_' || (self.wordExtras && [self.wordExtras characterIsMember:c])) return YES;
    if (at > 1 && CFStringIsSurrogateLowCharacter(c)) {
        unichar high = [s characterAtIndex:at-2];
        if (CFStringIsSurrogateHighCharacter(high))
            return [NSCharacterSet.alphanumericCharacterSet longCharacterIsMember:CFStringGetLongCharacterForSurrogatePair(high,c)];
    }
    return [NSCharacterSet.alphanumericCharacterSet characterIsMember:c];
}
- (NSRange)backwardRange:(NSUInteger)at {
    if (!at) return NSMakeRange(0,0);
    NSString *s = self.string;
    unichar c = [s characterAtIndex:at-1];
    if (self.pairs && at < s.length && nsh_editor_empty_pair(c,[s characterAtIndex:at],self.quotes))
        return NSMakeRange(at-1,2);
    if (c == ' ') {
        NSUInteger start = [self startOfLineAt:at], i = start;
        while (i < at && [s characterAtIndex:i] == ' ') ++i;
        if (i == at) {
            NSUInteger n = (at-start-1)%self.tabSize+1;
            return NSMakeRange(at-n,n);
        }
    }
    return [s rangeOfComposedCharacterSequenceAtIndex:at-1];
}
- (BOOL)editTyping:(NSString *)typed literal:(BOOL)literal {
    BOOL deleting = typed == nil;
    unichar c = deleting || literal ? 0 : [typed characterAtIndex:0];
    BOOL closer = c == ')' || c == ']' || c == '}';
    if (!deleting && !self.caretRanges && !self.pairs && !(closer && self.closerIndent)) return NO;
    NSString *s = self.string;
    NSMutableArray *ranges = [NSMutableArray array], *texts = [NSMutableArray array], *carets = [NSMutableArray array];
    NSInteger shift = 0;
    NSUInteger last = 0;
    NSArray *targets = self.editorRanges;
    if (targets.count > 1) targets = [targets sortedArrayUsingComparator:^NSComparisonResult(NSValue *a,NSValue *b) {
        return a.rangeValue.location < b.rangeValue.location ? NSOrderedAscending :
               a.rangeValue.location > b.rangeValue.location ? NSOrderedDescending : NSOrderedSame;
    }];
    for (NSValue *v in targets) {
        NSRange r = v.rangeValue;
        NSUInteger a = r.location, length = 0;
        NSString *text = typed;
        BOOL wrap = NO;
        if (deleting) {
            if (!r.length) r = [self backwardRange:a];
            text = @"";
        } else if (!literal) {
            unichar next = a == s.length ? 0 : [s characterAtIndex:a];
            unichar pair = self.pairs ? nsh_editor_pair(c,next,self.quotes,r.length != 0,
                !r.length && [self previousWordAt:a],[NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:next]) : 0;
            if (pair == 0xffff) {
                [carets addObject:[NSValue valueWithRange:NSMakeRange(a+shift+1,0)]];
                continue;
            }
            if (pair) {
                text = [NSString stringWithFormat:@"%@%@%C",typed,[s substringWithRange:r],pair];
                wrap = YES;
                length = r.length;
            } else if (closer && !r.length && self.closerIndent) {
                NSString *indent = [self indentForCloser:c range:&r];
                if (indent) text = [indent stringByAppendingString:typed];
            }
        }
        if (r.location < last) continue;
        last = NSMaxRange(r);
        NSUInteger result = r.location+shift+(wrap ? 1 : text.length);
        [carets addObject:[NSValue valueWithRange:NSMakeRange(result,length)]];
        if (!r.length && !text.length) continue;
        [ranges addObject:[NSValue valueWithRange:r]];
        [texts addObject:text];
        shift += (NSInteger)text.length-(NSInteger)r.length;
    }
    if (!ranges.count) {
        if (carets.count) {
            self.transactions++;
            [self setEditorRanges:carets];
            self.transactions--;
            [self publishNativeSelection];
        }
        return YES;
    }
    if (![self shouldChangeTextInRanges:ranges replacementStrings:texts]) return YES;
    self.transactions++;
    [self.textStorage beginEditing];
    for (NSUInteger i = ranges.count; i-- > 0;) {
        NSAttributedString *str = [[NSAttributedString alloc] initWithString:texts[i] attributes:self.baseAttributes];
        [self.textStorage replaceCharactersInRange:[ranges[i] rangeValue] withAttributedString:str];
    }
    [self.textStorage endEditing];
    [self setEditorRanges:carets];
    self.typingAttributes = self.baseAttributes;
    [self didChangeText];
    self.transactions--;
    [self flushEdit];
    return YES;
}
- (void)deleteBackward:(id)sender {
    if (!self.editable) return;
    if (self.composing || self.hasMarkedText) [super deleteBackward:sender];
    else [self editTyping:nil literal:NO];
}
- (void)paste:(id)sender {
    if (self.richGeometry) {
        NshMacSurface *s = self.host.surfacePtr;
        if (!self.editable || !s || s->offscreen || self.host.disabled) return;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        post_paste(self.host,[board stringForType:NSPasteboardTypeString],
                   [board stringForType:NSPasteboardTypeHTML],board.pasteboardItems);
        return;
    }
    self.pasting = YES;
    [super paste:sender];
    self.pasting = NO;
}
- (void)pasteAsPlainText:(id)sender {
    self.pasting = YES;
    [super pasteAsPlainText:sender];
    self.pasting = NO;
}
