#pragma once
#include <stdint.h>
#include <stdbool.h>
// Layout shared with transform.zig. Percent translation is resolved by
// the core before the list crosses to AppKit. Angles are in degrees.
typedef struct {
    float value;
    uint8_t kind,group;
    bool animated;
    uint8_t reserved;
} NshTransformStep;
typedef struct {
    NshTransformStep steps[16];
    struct { float xyz[3]; uint8_t percent; } origin;
    uint8_t len,mask,back;
} NshTransform;
