// Keep the default CTFrame path for unstyled labels.
// Styled labels publish a CFArray of CTLines with one packed origin buffer.
// Both measuring and rendering stop at the requested line limit.
static CTLineRef cut_line(CTTypesetterRef setter, CFAttributedStringRef text, CFIndex at,
                          CGFloat width, uint8_t mode) {
    CFIndex remaining = CFAttributedStringGetLength(text) - at;
    CTLineRef rest = CTTypesetterCreateLine(setter, CFRangeMake(at, remaining));
    if (mode == NSH_CLIP || !rest) return rest;
    CFDictionaryRef attrs = CFAttributedStringGetAttributes(text, at, NULL);
    CFAttributedStringRef dots = CFAttributedStringCreate(NULL, CFSTR("\u2026"), attrs);
    CTLineRef token = CTLineCreateWithAttributedString(dots);
    CFRelease(dots);
    CTLineTruncationType where = mode == NSH_ELLIPSIS_START ? kCTLineTruncationStart :
        mode == NSH_ELLIPSIS_MIDDLE ? kCTLineTruncationMiddle : kCTLineTruncationEnd;
    CTLineRef shown = CTLineCreateTruncatedLine(rest, width, where, token);
    CFRelease(rest);
    if (!shown) return token; // Narrower than one ellipsis, clipped by the layer.
    CFRelease(token);
    return shown;
}

static AppleTextSize layout_lines(const char *bytes, size_t len, float pt, uint8_t bold,
                                  CGFloat width, CGFloat height, const NshParagraph *p,
                                  CGColorRef color, CFMutableArrayRef lines) {
    if (!len) return (AppleTextSize){0, p->line_height > 0 ? p->line_height : ceilf(pt*1.25f)};
    CFAttributedStringRef text = create_attr_string(bytes, len, pt, bold | (p->mono ? 2 : 0) | (p->italic ? 4 : 0), color, p);
    CFIndex length = CFAttributedStringGetLength(text);
    if (p->tracking || (p->features && nsh_font_no_kern(p->features))) {
        CFMutableAttributedStringRef spaced = CFAttributedStringCreateMutableCopy(NULL, 0, text);
        CFNumberRef kern = CFNumberCreate(NULL, kCFNumberFloatType, &p->tracking);
        CFAttributedStringSetAttribute(spaced, CFRangeMake(0,length), kCTKernAttributeName, kern);
        CFRelease(kern);
        CFRelease(text);
        text = spaced;
    }
    CTTypesetterRef setter = CTTypesetterCreateWithAttributedString(text);
    CFMutableDataRef positions = lines ? CFDataCreateMutable(NULL, 0) : NULL;
    CGFloat y = 0, widest = 0;
    uint32_t count = 0;
    CFStringRef string = CFAttributedStringGetString(text);
    bool first = true;
    for (CFIndex at = 0; at < length && (height <= 0 || y < height); ) {
        CGFloat indent = first ? fmin(p->indent, width) : 0;
        CGFloat available = fmax(0.01, width - indent);
        CFIndex n = CTTypesetterSuggestLineBreak(setter, at, available);
        if (n <= 0) n = CFStringGetRangeOfComposedCharactersAtIndex(string, at).length;
        const bool last = ++count == p->lines;
        const bool truncated = last && at+n < length;
        CTLineRef line = truncated ? cut_line(setter, text, at, available, p->overflow)
                                   : CTTypesetterCreateLine(setter, CFRangeMake(at,n));
        if (!line) break;
        CGFloat ascent, descent, leading;
        CGFloat w = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
        CGFloat advance = p->line_height > 0 ? p->line_height : ceil(ascent+descent+leading);
        if (advance <= 0) advance = ceil(pt*1.25);
        // Reserve the full width at a soft wrap. Measuring at a word
        // boundary and then shrinking to the prefix would change the wrap.
        UniChar end = CFStringGetCharacterAtIndex(string, at+n-1);
        first = end == '\n' || end == '\r' || end == 0x2029;
        bool soft = at+n < length && !first && end != 0x2028;
        w += indent;
        if (soft && width < CGFLOAT_MAX) w = width;
        widest = fmax(widest, fmin(width, w));
        if (lines) {
            if (p->horizontal == NSH_JUSTIFY && soft && !last) {
                CTLineRef justified = CTLineCreateJustifiedLine(line, 1, available);
                if (justified) { CFRelease(line); line = justified; }
            }
            CGFloat flush = p->horizontal == NSH_CENTER ? 0.5 : p->horizontal == NSH_RIGHT ? 1 : 0;
            bool directional = p->horizontal == NSH_NATURAL || p->horizontal >= NSH_JUSTIFY;
            bool rtl = false;
            if (indent || directional) {
                CFArrayRef runs = CTLineGetGlyphRuns(line);
                rtl = CFArrayGetCount(runs) && (CTRunGetStatus(CFArrayGetValueAtIndex(runs, 0)) & kCTRunStatusRightToLeft);
                if (directional) flush = rtl != (p->horizontal == NSH_END);
            }
            CGPoint origin = {(rtl ? 0 : indent) + (flush ? CTLineGetPenOffsetForFlush(line,flush,available) : 0),
                height - y - (advance + ascent - descent) * 0.5};
            CFArrayAppendValue(lines,line);
            CFDataAppendBytes(positions,(const UInt8 *)&origin,sizeof(origin));
        }
        CFRelease(line);
        y += advance;
        if (last) break;
        at += n;
    }
    CFRelease(setter);
    CFRelease(text);
    if (positions) {
        if (p->vertical != NSH_TOP && height > y) {
            CGFloat dy = (height-y) * (p->vertical == NSH_BOTTOM ? 1 : 0.5);
            CGPoint *points = (CGPoint *)CFDataGetMutableBytePtr(positions);
            for (CFIndex i = 0; i < CFArrayGetCount(lines); ++i) points[i].y -= dy;
        }
        CFArrayAppendValue(lines,positions);
        CFRelease(positions);
    }
    return (AppleTextSize){ceil(widest),ceil(y)};
}

AppleTextSize apple_lines_measure(const char *bytes, size_t len, float pt, uint8_t bold,
                                  float width, const NshParagraph *p) {
    return layout_lines(bytes,len,pt,bold,width > 0 ? width : CGFLOAT_MAX,0,p,NULL,NULL);
}

void *apple_lines_layout(const char *bytes, size_t len, float pt, uint8_t bold,
                         const float *rgba, float width, float height, const NshParagraph *p) {
    if (!len || width <= 0 || height <= 0) return NULL;
    CFMutableArrayRef lines = CFArrayCreateMutable(NULL,0,&kCFTypeArrayCallBacks);
    CGFloat components[] = {rgba[0],rgba[1],rgba[2],rgba[3]};
    CGColorRef color = CGColorCreate(get_srgb_colorspace(),components);
    layout_lines(bytes,len,pt,bold,width,height,p,color,lines);
    CGColorRelease(color);
    return lines;
}

void apple_text_draw(const void *layout, void *context) {
    CGContextRef ctx = context;
    if (CFGetTypeID(layout) == CTFrameGetTypeID()) {
        CTFrameDraw(layout,ctx);
        return;
    }
    CFArrayRef lines = layout;
    CFIndex count = CFArrayGetCount(lines)-1;
    const CGPoint *points = (const CGPoint *)CFDataGetBytePtr(CFArrayGetValueAtIndex(lines,count));
    for (CFIndex i = 0; i < count; ++i) {
        CGContextSetTextPosition(ctx, points[i].x, points[i].y);
        CTLineDraw(CFArrayGetValueAtIndex(lines,i),ctx);
    }
}
