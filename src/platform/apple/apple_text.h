#ifndef APPLE_TEXT_H
#define APPLE_TEXT_H

#include <stddef.h>
#include <stdint.h>
#include "../../core/paragraph.h"
#include "../../core/text_run.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct AppleTextSize {
    float width;
    float height;
} AppleTextSize;

/* Shared across macOS and iOS (CoreFoundation + CoreGraphics + CoreText only).
 * Safe to call from the Engine thread; returns retained CTFrameRef (bridge-retained void*). */
AppleTextSize apple_text_measure(
    const char* text_ptr,
    size_t text_len,
    float font_size,
    uint8_t bold,
    float max_width,
    uint8_t has_max_width
);

void* apple_text_layout(
    const char* text_ptr,
    size_t text_len,
    float font_size,
    uint8_t bold,
    float r,
    float g,
    float b,
    float a,
    float width,
    float height
);

AppleTextSize apple_lines_measure(const char *, size_t, float, uint8_t, float, const NshParagraph *);
void *apple_lines_layout(const char *, size_t, float, uint8_t, const float *, float, float, const NshParagraph *);
void apple_text_draw(const void *layout, void *context);
void apple_text_decorate(const void *layout, void *ctx,const NshDecoration *d);
void apple_text_stroke(void *context,const NshDecoration *d,const void *font,
                       double x,double baseline,double width,bool flipped);
void apple_text_release(void* frame_ref);

#ifdef __cplusplus
}
#endif

#endif
