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
    CFAttributedStringRef text = create_attr_string(bytes, len, pt, bold | (p->mono ? 2 : 0) | (p->italic ? 4 : 0) | (p->semibold ? 8 : 0), color, p);
    CFIndex length = CFAttributedStringGetLength(text);
    bool kerned = p->tracking || (p->features && nsh_font_no_kern(p->features));
    if (kerned || p->writing) {
        CFMutableAttributedStringRef spaced = CFAttributedStringCreateMutableCopy(NULL, 0, text);
        if (kerned) {
            CFNumberRef kern = CFNumberCreate(NULL, kCFNumberFloatType, &p->tracking);
            CFAttributedStringSetAttribute(spaced, CFRangeMake(0,length), kCTKernAttributeName, kern);
            CFRelease(kern);
        }
        if (p->writing) {
            CTWritingDirection dir = p->writing == 2 ? kCTWritingDirectionRightToLeft : kCTWritingDirectionLeftToRight;
            CTParagraphStyleSetting setting = { kCTParagraphStyleSpecifierBaseWritingDirection,sizeof(dir),&dir };
            CTParagraphStyleRef para = CTParagraphStyleCreate(&setting,1);
            CFAttributedStringSetAttribute(spaced,CFRangeMake(0,length),kCTParagraphStyleAttributeName,para);
            CFRelease(para);
        }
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
                if (p->writing) rtl = p->writing == 2;
                else {
                    CFArrayRef runs = CTLineGetGlyphRuns(line);
                    rtl = CFArrayGetCount(runs) && (CTRunGetStatus(CFArrayGetValueAtIndex(runs, 0)) & kCTRunStatusRightToLeft);
                }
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

// NSH uses the underline thickness as its pattern unit. Work in points in
// both coordinate systems. Wave density tracks the glyph span, not the view.
static void stroke_pattern(CGContextRef ctx, uint8_t pattern, CGFloat x, CGFloat y, CGFloat width, CGFloat weight) {
    CGContextBeginPath(ctx);
    if (pattern == NshLineWavy) {
        CGFloat period = fmax(4,weight*4);
        size_t steps = (size_t)fmin(65536,fmax(2,ceil(width*8/period)));
        CGContextMoveToPoint(ctx,x,y);
        for (size_t i=1; i<=steps; ++i) {
            CGFloat t = width * i/steps;
            CGContextAddLineToPoint(ctx,x+t,y+weight*1.5*sin(2*M_PI*t/period));
        }
    } else if (pattern == NshLineDouble) {
        CGContextMoveToPoint(ctx,x,y-weight);
        CGContextAddLineToPoint(ctx,x+width,y-weight);
        CGContextMoveToPoint(ctx,x,y+weight);
        CGContextAddLineToPoint(ctx,x+width,y+weight);
    } else {
        if (pattern == NshLineDotted || pattern == NshLineDashed) {
            CGFloat dash[] = {pattern==NshLineDotted ? 0 : weight*3,weight*2};
            CGContextSetLineDash(ctx,0,dash,2);
            if (pattern == NshLineDotted) CGContextSetLineCap(ctx,kCGLineCapRound);
        }
        CGContextMoveToPoint(ctx,x,y);
        CGContextAddLineToPoint(ctx,x+width,y);
    }
    CGContextStrokePath(ctx);
}

void apple_text_stroke(void *context,const NshDecoration *d,const void *face,
                       double x,double baseline,double width,bool flipped) {
    if (width <= 0 || !d->rgba[3] || !face || d->lines <= NshLineNone) return;
    CTFontRef font = face;
    CGContextRef ctx = context;
    CGFloat weight = d->thickness > 0 ? d->thickness : fmax(1,CTFontGetUnderlineThickness(font));
    CGFloat sign = flipped ? -1 : 1;
    CGContextSaveGState(ctx);
    CGContextSetRGBStrokeColor(ctx,d->rgba[0]/255.,d->rgba[1]/255.,d->rgba[2]/255.,d->rgba[3]/255.);
    CGContextSetLineWidth(ctx,weight);
    if (d->lines == NshLineStrike || d->lines == NshLineBoth)
        stroke_pattern(ctx,d->pattern,x,baseline+sign*CTFontGetXHeight(font)/2,width,weight);
    if (d->lines == NshLineUnder || d->lines == NshLineBoth) {
        CGFloat down = d->fields & NshLineOffset ? d->offset+weight/2 : -CTFontGetUnderlinePosition(font);
        stroke_pattern(ctx,d->pattern,x,baseline-sign*down,width,weight);
    }
    CGContextRestoreGState(ctx);
}

void apple_text_decorate(const void *layout, void *ctx,const NshDecoration *d) {
    bool frame = CFGetTypeID(layout)==CTFrameGetTypeID();
    CFArrayRef lines = frame ? CTFrameGetLines(layout) : layout;
    CFIndex count = CFArrayGetCount(lines) - !frame;
    const CGPoint *origins = frame ? NULL : (const CGPoint *)CFDataGetBytePtr(CFArrayGetValueAtIndex(lines,count));
    for (CFIndex i=0; i<count; ++i) {
        CGPoint origin;
        if (frame) CTFrameGetLineOrigins(layout,CFRangeMake(i,1),&origin);
        else origin = origins[i];
        CTLineRef line = CFArrayGetValueAtIndex(lines,i);
        CFArrayRef runs = CTLineGetGlyphRuns(line);
        for (CFIndex j=0; j<CFArrayGetCount(runs); ++j) {
            CTRunRef run = CFArrayGetValueAtIndex(runs,j);
            if (!CTRunGetGlyphCount(run)) continue;
            CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName);
            CGPoint pos;
            CTRunGetPositions(run,CFRangeMake(0,1),&pos);
            double width = CTRunGetTypographicBounds(run,CFRangeMake(0,0),NULL,NULL,NULL);
            apple_text_stroke(ctx,d,font,origin.x+pos.x,origin.y+pos.y,width,false);
        }
    }
}
