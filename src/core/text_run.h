#pragma once
#include <stdint.h>

// End is an exclusive UTF-16 offset, shared by JS and Foundation.
// Links are opaque per-render tokens, never URLs for AppKit to open.
typedef struct {
    uint32_t end, flags, link, family;
    float size, line_height, tracking, color[4], background[4];
    uint16_t features;
    uint8_t variant, reserved;
} NshTextRun;
enum {
    NSH_BOLD = 1, NSH_ITALIC = 2, NSH_STRIKE = 4, NSH_MONO = 8,
    NSH_UNDERLINE = 16, NSH_SELECTABLE = 32, NSH_COLOR = 64, NSH_BACKGROUND = 128,
    NSH_RESOLVED = 256, NSH_SEMIBOLD = 512
};
