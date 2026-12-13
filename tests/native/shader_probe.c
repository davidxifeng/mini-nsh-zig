// A readback-only test provider. Refuse the first pipeline per mount,
// then present a pixel for subsequent sources. Deliberately repeat the
// refusal so the consumer has to guard delivery.
#include "../../src/platform/apple/gpu.h"
#include <assert.h>
#include <stdlib.h>

typedef struct Fill {
    uint32_t id, revision;
    bool pending, hidden;
    struct Fill *next;
} Fill;

static void *open_probe(bool readback) {
    assert(readback);
    return calloc(1,sizeof(Fill *));
}
static void close_probe(void *state) {
    assert(!*(Fill **)state);
    free(state);
}
static Fill **slot(void *state, uint32_t id) {
    Fill **p = state;
    while (*p && (*p)->id != id) p = &(*p)->next;
    return p;
}
static bool set(void *state, uint32_t id, uint8_t kind, const char *data, size_t len) {
    if (!kind) return false;
    Fill **p = slot(state,id);
    if (kind == 1) {
        if (!*p) *p = calloc(1,sizeof(Fill));
        (*p)->id = id;
        (*p)->revision++;
    }
    if (!*p) return false;
    (*p)->pending = true;
    return true;
}
static void resize(void *state, uint32_t id, float w, float h, float scale, bool hidden) {
    (*slot(state,id))->hidden = hidden;
}
static bool tick(void *state, void *context, NshPresent present, NshGpuEvent emit) {
    for (Fill *p=*(Fill **)state;p;p=p->next) {
        if (p->hidden || !p->pending) continue;
        p->pending = false;
        if (p->revision == 1) {
            emit(context,p->id,NULL,0);
            emit(context,p->id,NULL,0);
        } else {
            const uint8_t pixel[4]={0,0,255,255};
            present(context,p->id,NULL,pixel,1,1,4);
        }
    }
    return false;
}
static void remove_node(void *state, uint32_t id) {
    Fill **p = slot(state,id);
    Fill *value = *p;
    *p = value->next;
    free(value);
}
static void on_ready(void *state, void *token, NshGpuReady ready) { assert(false); }
const NshGpuApi *mini_nsh_gpu_v4(void) {
    static const NshGpuApi api = {open_probe, close_probe, set, resize, tick, remove_node, on_ready};
    return &api;
}
