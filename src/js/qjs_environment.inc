#ifdef __APPLE__
#include <sys/sysctl.h>
#endif

extern const char *nsh_displays(void *userdata, size_t *len);
static JSValue js_display_snapshot(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len;
    const char *s = nsh_displays(get_rt(ctx)->userdata, &len);
    return JS_NewStringLen(ctx, s, len);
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
