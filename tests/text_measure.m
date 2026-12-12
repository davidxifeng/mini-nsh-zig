// Exercise the production measurement path against CoreText's full framesetter.
#import "../src/platform/apple/text_coretext.m"
#include <stdio.h>

int main(void) {
    const char* cases[] = { "Row 100", "Row 999", "AV fi ffi", "!", "1.234", "x", "  leading",
        "trailing  ", "wrapped text and words", "one\ntwo", "x\ty", "日本語", "🌎" };
    const float widths[] = { 560, 15, 70, 0, 9.5f };
    for (int size = 8; size <= 30; size++) {
        for (int bold = 0; bold < 2; bold++) {
            for (size_t i = 0; i < sizeof(cases)/sizeof(*cases); i++) {
                const char* text = cases[i];
                size_t len = strlen(text);
                CFAttributedStringRef attr = create_attr_string(text, len, size, bold, NULL);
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
