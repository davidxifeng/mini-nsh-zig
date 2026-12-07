#ifndef APPLE_TEXT_H
#define APPLE_TEXT_H

#include <stddef.h>
#include <stdint.h>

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

void apple_text_release(void* frame_ref);

#ifdef __cplusplus
}
#endif

#endif
