#ifdef __APPLE__
#include <sys/sysctl.h>
#endif

extern const char *nsh_displays(void *userdata, size_t *len);
static JSValue js_display_snapshot(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len;
    const char *s = nsh_displays(get_rt(ctx)->userdata, &len);
    return JS_NewStringLen(ctx, s, len);
}

typedef struct {
    uint64_t memory;
    double fps, refresh, dropped;
    uint32_t revision;
    bool valid;
} NshPerfReading;

extern bool nsh_fps_query(void *, NshPerfReading *);
extern void nsh_fps_set(void *, bool, uint8_t);
static JSValue js_fps_enabled(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx,nsh_fps_query(get_rt(ctx)->userdata,NULL));
}
static JSValue js_set_fps(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (argc < 1 || !JS_IsBool(argv[0])) return JS_ThrowTypeError(ctx,"expected an enabled flag");
    nsh_fps_set(get_rt(ctx)->userdata, JS_ToBool(ctx,argv[0]), 0);
    return JS_UNDEFINED;
}
static JSValue js_fps_mode(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (argc < 1 || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx,"expected an FPS mode");
    const char *s = JS_ToCString(ctx,argv[0]);
    if (!s) return JS_EXCEPTION;
    uint8_t mode = !strcmp(s,"expanded") ? 1 : !strcmp(s,"collapsed") ? 2 : !strcmp(s,"hidden") ? 3 : 0;
    JS_FreeCString(ctx,s);
    if (!mode) return JS_ThrowTypeError(ctx,"invalid FPS mode");
    nsh_fps_set(get_rt(ctx)->userdata,false,mode);
    return JS_UNDEFINED;
}
static JSValue js_perf_stats(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshPerfReading sample;
    NshQjsRuntime *rt = get_rt(ctx);
    bool valid = nsh_fps_query(rt->userdata,&sample);
    if (sample.revision == rt->perf_revision && !JS_IsUndefined(rt->perf_snapshot))
        return JS_DupValue(ctx,rt->perf_snapshot);
    JS_FreeValue(ctx,rt->perf_snapshot);
    rt->perf_snapshot = JS_UNDEFINED;
    rt->perf_revision = sample.revision;
    if (!valid) return JS_NULL;
    JSValue out = JS_NewObject(ctx);
    if (JS_IsException(out)) return out;
    JS_SetPropertyStr(ctx,out,"fps",JS_NewFloat64(ctx,sample.fps));
    JS_SetPropertyStr(ctx,out,"refreshRate",sample.refresh ? JS_NewFloat64(ctx,sample.refresh) : JS_NULL);
    JS_SetPropertyStr(ctx,out,"dropped",JS_NewFloat64(ctx,sample.dropped));
    JS_SetPropertyStr(ctx,out,"memory",sample.memory ? JS_NewFloat64(ctx,(double)sample.memory) : JS_NULL);
    rt->perf_snapshot = JS_DupValue(ctx,out);
    return out;
}

extern uint8_t nsh_input_modality(void *);
static JSValue js_input_modality(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint8_t mode = nsh_input_modality(get_rt(ctx)->userdata);
    return mode ? JS_NewString(ctx,mode == 1 ? "keyboard" : "pointer") : JS_NULL;
}

extern bool nsh_accessibility(void *userdata, uint8_t reader);

static JSValue js_reduce_motion(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx, nsh_accessibility(get_rt(ctx)->userdata, 0));
}

static JSValue js_screen_reader(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx, nsh_accessibility(get_rt(ctx)->userdata, 1));
}

static JSValue js_os_version(JSContext *ctx, JSValue self) {
#ifdef __APPLE__
    char version[64];
    size_t len = sizeof(version);
    if (sysctlbyname("kern.osproductversion", version, &len, NULL, 0) == 0) {
        char *minor = strchr(version, '.');
        char *patch = minor ? strchr(minor + 1, '.') : NULL;
        if (patch) *patch = 0;
        return JS_NewString(ctx, version);
    }
#endif
    return JS_NewString(ctx, "0.0");
}

static JSValue js_platform_select(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc || !JS_IsObject(argv[0])) return JS_UNDEFINED;
    const char *keys[] = { "macos", "desktop", "native", "default" };
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        JSValue v = JS_GetPropertyStr(ctx, argv[0], keys[i]);
        if (!JS_IsUndefined(v)) return v;
    }
    return JS_UNDEFINED;
}

static const JSCFunctionListEntry platform_funcs[] = {
    JS_PROP_STRING_DEF("name", "macos", JS_PROP_ENUMERABLE),
    JS_PROP_STRING_DEF("os", "macos", JS_PROP_ENUMERABLE),
    JS_CGETSET_DEF2("version", js_os_version, NULL, JS_PROP_ENUMERABLE),
    JS_PROP_STRING_DEF("idiom", "desktop", JS_PROP_ENUMERABLE),
    JS_PROP_BOOL_DEF("desktop", true, JS_PROP_ENUMERABLE),
    JS_PROP_BOOL_DEF("catalyst", false, JS_PROP_ENUMERABLE),
    JS_CFUNC_DEF("select", 1, js_platform_select),
};
