extern const char *nsh_image_source(size_t *);
extern bool nsh_image_info(void *, const char *, size_t, const uint8_t *, size_t, double *);

static JSValue image_info(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len, count = 0;
    const uint8_t *data = argc > 1 ? JS_GetUint8Array(ctx, &count, argv[1]) : NULL;
    if (!data && JS_HasException(ctx)) return JS_EXCEPTION;
    const char *url = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!url) return JS_EXCEPTION;
    double dims[2];
    bool valid = nsh_image_info(get_rt(ctx)->userdata, url, len, data, count, dims);
    JS_FreeCString(ctx, url);
    return valid ? image_dimensions(ctx, dims) : JS_NULL;
}

// Only parse the loader when a static method is actually used.
static JSValue image_call(JSContext *ctx, JSValue self, int argc, JSValue *argv, int prefetch) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->images)) {
        size_t len;
        const char *src = nsh_image_source(&len);
        JSValue factory = JS_Eval(ctx, src, len, "nsh:image", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return factory;
        JSValue args[] = {JS_NewCFunction(ctx, image_info, "info", 1),
                          JS_NewCFunction(ctx, js_file_op, "fileOp", 4)};
        JSValue loader = JS_IsException(args[0]) || JS_IsException(args[1]) ? JS_EXCEPTION :
            JS_Call(ctx, factory, JS_UNDEFINED, 2, args);
        JS_FreeValue(ctx, args[0]);
        JS_FreeValue(ctx, args[1]);
        JS_FreeValue(ctx, factory);
        if (JS_IsException(loader)) return loader;
        rt->images = loader;
    }
    JSValue args[] = {argc ? argv[0] : JS_UNDEFINED, JS_NewBool(ctx, prefetch)};
    return JS_Call(ctx, rt->images, JS_UNDEFINED, 2, args);
}

static int init_image(JSContext *ctx, JSModuleDef *m) {
    static const JSCFunctionListEntry methods[] = {
        JS_CFUNC_MAGIC_DEF("getSize", 1, image_call, 0),
        JS_CFUNC_MAGIC_DEF("prefetch", 1, image_call, 1),
    };
    JSValue tag = JS_NewCFunction(ctx, js_nsh_placeholder_tag, "Image", 1);
    if (JS_IsException(tag)) return -1;
    if (JS_SetPropertyFunctionList(ctx, tag, methods, 2) < 0) {
        JS_FreeValue(ctx, tag);
        return -1;
    }
    return JS_SetModuleExport(ctx, m, "Image", tag);
}
