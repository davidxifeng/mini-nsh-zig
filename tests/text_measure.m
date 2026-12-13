// Exercise the production measurement path against CoreText's full framesetter.
#import "../src/platform/apple/font_names.c"
#import "../src/platform/apple/text_coretext.m"
#include <stdio.h>

#include <assert.h>

// This standalone CoreText harness provides one canonical entry. The
// parser, interning and explicit override order are exercised in Zig.
bool nsh_font_no_kern(uint16_t key) { return false; }
size_t nsh_font_settings(uint16_t key,uint8_t variant,NshFontFeature *out) {
    assert(key==1 && !variant);
    *out=(NshFontFeature){.tag={'f','w','i','d'},.value=1};
    return 1;
}

// Inspect the actual CoreText glyph runs rather than inferring truncation
// from a frame height. A token has its own range at the start of its run.
static void test_paragraph(void) {
    uint32_t key = nsh_font_name("Georgia",7);
    assert(key && key == nsh_font_name("Georgia",7));
    CTFontRef face = copy_cached_font(16,0,key,0,0);
    CFStringRef family = CTFontCopyFamilyName(face);
    assert(CFEqual(family,CFSTR("Georgia")));
    CFRelease(family);
    CTFontRef styled = copy_cached_font(16,4,key,1,0);
    assert(styled != face && (CTFontGetSymbolicTraits(styled)&kCTFontItalicTrait));
    // Check shaped advances. A descriptor's input settings need not
    // survive as readable attributes of the backing CTFont.
    NshParagraph figures = {.family=nsh_font_name("Hiragino Sans",13)};
    float natural = apple_lines_measure("Hello",5,48,0,0,&figures).width;
    figures.features = 1;
    float full = apple_lines_measure("Hello",5,48,0,0,&figures).width;
    assert(full > natural + 20);
    figures.features = 0;
    assert(apple_lines_measure("Hello",5,48,0,0,&figures).width == natural);
    CFRelease(styled);
    CFRelease(face);
    const char *text = "ABCDEFGHIJKL0123456789";
    const float rgba[] = {1,1,1,1};
    NshParagraph p = {.lines=1,.line_height=24,.mono=1};
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL,80,80,8,320,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    for (int mode=0; mode<4; ++mode) {
        p.overflow = mode;
        CFArrayRef layout = apple_lines_layout(text,strlen(text),14,0,rgba,80,80,&p);
        assert(CFArrayGetCount(layout) == 2);
        CTLineRef line = CFArrayGetValueAtIndex(layout,0);
        CFArrayRef runs = CTLineGetGlyphRuns(line);
        bool first = false, last = false, ellipsis = false;
        for (CFIndex i=0; i<CFArrayGetCount(runs); ++i) {
            CTRunRef run = CFArrayGetValueAtIndex(runs,i);
            CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
            UniChar chars[] = {'A','9',0x2026};
            CGGlyph codes[3];
            CTFontGetGlyphsForCharacters(font,chars,codes,3);
            for (CFIndex j=0; j<CTRunGetGlyphCount(run); ++j) {
                CGGlyph glyph;
                CTRunGetGlyphs(run,CFRangeMake(j,1),&glyph);
                first |= glyph == codes[0];
                last |= glyph == codes[1];
                ellipsis |= glyph == codes[2];
            }
        }
        assert(first == (mode != NSH_ELLIPSIS_START));
        assert(last == (mode != NSH_ELLIPSIS));
        assert(ellipsis == (mode != NSH_CLIP));
        apple_text_draw(layout,ctx);
        CFRelease(layout);
    }
    assert(memchr(CGBitmapContextGetData(ctx),255,80*320));
    // Exercise both the ordinary CTFrame and the positioned line buffer.
    for (int i=NshLineSolid; i<=NshLineWavy; i++) {
        NshDecoration decoration = {.lines=NshLineBoth,.pattern=i,.rgba={255,0,0,255},.thickness=2,
                                    .fields=NshLineOffset,.offset=2};
        CFTypeRef paint = i%2 ? apple_text_layout("Hello",5,14,0,0,0,0,1,80,80)
            : apple_lines_layout("Hello",5,14,0,rgba,80,80,&p);
        CGContextClearRect(ctx,CGRectMake(0,0,80,80));
        apple_text_decorate(paint,ctx,&decoration);
        const uint8_t *pixels = CGBitmapContextGetData(ctx);
        unsigned coverage = 0;
        for (int j=0;j<80*80;j++) {
            assert(!pixels[4*j+1] && !pixels[4*j+2]);
            coverage += pixels[4*j];
        }
        // Antialiased two-point dots need not contain any fully opaque pixel.
        assert(coverage > 20*255);
        CFRelease(paint);
    }
    CGContextRelease(ctx);
    const char *wide = "中文😀かな很长很长的文字测试一行二行三行";
    p = (NshParagraph){.lines=2,.line_height=21,.tracking=0.5f};
    AppleTextSize size = apple_lines_measure(wide,strlen(wide),14,0,71,&p);
    assert(size.width==71 && size.height==42);
    CFArrayRef layout = apple_lines_layout(wide,strlen(wide),14,0,rgba,71,42,&p);
    assert(CFArrayGetCount(layout)==3);
    CFRelease(layout);
    p.indent = 12;
    p.lines = 0;
    const char *paragraphs = "Wrap this long paragraph onto lines\nEnd";
    layout = apple_lines_layout(paragraphs,strlen(paragraphs),14,0,rgba,100,300,&p);
    CFIndex rows = CFArrayGetCount(layout)-1;
    assert(rows >= 3);
    const CGPoint *starts = (const CGPoint*)CFDataGetBytePtr(CFArrayGetValueAtIndex(layout,rows));
    assert(starts[0].x == 12 && starts[1].x == 0 && starts[rows-1].x == 12);
    CFRelease(layout);
    p.indent = 0;
    p.horizontal = NSH_RIGHT;
    p.vertical = NSH_BOTTOM;
    layout = apple_lines_layout("Hi",2,14,0,rgba,80,80,&p);
    const CGPoint *origin = (const CGPoint*)CFDataGetBytePtr(CFArrayGetValueAtIndex(layout,1));
    assert(origin->x>50 && origin->y>0 && origin->y<21);
    CFRelease(layout);
    p.tracking = 0;
    float w = apple_lines_measure("Hello",5,14,0,0,&p).width;
    p.tracking = 2;
    assert(apple_lines_measure("Hello",5,14,0,0,&p).width > w+5);
}

