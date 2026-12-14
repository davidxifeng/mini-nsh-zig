#include "../../core/text_run.h"
#include "font_names.h"

// TextKit reserves an attachment glyph. The app's node view is rendered
// in its sibling surface and provides its own image loading and fallback.
@interface NshInlineBox : NSTextAttachmentCell
@property(nonatomic) uint32_t nodeId;
@property(nonatomic) NSSize extent;
@property(nonatomic) CGFloat shift;
@end
@implementation NshInlineBox
- (NSSize)cellSize { return _extent; }
- (NSPoint)cellBaselineOffset { return NSMakePoint(0,_shift); }
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view characterIndex:(NSUInteger)index {}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view characterIndex:(NSUInteger)index layoutManager:(NSLayoutManager *)manager {}
@end

extern float nsh_inline_ascent(const NshInlineMetrics *, float, float, float);

// TextKit measurement uses a detached, thread-confined layout manager. Only the
// immutable attributed string crosses from Engine to AppKit, never a text view.
static NSColor *run_color(const float *rgba) {
    return [NSColor colorWithSRGBRed:rgba[0] green:rgba[1] blue:rgba[2] alpha:rgba[3]];
}

static BOOL rich_slanted(CTFontRef font) {
    return (CTFontGetSymbolicTraits(font) & kCTFontItalicTrait) != 0 || CTFontGetMatrix(font).c != 0;
}

// A CJK fallback can be upright even when the requested font is italic.
// Probe coverage in bounded chunks. Only ask CoreText to shape a run again
// if it needs fallback, and only shear glyphs whose actual face is upright.
static void rich_slant(NSMutableAttributedString *s, NSRange range, NSFont *requested) {
    CTFontRef font = (__bridge CTFontRef)requested;
    const double shear = tan(14.0*M_PI/180.0);
    if (!rich_slanted(font)) {
        [s addAttribute:NSObliquenessAttributeName value:@(shear) range:range];
        return;
    }
    unichar chars[128];
    CGGlyph glyphs[128];
    NSUInteger start = range.location;
    while (start < NSMaxRange(range)) {
        NSUInteger n = MIN(128, NSMaxRange(range)-start);
        [s.string getCharacters:chars range:NSMakeRange(start,n)];
        if (!CTFontGetGlyphsForCharacters(font,chars,glyphs,n)) break;
        start += n;
    }
    if (start == NSMaxRange(range)) return;
    NSAttributedString *part = [s attributedSubstringFromRange:range];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)part);
    if (!line) return;
    CFArrayRef runs = CTLineGetGlyphRuns(line);
    for (CFIndex i=0;i<CFArrayGetCount(runs);++i) {
        CTRunRef run = CFArrayGetValueAtIndex(runs,i);
        CTFontRef actual = CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName);
        if (!actual || rich_slanted(actual)) continue;
        CFRange r = CTRunGetStringRange(run);
        if (r.location >= 0 && r.length > 0 && (NSUInteger)(r.location+r.length) <= range.length)
            [s addAttribute:NSObliquenessAttributeName value:@(shear) range:NSMakeRange(range.location+r.location,r.length)];
    }
    CFRelease(line);
}

