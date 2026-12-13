// Keep both the factory and the CLDR payload off the launch path.
extern const char *nsh_intl_source(size_t *);
extern size_t nsh_decimal_round(const char *, size_t, int32_t, int32_t, int32_t, char *, size_t);
#ifdef __APPLE__
#include <TargetConditionals.h>
#include <CoreFoundation/CFTimeZone.h>
#if TARGET_OS_OSX
extern const char *nsh_i18n_english(size_t *);
#endif
#endif

static JSValue intl_round(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    int32_t point, min, max;
    if (argc < 4) return JS_ThrowTypeError(ctx, "missing decimal arguments");
    if (JS_ToInt32(ctx, &point, argv[1]) || JS_ToInt32(ctx, &min, argv[2]) ||
        JS_ToInt32(ctx, &max, argv[3])) return JS_EXCEPTION;
    size_t length;
    const char *digits = JS_ToCStringLen(ctx, &length, argv[0]);
    if (!digits) return JS_EXCEPTION;
    char small[128];
    size_t cap = (point > 0 && point <= 10000 ? point : 1) + (max > 0 && max <= 10000 ? max : 0) + 2;
    char *out = cap <= sizeof(small) ? small : js_malloc(ctx, cap);
    if (!out) {
        JS_FreeCString(ctx, digits);
        return JS_EXCEPTION;
    }
    size_t n = nsh_decimal_round(digits, length, point, min, max, out, cap);
    JS_FreeCString(ctx, digits);
    JSValue result = n ? JS_NewStringLen(ctx, out, n) : JS_ThrowRangeError(ctx, "invalid decimal range");
    if (out != small) js_free(ctx, out);
    return result;
}

static JSValue intl_english(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if defined(__APPLE__) && TARGET_OS_OSX
    size_t length;
    const char *data = nsh_i18n_english(&length);
    char *copy = js_strndup(ctx, data, length);
    if (!copy) return JS_EXCEPTION;
    JSValue value = JS_ParseJSON(ctx, copy, length, "nsh:en");
    js_free(ctx, copy);
    return value;
#else
    return JS_ThrowReferenceError(ctx, "language data unavailable on this target");
#endif
}

static JSValue intl_zone(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    const char *zone = getenv("TZ");
    if (zone && *zone) return JS_NewString(ctx, zone[0] == ':' ? zone + 1 : zone);
#ifdef __APPLE__
    CFTimeZoneRef current = CFTimeZoneCopySystem();
    if (current) {
        char name[256];
        bool ok = CFStringGetCString(CFTimeZoneGetName(current), name, sizeof(name), kCFStringEncodingUTF8);
        CFRelease(current);
        if (ok) return JS_NewString(ctx, name);
    }
#endif
    return JS_NewString(ctx, "UTC");
}

static JSValue intl_member(JSContext *ctx, unsigned index) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->intl)) {
        size_t length;
        const char *source = nsh_intl_source(&length);
        JSValue factory = JS_Eval(ctx, source, length, "nsh:Intl", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return factory;
        JSValue args[] = {
            js_i18n_data(ctx, JS_UNDEFINED, 0, NULL),
            JS_NewCFunction(ctx, js_nsh_locale, "locale", 0),
            JS_NewCFunction(ctx, intl_english, "english", 0),
            JS_NewCFunction(ctx, intl_round, "round", 4),
            JS_NewCFunction(ctx, intl_zone, "localZone", 0),
        };
        JSValue result = JS_IsException(args[0]) ? JS_EXCEPTION :
            JS_Call(ctx, factory, JS_UNDEFINED, sizeof(args)/sizeof(args[0]), args);
        JS_FreeValue(ctx, factory);
        for (unsigned i = 0; i < sizeof(args)/sizeof(args[0]); i++) JS_FreeValue(ctx, args[i]);
        if (JS_IsException(result)) return result;
        rt->intl = result;
    }
    return JS_GetPropertyUint32(ctx, rt->intl, index);
}

static JSValue intl_get(JSContext *ctx, JSValue self) {
    return intl_member(ctx, 0);
}

static JSValue intl_call(JSContext *ctx, JSValue self, int argc, JSValue *argv, int magic) {
    JSValue fn = intl_member(ctx, magic);
    if (JS_IsException(fn)) return fn;
    JSValue result = JS_Call(ctx, fn, self, argc, argv);
    JS_FreeValue(ctx, fn);
    return result;
}

static void intl_install(JSContext *ctx, JSValue global) {
#if defined(__APPLE__) && TARGET_OS_OSX
    static const JSCFunctionListEntry api[] = { JS_CGETSET_DEF("Intl", intl_get, NULL) };
    JS_SetPropertyFunctionList(ctx, global, api, 1);
    static const struct { const char *type, *method; unsigned index; } entries[] = {
        {"Number", "toLocaleString", 1}, {"BigInt", "toLocaleString", 2},
        {"Date", "toLocaleString", 3}, {"Date", "toLocaleDateString", 4},
        {"Date", "toLocaleTimeString", 5},
    };
    for (unsigned i = 0; i < sizeof(entries)/sizeof(entries[0]); ++i) {
        JSValue ctor = JS_GetPropertyStr(ctx, global, entries[i].type);
        JSValue proto = JS_GetPropertyStr(ctx, ctor, "prototype");
        JSValue fn = JS_NewCFunctionMagic(ctx, intl_call, entries[i].method, 0,
            JS_CFUNC_generic_magic, entries[i].index);
        JS_DefinePropertyValueStr(ctx, proto, entries[i].method, fn, JS_PROP_CONFIGURABLE | JS_PROP_WRITABLE);
        JS_FreeValue(ctx, proto);
        JS_FreeValue(ctx, ctor);
    }
#endif
}