int main(void) {
    test_paragraph();
    const char* cases[] = { "Row 100", "Row 999", "AV fi ffi", "!", "1.234", "x", "  leading",
        "trailing  ", "wrapped text and words", "one\ntwo", "x\ty", "日本語", "🌎" };
    const float widths[] = { 560, 15, 70, 0, 9.5f };
    for (int size = 8; size <= 30; size++) {
        for (int bold = 0; bold < 2; bold++) {
            for (size_t i = 0; i < sizeof(cases)/sizeof(*cases); i++) {
                const char* text = cases[i];
                size_t len = strlen(text);
                CFAttributedStringRef attr = create_attr_string(text, len, size, bold, NULL, 0);
                for (size_t j = 0; j < sizeof(widths)/sizeof(*widths); j++) {
                    float width = widths[j];
                    AppleTextSize ref = frame_size(attr, width > 0 ? width : CGFLOAT_MAX);
                    AppleTextSize got = apple_text_measure(text, len, size, bold, width, width > 0);
                    if (ref.width != got.width || ref.height != got.height) {
                        fprintf(stderr, "%s size %d bold %d width %g expected %gx%g got %gx%g\n",
                            text, size, bold, width, ref.width, ref.height, got.width, got.height);
                        return 1;
                    }
                }
                CFRelease(attr);
            }
        }
    }
    return 0;
}
