// Deterministic provider counters, independent of Metal scheduling.
#include "../../src/platform/apple/gpu.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    uint32_t node;
    unsigned mounts, props, removes, resizes, hidden, ticks;
} Probe;

static void *start(bool readback) {
    assert(readback);
    return calloc(1, sizeof(Probe));
}
static void finish(void *ptr) {
    Probe *p = ptr;
    fprintf(stderr, "[probe] mounts=%u props=%u removes=%u resizes=%u hidden=%u ticks=%u\n",
            p->mounts, p->props, p->removes, p->resizes, p->hidden, p->ticks);
    free(p);
}
static bool set(void *ptr, uint32_t id, uint8_t kind, const char *data, size_t len) {
    Probe *p = ptr;
    if (kind == 0 && len == strlen("probe/model") && !memcmp(data, "probe/model", len)) {
        assert(!p->node);
        p->node = id;
        p->mounts++;
    } else {
        assert(kind == 2 && p->node == id);
        p->props++;
    }
    return true;
}
static void resize(void *ptr, uint32_t id, float w, float h, float scale, bool hidden) {
    Probe *p = ptr;
    assert(p->node == id && scale > 0);
    assert(hidden == (w == 0) && h == 60);
    p->hidden += hidden;
    p->resizes++;
}
static bool tick(void *ptr, void *context, NshPresent present, NshGpuEvent emit) {
    Probe *p = ptr;
    assert(p->node);
    p->ticks++;
    return false;
}
static void remove_node(void *ptr, uint32_t id) {
    Probe *p = ptr;
    assert(p->node == id);
    p->node = 0;
    p->removes++;
}
static void on_ready(void *ptr, void *token, NshGpuReady ready) {
    assert(false); // Offscreen execution never subscribes to wall-clock wakes.
}
const NshGpuApi *mini_nsh_gpu_v4(void) {
    static const NshGpuApi api = {start, finish, set, resize, tick, remove_node, on_ready};
    return &api;
}
