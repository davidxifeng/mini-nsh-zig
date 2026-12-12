#pragma once
#include <stdint.h>

enum { NshTouchStart, NshTouchMove, NshTouchEnd, NshTouchCancel, NshContextMenu, NshPointerPhaseCount };
typedef struct {
    double timestamp;
    uint32_t target, identifier;
    float page_x, page_y, local_x, local_y;
    uint8_t phase, mods;
} NshTouchEvent;
