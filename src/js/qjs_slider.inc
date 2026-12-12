// Mirror core/slider.zig. Pass scalars directly on each controlled update.
typedef struct { double min, max, step, start, end; uint32_t flags; } SliderSpec;
extern void nsh_slider(void *, uint32_t, const SliderSpec *);
extern void nsh_slider_part(void *, uint32_t, uint32_t);

static JSValue js_slider(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    SliderSpec s;
    if (argc != 7) return JS_ThrowTypeError(ctx, "expected slider configuration");
    if (JS_ToUint32(ctx, &id, argv[0]) || JS_ToFloat64(ctx, &s.min, argv[1]) ||
        JS_ToFloat64(ctx, &s.max, argv[2]) || JS_ToFloat64(ctx, &s.step, argv[3]) ||
        JS_ToFloat64(ctx, &s.start, argv[4]) || JS_ToFloat64(ctx, &s.end, argv[5]) ||
        JS_ToUint32(ctx, &s.flags, argv[6])) return JS_EXCEPTION;
    nsh_slider(get_rt(ctx)->userdata, id, &s);
    return JS_UNDEFINED;
}

void qjs_rt_slider(NshQjsRuntime *rt, uint32_t id, const SliderSpec *spec, bool changed, bool ended) {
    JSContext *ctx = rt->ctx;
    for (size_t i = 0; i < rt->handlers_len; ++i) {
        if (rt->handlers[i].node_id != id || rt->handlers[i].event_kind != 6) continue;
        JSValue args[] = { JS_NewFloat64(ctx, spec->end),
            (spec->flags & 1) ? JS_NewFloat64(ctx, spec->start) : JS_UNDEFINED,
            JS_NewBool(ctx, changed), JS_NewBool(ctx, ended) };
        JSValue res = invoke_callback(ctx, rt->handlers[i].fn, 4, args);
        if (JS_IsException(res)) report_callback_error(ctx, "slider");
        JS_FreeValue(ctx, res);
        qjs_rt_drain_jobs(rt);
        break;
    }
}
