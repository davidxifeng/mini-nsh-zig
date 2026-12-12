// Keep promises in VM-owned memory until the engine has published layout.
// Requests from a continuation are queued for the next turn.
static JSValue js_measure(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    MeasureRequest* req = js_malloc(ctx, sizeof(*req));
    if (!req) return JS_EXCEPTION;
    JSValue pair[2];
    JSValue promise = JS_NewPromiseCapability(ctx, pair);
    if (JS_IsException(promise)) {
        js_free(ctx, req);
        return promise;
    }
    JS_FreeValue(ctx, pair[1]);
    JS_ToUint32(ctx, &req->id, data[0]);
    req->position = magic == 1;
    req->resolve = pair[0];
    req->next = NULL;
    if (rt->last_measure) rt->last_measure->next = req;
    else rt->measures = req;
    rt->last_measure = req;
    rt->cbs.request_layout(rt->userdata);
    return promise;
}

static JSValue js_pair(JSContext* ctx, const char* x, const char* y, const float* values) {
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return obj;
    if (JS_SetPropertyStr(ctx, obj, x, JS_NewFloat64(ctx, values[0])) < 0 ||
        JS_SetPropertyStr(ctx, obj, y, JS_NewFloat64(ctx, values[1])) < 0) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    return obj;
}

static JSValue layout_payload(JSContext* ctx, const float* frame, bool page) {
    JSValue result = JS_NewObject(ctx);
    if (JS_IsException(result)) return result;
    JSValue bounds = JS_NewObject(ctx);
    if (JS_IsException(bounds) ||
        JS_SetPropertyStr(ctx, bounds, "origin", js_pair(ctx, "x", "y", frame)) < 0 ||
        JS_SetPropertyStr(ctx, bounds, "size", js_pair(ctx, "width", "height", frame + 2)) < 0) {
        JS_FreeValue(ctx, bounds);
        JS_FreeValue(ctx, result);
        return JS_EXCEPTION;
    }
    if (JS_SetPropertyStr(ctx, result, "bounds", bounds) < 0 ||
        (page && JS_SetPropertyStr(ctx, result, "pagePosition", js_pair(ctx, "x", "y", frame + 4)) < 0) ||
        JS_HasException(ctx)) {
        JS_FreeValue(ctx, result);
        return JS_EXCEPTION;
    }
    return result;
}

static JSValue read_measurement(NshQjsRuntime* rt, uint32_t id) {
    float frame[6];
    if (!rt->cbs.measure(rt->userdata, id, frame)) return JS_NULL;
    return layout_payload(rt->ctx, frame, true);
}

static JSValue read_scroll_position(NshQjsRuntime* rt, uint32_t id) {
    uint32_t index;
    float offset;
    if (!rt->cbs.scroll_position(rt->userdata, id, &index, &offset)) return JS_NULL;
    JSContext* ctx = rt->ctx;
    JSValue result = JS_NewObject(ctx);
    if (JS_IsException(result)) return result;
    if (JS_SetPropertyStr(ctx, result, "index", JS_NewUint32(ctx, index)) < 0 ||
        JS_SetPropertyStr(ctx, result, "offset", JS_NewFloat64(ctx, offset)) < 0) {
        JS_FreeValue(ctx, result);
        return JS_EXCEPTION;
    }
    return result;
}

static void finish_measurements(NshQjsRuntime* rt, bool deliver) {
    JSContext* ctx = rt->ctx;
    MeasureRequest* req = rt->measures;
    rt->measures = rt->last_measure = NULL;
    while (req) {
        MeasureRequest* next = req->next;
        if (deliver) {
            JSValue value = req->position ? read_scroll_position(rt, req->id) : read_measurement(rt, req->id);
            JSValue result = JS_IsException(value) ? JS_EXCEPTION :
                JS_Call(ctx, req->resolve, JS_UNDEFINED, 1, &value);
            if (JS_IsException(result)) report_callback_error(ctx, "measure");
            JS_FreeValue(ctx, result);
            JS_FreeValue(ctx, value);
        }
        JS_FreeValue(ctx, req->resolve);
        js_free(ctx, req);
        req = next;
    }
}

void qjs_rt_after_layout(NshQjsRuntime* rt, const NshLayoutEvent* events, size_t count) {
    // A measure() requested by a layout handler belongs to the next turn.
    finish_measurements(rt, true);
    if (count) {
        JSContext *ctx = rt->ctx;
        rt->cbs.batch_begin(rt->userdata);
        for (size_t i = 0; i < count; i++) {
            JSValue fn = JS_GetPropertyUint32(ctx, rt->layout_handlers, events[i].id);
            if (JS_IsFunction(ctx, fn)) {
                JSValue arg = layout_payload(ctx, events[i].frame, false);
                JSValue result = JS_IsException(arg) ? JS_EXCEPTION : invoke_callback(ctx, fn, 1, &arg);
                if (JS_IsException(result)) report_callback_error(ctx, "onLayout");
                JS_FreeValue(ctx, result);
                JS_FreeValue(ctx, arg);
            } else if (JS_IsException(fn)) report_callback_error(ctx, "onLayout");
            JS_FreeValue(ctx, fn);
        }
        rt->cbs.batch_end(rt->userdata);
    }
    qjs_rt_drain_jobs(rt);
}
