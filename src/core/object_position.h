#pragma once
#include <stdint.h>
#include <stdbool.h>

// Mirrors object_position.Position. Bit zero is horizontal.
typedef struct {
    float xy[2];
    uint8_t percent, from_end;
    bool specified;
    uint8_t rendering;
} NshObjectPosition;
