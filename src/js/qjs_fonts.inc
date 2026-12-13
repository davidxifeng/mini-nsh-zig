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
