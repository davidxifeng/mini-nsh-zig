extern const char *nsh_process_source(size_t *);
extern bool nsh_process_env(void *, const char *, size_t);
#if TARGET_OS_OSX
#include <crt_externs.h>
#endif

static JSValue js_process_env(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return obj;
#if TARGET_OS_OSX
    for (char **p = *_NSGetEnviron(); *p; p++) {
        const char *eq = strchr(*p, '=');
        if (!eq || !nsh_process_env(get_rt(ctx)->userdata, *p, eq - *p)) continue;
        JSAtom key = JS_NewAtomLen(ctx, *p, eq - *p);
        int ok = key ? JS_DefinePropertyValue(ctx, obj, key, JS_NewString(ctx, eq+1), JS_PROP_C_W_E) : -1;
        JS_FreeAtom(ctx, key);
        if (ok < 0) { JS_FreeValue(ctx, obj); return JS_EXCEPTION; }
    }
#endif
    return obj;
}

// The standard module and global share one lazy instance per VM.
static JSValue js_process(JSContext *ctx, JSValue self) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->process)) {
        size_t len;
        const char *source = nsh_process_source(&len);
        JSValue init = JS_Eval(ctx, source, len, "nsh:process", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return init;
        JSValue args[] = { JS_NewCFunction(ctx, js_system_info, "systemInfo", 1),
                           JS_NewCFunction(ctx, js_process_env, "env", 0) };
        JSValue obj = JS_IsException(args[0]) || JS_IsException(args[1]) ? JS_EXCEPTION :
                      JS_Call(ctx, init, JS_UNDEFINED, 2, args);
        JS_FreeValue(ctx, args[0]);
        JS_FreeValue(ctx, args[1]);
        JS_FreeValue(ctx, init);
        if (JS_IsException(obj)) return obj;
        rt->process = obj;
    }
    return JS_DupValue(ctx, rt->process);
}

static const JSCFunctionListEntry process_globals[] = { JS_CGETSET_DEF("process", js_process, NULL) };