static NSAttributedString *rich_string(const char *bytes, size_t len, const NshTextRun *runs,
                                       size_t count, float size, bool bold, NSColor *color, const NshParagraph *paragraph) {
    NSString *text = [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] ?: @"";
    NSMutableAttributedString *str = [[NSMutableAttributedString alloc] initWithString:text];
    BOOL customLines = NO;
    NSUInteger start = 0, nextBox = 0;
    for (size_t i = 0; i < count && start < text.length; ++i) {
        const NshTextRun *run = runs + i;
        NSUInteger end = MIN(run->end, text.length);
        if (end <= start) continue;
        uint32_t flags = run->flags;
        CGFloat pt = run->size > 0 ? run->size : size;
        CGFloat weight = (flags & NSH_SEMIBOLD || (!(flags & (NSH_RESOLVED|NSH_BOLD)) && paragraph->semibold)) ? NSFontWeightSemibold : ((bold && !(flags & NSH_RESOLVED)) || (flags & NSH_BOLD)) ? NSFontWeightBold : NSFontWeightRegular;
        NSFont *font = flags & NSH_MONO ? [NSFont monospacedSystemFontOfSize:pt weight:weight]
                                        : [NSFont systemFontOfSize:pt weight:weight];
        uint32_t family = run->family ? run->family : (flags & NSH_RESOLVED ? 0 : paragraph->family);
        if (family) {
            NSFont *named = CFBridgingRelease(nsh_copy_family_font(family,pt,weight>=NSFontWeightSemibold));
            if (named) font = named;
        }
        if (flags & NSH_ITALIC) {
            NSFontDescriptor *italic = [font.fontDescriptor fontDescriptorWithSymbolicTraits:
                font.fontDescriptor.symbolicTraits | NSFontDescriptorTraitItalic];
            if (italic) font = [NSFont fontWithDescriptor:italic size:pt] ?: font;
        }
        uint16_t features = flags & NSH_RESOLVED ? run->features : paragraph->features;
        uint8_t variant = flags & NSH_RESOLVED ? run->variant : paragraph->variant;
        if (features || variant) {
            NSFont *styled = CFBridgingRelease(nsh_copy_feature_font((__bridge CTFontRef)font,features,variant));
            if (styled) font = styled;
        }
        NSMutableDictionary *attrs = [@{NSFontAttributeName:font} mutableCopy];
        if (color) {
            attrs[NSForegroundColorAttributeName] = flags & NSH_COLOR ? run_color(run->color) : color;
            if (flags & NSH_BACKGROUND) attrs[NSBackgroundColorAttributeName] = run_color(run->background);
            if (flags & (NSH_STRIKE|NSH_UNDERLINE)) {
                NshDecoration d = run->decoration;
                NSColor *ink = attrs[NSForegroundColorAttributeName];
                if (ink.alphaComponent && (d.pattern == NshLineWavy || d.thickness > 0 || (d.fields & NshLineOffset))) {
                    if (!(d.fields & NshLineColor)) {
                        NSColor *rgb = [ink colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                        d.rgba[0] = lround(rgb.redComponent*255); d.rgba[1] = lround(rgb.greenComponent*255);
                        d.rgba[2] = lround(rgb.blueComponent*255); d.rgba[3] = lround(rgb.alphaComponent*255);
                    }
                    attrs[@"nsh.decoration"] = [NSData dataWithBytes:&d length:sizeof(d)];
                    customLines = YES;
                } else if (ink.alphaComponent) {
                    NSInteger pattern = d.pattern == NshLineDouble ? NSUnderlineStyleDouble : NSUnderlineStyleSingle;
                    if (d.pattern == NshLineDotted) pattern |= NSUnderlinePatternDot;
                    if (d.pattern == NshLineDashed) pattern |= NSUnderlinePatternDash;
                    if (d.fields & NshLineColor) ink = [NSColor colorWithSRGBRed:d.rgba[0]/255. green:d.rgba[1]/255. blue:d.rgba[2]/255. alpha:d.rgba[3]/255.];
                    if (flags & NSH_STRIKE) {
                        attrs[NSStrikethroughStyleAttributeName] = @(pattern);
                        attrs[NSStrikethroughColorAttributeName] = ink;
                    }
                    if (flags & NSH_UNDERLINE) {
                        attrs[NSUnderlineStyleAttributeName] = @(pattern);
                        attrs[NSUnderlineColorAttributeName] = ink;
                    }
                }
            }
            if (run->link) attrs[NSLinkAttributeName] = @(run->link);
            if (flags & NSH_SELECTABLE) attrs[@"nsh.selectable"] = @YES;
        }
        if ((flags & NSH_ATTACHMENT) && paragraph->boxes && nextBox < paragraph->boxes->len) {
            const NshInlineMetrics *box = &paragraph->boxes->ptr[nextBox++];
            CGFloat ascent = nsh_inline_ascent(box,font.ascender,-font.descender,font.xHeight);
            NshInlineBox *cell = [NshInlineBox new];
            cell.nodeId = box->id;
            cell.extent = NSMakeSize(box->width,box->height);
            cell.shift = ascent-box->height;
            NSTextAttachment *attachment = [[NSTextAttachment alloc] initWithFileWrapper:nil];
            attachment.attachmentCell = cell;
            attrs[NSAttachmentAttributeName] = attachment;
        }
        if (run->baseline_shift != 0) attrs[NSBaselineOffsetAttributeName] = @(run->baseline_shift);
        if (run->tracking != 0 || (features && nsh_font_no_kern(features))) attrs[NSKernAttributeName] = @(run->tracking);
        if (run->line_height > 0 || paragraph->horizontal || paragraph->indent || paragraph->writing) {
            NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
            if (paragraph->writing)
                para.baseWritingDirection = paragraph->writing == 2 ? NSWritingDirectionRightToLeft : NSWritingDirectionLeftToRight;
            para.firstLineHeadIndent = paragraph->indent;
            para.minimumLineHeight = run->line_height;
            switch (paragraph->horizontal) {
                case NSH_CENTER: para.alignment = NSTextAlignmentCenter; break;
                case NSH_LEFT: case NSH_START: para.alignment = NSTextAlignmentLeft; break;
                case NSH_RIGHT: case NSH_END: para.alignment = NSTextAlignmentRight; break;
                case NSH_JUSTIFY: para.alignment = NSTextAlignmentJustified; break;
            }
            attrs[NSParagraphStyleAttributeName] = para;
        }
        [str setAttributes:attrs range:NSMakeRange(start,end-start)];
        if ((flags & (NSH_ITALIC|NSH_ATTACHMENT)) == NSH_ITALIC) rich_slant(str,NSMakeRange(start,end-start),font);
        start = end;
    }
    if (paragraph->boxes && paragraph->lines && str.length)
        [str addAttribute:@"nsh.lines" value:@(paragraph->lines) range:NSMakeRange(0,1)];
    if (customLines) [str addAttribute:@"nsh.customLines" value:@YES range:NSMakeRange(0,1)];
    return [str copy];
}

static void rich_line_limit(NSTextContainer *container, NSAttributedString *s) {
    container.maximumNumberOfLines = s.length ? [[s attribute:@"nsh.lines" atIndex:0 effectiveRange:NULL] unsignedIntegerValue] : 0;
}

// Use the same text container for intrinsic measurement and glyph positions.
// The main thread gets the attributed string and the final child frames.
static AppleTextSize rich_geometry(NSAttributedString *s, float width, float height, const NshParagraph *p, bool place) {
    NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:s];
    NSLayoutManager *manager = [[NSLayoutManager alloc] init];
    manager.backgroundLayoutEnabled = NO;
    [storage addLayoutManager:manager];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:
        NSMakeSize(width > 0 ? width : CGFLOAT_MAX, CGFLOAT_MAX)];
    container.lineFragmentPadding = 0;
    rich_line_limit(container,s);
    [manager addTextContainer:container];
    [manager ensureLayoutForTextContainer:container];
    NSRect rect = [manager usedRectForTextContainer:container];
    if (place) {
        NSRange visible = [manager glyphRangeForTextContainer:container];
        CGFloat room = MAX(0,height-ceil(rect.size.height));
        p->boxes->offset = p->vertical==NSH_MIDDLE ? room/2 : p->vertical==NSH_BOTTOM ? room : 0;
        for (size_t i=0;i<p->boxes->len;++i) {
            NshInlineMetrics *box = p->boxes->ptr+i;
            box->x = -100000;
            box->y = 0;
            if (box->index >= s.length) continue;
            NSUInteger glyph = [manager glyphIndexForCharacterAtIndex:box->index];
            if (!NSLocationInRange(glyph,visible)) continue;
            NSRange truncated = [manager truncatedGlyphRangeInLineFragmentForGlyphAtIndex:glyph];
            if (truncated.location != NSNotFound && NSLocationInRange(glyph,truncated)) continue;
            NSRect line = [manager lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL];
            NSPoint point = [manager locationForGlyphAtIndex:glyph];
            NSTextAttachment *attachment = [s attribute:NSAttachmentAttributeName atIndex:box->index effectiveRange:NULL];
            NshInlineBox *cell = (NshInlineBox *)attachment.attachmentCell;
            box->x = line.origin.x + point.x;
            box->y = line.origin.y + point.y - box->height - cell.shift;
        }
    }
    return (AppleTextSize){ceil(rect.size.width),ceil(rect.size.height)};
}

