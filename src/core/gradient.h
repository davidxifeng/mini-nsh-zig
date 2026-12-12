#pragma once
#include <stdint.h>
#include <stddef.h>

// A flat list shared with gradient.zig. The first stop in each layer
// carries the layer length and direction.
typedef struct {
    float position, degrees;
    uint32_t count;
    uint8_t rgba[4], current;
    int8_t corner_x, corner_y;
    uint8_t reserved;
} NshGradientStop;

size_t nsh_parse_gradients(const char *,size_t,NshGradientStop *,size_t);
