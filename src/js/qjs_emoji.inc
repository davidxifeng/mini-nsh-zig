// Borrow the two caller-owned buffers for a single native pass. All
// argument coercions precede the borrow. The VM runs no JS during it.
extern size_t nsh_emoji_count(void);
extern const char *nsh_emoji_record(uint32_t,size_t *);
extern int32_t nsh_emoji_find(const char *,size_t,uint32_t);
extern void nsh_emoji_rank(const char *,size_t,uint8_t *,bool);
extern size_t nsh_emoji_collect(const uint8_t *,uint32_t,uint32_t,uint16_t *);

static JSValue js_emoji_count(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewUint32(ctx,nsh_emoji_count());
}
static JSValue js_emoji_record(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (JS_ToUint32(ctx,&id,argv[0])) return JS_EXCEPTION;
    size_t len;
    const char *s=nsh_emoji_record(id,&len);
    return s ? JS_NewStringLen(ctx,s,len) : JS_NULL;
}
static JSValue js_emoji_find(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t max;
    if (JS_ToUint32(ctx,&max,argv[1])) return JS_EXCEPTION;
    size_t len;
    const char *s=JS_ToCStringLen(ctx,&len,argv[0]);
    if (!s) return JS_EXCEPTION;
    int32_t i=nsh_emoji_find(s,len,max);
    JS_FreeCString(ctx,s);
    return JS_NewInt32(ctx,i);
}
static uint8_t *emoji_buffer(JSContext *ctx,JSValue arg,size_t width) {
    size_t size;
    uint8_t *data=JS_GetArrayBuffer(ctx,&size,arg);
    if (!data) return NULL;
    if (size!=width*nsh_emoji_count() || (uintptr_t)data%width) {
        JS_ThrowRangeError(ctx,"invalid emoji buffer");
        return NULL;
    }
    return data;
}
static JSValue js_emoji_rank(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len;
    const char *s=JS_ToCStringLen(ctx,&len,argv[0]);
    if (!s) return JS_EXCEPTION;
    uint8_t *r=emoji_buffer(ctx,argv[1],1);
    if (r) nsh_emoji_rank(s,len,r,JS_ToBool(ctx,argv[2])>0);
    JS_FreeCString(ctx,s);
    return r ? JS_UNDEFINED : JS_EXCEPTION;
}
static JSValue js_emoji_collect(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t mask,max;
    if (JS_ToUint32(ctx,&mask,argv[1]) || JS_ToUint32(ctx,&max,argv[2])) return JS_EXCEPTION;
    uint16_t *ids=(uint16_t *)emoji_buffer(ctx,argv[3],2);
    if (!ids) return JS_EXCEPTION;
    uint8_t *r=NULL;
    if (!JS_IsNull(argv[0]) && !(r=emoji_buffer(ctx,argv[0],1))) return JS_EXCEPTION;
    return JS_NewUint32(ctx,nsh_emoji_collect(r,mask,max,ids));
}
