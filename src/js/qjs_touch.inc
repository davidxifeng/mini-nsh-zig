#include "../core/touch.h"

extern const char *nsh_pan_source(size_t *);
static JSValue pan_create(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->pan_factory)) {
        size_t n;
        const char *source = nsh_pan_source(&n);
        JSValue factory = JS_Eval(ctx,source,n,"nsh:pan",JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return factory;
        rt->pan_factory = factory;
    }
    return JS_Call(ctx,rt->pan_factory,JS_UNDEFINED,argc,argv);
}
static const JSCFunctionListEntry pan_funcs[] = {JS_CFUNC_DEF("create",1,pan_create)};

extern const char *nsh_touch_source(size_t *);
static const char *touch_names[] = {"onTouchStart", "onTouchMove", "onTouchEnd", "onTouchCancel", "onContextMenu",
    "onMouseEnter", "onMouseMove", "onMouseLeave", "onMouseUp", "onWheel",
    "onTouchStartCapture","onTouchMoveCapture","onTouchEndCapture","onTouchCancelCapture",
    "onStartShouldSetResponder","onMoveShouldSetResponder",
    "onStartShouldSetResponderCapture","onMoveShouldSetResponderCapture",
    "onResponderGrant","onResponderReject","onResponderStart","onResponderMove",
    "onResponderEnd","onResponderRelease","onResponderTerminate","onResponderTerminationRequest"};
_Static_assert(sizeof(touch_names)/sizeof(*touch_names) == NshTouchHandlerCount, "touch handler slots");

static bool has_touch_handler(NshQjsRuntime *rt, int index, uint32_t id) {
    JSValue handlers = rt->touch_handlers[index];
    if (JS_IsUndefined(handlers)) return false;
    JSValue fn = JS_GetPropertyUint32(rt->ctx,handlers,id);
    bool found = JS_IsFunction(rt->ctx,fn);
    JS_FreeValue(rt->ctx,fn);
    return found;
}

