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

extern void nsh_image_ready(void *,uint32_t,bool,uint32_t,bool,const uint8_t *,size_t,double,double);

static JSValue image_complete(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id, revision;
    size_t count = 0;
    double w = 0, h = 0;
    if (argc != 7 || JS_ToUint32(ctx,&id,argv[0]) || JS_ToUint32(ctx,&revision,argv[2])) return JS_EXCEPTION;
    uint8_t *data = NULL;
    if (!JS_IsUndefined(argv[4])) {
        data = JS_GetUint8Array(ctx,&count,argv[4]);
        if ((!data && JS_HasException(ctx)) || JS_ToFloat64(ctx,&w,argv[5]) || JS_ToFloat64(ctx,&h,argv[6])) return JS_EXCEPTION;
    }
    nsh_image_ready(get_rt(ctx)->userdata,id,JS_ToBool(ctx,argv[1]),revision,JS_ToBool(ctx,argv[3]),data,count,w,h);
    return JS_UNDEFINED;
}

// Reuse the transport's body reader, including its stream backpressure.
static JSValue image_bytes(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    JSAtom name = JS_NewAtom(ctx,"readBytes");
    JSValue result = JS_Invoke(ctx,get_rt(ctx)->http_api,name,argc,argv);
    JS_FreeAtom(ctx,name);
    return result;
}

static JSValue image_progress(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (argc != 3 || JS_ToUint32(ctx,&id,argv[0])) return JS_EXCEPTION;
    NshQjsRuntime *rt = get_rt(ctx);
    JSValue fn = JS_GetPropertyUint32(ctx,rt->image_handlers[4],id);
    if (JS_IsFunction(ctx,fn)) {
        JSValue arg = JS_NewObject(ctx);
        JS_SetPropertyStr(ctx,arg,"loaded",JS_DupValue(ctx,argv[1]));
        JS_SetPropertyStr(ctx,arg,"total",JS_DupValue(ctx,argv[2]));
        JSValue result = invoke_callback(ctx,fn,1,&arg);
        if (JS_IsException(result)) report_callback_error(ctx,"image progress");
        JS_FreeValue(ctx,result);
        JS_FreeValue(ctx,arg);
    }
    JS_FreeValue(ctx,fn);
    return JS_UNDEFINED;
}

// Local assets and embedded symbols don't load the network or file bindings.
static JSValue ensure_image_loader(JSContext *ctx) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->images)) {
        size_t len;
        const char *src = nsh_image_source(&len);
        JSValue factory = JS_Eval(ctx, src, len, "nsh:image", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return factory;
        JSValue args[] = {JS_NewCFunction(ctx, image_info, "info", 1),
                          JS_NewCFunction(ctx, js_file_op, "fileOp", 4),
                          JS_NewCFunction(ctx, image_complete, "complete", 7),
                          JS_NewCFunction(ctx, image_progress, "progress", 3),
                          JS_NewCFunction(ctx, image_bytes, "readBytes", 2)};
        const int count = sizeof(args)/sizeof(args[0]);
        bool ok = true;
        for (int i = 0; i < count; ++i) ok &= !JS_IsException(args[i]);
        JSValue loader = ok ? JS_Call(ctx, factory, JS_UNDEFINED, count, args) : JS_EXCEPTION;
        for (int i = 0; i < count; ++i) JS_FreeValue(ctx,args[i]);
        JS_FreeValue(ctx, factory);
        if (JS_IsException(loader)) return loader;
        rt->images = loader;
    }
    return JS_UNDEFINED;
}

void qjs_rt_image_read(NshQjsRuntime *rt, uint32_t id, bool preview, uint32_t revision, const char *url, size_t len) {
    JSContext *ctx = rt->ctx;
    if (!len && JS_IsUndefined(rt->images)) return;
    if (JS_IsException(ensure_image_loader(ctx))) { report_callback_error(ctx,"image loader"); return; }
    JSValue fnProgress = preview || JS_IsUndefined(rt->image_handlers[4]) ? JS_UNDEFINED :
        JS_GetPropertyUint32(ctx,rt->image_handlers[4],id);
    JSValue args[] = {JS_NewUint32(ctx,id), JS_NewBool(ctx,preview), JS_NewUint32(ctx,revision),
                      len ? JS_NewStringLen(ctx,url,len) : JS_UNDEFINED, JS_NewBool(ctx,JS_IsFunction(ctx,fnProgress))};
    JS_FreeValue(ctx,fnProgress);
    JSAtom fn = JS_NewAtom(ctx,"read");
    JSValue result = JS_IsException(args[3]) ? JS_EXCEPTION : JS_Invoke(ctx,rt->images,fn,5,args);
    JS_FreeAtom(ctx,fn);
    JS_FreeValue(ctx,args[3]);
    if (JS_IsException(result)) report_callback_error(ctx,"image request");
    JS_FreeValue(ctx,result);
}

void qjs_rt_cancel_image(NshQjsRuntime *rt, uint32_t id) {
    if (JS_IsUndefined(rt->images)) return;
    JSContext *ctx = rt->ctx;
    JSValue arg = JS_NewUint32(ctx,id);
    JSAtom fn = JS_NewAtom(ctx,"remove");
    JSValue result = JS_Invoke(ctx,rt->images,fn,1,&arg);
    JS_FreeAtom(ctx,fn);
    if (JS_IsException(result)) report_callback_error(ctx,"image cancellation");
    JS_FreeValue(ctx,result);
}

static JSValue image_call(JSContext *ctx, JSValue self, int argc, JSValue *argv, int prefetch) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsException(ensure_image_loader(ctx))) return JS_EXCEPTION;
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
