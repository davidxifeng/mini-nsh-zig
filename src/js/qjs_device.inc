extern bool nsh_compact(void *, bool);
extern float nsh_pixel_ratio(void *);

static JSValue size_class(JSContext *ctx, bool vertical) {
    NshQjsRuntime *rt = get_rt(ctx);
    bool compact;
    if (JS_IsNull(rt->scope)) {
        compact = nsh_compact(rt->userdata, vertical);
    } else {
        // Window scopes own their own reactive size, independent of the primary.
        JSValue size = js_window_size(ctx, JS_UNDEFINED, 0, NULL);
        if (JS_IsException(size)) return size;
        JSValue axis = JS_GetPropertyStr(ctx, size, vertical ? "height" : "width");
        JS_FreeValue(ctx, size);
        double n;
        int failed = JS_IsException(axis) || JS_ToFloat64(ctx, &n, axis);
        JS_FreeValue(ctx, axis);
        if (failed) return JS_EXCEPTION;
        compact = n < 600;
    }
    return JS_NewString(ctx, compact ? "compact" : "regular");
}

static JSValue js_horizontal_class(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return size_class(ctx, false);
}

static JSValue js_vertical_class(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return size_class(ctx, true);
}

static JSValue js_pixel_ratio(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewFloat64(ctx, nsh_pixel_ratio(get_rt(ctx)->userdata));
}

static JSValue js_reserved_regions(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    // macOS supplies a rectangular content surface, with no embedded occlusions.
    return JS_NewArray(ctx);
}

extern double nsh_font_scale(void *);
extern bool nsh_set_font_scale(void *, double);

static JSValue js_font_scale(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewFloat64(ctx, nsh_font_scale(get_rt(ctx)->userdata));
}

static JSValue js_set_font_scale(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double scale = 0;
    if (argc && JS_IsString(argv[0])) {
        size_t n;
        const char *value = JS_ToCStringLen(ctx, &n, argv[0]);
        if (!value) return JS_EXCEPTION;
        if (n == 6 && !memcmp(value, "system", 6)) scale = 1;
        JS_FreeCString(ctx, value);
    } else if (argc && JS_IsNumber(argv[0]) && JS_ToFloat64(ctx, &scale, argv[0]) < 0) {
        return JS_EXCEPTION;
    }
    if (!(scale > 0) || scale > FLT_MAX || (float)scale == 0)
        return JS_ThrowTypeError(ctx, "setFontScale: expected a finite number above 0 or \"system\"");
    if (!nsh_set_font_scale(get_rt(ctx)->userdata, scale)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}
