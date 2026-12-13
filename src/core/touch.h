#pragma once
#include <stdint.h>

enum { NshTouchStart, NshTouchMove, NshTouchEnd, NshTouchCancel, NshContextMenu,
       NshMouseEnter, NshMouseMove, NshMouseLeave, NshMouseUp, NshPointerPhaseCount };
// Handler slots 0..8 are the platform phases, followed by capture
// handlers for each touch phase and the responder system.
enum { NshCapture = NshPointerPhaseCount, NshResponderFirst = NshCapture + 4, NshTouchHandlerCount = NshResponderFirst + 12 };
typedef struct {
    double timestamp;
    uint32_t target, identifier; // For context requests: a local link token, or zero.
    float page_x, page_y, local_x, local_y;
    uint8_t phase, mods, pressed_button, button, no_pointer, finger;
} NshTouchEvent;
