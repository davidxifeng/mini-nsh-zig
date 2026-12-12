extern const char *nsh_audio_source(size_t *);
extern int32_t nsh_audio_mode(void *);
#if TARGET_OS_OSX
#include "../platform/apple/audio.h"

static JSValue read_track(JSContext *ctx, uint32_t id, const uint8_t *data, size_t size) {
    NshQjsRuntime *rt = get_rt(ctx);
    int mode = nsh_audio_mode(rt->userdata);
    if (mode <= 0) return JS_ThrowTypeError(ctx, "audio unavailable");
    if (!rt->audio) rt->audio = nsh_audio_create(mode == 2);
    nsh_audio_open(rt->audio, id, false, data, size);
    return JS_UNDEFINED;
}
#endif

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
        if (op == PlayerOpen && argc == 3 && JS_IsString(argv[2])) {
            JSValue args[] = { JS_NewInt32(ctx, 0), argv[2], JS_UNDEFINED, JS_NewInt32(ctx, 0) };
            return start_file_op(ctx, 4, args, read_track, id);
        }
        size_t size;
        if (argc != 3 || JS_GetTypedArrayType(argv[2]) != JS_TYPED_ARRAY_UINT8)
            return JS_ThrowTypeError(ctx, "expected audio bytes");
        const uint8_t *data = JS_GetUint8Array(ctx, &size, argv[2]);
        if (!data && JS_HasException(ctx)) return JS_EXCEPTION;
        if (!rt->audio) rt->audio = nsh_audio_create(mode == 2);
        nsh_audio_open(rt->audio, id, op == SoundOpen, data, size);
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
                       JS_NewCFunction(ctx, js_asset, "asset", 1),
                       JS_NewCFunction(ctx, js_file_op, "fileOp", 4) };
    bool ok = true;
    for (int i = 0; i < 4; ++i) ok &= !JS_IsException(args[i]);
    JSValue api = ok ? JS_Call(ctx, factory, JS_UNDEFINED, 4, args) : JS_EXCEPTION;
    for (int i = 0; i < 4; ++i) JS_FreeValue(ctx, args[i]);
    JS_FreeValue(ctx, factory);
    if (JS_IsException(api)) return -1;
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