AppleTextSize macos_rich_measure(const char *bytes, size_t len, const NshTextRun *runs, size_t count,
                                 float size, bool bold, float width, const NshParagraph *paragraph) {
    @autoreleasepool {
        NSAttributedString *s = rich_string(bytes,len,runs,count,size,bold,nil,paragraph);
        return rich_geometry(s,width,0,paragraph,false);
    }
}

void *macos_rich_layout(const char *bytes, size_t len, const NshTextRun *runs, size_t count,
                        float size, bool bold, float r, float g, float b, float a, float width, float height,
                        const NshParagraph *paragraph) {
    @autoreleasepool {
        const float rgba[] = {r,g,b,a};
        NSAttributedString *s = rich_string(bytes,len,runs,count,size,bold,run_color(rgba),paragraph);
        if (paragraph->boxes) rich_geometry(s,width,height,paragraph,true);
        return (void *)CFBridgingRetain(s);
    }
}

// On the engine thread, before the immutable handle crosses to AppKit.
// The common CTFrame and positioned-line paths reuse the drawing's lines.
bool macos_text_lines(void *handle,bool rich,float width,float height,void *context,NshLineVisitor visit) {
    if (!handle) return true;
    if (rich) @autoreleasepool {
        NSAttributedString *s=(__bridge NSAttributedString *)handle;
        NSTextStorage *storage=[[NSTextStorage alloc] initWithAttributedString:s];
        NSLayoutManager *manager=[NSLayoutManager new];
        manager.backgroundLayoutEnabled=NO;
        [storage addLayoutManager:manager];
        NSTextContainer *container=[[NSTextContainer alloc] initWithSize:NSMakeSize(width,height)];
        container.lineFragmentPadding=0;
        rich_line_limit(container,s);
        [manager addTextContainer:container];
        NSRange glyphs=[manager glyphRangeForTextContainer:container];
        for (NSUInteger i=glyphs.location; i<NSMaxRange(glyphs);) {
            NSRange range;
            NSRect r=[manager lineFragmentUsedRectForGlyphAtIndex:i effectiveRange:&range];
            if (!range.length || NSMaxRange(range)<=i) break;
            NSRange chars=[manager characterRangeForGlyphRange:range actualGlyphRange:NULL];
            NSFont *f=chars.location<s.length ? [s attribute:NSFontAttributeName atIndex:chars.location effectiveRange:NULL] : nil;
            if (!visit(context,&(NshTextLine){chars.location,NSMaxRange(chars),
                {r.origin.x,r.origin.y,r.size.width,r.size.height},f.ascender,-f.descender,f.capHeight,f.xHeight})) return false;
            i=NSMaxRange(range);
        }
        return true;
    }
    CFTypeRef layout=handle;
    BOOL frame=CFGetTypeID(layout)==CTFrameGetTypeID();
    CFArrayRef lines=frame ? CTFrameGetLines(layout) : layout;
    CFIndex count=CFArrayGetCount(lines)-!frame;
    if(count<=0) return true;
    const CGPoint *packed=frame ? NULL : (const CGPoint *)CFDataGetBytePtr(CFArrayGetValueAtIndex(lines,count));
    for (CFIndex i=0;i<count;++i) {
        CGPoint origin;
        if (frame) CTFrameGetLineOrigins(layout,CFRangeMake(i,1),&origin);
        else origin=packed[i];
        CTLineRef line=CFArrayGetValueAtIndex(lines,i);
        CFRange range=CTLineGetStringRange(line);
        CGFloat a,d,l;
        CGFloat w=CTLineGetTypographicBounds(line,&a,&d,&l);
        CFArrayRef runs=CTLineGetGlyphRuns(line);
        CTFontRef font=CFArrayGetCount(runs) ?
            CFDictionaryGetValue(CTRunGetAttributes(CFArrayGetValueAtIndex(runs,0)),kCTFontAttributeName) : NULL;
        if (!visit(context,&(NshTextLine){range.location,range.location+range.length,
            {origin.x,height-origin.y-a,w,a+d+l},a,d,font ? CTFontGetCapHeight(font) : a*.7,
            font ? CTFontGetXHeight(font) : a*.5})) return false;
    }
    return true;
}

