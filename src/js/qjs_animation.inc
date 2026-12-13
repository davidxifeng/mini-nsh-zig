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

extern bool nsh_animate(void *, const char *, size_t);
static JSValue js_animate(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t token = 0;
    if (argc < 1 || (argc > 1 && JS_ToUint32(ctx, &token, argv[1]))) return JS_EXCEPTION;
    size_t len;
    const char *json = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!json) return JS_EXCEPTION;
    bool ok = nsh_animate(rt->userdata, json, len);
    JS_FreeCString(ctx, json);
    if (!ok) return JS_ThrowTypeError(ctx, "invalid animation command");
    if (argc > 2 && token) bind_indexed(ctx, &rt->animation_replies, token, argv[2]);
    return JS_UNDEFINED;
}

void qjs_rt_animation_reply(NshQjsRuntime *rt, uint32_t token, double value, bool finished) {
    if (JS_IsUndefined(rt->animation_replies)) return;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_GetPropertyUint32(ctx, rt->animation_replies, token);
    if (JS_IsFunction(ctx, fn)) {
        remove_indexed(ctx, rt->animation_replies, token);
        JSValue args[] = {JS_NewFloat64(ctx, value), JS_NewBool(ctx, finished)};
        JSValue result = invoke_callback(ctx, fn, 2, args);
        if (JS_IsException(result)) report_callback_error(ctx, "animation");
        JS_FreeValue(ctx, result);
        JS_FreeValue(ctx, args[0]);
        qjs_rt_drain_jobs(rt);
    }
    JS_FreeValue(ctx, fn);
}

static void bind_animated_style(NshQjsRuntime *rt, uint32_t id, JSValue style, NshJsStyle *st) {
    JSContext *ctx = rt->ctx;
    bool bound = false;
    if (!JS_IsUndefined(rt->animated_views)) {
        JSValue old = JS_GetPropertyUint32(ctx, rt->animated_views, id);
        bound = JS_IsBool(old);
        JS_FreeValue(ctx, old);
    }
    if (JS_IsObject(style)) {
        JSValue opacity = JS_GetPropertyStr(ctx,style,"opacity");
        if (JS_IsException(opacity)) { report_callback_error(ctx,"animation style"); return; }
        bool found = JS_IsObject(opacity);
        if (found && read_f32_prop(ctx,opacity,"__baseOpacity",&st->opacity)) st->has_opacity = 1;
        JS_FreeValue(ctx,opacity);
        for (int i=0; i<st->transform.len && !found && !bound; ++i) found = st->transform.steps[i].animated;
        if (!bound && !found) return;
    } else if (!bound) return;
    JSValue args[] = {JS_NewUint32(ctx, id), style, JS_NewBool(ctx, bound)};
    JSValue res = JS_Call(ctx, rt->animate_style, JS_UNDEFINED, 3, args);
    if (JS_IsException(res)) report_callback_error(ctx, "animation style");
    else if (JS_ToBool(ctx, res)) {
        if (JS_IsUndefined(rt->animated_views)) rt->animated_views = JS_NewObjectProto(ctx, JS_NULL);
        JS_SetPropertyUint32(ctx, rt->animated_views, id, JS_TRUE);
    } else if (bound) remove_indexed(ctx, rt->animated_views, id);
    JS_FreeValue(ctx, res);
}

static const char *animation_exports[] = {"Easing", "Animated", "AnimatedNode", "AnimatedValue", "createAnimatedValue", "createMotion", "motions", "LayoutAnimation"};

static int init_animation(JSContext *ctx, JSModuleDef *m) {
    size_t len;
    const char *src = nsh_animation_source(&len);
    JSValue init = JS_Eval(ctx, src, len, "nsh:animated", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(init)) return -1;
    JSValue args[] = { JS_NewCFunction(ctx, js_animation_sample, "sample", 3),
                       JS_NewCFunction(ctx, js_animate, "animate", 3),
                       JS_NewCFunction(ctx, js_nsh_cleanup, "cleanup", 1),
                       JS_NewCFunction(ctx, js_reduce_motion, "reduceMotion", 0) };
    bool valid = true;
    for (int i = 0; i < 4; i++) valid &= !JS_IsException(args[i]);
    JSValue api = valid ? JS_Call(ctx, init, JS_UNDEFINED, 4, args) : JS_EXCEPTION;
    for (int i = 0; i < 4; i++) JS_FreeValue(ctx, args[i]);
    JS_FreeValue(ctx, init);
    if (JS_IsException(api)) return -1;
    get_rt(ctx)->animate_layout = JS_GetPropertyStr(ctx, api, "animateLayout");
    get_rt(ctx)->animate_uniforms = JS_GetPropertyStr(ctx, api, "bindUniforms");
    get_rt(ctx)->animate_style = JS_GetPropertyStr(ctx, api, "bindStyle");
    int status = 0;
    for (size_t i = 0; i < sizeof(animation_exports)/sizeof(*animation_exports); i++) {
        const char *name = animation_exports[i];
        JSValue item = JS_GetPropertyStr(ctx, api, name);
        if (JS_IsException(item) || JS_SetModuleExport(ctx, m, name, item) < 0) { status = -1; break; }
    }
    JS_FreeValue(ctx, api);
    return status;
}
