#pragma once
#include <stdint.h>

// Matches shadow.Layer. CSS order, with the frontmost layer first.
typedef struct {
    float x, y, blur, spread;
    uint8_t rgba[4], inset, current;
    uint16_t reserved;
} NshShadow;
