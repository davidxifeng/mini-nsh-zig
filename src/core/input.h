#pragma once
#include <stdint.h>
// Copied by value into the engine queue. Kind matches ops.Press.Kind.
enum { NshActivate, NshDown, NshUp, NshHold };
typedef struct {
    uint32_t id;
    float x, y, page_x, page_y;
    uint32_t clicks;
    uint8_t mods, kind;
} NshPress;

typedef struct {
    double timestamp;
    uint32_t id;
    uint8_t modifiers, up, repeat, prevented, cancelled, composing;
    char key[32], code[24];
} NshKeyTransition;

enum { NshObserveComposition = 1, NshReadOnly = 2, NshObservePaste = 4, NshReportPaste = 8, NshMultiline = 16, NshObserveSize = 32, NshNoCorrect = 64, NshBlurSubmit = 128, NshObserveKey = 256, NshObserveCaret = 512 };
// Structured payloads on the input callback, mirrored by ops.InputAction.
enum {
    NshFileEnter = 10, NshFileLeave, NshFileDrop, NshComposition, NshPaste, NshContentSize,
    NshAxAction, NshPressActivate, NshPressDown, NshPressUp, NshPressLong, NshPrefetch,
    NshDragStart, NshDragEnd, NshMomentumStart, NshMomentumEnd, NshScrollEnd, NshRefresh,
    NshSelectionChange, NshKeyDown, NshKeyUp, NshKeyPress, NshCaretMove, NshTextLayout, NshInputEventEnd,
    NshInputEventCount = NshInputEventEnd - NshFileEnter,
};
