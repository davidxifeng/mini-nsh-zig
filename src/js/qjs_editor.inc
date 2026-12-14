#ifdef __APPLE__
#include <TargetConditionals.h>
#endif
#if TARGET_OS_OSX
typedef struct {
    JSContext *ctx;
    JSValue list;
    uint32_t count;
    bool expand;
} SearchSink;

typedef bool (*SearchReport)(SearchSink *, uint32_t, uint32_t, const char *, size_t);
extern bool nsh_editor_matches(SearchSink *, SearchReport, const char *, size_t, const char *, size_t,
                               uint32_t, const char *, size_t);

static bool editor_match(SearchSink *s, uint32_t start, uint32_t end, const char *text, size_t len) {
    JSContext *ctx = s->ctx;
    if (start == UINT32_MAX) {
        JSValue msg = JS_NewStringLen(ctx, text, len);
        return !JS_IsException(msg) && JS_DefinePropertyValueStr(ctx,s->list,"error",msg,JS_PROP_C_W_E) >= 0;
    }
    JSValue pair = JS_NewArray(ctx);
    if (JS_IsException(pair)) return false;
    if (JS_DefinePropertyValueUint32(ctx, s->list,s->count++,pair,JS_PROP_C_W_E) < 0) return false;
    if (JS_DefinePropertyValueUint32(ctx,pair,0,JS_NewUint32(ctx,start),JS_PROP_C_W_E) < 0 ||
        JS_DefinePropertyValueUint32(ctx,pair,1,JS_NewUint32(ctx,end),JS_PROP_C_W_E) < 0) return false;
    if (!s->expand) return true;
    JSValue value = JS_NewStringLen(ctx,text,len);
    return !JS_IsException(value) && JS_DefinePropertyValueUint32(ctx,pair,2,value,JS_PROP_C_W_E) >= 0;
}
#endif

static JSValue js_editor_search(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    uint32_t flags;
    if (argc < 3) return JS_ThrowTypeError(ctx, "missing editor search arguments");
    if (JS_ToUint32(ctx, &flags, argv[2])) return JS_EXCEPTION;
    size_t n = 0, qn = 0, rn = 0;
    SearchSink sink = {ctx,JS_NewArray(ctx),0,argc > 3 && JS_IsString(argv[3])};
    if (JS_IsException(sink.list)) return sink.list;
    const char *text = JS_ToCStringLen(ctx,&n,argv[0]);
    const char *query = text ? JS_ToCStringLen(ctx,&qn,argv[1]) : NULL;
    const char *replace = query && sink.expand ? JS_ToCStringLen(ctx,&rn,argv[3]) : NULL;
    bool ok = query && (!sink.expand || replace) &&
        nsh_editor_matches(&sink,editor_match,text,n,query,qn,flags,replace,rn);
    JS_FreeCString(ctx,replace);
    JS_FreeCString(ctx,query);
    JS_FreeCString(ctx,text);
    if (ok) return sink.list;
    JS_FreeValue(ctx,sink.list);
    return JS_HasException(ctx) ? JS_EXCEPTION : JS_ThrowInternalError(ctx,"editor search failed");
#else
    return JS_ThrowInternalError(ctx,"editor search requires macOS");
#endif
}

extern size_t nsh_unicode_words(const char *, size_t);
static JSValue js_editor_words(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc) return JS_NewInt32(ctx,0);
    size_t len;
    const char *text = JS_ToCStringLen(ctx,&len,argv[0]);
    if (!text) return JS_EXCEPTION;
    size_t count = nsh_unicode_words(text,len);
    JS_FreeCString(ctx,text);
    return JS_NewInt64(ctx,count);
}

