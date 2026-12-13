// clang tests/native/gpu.c -o .cache/test-gpu && .cache/test-gpu "$livliv"
#include "../../src/platform/apple/gpu.h"
#include <assert.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdatomic.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    atomic_uint frames;
    atomic_bool released;
} Token;

static void ready(void *ptr, bool release) {
    Token *token = ptr;
    assert(!atomic_load(&token->released));
    if (release) atomic_store(&token->released, true);
    else atomic_fetch_add(&token->frames, 1);
}

static bool readback, cleared;
static void transition(void *ctx, uint32_t id, const void *io, const uint8_t *pixels,
                       uint32_t w, uint32_t h, uint32_t stride) {
    assert(id == 3 && !cleared);
    if (!io && !pixels) cleared = true;
}
static uint32_t frames, width;
static uint8_t red;
static void present(void *ctx, uint32_t id, const void *io, const uint8_t *pixels,
                    uint32_t w, uint32_t h, uint32_t stride) {
    assert(id == 1 || id == 2);
    if (readback) {
        assert(!io && pixels && w == width && h == 24 && stride >= w * 4);
        if (id == 1) {
            assert(pixels[0] == red && pixels[1] == 0 && pixels[2] == 255 && pixels[3] == 255);
        }
    } else assert(io && !pixels);
    frames |= 1u << id;
}
static void unexpected_event(void *ctx, uint32_t id, const uint8_t *data, size_t len) {
    assert(false);
}
static void wait_frame(const NshGpuApi *api, void *s, uint32_t mask) {
    frames = 0;
    for (int i = 0; i < 5000; i++) {
        bool pending = api->tick(s, NULL, present, unexpected_event);
        if (!pending && frames == mask) return;
        usleep(2000);
    }
    fprintf(stderr, "GPU timed out, received %u, expected %u\n", frames, mask);
    assert(false);
}
#define SET(id, kind, text) api->set(s, id, kind, text, strlen(text))
int main(int argc, char **argv) {
    assert(argc == 2);
    void *lib = dlopen(argv[1], RTLD_LOCAL | RTLD_NOW);
    assert(lib);
    const NshGpuApi *(*load)(void) = dlsym(lib, "mini_nsh_gpu_v4");
    assert(load);
    const NshGpuApi *api = load();
    for (int mode = 0; mode < 2; mode++) {
        readback = mode == 0;
        Token token = {0};
        void *s = api->open(readback);
        api->on_ready(s, &token, ready);
        assert(!SET(2, 0, "unknown"));
        assert(SET(1, 1, "struct Uniforms {r:f32,} fn shade(uv:vec2f)->vec4f{return vec4f(uniforms.r,0.,1.,1.);}"));
        assert(SET(1, 2, "{\"uniforms\":{\"r\":1}}"));
        assert(SET(2, 0, "livliv-nsh-native/puppet"));
        assert(SET(2, 2, "{\"revision\":1}"));
        width = 32;
        red = 255;
        for (int id = 1; id <= 2; ++id) api->resize(s, id, 16, 12, 2, true);
        assert(!api->tick(s, NULL, present, unexpected_event));
        for (int id = 1; id <= 2; ++id) api->resize(s, id, 16, 12, 2, false);
        wait_frame(api, s, 6);
        api->remove(s, 2);
        assert(!SET(2, 2, "{}"));
        assert(SET(1, 2, "{\"uniforms\":{\"r\":0}}"));
        width = 40;
        red = 0;
        api->resize(s, 1, 20, 12, 2, false);
        wait_frame(api, s, 2);
        api->remove(s, 1);
        assert(!api->tick(s, NULL, present, unexpected_event));
        // The first value shows live children. A finite transition must
        // clear its last frame once, then let the display link stop.
        assert(SET(3, 1, "fn shade(uv:vec2f)->vec4f{return vec4f(nsh.progress);}"));
        assert(SET(3, 2, "{\"role\":2}"));
        api->resize(s, 3, 16, 12, 2, false);
        wait_frame(api, s, 0);
        float ms = 25;
        cleared = false;
        assert(api->set(s,3,10,(const char *)&ms,sizeof(ms)));
        for (int i=0;i<1000 && !cleared;i++) {
            api->tick(s,NULL,transition,unexpected_event);
            usleep(2000);
        }
        assert(cleared && !api->tick(s,NULL,transition,unexpected_event));
        api->remove(s,3);
        api->close(s);
        for (int i = 0; i < 1000 && !atomic_load(&token.released); ++i) usleep(1000);
        assert(atomic_load(&token.released));
        assert(atomic_load(&token.frames) > 0);
    }
    puts("GPU adapter and worker notifications passed");
}
