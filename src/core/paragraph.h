#pragma once
#include <stdint.h>

// Shared with ops.Paragraph. Values mirror the CSS-style declarations.
typedef struct {
    uint32_t lines;
    float line_height, tracking;
    uint8_t horizontal, vertical, overflow, mono;
    uint32_t family;
} NshParagraph;
enum { NSH_NATURAL, NSH_LEFT, NSH_CENTER, NSH_RIGHT, NSH_JUSTIFY, NSH_START, NSH_END };
enum { NSH_TOP, NSH_MIDDLE, NSH_BOTTOM };
enum { NSH_ELLIPSIS, NSH_CLIP, NSH_ELLIPSIS_START, NSH_ELLIPSIS_MIDDLE };
