bool qjs_system_dark(void) {
#ifdef __APPLE__
    CFPropertyListRef style = CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesCurrentApplication);
    if (style) {
        bool dark = CFEqual(style, CFSTR("Dark"));
        CFRelease(style);
        return dark;
    }
#endif
    return false;
}

static JSValue js_nsh_scheme(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    return JS_NewString(ctx, rt->cbs.scheme(rt->userdata, -1) ? "dark" : "light");
}

static JSValue js_nsh_set_scheme(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    int mode = -1;
    if (argc && JS_IsString(argv[0])) {
        size_t n;
        const char* s = JS_ToCStringLen(ctx, &n, argv[0]);
        if (!s) return JS_EXCEPTION;
        if (n == 5 && !memcmp(s, "light", n)) mode = 0;
        if (n == 4 && !memcmp(s, "dark", n)) mode = 1;
        if (n == 6 && !memcmp(s, "system", n)) mode = 2;
        JS_FreeCString(ctx, s);
    }
    if (mode < 0) return JS_ThrowTypeError(ctx, "setColorScheme: expected light, dark or system");
    rt->cbs.scheme(rt->userdata, mode);
    return JS_UNDEFINED;
}

static JSValue js_nsh_token(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    if (!argc || !JS_IsString(argv[0])) return JS_UNDEFINED;
    NshQjsRuntime* rt = get_rt(ctx);
    size_t len, size;
    const char *s = JS_ToCStringLen(ctx, &len, argv[0]), *font;
    if (!s) return JS_EXCEPTION;
    double value;
    uint8_t kind = rt->cbs.token(rt->userdata, s, len, &font, &size, &value);
    JS_FreeCString(ctx, s);
    switch (kind) {
        case 1: {
            char hex[10];
            snprintf(hex, sizeof(hex), "#%08x", (unsigned)value);
            return JS_NewStringLen(ctx, hex, 9);
        }
        case 2: return JS_NewFloat64(ctx, value);
        case 3: return JS_NewStringLen(ctx, font, size);
        default: return JS_UNDEFINED;
    }
}

static JSValue js_nsh_set_theme(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    size_t len = 0;
    const char* json = NULL;
    if (argc && !JS_IsNull(argv[0]) && !JS_IsUndefined(argv[0])) {
        if (!JS_IsObject(argv[0])) return JS_ThrowTypeError(ctx, "setTheme: expected { cssVars } or null");
        JSValue text = JS_JSONStringify(ctx, argv[0], JS_UNDEFINED, JS_UNDEFINED);
        if (JS_IsException(text)) return JS_EXCEPTION;
        json = JS_ToCStringLen(ctx, &len, text);
        JS_FreeValue(ctx, text);
        if (!json) return JS_EXCEPTION;
    }
    char error[256] = {0};
    bool ok = rt->cbs.set_theme(rt->userdata, json, len, error, sizeof(error));
    if (json) JS_FreeCString(ctx, json);
    return ok ? JS_UNDEFINED : JS_ThrowTypeError(ctx, "setTheme: %s", error);
}
