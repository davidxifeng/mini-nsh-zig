extern const char *nsh_audio_source(size_t *);
extern int32_t nsh_audio_mode(void *);
#if TARGET_OS_OSX
#include "../platform/apple/audio.h"

extern uint64_t nsh_audio_wake_id(void);

static void audio_ready(void *user, uint32_t id, double duration) {
    NshQjsRuntime *rt = user;
    JSValue args[] = {JS_NewUint32(rt->ctx, id), JS_NewFloat64(rt->ctx, duration)};
    JSValue ret = JS_Call(rt->ctx, rt->audio_ready, JS_UNDEFINED, 2, args);
    if (JS_IsException(ret)) report_callback_error(rt->ctx, "audio");
    JS_FreeValue(rt->ctx, ret);
}

static JSValue read_track(JSContext *ctx, uint32_t id, const uint8_t *data, size_t size) {
    nsh_audio_open(get_rt(ctx)->audio, id, data, size);
    return JS_UNDEFINED;
}
#endif

bool qjs_audio_pending(NshQjsRuntime *rt) {
#if TARGET_OS_OSX
    return rt->audio && nsh_audio_pending(rt->audio);
#else
    return false;
#endif
}

bool qjs_audio_poll(NshQjsRuntime *rt, uint64_t wake) {
#if TARGET_OS_OSX
    if (rt->audio && rt->audio_wake == wake) {
        nsh_audio_drain(rt->audio, audio_ready, rt);
        return true;
    }
#endif
    return false;
}

// The JS wrapper retains only numeric handles. No JS values or borrowed
// backing stores can escape onto the AVFoundation worker.
static JSValue js_audio(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    NshQjsRuntime *rt = get_rt(ctx);
    int mode = nsh_audio_mode(rt->userdata);
    if (!argc) return JS_NewInt32(ctx, mode);
    uint32_t op, id;
    if (mode <= 0 || argc < 2 || JS_ToUint32(ctx, &op, argv[0]) || JS_ToUint32(ctx, &id, argv[1]))
        return JS_ThrowTypeError(ctx, "invalid audio operation");
    if (op == SoundOpen || op == PlayerOpen) {
        if (!rt->audio) {
            rt->audio_wake = nsh_audio_wake_id();
            rt->audio = nsh_audio_create(mode == 2, rt->userdata, rt->cbs.native_wake, rt->audio_wake);
        }
        if (argc == 3 && JS_IsString(argv[2])) {
            nsh_audio_reserve(rt->audio, id, op == SoundOpen);
            JSValue args[] = { JS_NewInt32(ctx, 0), argv[2], JS_UNDEFINED, JS_NewInt32(ctx, 0) };
            return start_file_op(ctx, 4, args, read_track, id);
        }
        size_t size;
        if (argc != 3 || JS_GetTypedArrayType(argv[2]) != JS_TYPED_ARRAY_UINT8)
            return JS_ThrowTypeError(ctx, "expected audio bytes");
        const uint8_t *data = JS_GetUint8Array(ctx, &size, argv[2]);
        if (!data && JS_HasException(ctx)) return JS_EXCEPTION;
        nsh_audio_reserve(rt->audio, id, op == SoundOpen);
        nsh_audio_open(rt->audio, id, data, size);
        return JS_UNDEFINED;
    }
    double value = 0, rate = 1;
    if ((argc > 2 && JS_ToFloat64(ctx, &value, argv[2])) ||
        (argc > 3 && JS_ToFloat64(ctx, &rate, argv[3]))) return JS_EXCEPTION;
    return JS_NewFloat64(ctx, nsh_audio_command(rt->audio, id, op, value, rate,
                                                argc > 4 && JS_ToBool(ctx, argv[4])));
#else
    return JS_NewInt32(ctx, 0);
#endif
}

static int init_audio(JSContext *ctx, JSModuleDef *m) {
    size_t len;
    const char *source = nsh_audio_source(&len);
    JSValue factory = JS_Eval(ctx, source, len, "nsh:audio", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(factory)) return -1;
    JSValue args[] = { JS_NewCFunction(ctx, js_audio, "audio", 0),
                       JS_NewCFunction(ctx, js_nsh_cleanup, "cleanup", 1),
                       JS_NewCFunction(ctx, js_asset, "asset", 1) };
    bool ok = true;
    for (int i = 0; i < 3; ++i) ok &= !JS_IsException(args[i]);
    JSValue api = ok ? JS_Call(ctx, factory, JS_UNDEFINED, 3, args) : JS_EXCEPTION;
    for (int i = 0; i < 3; ++i) JS_FreeValue(ctx, args[i]);
    JS_FreeValue(ctx, factory);
    if (JS_IsException(api)) return -1;
    NshQjsRuntime *rt = get_rt(ctx);
    rt->audio_ready = JS_GetPropertyStr(ctx, api, "ready");
    if (JS_IsException(rt->audio_ready)) { JS_FreeValue(ctx, api); return -1; }
    const char *names[] = { "Sound", "AudioPlayer" };
    for (int i = 0; i < 2; ++i) {
        JSValue item = JS_GetPropertyStr(ctx, api, names[i]);
        if (JS_IsException(item) || JS_SetModuleExport(ctx, m, names[i], item) < 0) {
            ok = false;
            break;
        }
    }
    JS_FreeValue(ctx, api);
    return ok ? 0 : -1;
}