@interface NshRichView : NSTextView <NSTextViewDelegate,NshSyntaxClient>
@property(nonatomic,strong) NshSyntaxSession *syntax;
@property(nonatomic,copy) NSString *language;
- (void)queueSyntax;
- (void)finishSyntax;
@property(nonatomic,weak) NshHostView *host;
- (uint32_t)linkAt:(NSPoint)point;
@end

@implementation NshRichView
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSTextStorage *storage = self.textStorage;
    if (!storage.length || ![storage attribute:@"nsh.customLines" atIndex:0 effectiveRange:NULL]) return;
    NSLayoutManager *manager = self.layoutManager;
    NSTextContainer *container = self.textContainer;
    NSPoint origin = self.textContainerOrigin;
    NSRange range = [manager glyphRangeForBoundingRect:NSOffsetRect(dirty,-origin.x,-origin.y) inTextContainer:container];
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    [manager enumerateLineFragmentsForGlyphRange:range usingBlock:^(NSRect line, NSRect used, NSTextContainer *owner, NSRange glyphs, BOOL *stop) {
        NSRange chars = [manager characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
        [storage enumerateAttributesInRange:chars options:0 usingBlock:^(NSDictionary *attrs,NSRange span,BOOL *done) {
            NSData *data = attrs[@"nsh.decoration"];
            if (!data) return;
            NSRange g = [manager glyphRangeForCharacterRange:span actualCharacterRange:NULL];
            if (!g.length) return;
            NSRect bounds = [manager boundingRectForGlyphRange:g inTextContainer:owner];
            CGFloat baseline = line.origin.y + [manager locationForGlyphAtIndex:g.location].y;
            apple_text_stroke(ctx,data.bytes,(__bridge const void *)attrs[NSFontAttributeName],
                              origin.x+bounds.origin.x,origin.y+baseline,bounds.size.width,true);
        }];
    }];
}
- (BOOL)syntaxSuspended { return NO; }
- (BOOL)syntaxDark { return [self.host.codeSyntax[@"dark"] boolValue]; }
- (void)queueSyntax {
    NshMacSurface *s = self.host.surfacePtr;
    if (!s || (!self.syntax && !self.host.codeSyntax)) return;
    if (!s->dirtyCode) s->dirtyCode = [NSMutableSet set];
    [s->dirtyCode addObject:self];
}
- (void)finishSyntax {
    if (!self.host) return;
    NSString *language = self.host.codeSyntax[@"language"] ?: @"";
    if (![language isEqual:self.language]) {
        self.language = language;
        self.syntax = language.length ? [[NshSyntaxSession alloc] initWithLanguage:language] : nil;
        [self.layoutManager removeTemporaryAttribute:@"NshSyntax" forCharacterRange:NSMakeRange(0,self.string.length)];
        self.layoutManager.delegate = self.syntax ? self : nil;
    }
    [self.syntax update:self];
    [self setNeedsDisplay:YES];
}
- (NSDictionary *)layoutManager:(NSLayoutManager *)manager shouldUseTemporaryAttributes:(NSDictionary *)attrs
             forDrawingToScreen:(BOOL)screen atCharacterIndex:(NSUInteger)at effectiveRange:(NSRangePointer)range {
    return syntax_attributes(self,attrs,at,range);
}
- (uint32_t)linkAt:(NSPoint)point {
    NSLayoutManager *manager = self.layoutManager;
    NSTextContainer *container = self.textContainer;
    point.x -= self.textContainerOrigin.x;
    point.y -= self.textContainerOrigin.y;
    NSUInteger glyph = [manager glyphIndexForPoint:point inTextContainer:container];
    if (glyph >= manager.numberOfGlyphs) return 0;
    NSRect box = [manager boundingRectForGlyphRange:NSMakeRange(glyph,1) inTextContainer:container];
    if (!NSPointInRect(point,box)) return 0;
    NSUInteger index = [manager characterIndexForGlyphAtIndex:glyph];
    if (index >= self.string.length) return 0;
    return [[self.textStorage attribute:NSLinkAttributeName atIndex:index effectiveRange:NULL] unsignedIntValue];
}
- (NSView *)hitTest:(NSPoint)point {
    if (!self.selectable && ![self linkAt:[self convertPoint:point fromView:self.superview]]) return nil;
    return [super hitTest:point];
}
- (void)reportLink:(uint32_t)token {
    NshHostView *host = self.host;
    NshMacSurface *s = host.surfacePtr;
    if (!token || !s || !s->on_input || host.disabled || !host.listenInput) return;
    NSEventModifierFlags flags = NSApp.currentEvent.modifierFlags;
    uint32_t mods = ((flags & NSEventModifierFlagControl) ? 1 : 0) |
        ((flags & NSEventModifierFlagOption) ? 2 : 0) | ((flags & NSEventModifierFlagShift) ? 4 : 0) |
        ((flags & NSEventModifierFlagCommand) ? 8 : 0);
    NSString *value = @(token | (mods << 28)).stringValue;
    s->on_input(s->userdata,host.nodeId,value.UTF8String,value.length,0);
}
- (BOOL)textView:(NSTextView *)view clickedOnLink:(id)link atIndex:(NSUInteger)index {
    [self reportLink:[link unsignedIntValue]];
    return YES;
}
- (void)mouseDown:(NSEvent *)event {
    if (self.selectable) [super mouseDown:event];
    else [self reportLink:[self linkAt:[self convertPoint:event.locationInWindow fromView:nil]]];
}
@end

