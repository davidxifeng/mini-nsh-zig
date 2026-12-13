// No JS handles inside the emulator. Copy results before the caller can
// reply to a terminal query, reset the screen or unmount the component.
#if TARGET_OS_OSX
typedef struct {
    const uint32_t *data;
    size_t count;
    const char *bytes;
    size_t len;
} TerminalResult;
extern void *nsh_terminal_create(uint32_t);
extern void nsh_terminal_drop(void *);
extern int32_t nsh_terminal_query(void *,uint32_t,uint32_t,uint32_t,const char *,size_t,TerminalResult *);

static void terminal_finalize(JSRuntime *rt,JSValue obj) {
    void *p=JS_GetOpaque(obj,JS_GetClassID(obj));
    if (p) nsh_terminal_drop(p);
}
#endif
static JSValue js_terminal(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
#if TARGET_OS_OSX
    NshQjsRuntime *rt=get_rt(ctx);
    uint32_t cmd,a=0,b=0;
    if (!argc || JS_ToUint32(ctx,&cmd,argv[0])) return JS_ThrowTypeError(ctx,"missing terminal command");
    if (!cmd) {
        if (argc<2 || JS_ToUint32(ctx,&a,argv[1])) return JS_ThrowTypeError(ctx,"missing scrollback");
        if (!rt->terminal_class_id) {
            JSClassID id=0;
            JS_NewClassID(rt->js_rt,&id);
            JSClassDef def={.class_name="Terminal",.finalizer=terminal_finalize};
            if (JS_NewClass(rt->js_rt,id,&def)<0) return JS_ThrowOutOfMemory(ctx);
            rt->terminal_class_id=id;
        }
        JSValue obj=JS_NewObjectClass(ctx,rt->terminal_class_id);
        if (JS_IsException(obj)) return obj;
        void *state=nsh_terminal_create(a);
        if (!state) {JS_FreeValue(ctx,obj);return JS_ThrowOutOfMemory(ctx);}
        JS_SetOpaque(obj,state);
        return obj;
    }
    if (argc<2 || !rt->terminal_class_id) return JS_ThrowTypeError(ctx,"missing terminal");
    if (cmd==2 || cmd==3) {
        if (argc<4 || JS_ToUint32(ctx,&a,argv[2]) || JS_ToUint32(ctx,&b,argv[3]))
            return JS_ThrowTypeError(ctx,"invalid terminal coordinates");
    }
    void *state=JS_GetOpaque(argv[1],rt->terminal_class_id);
    if (!state) return JS_NULL;
    if (cmd==5) {
        JS_SetOpaque(argv[1],NULL);
        nsh_terminal_drop(state);
        return JS_UNDEFINED;
    }
    const char *bytes="";
    size_t len=0;
    if (cmd==1) {
        if (argc<3 || !JS_IsString(argv[2])) return JS_ThrowTypeError(ctx,"expected terminal text");
        bytes=JS_ToCStringLen(ctx,&len,argv[2]);
        if (!bytes) return JS_EXCEPTION;
    }
    TerminalResult r;
    int rc=nsh_terminal_query(state,cmd,a,b,bytes,len,&r);
    if (cmd==1) JS_FreeCString(ctx,bytes);
    if (rc<0) return JS_ThrowRangeError(ctx,"terminal operation failed");
    if (!rc) return JS_NULL;
    JSValue text=JS_NewStringLen(ctx,r.len ? r.bytes : "",r.len);
    if (cmd==4 || JS_IsException(text)) return text;
    JSValue obj=JS_NewArray(ctx);
    if (JS_IsException(obj)) {JS_FreeValue(ctx,text);return JS_EXCEPTION;}
    JSValue buffer=JS_NewArrayBufferCopy(ctx,(const uint8_t *)r.data,r.count*sizeof(uint32_t));
    if (JS_IsException(buffer) || JS_DefinePropertyValueUint32(ctx,obj,0,buffer,JS_PROP_C_W_E)<0) {
        JS_FreeValue(ctx,text); JS_FreeValue(ctx,obj); return JS_EXCEPTION;
    }
    if (JS_DefinePropertyValueUint32(ctx,obj,1,text,JS_PROP_C_W_E)<0) {
        JS_FreeValue(ctx,obj);return JS_EXCEPTION;
    }
    return obj;
#else
    return JS_ThrowInternalError(ctx,"terminal requires macOS");
#endif
}
