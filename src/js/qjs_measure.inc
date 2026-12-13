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

static JSValue text_layout_payload(JSContext *ctx,const NshTextLayoutEvent *e,const NshTextLine *lines) {
    JSValue array=JS_NewArray(ctx);
    if (JS_IsException(array)) return array;
    for(size_t i=0;i<e->len;++i) {
        const NshTextLine *l=lines+e->start+i;
        JSValue item=layout_payload(ctx,l->frame,false);
        if (JS_IsException(item)) goto fail;
        size_t end=l->end<e->units ? l->end : e->units;
        size_t start=l->start<end ? l->start : end;
        if (JS_SetPropertyStr(ctx,item,"text",JS_NewStringUTF16(ctx,e->text+start,end-start))<0 ||
            JS_SetPropertyStr(ctx,item,"ascender",JS_NewFloat64(ctx,l->ascent))<0 ||
            JS_SetPropertyStr(ctx,item,"descender",JS_NewFloat64(ctx,l->descent))<0 ||
            JS_SetPropertyStr(ctx,item,"capHeight",JS_NewFloat64(ctx,l->cap))<0 ||
            JS_SetPropertyStr(ctx,item,"xHeight",JS_NewFloat64(ctx,l->x_height))<0) {
            JS_FreeValue(ctx,item);
            goto fail;
        }
        if (JS_SetPropertyUint32(ctx,array,i,item)<0) goto fail;
    }
    JSValue obj=JS_NewObject(ctx);
    if (JS_IsException(obj)) goto fail;
    if (JS_SetPropertyStr(ctx,obj,"lines",array)<0) {
        JS_FreeValue(ctx,obj);
        return JS_EXCEPTION;
    }
    return obj;
fail:
    JS_FreeValue(ctx,array);
    return JS_EXCEPTION;
}

void qjs_rt_after_layout(NshQjsRuntime* rt, const NshLayoutEvent* events, size_t count,
        const NshTextLayoutEvent *texts,size_t text_count,const NshTextLine *lines) {
    // A measure() requested by a layout handler belongs to the next turn.
    finish_measurements(rt, true);
    if (count || text_count) {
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
        JSValue handlers=rt->input_events[NshTextLayout-NshFileEnter];
        for (size_t i=0;i<text_count && !JS_IsUndefined(handlers);++i) {
            JSValue fn=JS_GetPropertyUint32(ctx,handlers,texts[i].id);
            if (JS_IsFunction(ctx,fn)) {
                JSValue arg=text_layout_payload(ctx,texts+i,lines);
                JSValue result=JS_IsException(arg) ? JS_EXCEPTION : invoke_callback(ctx,fn,1,&arg);
                if (JS_IsException(result)) report_callback_error(ctx,"onTextLayout");
                JS_FreeValue(ctx,result);
                JS_FreeValue(ctx,arg);
            } else if (JS_IsException(fn)) report_callback_error(ctx,"onTextLayout");
            JS_FreeValue(ctx,fn);
        }
        rt->cbs.batch_end(rt->userdata);
    }
    qjs_rt_drain_jobs(rt);
}

