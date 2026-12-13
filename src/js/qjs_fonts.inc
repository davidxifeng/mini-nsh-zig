#if TARGET_OS_OSX
extern size_t nsh_install_font(const uint8_t *,size_t,uint8_t *);
#endif

static JSValue js_rt_font(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    if (argc!=2 || !JS_IsString(argv[0]) || !JS_IsString(argv[1])) return JS_ThrowTypeError(ctx,"font(uri,family)");
    size_t n,len;
    const char *url = JS_ToCStringLen(ctx,&n,argv[0]);
    if (!url) return JS_EXCEPTION;
    const uint8_t *bytes = nsh_asset_bytes(get_rt(ctx)->userdata,url,n,&len);
    JS_FreeCString(ctx,url);
    uint8_t family[1024];
    size_t size = bytes ? nsh_install_font(bytes,len,family) : 0;
    if (!size) return JS_ThrowInternalError(ctx,"cannot register bundled font");
    return JS_NewStringLen(ctx,(const char *)family,size);
#else
    return JS_ThrowInternalError(ctx,"font registration unavailable");
#endif
}

extern const char *nsh_font_source(size_t *);
extern const char *nsh_register_font(void *,void *,const uint8_t *,size_t);

static JSValue font_submit(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (argc != 2 || !JS_IsFunction(ctx,argv[1])) return JS_ThrowTypeError(ctx,"font(data,done)");
    size_t size = 0;
    const uint8_t *data = JS_GetUint8Array(ctx,&size,argv[0]);
    if (!data && JS_HasException(ctx)) return JS_EXCEPTION;
    RenderRequest *req = js_malloc(ctx,sizeof(*req));
    if (!req) return JS_EXCEPTION;
    *req = (RenderRequest){ctx,JS_DupValue(ctx,argv[1]),true};
    const char *code = size ? nsh_register_font(get_rt(ctx)->userdata,req,data,size) : "EIO";
    if (code) qjs_render_finish(req,code,NULL,0);
    return JS_UNDEFINED;
}

static JSValue js_register_font(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc || (!JS_IsString(argv[0]) && JS_GetTypedArrayType(argv[0])!=JS_TYPED_ARRAY_UINT8))
        return JS_ThrowTypeError(ctx,"registerFont: expected a URL or a Uint8Array");
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->fonts)) {
        size_t len;
        const char *src = nsh_font_source(&len);
        JSValue factory = JS_Eval(ctx,src,len,"nsh:fonts",JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return factory;
        JSValue submit = JS_NewCFunction(ctx,font_submit,"submit",2);
        JSValue fn = JS_IsException(submit) ? JS_EXCEPTION : JS_Call(ctx,factory,JS_UNDEFINED,1,&submit);
        JS_FreeValue(ctx,submit);
        JS_FreeValue(ctx,factory);
        if (JS_IsException(fn)) return fn;
        rt->fonts = fn;
    }
    return JS_Call(ctx,rt->fonts,JS_UNDEFINED,1,argv);
}
