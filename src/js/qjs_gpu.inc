extern const char *nsh_gpu_source(size_t *);
extern bool nsh_shaders_available(void);
extern bool nsh_gpu_update(void *, uint32_t, uint8_t, const char *, size_t);

static JSValue js_shaders_available(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx, nsh_shaders_available());
}

static JSValue js_gpu_update(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id, kind;
    if (argc != 3 || JS_ToUint32(ctx, &id, argv[0]) || JS_ToUint32(ctx, &kind, argv[1]))
        return JS_EXCEPTION;
    size_t len;
    const char *data = JS_ToCStringLen(ctx, &len, argv[2]);
    if (!data) return JS_EXCEPTION;
    bool ok = nsh_gpu_update(get_rt(ctx)->userdata, id, kind, data, len);
    JS_FreeCString(ctx, data);
    return ok ? JS_UNDEFINED : JS_ThrowOutOfMemory(ctx);
}

static JSValue gpu_call(JSContext *ctx, const char *name, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->gpu)) {
        size_t len;
        const char *src = nsh_gpu_source(&len);
        JSValue init = JS_Eval(ctx, src, len, "nsh:gpu", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return init;
        JSValue args[] = {JS_NewCFunction(ctx, js_create_view, "createView", 0),
                          JS_NewCFunction(ctx, js_rt_spread, "spread", 2),
                          JS_NewCFunction(ctx, js_rt_insert, "insert", 3),
                          JS_NewCFunction(ctx, js_nsh_effect, "effect", 1),
                          JS_NewCFunction(ctx, js_gpu_update, "update", 3)};
        bool ok = true;
        for (int i = 0; i < 5; ++i) ok &= !JS_IsException(args[i]);
        JSValue obj = ok ? JS_Call(ctx, init, JS_UNDEFINED, 5, args) : JS_EXCEPTION;
        for (int i = 0; i < 5; ++i) JS_FreeValue(ctx, args[i]);
        JS_FreeValue(ctx, init);
        if (JS_IsException(obj)) return obj;
        rt->gpu = obj;
    }
    JSValue fn = JS_GetPropertyStr(ctx, rt->gpu, name);
    if (JS_IsException(fn)) return fn;
    JSValue result = JS_Call(ctx, fn, JS_UNDEFINED, argc, argv);
    JS_FreeValue(ctx, fn);
    return result;
}

static JSValue js_shader(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "Shader", argc, argv);
}
static JSValue js_gpu_view(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "gpuView", argc, argv);
}
