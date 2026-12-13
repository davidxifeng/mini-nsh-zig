#pragma once
#include <stdint.h>

// Matches ops.BorderSides. Top, right, bottom, left.
typedef struct {
    float widths[4];
    uint8_t colors[4][4];
    uint8_t width_mask, color_mask, corner_mask, pattern, curve;
    float radii[4];

} NshBorderSides;