static void set_rich_text(NshHostView *host, NSAttributedString *str, NSRect rect) {
    NshRichView *view = host.richView;
    if (!view) {
        view = [[NshRichView alloc] initWithFrame:rect];
        view.host = host;
        view.delegate = view;
        view.drawsBackground = NO;
        view.editable = NO;
        view.allowsUndo = NO;
        view.verticallyResizable = NO;
        view.horizontallyResizable = NO;
        view.textContainerInset = NSZeroSize;
        view.textContainer.lineFragmentPadding = 0;
        view.linkTextAttributes = @{};
        [host addSubview:view positioned:NSWindowBelow relativeTo:nil];
        host.richView = view;
    }
    view.frame = rect;
    rich_line_limit(view.textContainer,str);
    view.textContainer.containerSize = NSMakeSize(rect.size.width,CGFLOAT_MAX);
    view.selectable = str.length && [str attribute:@"nsh.selectable" atIndex:0 effectiveRange:NULL] != nil;
    NSRange old = view.selectedRange;
    // Preserve selections when a stream grows, never by matching only the
    // highlighted substring of two unrelated, recycled List items.
    NSUInteger from = 0, oldLength = view.string.length;
    BOOL prefix = (view.syntax || (view.selectable && old.length)) && oldLength &&
        str.length >= oldLength && [str.string hasPrefix:view.string];
    BOOL keep = prefix && view.selectable && old.length && NSMaxRange(old) <= oldLength;
    // Streaming code extends a single monospaced run. Preserve its prefix
    // without allocating an attributed substring of the whole old block.
    if (prefix && view.syntax) {
        NSRange before, after;
        NSDictionary *oldStyle = [view.textStorage attributesAtIndex:0 effectiveRange:&before];
        NSDictionary *newStyle = [str attributesAtIndex:0 effectiveRange:&after];
        if (before.length == oldLength && after.length >= oldLength && [oldStyle isEqual:newStyle])
            from = oldLength;
    }
    if (from != oldLength || str.length != oldLength) {
        NSRange added = NSMakeRange(from,str.length-from);
        [view.textStorage replaceCharactersInRange:NSMakeRange(from,oldLength-from)
                             withAttributedString:from ? [str attributedSubstringFromRange:added] : str];
        [view.syntax edit:added delta:(NSInteger)str.length-(NSInteger)oldLength];
    }
    [view queueSyntax];
    view.selectedRange = keep ? old : NSMakeRange(0,0);
}

// Offscreen only. Select a real text range without sending mouse events,
// touching the pasteboard or asking the panel for first responder.
static NSTextView *first_text_view(NSView *root) {
    if ([root isKindOfClass:NSTextView.class]) return (NSTextView *)root;
    for (NSView *child in root.subviews) {
        NSTextView *text = first_text_view(child);
        if (text) return text;
    }
    return nil;
}
bool macos_test_select_text(NshMacSurface *s, uint32_t id, uint32_t offset, const char *bytes, size_t len) {
    if (!s || !s->offscreen) return false;
    NshHostView *host = s->views[@(id)];
    NSString *expected = [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
    if (host.selectableArea || selection_area(host)) return test_area_selection(host,offset,expected);
    NSTextView *view = first_text_view(host);
    NSRange range = NSMakeRange(offset,expected.length);
    if (!view.selectable || !expected.length || NSMaxRange(range) > view.string.length) return false;
    NSResponder *before = s->window.firstResponder;
    view.selectedRange = range;
    return s->window.firstResponder == before && NSEqualRanges(view.selectedRange,range) &&
        [[view.string substringWithRange:view.selectedRange] isEqualToString:expected];
}