static void bind_touch(NshQjsRuntime *rt, uint32_t id, const char *name, JSValue val) {
    JSContext *ctx = rt->ctx;
    for (int phase = NshMouseEnter; phase < NshPointerPhaseCount; phase++) {
        if (strcmp(name,touch_names[phase])) continue;
        bool enabled = bind_indexed(ctx, &rt->touch_handlers[phase], id, val);
        rt->cbs.listen(rt->userdata,id,phase == NshWheel ? 48 : 20 + phase - NshMouseEnter,enabled);
        return;
    }
    if (!strcmp(name, touch_names[NshContextMenu])) {
        bool enabled = bind_indexed(ctx, &rt->touch_handlers[NshContextMenu], id, val);
        rt->cbs.listen(rt->userdata, id, 9, enabled);
        return;
    }
    for (int phase = 0; phase < NshTouchHandlerCount; phase++) {
        if (phase >= NshContextMenu && phase < NshPointerPhaseCount) continue;
        if (strcmp(name, touch_names[phase])) continue;
        bool prior = phase >= NshResponderFirst && has_touch_handler(rt,phase,id);
        bool enabled = bind_indexed(ctx, &rt->touch_handlers[phase], id, val);
        if (phase >= NshResponderFirst && enabled != prior) {
            if (enabled) rt->responder_handlers++;
            else rt->responder_handlers--;
        }
        for (int i = 0; !enabled && i < NshTouchHandlerCount; i++) {
            if (i >= NshContextMenu && i < NshPointerPhaseCount) continue;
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

typedef struct {
    NshQjsRuntime *rt;
    const NshTouchEvent *e, *history;
    size_t count;
    JSValue event, gesture;
} TouchDelivery;

typedef struct {
    double last_ms;
    float x0,y0,x,y,vx,vy;
} TouchGesture;

extern void nsh_touch_respond(void *, TouchDelivery *, const NshTouchEvent *, const uint32_t *, size_t);

// Lazy delivery. Capture, bubble and responder callbacks share one object.
// Building gestureState is only necessary for a live negotiation listener.
static JSValue touch_event(TouchDelivery *d) {
    JSContext *ctx = d->rt->ctx;
    const NshTouchEvent *e = d->e;
    JSValue samples = e->phase >= NshContextMenu ? JS_NULL : touch_history(ctx,d->history,d->count);
    JSValue args[16] = { e->no_pointer ? JS_NULL : JS_NewUint32(ctx, e->identifier), JS_NewUint32(ctx, e->target),
        JS_NewFloat64(ctx, e->page_x), JS_NewFloat64(ctx, e->page_y),
        JS_NewFloat64(ctx, e->local_x), JS_NewFloat64(ctx, e->local_y),
        JS_NewFloat64(ctx, e->timestamp), JS_NewBool(ctx, e->phase >= NshTouchEnd),
        JS_NewInt32(ctx, e->mods), samples, JS_NewBool(ctx,e->finger),
        JS_NewInt32(ctx, e->pressed_button), JS_NewInt32(ctx, e->button) };
    int argc = e->phase >= NshMouseEnter ? 13 : 11;
    if (e->phase == NshWheel) {
        args[argc++] = JS_NewFloat64(ctx,e->delta_x);
        args[argc++] = JS_NewFloat64(ctx,e->delta_y);
        args[argc++] = JS_NewBool(ctx,e->lines);
    }
    JSValue event = JS_IsException(samples) ? JS_EXCEPTION :
        JS_Call(ctx,d->rt->touch_dispatch,JS_UNDEFINED,argc,args);
    if (e->phase==NshContextMenu && e->identifier && JS_IsObject(event)) {
        if (JS_DefinePropertyValueStr(ctx,event,"__textLink",JS_NewUint32(ctx,e->identifier),0)<0) {
            JS_FreeValue(ctx,event);
            event=JS_EXCEPTION;
        }
    }
    JS_FreeValue(ctx,samples);
    return event;
}

int8_t qjs_touch_invoke(TouchDelivery *d, uint32_t id, uint8_t index, const TouchGesture *g) {
    JSContext *ctx = d->rt->ctx;
    JSValue handlers = d->rt->touch_handlers[index];
    if (JS_IsUndefined(handlers)) return 0;
    JSValue fn = JS_GetPropertyUint32(ctx,handlers,id);
    if (JS_IsUndefined(fn)) return 0;
    if (JS_IsUndefined(d->event)) d->event = touch_event(d);
    if (g && JS_IsUndefined(d->gesture)) {
        const char *names[] = {"moveX","moveY","x0","y0","dx","dy","vx","vy"};
        float coords[] = {g->x,g->y,g->x0,g->y0,g->x-g->x0,g->y-g->y0,g->vx,g->vy};
        d->gesture = JS_NewObject(ctx);
        for (size_t i=0; i<8; i++) JS_SetPropertyStr(ctx,d->gesture,names[i],JS_NewFloat64(ctx,coords[i]));
        JS_SetPropertyStr(ctx,d->gesture,"numberActiveTouches",JS_NewInt32(ctx,1));
    }
    JSValue args[] = {d->event,d->gesture};
    JSValue result = JS_IsException(d->event) || JS_IsException(d->gesture) ? JS_EXCEPTION :
        invoke_callback(ctx,fn,g ? 2 : 1,args);
    JS_FreeValue(ctx,fn);
    if (JS_IsException(result)) {
        report_callback_error(ctx,touch_names[index]);
        return -1;
    }
    int8_t answer = JS_IsBool(result) ? (JS_ToBool(ctx,result) ? 1 : 2) : 0;
    JS_FreeValue(ctx,result);
    if (index < NshResponderFirst) {
        JSValue stopped = JS_GetPropertyStr(ctx,d->event,"cancelBubble");
        answer = JS_ToBool(ctx,stopped) ? 1 : 0;
        JS_FreeValue(ctx,stopped);
    }
    return answer;
}

void qjs_rt_touch(NshQjsRuntime *rt, const NshTouchEvent *e, const NshTouchEvent *history,
                  size_t count, const uint32_t *path, size_t len) {
    JSContext *ctx = rt->ctx;
    JSValue handlers = rt->touch_handlers[e->phase];
    JSValue capture = e->phase < NshContextMenu ? rt->touch_handlers[NshCapture + e->phase] : JS_UNDEFINED;
    bool respond = e->phase < NshContextMenu && rt->responder_handlers;
    if (JS_IsUndefined(handlers) && JS_IsUndefined(capture) && !respond) return;
    if (JS_IsUndefined(rt->touch_dispatch)) {
        size_t size;
        const char *source = nsh_touch_source(&size);
        JSValue dispatch = JS_Eval(ctx, source, size, "nsh:touch", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(dispatch)) { report_callback_error(ctx, "touch"); return; }
        rt->touch_dispatch = dispatch;
    }

    TouchDelivery delivery = {rt,e,history,count,JS_UNDEFINED,JS_UNDEFINED};
    rt->cbs.batch_begin(rt->userdata);
    int8_t stop = 0;
    if (!JS_IsUndefined(capture))
        for (size_t i = len; i && !stop; --i)
            stop = qjs_touch_invoke(&delivery,path[i-1],NshCapture+e->phase,NULL);
    if (!JS_IsUndefined(handlers))
        for (size_t i = 0; i<len && !stop; i++)
            stop = qjs_touch_invoke(&delivery,path[i],e->phase,NULL);
    if (respond && stop >= 0) {
        if (stop) JS_SetPropertyStr(ctx,delivery.event,"cancelBubble",JS_FALSE);
        nsh_touch_respond(rt->userdata,&delivery,e,path,len);
    }
    JS_FreeValue(ctx,delivery.event);
    JS_FreeValue(ctx,delivery.gesture);
    rt->cbs.batch_end(rt->userdata);
    qjs_rt_drain_jobs(rt);
}
