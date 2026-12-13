#include "../core/touch.h"

extern const char *nsh_touch_source(size_t *);
static const char *touch_names[] = {"onTouchStart", "onTouchMove", "onTouchEnd", "onTouchCancel", "onContextMenu",
    "onMouseEnter", "onMouseMove", "onMouseLeave", "onMouseUp"};

static void bind_touch(NshQjsRuntime *rt, uint32_t id, const char *name, JSValue val) {
    JSContext *ctx = rt->ctx;
    for (int phase = NshMouseEnter; phase < NshPointerPhaseCount; phase++) {
        if (strcmp(name,touch_names[phase])) continue;
        bool enabled = bind_indexed(ctx, &rt->touch_handlers[phase], id, val);
        rt->cbs.listen(rt->userdata,id,20 + phase - NshMouseEnter,enabled);
        return;
    }
    if (!strcmp(name, touch_names[NshContextMenu])) {
        bool enabled = bind_indexed(ctx, &rt->touch_handlers[NshContextMenu], id, val);
        rt->cbs.listen(rt->userdata, id, 9, enabled);
        return;
    }
    for (int phase = 0; phase < NshContextMenu; phase++) {
        if (strcmp(name, touch_names[phase])) continue;
        bool enabled = bind_indexed(ctx, &rt->touch_handlers[phase], id, val);
        for (int i = 0; !enabled && i < NshContextMenu; i++) {
            if (i == phase || JS_IsUndefined(rt->touch_handlers[i])) continue;
            JSValue other = JS_GetPropertyUint32(ctx, rt->touch_handlers[i], id);
            enabled = JS_IsFunction(ctx, other);
            JS_FreeValue(ctx, other);
        }
        rt->cbs.listen(rt->userdata, id, 7, enabled);
        return;
    }
}

// Only build historical samples when a listener is actually going to run.
static JSValue touch_history(JSContext *ctx, const NshTouchEvent *history, size_t count) {
    JSValue list = JS_NewArray(ctx);
    if (JS_IsException(list)) return JS_EXCEPTION;
    for (size_t i = 0; i < count; i++) {
        const NshTouchEvent *p = history + i;
        JSValue obj = JS_NewObject(ctx);
        if (JS_IsException(obj)) goto fail;
        if (JS_SetPropertyStr(ctx, obj, "timestamp", JS_NewFloat64(ctx, p->timestamp)) < 0 ||
            JS_SetPropertyStr(ctx, obj, "pageX", JS_NewFloat64(ctx, p->page_x)) < 0 ||
            JS_SetPropertyStr(ctx, obj, "pageY", JS_NewFloat64(ctx, p->page_y)) < 0 ||
            JS_SetPropertyStr(ctx, obj, "locationX", JS_NewFloat64(ctx, p->local_x)) < 0 ||
            JS_SetPropertyStr(ctx, obj, "locationY", JS_NewFloat64(ctx, p->local_y)) < 0 ||
            JS_SetPropertyStr(ctx, obj, "pressure", JS_NewFloat64(ctx, 0.5)) < 0 ||
            JS_SetPropertyStr(ctx, obj, "tiltX", JS_NewInt32(ctx, 0)) < 0 ||
            JS_SetPropertyStr(ctx, obj, "tiltY", JS_NewInt32(ctx, 0)) < 0) {
            JS_FreeValue(ctx, obj);
            goto fail;
        }
        if (JS_SetPropertyUint32(ctx, list, i, obj) < 0) goto fail;
    }
    return list;
fail:
    JS_FreeValue(ctx, list);
    return JS_EXCEPTION;
}

void qjs_rt_touch(NshQjsRuntime *rt, const NshTouchEvent *e, const NshTouchEvent *history,
                  size_t count, const uint32_t *path, size_t len) {
    JSContext *ctx = rt->ctx;
    JSValue handlers = rt->touch_handlers[e->phase];
    if (JS_IsUndefined(handlers)) return;
    if (JS_IsUndefined(rt->touch_dispatch)) {
        size_t size;
        const char *source = nsh_touch_source(&size);
        JSValue dispatch = JS_Eval(ctx, source, size, "nsh:touch", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(dispatch)) { report_callback_error(ctx, "touch"); return; }
        rt->touch_dispatch = dispatch;
    }

    // Construct one event lazily, only when this phase has a live listener.
    JSValue event = JS_UNDEFINED;
    rt->cbs.batch_begin(rt->userdata);
    for (size_t i = 0; i < len; i++) {
        JSValue fn = JS_GetPropertyUint32(ctx, handlers, path[i]);
        if (JS_IsUndefined(fn)) continue;
        if (JS_IsUndefined(event)) {
            JSValue samples = e->phase >= NshContextMenu ? JS_NULL : touch_history(ctx, history, count);
            JSValue args[] = { e->no_pointer ? JS_NULL : JS_NewUint32(ctx, e->identifier), JS_NewUint32(ctx, e->target),
                JS_NewFloat64(ctx, e->page_x), JS_NewFloat64(ctx, e->page_y),
                JS_NewFloat64(ctx, e->local_x), JS_NewFloat64(ctx, e->local_y),
                JS_NewFloat64(ctx, e->timestamp), JS_NewBool(ctx, e->phase >= NshTouchEnd),
                JS_NewInt32(ctx, e->mods), samples,
                JS_NewInt32(ctx, e->pressed_button), JS_NewInt32(ctx, e->button) };
            event = JS_IsException(samples) ? JS_EXCEPTION :
                JS_Call(ctx, rt->touch_dispatch, JS_UNDEFINED, e->phase >= NshMouseEnter ? 12 : 10, args);
            JS_FreeValue(ctx, samples);
            if (JS_IsException(event)) {
                report_callback_error(ctx, "touch");
                JS_FreeValue(ctx, fn);
                break;
            }
        }
        JSValue result = invoke_callback(ctx, fn, 1, &event);
        if (JS_IsException(result)) report_callback_error(ctx, touch_names[e->phase]);
        JS_FreeValue(ctx, result);
        JS_FreeValue(ctx, fn);
        if (i+1 < len) {
            JSValue stopped = JS_GetPropertyStr(ctx, event, "cancelBubble");
            int stop = JS_ToBool(ctx, stopped);
            JS_FreeValue(ctx, stopped);
            if (stop) break;
        }
    }
    JS_FreeValue(ctx, event);
    rt->cbs.batch_end(rt->userdata);
    qjs_rt_drain_jobs(rt);
}
