// TextKit owns the glyphs, selection and input method. A run of single-cell
// code in the system monospace face needs no wrapping or shaping decisions.
// Keep the system typesetter for all other paragraphs in the same document.
@interface NshEditorTypesetter : NSATSTypesetter
@property(nonatomic,weak) NshEditor *editor;
@property(nonatomic) CGFloat cell, rowHeight, baseline;
@property(nonatomic) NSUInteger simpleRows;
@end

@implementation NshEditorTypesetter
- (NSUInteger)layoutParagraphAtPoint:(NSPoint *)point {
    NSRange body = self.paragraphGlyphRange, sep = self.paragraphSeparatorGlyphRange;
    NshEditor *editor = self.editor;
    if (!editor || !_cell || !body.length || editor.composing || editor.hasMarkedText ||
        editor.annotations.count || point->x || body.length > 4096)
        return [super layoutParagraphAtPoint:point];
    // NSTextContainer uses a finite limit for an unbounded line fragment.
    CGFloat width = body.length*_cell, available = MIN(1e7,self.currentTextContainer.size.width);
    if (width >= available) return [super layoutParagraphAtPoint:point];

    NSLayoutManager *lm = self.layoutManager;
    NSUInteger start = [lm characterIndexForGlyphAtIndex:body.location];
    if ([editor hiddenAt:start]) return [super layoutParagraphAtPoint:point];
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
