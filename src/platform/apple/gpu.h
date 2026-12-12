#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

// Optional mini_nsh_gpu_v1() export alongside the native module. All calls
// run on the main thread. Borrowed IOSurface or premultiplied RGBA bytes
// expire on return from present. Both null clears an old frame.
typedef void (*NshPresent)(void*, uint32_t, const void*, const uint8_t*, uint32_t, uint32_t, uint32_t);
typedef struct {
    void *(*open)(bool readback);
    void (*close)(void*);
    // 0 = renderer name, 1 = WGSL, 2 = JSON props.
    // 3 = packed native f32 samples in shader or renderer slot order.
    // 4 = [static props, animated renderer names in slot order].
    // Unknown kinds return false.
    bool (*set)(void*, uint32_t, uint8_t, const char*, size_t);
    void (*resize)(void*, uint32_t, float, float, float, bool);
    bool (*tick)(void*, void*, NshPresent);
    void (*remove)(void*, uint32_t);
} NshGpuApi;

// Optional mini_nsh_gpu_v2(). The prefix remains usable by v1 hosts.
// Events are borrowed JSON [name, data] pairs in renderer emission order.
typedef void (*NshGpuEvent)(void*, uint32_t, const uint8_t*, size_t);
typedef bool (*NshGpuTickEvents)(void*, void*, NshPresent, NshGpuEvent);
typedef struct {
    NshGpuApi base;
    NshGpuTickEvents tick_with_events;
} NshGpuApiV2;
