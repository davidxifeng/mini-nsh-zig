// TextKit owns the glyphs, selection and input method. A run of single-cell
// code in the system monospace face needs no wrapping or shaping decisions.
// Keep the system typesetter for all other paragraphs in the same document.
typedef struct { NSUInteger offset, cells; double width; } NshEditorFragment;
extern NSUInteger nsh_editor_fragments(const unichar *,NSUInteger,double,double,NshEditorFragment *,NSUInteger);
@interface NshEditorTypesetter : NSATSTypesetter
@property(nonatomic,weak) NshEditor *editor;
@property(nonatomic) CGFloat cell, rowHeight, baseline;
@property(nonatomic) NSUInteger simpleRows, batchRows;
- (NSUInteger)placeParagraph:(NSPoint *)point;
@end

@implementation NshEditorTypesetter
// Match Editor's face_font for each displayed row. Wrapped fragments of
// the same paragraph can contain different decoration sizes.
- (void)willSetLineFragmentRect:(NSRect *)line forGlyphRange:(NSRange)glyphs usedRect:(NSRect *)used
                 baselineOffset:(CGFloat *)baseline {
    if (!self.editor.scaledRows || !glyphs.length || !line->size.height) return;
    NSLayoutManager *lm = self.layoutManager;
    NSRange chars = [lm characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    __block CGFloat height = line->size.height;
    [lm.textStorage enumerateAttribute:@"NshRowHeight" inRange:chars options:NSAttributedStringEnumerationLongestEffectiveRangeNotRequired
                            usingBlock:^(NSNumber *value,NSRange range,BOOL *stop) {
        if (value) height = MAX(height,value.doubleValue);
    }];
    CGFloat extra = height-line->size.height;
    if (extra <= 0) return;
    line->size.height = height;
    used->size.height += extra;
    *baseline += extra/2;
}

// A single TextKit request can cover many paragraphs. Use a bounded stack
// buffer and stop at the first incomplete, wrapped or complex line. Let the
// native paragraph path handle the final line and extra caret fragment.
- (NSRange)layoutCharactersInRange:(NSRange)range forLayoutManager:(NSLayoutManager *)lm
      maximumNumberOfLineFragments:(NSUInteger)maximum {
    NshEditor *editor = self.editor;
    NSString *text = lm.textStorage.string;
    if (!_cell || !editor || !maximum || editor.composing || editor.hasMarkedText ||
        editor.annotations.count || range.location >= text.length || !range.length ||
        (range.location && [text characterAtIndex:range.location-1] != '\n'))
        return [super layoutCharactersInRange:range forLayoutManager:lm maximumNumberOfLineFragments:maximum];
    NSTextContainer *container = lm.textContainers.firstObject;
    CGFloat available = MIN(1e7,container.size.width);
    unichar units[4096];
    NshEditorFragment runs[128];
    NSUInteger len = MIN(4096,MIN(range.length,text.length-range.location-1));
    [text getCharacters:units range:NSMakeRange(range.location,len)];
    NSUInteger count = nsh_editor_fragments(units,len,_cell,available,runs,MIN(128,maximum));
    if (!count) return [super layoutCharactersInRange:range forLayoutManager:lm maximumNumberOfLineFragments:maximum];
    NSRange chars = NSMakeRange(range.location,runs[count-1].offset+runs[count-1].cells+1),actual;
    NSRange glyphs = [lm glyphRangeForCharacterRange:chars actualCharacterRange:&actual];
    if (glyphs.length != chars.length || !NSEqualRanges(chars,actual))
        return [super layoutCharactersInRange:range forLayoutManager:lm maximumNumberOfLineFragments:maximum];
    CGFloat y = 0;
    if (glyphs.location) {
        NSRange prev = NSMakeRange(0,0);
        NSRect before = [lm lineFragmentRectForGlyphAtIndex:glyphs.location-1 effectiveRange:&prev withoutAdditionalLayout:YES];
        if (!prev.length || NSMaxRange(prev) != glyphs.location)
            return [super layoutCharactersInRange:range forLayoutManager:lm maximumNumberOfLineFragments:maximum];
        y = NSMaxY(before);
    }
    NSIndexSet *hidden = editor.hiddenRows;
    NSDictionary *gaps=editor.blockGaps;
    NSUInteger row = (hidden.count || gaps.count) && editor.lines ? nsh_lines_row(editor.lines,range.location) : 0;
    if (row && ![hidden containsIndex:row-1]) y+=[gaps[@(row-1)][2] doubleValue];
    [lm setTextContainer:container forGlyphRange:glyphs];
    for (NSUInteger i = 0; i < count; ++i) {
        NshEditorFragment run = runs[i];
        BOOL skip = [hidden containsIndex:row+i];
        NSArray *gap = gaps.count && !skip ? gaps[@(row+i)] : nil;
        if (gap) y+=[gap[1] doubleValue];
        CGFloat h = skip ? 0 : _rowHeight, width = skip ? 0 : run.width;
        NSRange all = NSMakeRange(glyphs.location+run.offset,run.cells+1);
        // A collapsed block needs one zero-height fragment per batch.
        // The original glyphs remain available when the block opens.
        if (skip) while (i+1 < count && [hidden containsIndex:row+i+1]) {
            ++i;
            all.length += runs[i].cells+1;
        }
        [lm setLineFragmentRect:NSMakeRect(0,y,available,h) forGlyphRange:all usedRect:NSMakeRect(0,y,width,h)];
        if (skip) {
            [lm setLocation:NSZeroPoint forStartOfGlyphRange:all];
            for (NSUInteger j = all.location; j < NSMaxRange(all); j++)
                [lm setNotShownAttribute:YES forGlyphAtIndex:j];
            continue;
        }
        CGFloat baseline = run.cells ? _baseline : h;
        if (run.cells) [lm setLocation:NSMakePoint(0,baseline) forStartOfGlyphRange:NSMakeRange(all.location,run.cells)];
        NSUInteger lf = NSMaxRange(all)-1;
        [lm setLocation:NSMakePoint(width,baseline) forStartOfGlyphRange:NSMakeRange(lf,1)];
        [lm setNotShownAttribute:YES forGlyphAtIndex:lf];
        y += h;
        if (gap) y+=[gap[2] doubleValue];
    }
    _simpleRows += count;
    _batchRows += count;
    return chars;
}
- (NSUInteger)layoutParagraphAtPoint:(NSPoint *)point {
    NshEditor *editor=self.editor;
    if (!editor.blockGaps.count || !editor.lines) return [self placeParagraph:point];
    NSRange body=self.paragraphGlyphRange;
    NSUInteger at=body.location<self.layoutManager.numberOfGlyphs ?
        [self.layoutManager characterIndexForGlyphAtIndex:body.location] : editor.string.length;
    NSArray *gap=editor.blockGaps[@(nsh_lines_row(editor.lines,at))];
    if (!gap || [editor hiddenAt:at]) return [self placeParagraph:point];
    point->y+=[gap[1] doubleValue];
    NSUInteger result=[self placeParagraph:point];
    point->y+=[gap[2] doubleValue];
    return result;
}
- (NSUInteger)placeParagraph:(NSPoint *)point {
    NSRange body = self.paragraphGlyphRange, sep = self.paragraphSeparatorGlyphRange;
    NshEditor *editor = self.editor;
    if (editor.hiddenRows.count && (body.length || sep.length) &&
        [editor hiddenAt:[self.layoutManager characterIndexForGlyphAtIndex:body.location]]) {
        // Suppress the entire paragraph in one fragment, including tabs,
        // wrapped runs, badges and non-Latin text. No glyph re-generation.
        NSRange all = NSMakeRange(body.location,body.length+sep.length);
        NSRect line = NSMakeRect(0,point->y,MIN(1e7,self.currentTextContainer.size.width),0);
        [self beginParagraph];
        [self beginLineWithGlyphAtIndex:all.location];
        [self setLineFragmentRect:line forGlyphRange:all usedRect:NSMakeRect(0,point->y,0,0) baselineOffset:0];
        [self setLocation:NSZeroPoint withAdvancements:NULL forStartOfGlyphRange:all];
        [self setNotShownAttribute:YES forGlyphRange:all];
        [self endLineWithGlyphRange:all];
        [self endParagraph];
        return NSMaxRange(all);
    }
    if (!editor || !_cell || !body.length || editor.composing || editor.hasMarkedText ||
        editor.annotations.count || point->x || body.length > 4096)
        return [super layoutParagraphAtPoint:point];
    // NSTextContainer uses a finite limit for an unbounded line fragment.
    CGFloat width = body.length*_cell, available = MIN(1e7,self.currentTextContainer.size.width);
    if (width >= available) return [super layoutParagraphAtPoint:point];

    NSLayoutManager *lm = self.layoutManager;
    NSUInteger start = [lm characterIndexForGlyphAtIndex:body.location];
    NSString *source = self.attributedString.string;
    if (NSMaxRange(body) != sep.location || start+body.length > source.length ||
        [lm characterIndexForGlyphAtIndex:NSMaxRange(body)-1] != start+body.length-1)
        return [super layoutParagraphAtPoint:point];
    unichar units[256];
    for (NSUInteger i = 0; i < body.length; i += 256) {
        NSUInteger n = MIN(256,body.length-i);
        [source getCharacters:units range:NSMakeRange(start+i,n)];
        for (NSUInteger j = 0; j < n; j++)
            if (units[j] < ' ' || units[j] > '~') return [super layoutParagraphAtPoint:point];
    }
    [self beginParagraph];
    NSRange all = NSMakeRange(body.location,body.length+sep.length);
    NSRect line = NSMakeRect(0,point->y,available,_rowHeight);
    NSRect used = NSMakeRect(0,point->y,width,_rowHeight);
    [self beginLineWithGlyphAtIndex:body.location];
    [self setLineFragmentRect:line forGlyphRange:all usedRect:used baselineOffset:_baseline];
    [self setLocation:NSZeroPoint withAdvancements:NULL forStartOfGlyphRange:body];
    if (sep.length) {
        [self setLocation:NSMakePoint(width,0) withAdvancements:NULL forStartOfGlyphRange:sep];
        [self setNotShownAttribute:YES forGlyphRange:sep];
    }
    [self endLineWithGlyphRange:all];
    [self endParagraph];
    point->y += _rowHeight;
    _simpleRows++;
    return NSMaxRange(all);
}
@end
