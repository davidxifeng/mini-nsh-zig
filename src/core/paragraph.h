#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef struct {
    uint32_t id,index;
    float width,height,baseline,shift;
    uint8_t edge;
    float x,y;
} NshInlineMetrics;
typedef struct {
    NshInlineMetrics *ptr;
    size_t len;
    float offset;
} NshInlinePass;

// UTF-16 ranges of displayed lines and metrics in the content box.
typedef struct {
    uint32_t start,end;
    float frame[4];
    float ascent, descent, cap, x_height;
} NshTextLine;
typedef bool (*NshLineVisitor)(void *,const NshTextLine *);

// Shared with ops.Paragraph. Values mirror the CSS-style declarations.
typedef struct {
    uint32_t lines;
    float line_height, tracking;
    uint8_t horizontal, vertical, overflow, mono;
    uint32_t family;
    float indent;
    uint16_t features;
    uint8_t variant, italic, writing;
    bool layout_rtl, semibold;
    NshInlinePass *boxes;
} NshParagraph;
enum { NSH_NATURAL, NSH_LEFT, NSH_CENTER, NSH_RIGHT, NSH_JUSTIFY, NSH_START, NSH_END };
enum { NSH_TOP, NSH_MIDDLE, NSH_BOTTOM };
enum { NSH_ELLIPSIS, NSH_CLIP, NSH_ELLIPSIS_START, NSH_ELLIPSIS_MIDDLE };
