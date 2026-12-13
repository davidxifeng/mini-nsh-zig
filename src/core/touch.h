#pragma once
#include <stdint.h>

enum { NshTouchStart, NshTouchMove, NshTouchEnd, NshTouchCancel, NshContextMenu,
       NshMouseEnter, NshMouseMove, NshMouseLeave, NshMouseUp, NshPointerPhaseCount };
typedef struct {
    double timestamp;
    uint32_t target, identifier;
    float page_x, page_y, local_x, local_y;
    uint8_t phase, mods, pressed_button, button, no_pointer;
} NshTouchEvent;
