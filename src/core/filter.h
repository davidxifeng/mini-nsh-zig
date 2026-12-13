#pragma once
#include <stdbool.h>
#include <stdint.h>

enum { NshBlur,NshBrightness,NshContrast,NshGrayscale,NshHue,NshInvert,
       NshOpacity,NshSaturate,NshSepia,NshDropShadow };
typedef struct {
    float value,x,y;
    uint32_t rgba;
    uint8_t kind;
    bool current;
    uint16_t reserved;
} NshFilter;