extern bool nsh_editor_available(void *);
extern bool nsh_editor_update(void *, uint32_t, bool, const char *, size_t);
static JSValue js_editor_update(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (argc < 2) return JS_ThrowTypeError(ctx, "missing editor update");
    if (JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    bool value = JS_IsString(argv[1]);
    JSValue json = value ? JS_UNDEFINED : JS_JSONStringify(ctx, argv[1], JS_UNDEFINED, JS_UNDEFINED);
    if (JS_IsException(json)) return JS_EXCEPTION;
    size_t len;
    const char *s = JS_ToCStringLen(ctx, &len, value ? argv[1] : json);
    JS_FreeValue(ctx,json);
    if (!s) return JS_EXCEPTION;
    bool ok = nsh_editor_update(get_rt(ctx)->userdata,id,value,s,len);
    JS_FreeCString(ctx,s);
    return ok ? JS_NewBool(ctx,nsh_editor_available(get_rt(ctx)->userdata)) : JS_ThrowOutOfMemory(ctx);
}

extern uint8_t nsh_editor_style(void *, const char *, size_t, uint32_t *, float *);
static JSValue js_editor_style(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc || !JS_IsString(argv[0])) return JS_UNDEFINED;
    size_t len;
    const char *text = JS_ToCStringLen(ctx,&len,argv[0]);
    if (!text) return JS_EXCEPTION;
    uint32_t colors[2];
    float metrics[5];
    uint8_t mask = nsh_editor_style(get_rt(ctx)->userdata,text,len,colors,metrics);
    JS_FreeCString(ctx,text);
    JSValue obj = JS_NewObject(ctx);
    for (int i = 0; i < 2; ++i) {
        if (!(mask & (1 << i))) continue;
        char hex[10];
        snprintf(hex,sizeof(hex),"#%08x",colors[i]);
        JS_SetPropertyStr(ctx,obj,i ? "backgroundColor" : "color",JS_NewString(ctx,hex));
    }
    const char *names[] = {"paddingHorizontal","paddingVertical","borderRadius","bold","width"};
    for (int i = 0; i < 5; ++i)
        if (metrics[i]) JS_SetPropertyStr(ctx,obj,names[i],JS_NewFloat64(ctx,metrics[i]));
    return obj;
}

#if TARGET_OS_OSX
typedef struct { JSContext *ctx; JSValue value; } DiffRanges;
extern bool nsh_diff_ranges(const char *,size_t,const char *,size_t,uint32_t,DiffRanges *,
                            void (*)(DiffRanges *,const uint32_t *,size_t));
static void diff_result(DiffRanges *dest,const uint32_t *data,size_t count) {
    dest->value=JS_NewArrayBufferCopy(dest->ctx,(const uint8_t *)data,count*sizeof(uint32_t));
}
#endif
static JSValue js_diff_ranges(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
#if TARGET_OS_OSX
    uint32_t mode;
    if (argc<3 || !JS_IsString(argv[0]) || !JS_IsString(argv[1]))
        return JS_ThrowTypeError(ctx,"expected two diff inputs");
    if (JS_ToUint32(ctx,&mode,argv[2])) return JS_EXCEPTION;
    size_t n=0,m=0;
    const char *before=JS_ToCStringLen(ctx,&n,argv[0]);
    const char *after=before ? JS_ToCStringLen(ctx,&m,argv[1]) : NULL;
    DiffRanges dest={ctx,JS_UNDEFINED};
    bool ok=after && nsh_diff_ranges(before,n,after,m,mode,&dest,diff_result);
    JS_FreeCString(ctx,before);
    JS_FreeCString(ctx,after);
    if (ok) return dest.value;
    return JS_HasException(ctx) ? JS_EXCEPTION : JS_ThrowTypeError(ctx,"invalid diff input");
#else
    return JS_ThrowInternalError(ctx,"diff requires macOS");
#endif
}

static JSValue js_diff_measure(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
#if TARGET_OS_OSX
    extern bool nsh_diff_measure(const char *,size_t,uint32_t,DiffRanges *,
                                 void (*)(DiffRanges *,const uint32_t *,size_t));
    if (argc<2 || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx,"expected diff text");
    uint32_t columns;
    if (JS_ToUint32(ctx,&columns,argv[1])) return JS_EXCEPTION;
    size_t n=0;
    const char *text=JS_ToCStringLen(ctx,&n,argv[0]);
    if (!text) return JS_EXCEPTION;
    DiffRanges dest={ctx,JS_UNDEFINED};
    bool ok=nsh_diff_measure(text,n,columns,&dest,diff_result);
    JS_FreeCString(ctx,text);
    return ok ? dest.value : JS_ThrowRangeError(ctx,"cannot measure diff text");
#else
    return JS_ThrowInternalError(ctx,"diff requires macOS");
#endif
}
