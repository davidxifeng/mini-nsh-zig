#pragma once
#include <stdint.h>

// Matches ops.Outline. Each property can be overridden independently.
enum { NshOutlineWidth=1, NshOutlineOffset=2, NshOutlineColor=4, NshOutlineStyle=8 };
enum { NshOutlineSolid, NshOutlineDashed, NshOutlineDotted, NshOutlineNone };
typedef struct {
    float width, offset;
    uint8_t rgba[4], mask, style;
} NshOutline;
