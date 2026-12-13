extern const char *nsh_gpu_source(size_t *);
extern uint8_t nsh_web_access(void *);
extern bool nsh_shaders_available(void);
extern bool nsh_component_update(void *, uint32_t, uint8_t, uint32_t, const char *, size_t);

static JSValue js_shaders_available(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx, nsh_shaders_available());
}

static JSValue js_component_update(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id, kind, token = 0;
    if (argc < 3 || JS_ToUint32(ctx, &id, argv[0]) || JS_ToUint32(ctx, &kind, argv[1]))
        return JS_EXCEPTION;
    NshQjsRuntime *rt = get_rt(ctx);
    if (argc == 5) {
        if (JS_ToUint32(ctx, &token, argv[3])) return JS_EXCEPTION;
        if (!bind_indexed(ctx, kind != 1 ? &rt->component_event_handlers : &rt->ready_handlers, id, argv[4])) token = 0;
    }
    size_t len;
    const char *data = JS_ToCStringLen(ctx, &len, argv[2]);
    if (!data) return JS_EXCEPTION;
    bool ok = nsh_component_update(rt->userdata, id, kind, token, data, len);
    JS_FreeCString(ctx, data);
    return ok ? JS_UNDEFINED : JS_ThrowOutOfMemory(ctx);
}

void qjs_rt_component_event(NshQjsRuntime *rt, uint32_t id, const char *json, size_t len) {
    if (JS_IsUndefined(rt->component_event_handlers)) return;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_GetPropertyUint32(ctx, rt->component_event_handlers, id);
    if (JS_IsFunction(ctx, fn)) {
        JSValue arg = JS_ParseJSON(ctx, json, len, "<component event>");
        JSValue result = JS_IsException(arg) ? JS_EXCEPTION : invoke_callback(ctx, fn, 1, &arg);
        if (JS_IsException(result)) report_callback_error(ctx, "component event");
        JS_FreeValue(ctx, result);
        JS_FreeValue(ctx, arg);
        qjs_rt_drain_jobs(rt);
    }
    JS_FreeValue(ctx, fn);
}

void qjs_rt_shader_result(NshQjsRuntime *rt, uint32_t id, uint32_t token, bool refused) {
    if (JS_IsUndefined(rt->ready_handlers)) return;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_GetPropertyUint32(ctx, rt->ready_handlers, id);
    if (JS_IsFunction(ctx, fn)) {
        JSValue args[] = { JS_NewUint32(ctx, token), JS_NewBool(ctx,refused) };
        JSValue result = invoke_callback(ctx, fn, 2, args);
        if (JS_IsException(result)) report_callback_error(ctx, refused ? "onError" : "onReady");
        JS_FreeValue(ctx, result);
        JS_FreeValue(ctx, args[0]);
        qjs_rt_drain_jobs(rt);
    }
    JS_FreeValue(ctx, fn);
}

static JSValue gpu_call(JSContext *, const char *, int, JSValue *);
#include "qjs_canvas.inc"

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
                          JS_NewCFunction(ctx, js_component_update, "update", 3),
                          JS_DupValue(ctx, rt->animate_uniforms),
                          JS_NewCFunction(ctx, js_nsh_signal, "signal", 1),
                          JS_NewCFunction(ctx, js_canvas_draw, "draw", 1),
                          JS_NewCFunction(ctx, js_canvas_color, "color", 1),
                          JS_NewUint32(ctx,nsh_web_access(rt->userdata)),
                          JS_NewCFunction(ctx, js_nsh_cleanup, "cleanup", 1),
                          JS_NewCFunction(ctx, canvas_recorder, "record", 1),
                          JS_DupValue(ctx,rt->canvas_protos),
                          JS_NewCFunction(ctx, js_publish_ref, "publishRef", 2)};
        const int count = sizeof(args) / sizeof(args[0]);
        bool ok = true;
        for (int i = 0; i < count; ++i) ok &= !JS_IsException(args[i]);
        JSValue obj = ok ? JS_Call(ctx, init, JS_UNDEFINED, count, args) : JS_EXCEPTION;
        for (int i = 0; i < count; ++i) JS_FreeValue(ctx, args[i]);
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

static JSValue js_video(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "Video", argc, argv);
}

static JSValue js_plot_canvas(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    return gpu_call(ctx,"plotCanvas",argc,argv);
}

static JSValue js_webview(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "WebView", argc, argv);
}

static JSValue web_available(JSContext *ctx, JSValue self, int argc, JSValue *argv, int flag) {
    JSValue pair[2];
    JSValue result = JS_NewPromiseCapability(ctx, pair);
    if (JS_IsException(result)) return result;
    JSValue value = JS_NewBool(ctx, (nsh_web_access(get_rt(ctx)->userdata) & flag) != 0);
    JSValue done = JS_Call(ctx, pair[0], JS_UNDEFINED, 1, &value);
    JS_FreeValue(ctx,pair[0]);
    JS_FreeValue(ctx,pair[1]);
    if (JS_IsException(done)) { JS_FreeValue(ctx,result); return done; }
    JS_FreeValue(ctx,done);
    return result;
}

static int init_webview(JSContext *ctx, JSModuleDef *m) {
    static const JSCFunctionListEntry methods[] = {
        JS_CFUNC_MAGIC_DEF("available", 0, web_available, 1),
        JS_CFUNC_MAGIC_DEF("inputAvailable", 0, web_available, 2),
        JS_CFUNC_MAGIC_DEF("evaluateAvailable", 0, web_available, 4),
    };
    JSValue fn = JS_NewCFunction(ctx, js_webview, "WebView", 1);
    if (JS_IsException(fn)) return -1;
    if (JS_SetPropertyFunctionList(ctx, fn, methods, sizeof(methods) / sizeof(methods[0])) < 0) { JS_FreeValue(ctx,fn); return -1; }
    return JS_SetModuleExport(ctx,m,"WebView",fn);
}

static JSValue js_shader(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "Shader", argc, argv);
}
static JSValue js_navigation_shader(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "navigationShader", argc, argv);
}
static JSValue js_shader_effect(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "ShaderEffect", argc, argv);
}
static JSValue js_shader_transition(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "ShaderTransition", argc, argv);
}
static JSValue js_screen_effect(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "ScreenEffect", argc, argv);
}
static JSValue js_screen_transition(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "ScreenTransition", argc, argv);
}
static JSValue js_native_component(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "nativeComponent", argc, argv);
}
static JSValue js_gpu_view(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "gpuView", argc, argv);
}
