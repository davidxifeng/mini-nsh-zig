#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

// Optional mini_nsh_gpu_v4() export alongside the native module. API methods
// run on the main thread. Borrowed IOSurface or premultiplied RGBA bytes
// expire on return from present. Both null clears an old frame.
typedef void (*NshPresent)(void*, uint32_t, const void*, const uint8_t*, uint32_t, uint32_t, uint32_t);
// Events are borrowed JSON [name, data] pairs in renderer emission order.
// For shader fills only, (NULL, 0) reports refusal of the current pipeline.
// A provider discards results of superseded or removed sources before emit.
typedef void (*NshGpuEvent)(void*, uint32_t, const uint8_t*, size_t);
// on_ready transfers one retained token to the provider. It may notify
// from a worker. One final call with release set relinquishes the token
// after all notifications, possibly after close.
typedef void (*NshGpuReady)(void *token, bool release);
typedef struct {
    void *(*open)(bool readback);
    void (*close)(void*);
    // 0 = renderer name, 1 = WGSL, 2 = JSON props.
    // 3 = packed native f32 samples in shader or renderer slot order.
    // 4 = [static props, animated renderer names in slot order].
    // 7 = content picture, native u32 width, height and stride then
    // premultiplied RGBA8 rows. Empty probes readiness. False while the device opens.
    // 8 and 9 = transition from/to in the same format. Empty copies
    // the last frame into that slot when interrupting a transition.
    // 10 = start, native f32 milliseconds (negative runs backwards).
    // Unknown kinds return false.
    bool (*set)(void*, uint32_t, uint8_t, const char*, size_t);
    void (*resize)(void*, uint32_t, float, float, float, bool);
    bool (*tick)(void*, void*, NshPresent, NshGpuEvent);
    void (*remove)(void*, uint32_t);
    void (*on_ready)(void *, void *token, NshGpuReady);
} NshGpuApi;
