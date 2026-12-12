extern const char *nsh_animation_source(size_t *);
extern int nsh_sample(void *, const char *, size_t, double, double, double *);

static JSValue js_animation_sample(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double from, rate;
    if (argc != 3 || JS_ToFloat64(ctx, &from, argv[1]) || JS_ToFloat64(ctx, &rate, argv[2])) return JS_EXCEPTION;
    size_t len;
    const char *json = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!json) return JS_EXCEPTION;
    double *values = js_malloc(ctx, sizeof(double) * 3600);
    if (!values) { JS_FreeCString(ctx, json); return JS_EXCEPTION; }
    int count = nsh_sample(get_rt(ctx)->userdata, json, len, from, rate, values);
    JS_FreeCString(ctx, json);
    JSValue result = count < 0 ? JS_ThrowTypeError(ctx, "invalid animation descriptor") : JS_NewArray(ctx);
    if (!JS_IsException(result)) {
        for (int i = 0; i < count; i++) {
            if (JS_SetPropertyUint32(ctx, result, i, JS_NewFloat64(ctx, values[i])) < 0) {
                JS_FreeValue(ctx, result);
                result = JS_EXCEPTION;
                break;
            }
        }
    }
    js_free(ctx, values);
    return result;
}

static const char *animation_exports[] = {"Easing"};

static int init_animation(JSContext *ctx, JSModuleDef *m) {
    size_t len;
    const char *src = nsh_animation_source(&len);
    JSValue init = JS_Eval(ctx, src, len, "nsh:animated", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(init)) return -1;
    JSValue sample = JS_NewCFunction(ctx, js_animation_sample, "sample", 3);
    JSValue api = JS_IsException(sample) ? JS_EXCEPTION : JS_Call(ctx, init, JS_UNDEFINED, 1, &sample);
    JS_FreeValue(ctx, sample);
    JS_FreeValue(ctx, init);
    if (JS_IsException(api)) return -1;
    int status = 0;
    for (size_t i = 0; i < sizeof(animation_exports)/sizeof(*animation_exports); i++) {
        const char *name = animation_exports[i];
        JSValue item = JS_GetPropertyStr(ctx, api, name);
        if (JS_IsException(item) || JS_SetModuleExport(ctx, m, name, item) < 0) { status = -1; break; }
    }
    JS_FreeValue(ctx, api);
    return status;
}