extern bool nsh_reveal(void *, uint32_t, uint8_t, uint8_t, bool);
static bool reveal_axis(JSContext *ctx, JSValue options, const char *field, uint8_t *axis) {
    JSValue value = JS_GetPropertyStr(ctx,options,field);
    if (JS_IsException(value)) return false;
    if (JS_IsUndefined(value)) return true;
    int result = -1;
    if (JS_IsString(value)) {
        const char *names[] = {"start","center","end","nearest"};
        size_t len;
        const char *s = JS_ToCStringLen(ctx,&len,value);
        if (!s) { JS_FreeValue(ctx,value); return false; }
        for (int i=0;i<4;i++) {
            if (len == strlen(names[i]) && !memcmp(s,names[i],len)) result = i;
        }
        JS_FreeCString(ctx,s);
    }
    JS_FreeValue(ctx,value);
    if (result < 0) {
        JS_ThrowTypeError(ctx,"reveal: invalid %s alignment",field);
        return false;
    }
    *axis = result;
    return true;
}
static JSValue js_reveal(JSContext *ctx, JSValue self, int argc, JSValue *argv, int magic, JSValue *key) {
    uint32_t id;
    if (JS_ToUint32(ctx,&id,key[0])) return JS_EXCEPTION;
    uint8_t v = 0, h = 3;
    bool animated = true;
    if (argc && !JS_IsUndefined(argv[0])) {
        if (!JS_IsObject(argv[0])) return JS_ThrowTypeError(ctx,"expected reveal options");
        if (!reveal_axis(ctx,argv[0],"vertical",&v) || !reveal_axis(ctx,argv[0],"horizontal",&h)) return JS_EXCEPTION;
        JSValue flag = JS_GetPropertyStr(ctx,argv[0],"animated");
        if (JS_IsException(flag)) return flag;
        if (!JS_IsUndefined(flag) && !JS_IsBool(flag)) {
            JS_FreeValue(ctx,flag);
            return JS_ThrowTypeError(ctx,"reveal: expected boolean animated");
        }
        if (JS_IsBool(flag)) animated = JS_ToBool(ctx,flag);
        JS_FreeValue(ctx,flag);
    }
    if (!nsh_reveal(get_rt(ctx)->userdata,id,v,h,animated)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

extern bool nsh_scroll_to(void*, uint32_t, uint8_t, uint32_t, float, float, bool);

static bool scroll_number(JSContext *ctx, JSValue options, const char *name, double *out, bool required) {
    JSValue value = JS_GetPropertyStr(ctx, options, name);
    if (JS_IsException(value)) return false;
    if (!required && JS_IsUndefined(value)) return true;
    bool ok = JS_IsNumber(value) && !JS_ToFloat64(ctx, out, value) && isfinite((float)*out);
    JS_FreeValue(ctx, value);
    if (!ok) JS_ThrowTypeError(ctx, "expected finite scroll option %s", name);
    return ok;
}

static JSValue js_scroll_to(JSContext *ctx, JSValue self, int argc, JSValue *argv, int mode, JSValue *key) {
    uint32_t id;
    if (JS_ToUint32(ctx, &id, key[0])) return JS_EXCEPTION;
    if (mode != 3 && (!argc || !JS_IsObject(argv[0]))) return JS_ThrowTypeError(ctx, "missing scroll options");
    double position = 0, offset = 0, index = 0, scale = 1;
    if (mode == 1) {
        if (!scroll_number(ctx, argv[0], "index", &index, true) ||
            !scroll_number(ctx, argv[0], "viewPosition", &position, false) ||
            !scroll_number(ctx, argv[0], "viewOffset", &offset, false)) return JS_EXCEPTION;
        if (index < 0 || index > UINT32_MAX || floor(index) != index)
            return JS_ThrowRangeError(ctx, "invalid scroll index");
    } else if (mode == 4) {
        position = offset = NAN;
        if (!scroll_number(ctx,argv[0],"scale",&scale,true) ||
            !scroll_number(ctx,argv[0],"x",&position,false) ||
            !scroll_number(ctx,argv[0],"y",&offset,false)) return JS_EXCEPTION;
        if (scale <= 0) return JS_ThrowRangeError(ctx,"zoom scale must be positive");
    } else if (mode == 0 && !scroll_number(ctx,argv[0],"x",&position,false)) return JS_EXCEPTION;
    else if (mode != 3 && !scroll_number(ctx, argv[0], mode == 2 ? "offset" : "y", &offset, mode == 2)) return JS_EXCEPTION;
    bool animated = false;
    if (argc && JS_IsObject(argv[0])) {
        JSValue flag = JS_GetPropertyStr(ctx, argv[0], "animated");
        if (JS_IsException(flag)) return JS_EXCEPTION;
        animated = JS_IsBool(flag) && JS_ToBool(ctx, flag);
        JS_FreeValue(ctx, flag);
    }
    if (mode == 4) {
        if (!nsh_scroll_zoom(get_rt(ctx)->userdata,id,3,(float)scale,(float)position,(float)offset,animated))
            return JS_ThrowOutOfMemory(ctx);
        return JS_UNDEFINED;
    }
    if (!nsh_scroll_to(get_rt(ctx)->userdata, id, (uint8_t)mode, (uint32_t)index, (float)position, (float)offset, animated))
        return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}
