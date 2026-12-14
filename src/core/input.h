#pragma once
#include <stdint.h>
#include <stdbool.h>
// Private input messages. The id is the mounted cell, with no payload.
enum { NshKeepCell = 253, NshReleaseCell = 254 };
// Copied by value into the engine queue. Kind matches ops.Press.Kind.
enum { NshActivate, NshDown, NshUp, NshHold, NshOutside };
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

typedef struct {
    float active_x,active_y,fail_x,fail_y;
    uint8_t direction,edge;
} NshActivation;
typedef struct {
    NshActivation activation;
    uint32_t x,y,scale,angle;
    uint8_t listeners;
    bool gated;
} NshGestures;
typedef struct {
    uint32_t id;
    uint8_t kind,mods,phase;
    bool cancelled;
    uint8_t values;
    float origin[2],delta[2],velocity[2];
    double value[2];
} NshGestureSample;
enum { NshObserveComposition = 1, NshReadOnly = 2, NshObservePaste = 4, NshReportPaste = 8, NshMultiline = 16, NshObserveSize = 32, NshNoCorrect = 64, NshBlurSubmit = 128, NshObserveKey = 256, NshObserveCaret = 512 };
// Structured payloads on the input callback, mirrored by ops.InputAction.
enum {
    NshFileEnter = 10, NshFileLeave, NshFileDrop, NshComposition, NshPaste, NshContentSize,
    NshAxAction, NshPressActivate, NshPressDown, NshPressUp, NshPressLong, NshPrefetch,
    NshDragStart, NshDragEnd, NshMomentumStart, NshMomentumEnd, NshScrollEnd, NshRefresh,
    NshSelectionChange, NshKeyDown, NshKeyUp, NshKeyPress, NshCaretMove, NshTextLayout, NshPanStart, NshPanEnd, NshPinchStart, NshPinchEnd,
    NshRotationStart, NshRotationEnd, NshPinch, NshFocusIn, NshFocusOut, NshPressOutside, NshPasteFiles, NshInputEventEnd,
    NshInputEventCount = NshInputEventEnd - NshFileEnter,
};
