// Only the public operations are exported. The event sender belongs to
// the embedding application, and the application never receives a VM pointer.
typedef struct { JSContext *ctx; JSValue value; } HostResult;

bool qjs_host_response(void *ptr, const char *json, size_t len) {
    HostResult *out = ptr;
    char *z = js_strndup(out->ctx, json, len);
    if (!z) return false;
    out->value = JS_ParseJSON(out->ctx, z, len, "<host>");
    js_free(out->ctx, z);
    return !JS_IsException(out->value);
}

// Deferred handles are owned by the VM thread. Only numeric tickets and
// copied JSON leave it, even if the embedding host answers on another thread.
typedef struct { JSContext *ctx; JSValue settle[2]; } HostPromise;

void *qjs_host_defer(void *ptr) {
    HostResult *out = ptr;
    HostPromise *p = js_malloc(out->ctx, sizeof(*p));
    if (!p) return NULL;
    p->ctx = out->ctx;
    out->value = JS_NewPromiseCapability(p->ctx, p->settle);
    if (JS_IsException(out->value)) { js_free(p->ctx, p); return NULL; }
    return p;
}

void qjs_host_finish(void *ptr, const char *code, const char *data, size_t len) {
    HostPromise *p = ptr;
    JSContext *ctx = p->ctx;
    if (data) {
        HostResult out = {ctx, JS_UNDEFINED};
        if (!code && !qjs_host_response(&out, data, len)) {
            JS_FreeValue(ctx, JS_GetException(ctx));
            code = "ERR_NSH_HOST_ERROR";
            data = "Invalid JSON in host reply";
            len = strlen(data);
        }
        if (code) {
            out.value = JS_NewError(ctx);
            if (!JS_IsException(out.value)) {
                JS_DefinePropertyValueStr(ctx, out.value, "code", JS_NewString(ctx, code), JS_PROP_C_W_E);
                JS_DefinePropertyValueStr(ctx, out.value, "message", JS_NewStringLen(ctx, data, len), JS_PROP_C_W_E);
            }
        }
        if (JS_IsException(out.value)) out.value = JS_GetException(ctx);
        JSValue result = JS_Call(ctx, p->settle[code != NULL], JS_UNDEFINED, 1, &out.value);
        if (JS_IsException(result)) report_callback_error(ctx, "host");
        JS_FreeValue(ctx, result);
        JS_FreeValue(ctx, out.value);
    }
    JS_FreeValue(ctx, p->settle[0]);
    JS_FreeValue(ctx, p->settle[1]);
    js_free(ctx,p);
}

typedef struct {
    const char *ptr[3];
    size_t len[3];
    double build;
    bool development;
} AppInfo;
extern void nsh_app_info(void *,AppInfo *);

static JSValue js_app_info(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    static const char *keys[] = {"id","name","version"};
    AppInfo info;
    nsh_app_info(get_rt(ctx)->userdata,&info);
    JSValue result=JS_NewObject(ctx);
    if (JS_IsException(result)) return result;
    for (unsigned i=0;i<3;i++) {
        JSValue v=info.ptr[i] ? JS_NewStringLen(ctx,info.ptr[i],info.len[i]) : JS_NULL;
        if (JS_IsException(v) || JS_DefinePropertyValueStr(ctx,result,keys[i],v,JS_PROP_C_W_E)<0) goto fail;
    }
    if (JS_DefinePropertyValueStr(ctx,result,"build",info.build<0 ? JS_NULL : JS_NewFloat64(ctx,info.build),JS_PROP_C_W_E)<0 ||
        JS_DefinePropertyValueStr(ctx,result,"development",JS_NewBool(ctx,info.development),JS_PROP_C_W_E)<0) goto fail;
    return result;
fail:
    JS_FreeValue(ctx,result);
    return JS_EXCEPTION;
}

static JSValue host_native(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    HostResult out = {ctx, JS_UNDEFINED};
    int32_t op;
    if (!argc || JS_ToInt32(ctx, &op, argv[0])) return JS_EXCEPTION;
    if (op == 0 || op == 1) {
        int status = rt->cbs.host_send(rt->userdata, op, "", 0, "", 0, 0, &out);
        return op ? JS_NewBool(ctx, status) : out.value;
    }
    if (argc < 2 || !JS_IsString(argv[1])) return JS_ThrowTypeError(ctx, "host message name expected");
    double timeout = 0;
    if (op == 3 && argc > 3 && JS_ToFloat64(ctx, &timeout, argv[3])) return JS_EXCEPTION;
    size_t len;
    const char *name = JS_ToCStringLen(ctx, &len, argv[1]);
    if (!name) return JS_EXCEPTION;
    if (op == 2) {
        JS_FreeCString(ctx, name);
        return len && len <= 256 ? JS_UNDEFINED : JS_ThrowTypeError(ctx, "invalid host event name");
    }
    JSValue body = argc > 2 && !JS_IsUndefined(argv[2]) ? argv[2] : JS_NULL;
    JSValue text = JS_JSONStringify(ctx, body, JS_UNDEFINED, JS_UNDEFINED);
    size_t size;
    const char *json = JS_IsString(text) ? JS_ToCStringLen(ctx, &size, text) : NULL;
    int status = json ? rt->cbs.host_send(rt->userdata, op, name, len, json, size, timeout, &out) : -1;
    if (json) JS_FreeCString(ctx, json);
    JS_FreeValue(ctx, text);
    JS_FreeCString(ctx, name);
    if (!status) return out.value;
    if (JS_HasException(ctx)) return JS_EXCEPTION;
    if (status == 2) return JS_ThrowTypeError(ctx, "invalid host function name");
    if (status < 0) return JS_ThrowTypeError(ctx, "invalid host message");
    JSValue err = JS_NewError(ctx);
    if (JS_IsException(err)) return err;
    const char *code = status == 3 ? "ERR_ACCESS_DENIED" :
                       status == 4 ? "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM" :
                       status == 6 ? "ERR_NSH_QUOTA_EXCEEDED" : "ERR_NSH_HOST_ERROR";
    JS_DefinePropertyValueStr(ctx, err, "code", JS_NewString(ctx, code), JS_PROP_C_W_E);
    JS_DefinePropertyValueStr(ctx, err, "message", JS_NewString(ctx, code), JS_PROP_C_W_E);
    if (status == 3) {
        JS_DefinePropertyValueStr(ctx, err, "permission", JS_NewString(ctx, "host"), JS_PROP_C_W_E);
        JS_DefinePropertyValueStr(ctx, err, "resource", JS_DupValue(ctx, argv[1]), JS_PROP_C_W_E);
    }
    return JS_Throw(ctx, err);
}

static JSValue host_capture(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return argc ? capture_scope(ctx, argv[0]) : JS_UNDEFINED;
}

static JSValue listener_slot(JSContext *ctx, JSValue *table, const char *script, const char *file,
                             JSCFunction *native, int arity, int slot) {
    if (JS_IsUndefined(*table)) {
        JSValue init = JS_Eval(ctx, script, strlen(script), file, JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return init;
        JSValue args[] = {
            JS_NewCFunction(ctx, native, "native", arity),
            JS_NewCFunction(ctx, host_capture, "capture", 1),
            JS_NewCFunction(ctx, js_nsh_cleanup, "cleanup", 1),
        };
        JSValue api = JS_IsException(args[0]) || JS_IsException(args[1]) || JS_IsException(args[2])
            ? JS_EXCEPTION : JS_Call(ctx, init, JS_UNDEFINED, 3, args);
        JS_FreeValue(ctx, init);
        for (int i = 0; i < 3; i++) JS_FreeValue(ctx, args[i]);
        if (JS_IsException(api)) return api;
        *table = api;
    }
    return JS_GetPropertyUint32(ctx, *table, slot);
}

static JSValue host_slot(JSContext *ctx, int slot) {
    NshQjsRuntime *rt = get_rt(ctx);
    return listener_slot(ctx, &rt->channel, rt->cbs.host_script, "nsh:host", host_native, 3, slot);
}

static JSValue host_params(JSContext *ctx, JSValue self) {
    return host_slot(ctx, 0);
}

static JSValue host_method(JSContext *ctx, JSValue self, int argc, JSValue *argv, int slot) {
    JSValue fn = host_slot(ctx, slot);
    if (JS_IsException(fn)) return fn;
    JSValue result = JS_Call(ctx, fn, JS_UNDEFINED, argc, argv);
    JS_FreeValue(ctx, fn);
    return result;
}

bool qjs_host_deliver(NshQjsRuntime *rt, const char *name, size_t len, const char *json, size_t size) {
    if (!len || len > 256) return false;
    JSContext *ctx = rt->ctx;
    HostResult out = {ctx, JS_UNDEFINED};
    if (!qjs_host_response(&out, json, size)) {
        report_callback_error(ctx, "host");
        return false;
    }
    JSValue args[] = {JS_NewStringLen(ctx, name, len), out.value};
    JSValue result = JS_IsException(args[0]) ? JS_EXCEPTION : host_method(ctx, JS_UNDEFINED, 2, args, 5);
    JS_FreeValue(ctx, args[0]);
    JS_FreeValue(ctx, args[1]);
    if (JS_IsException(result)) report_callback_error(ctx, "host");
    JS_FreeValue(ctx, result);
    qjs_rt_drain_jobs(rt);
    return true;
}

// Incoming platform messages cannot resolve an SDK ticket. Replies belong
// to the engine host port and never pass through an app's event listeners.
static int platform_host_event(NshQjsRuntime *rt, const char *payload, size_t length) {
    JSContext *ctx = rt->ctx;
    HostResult message = {ctx, JS_UNDEFINED};
    JSValue result = qjs_host_response(&message,payload,length)
        ? host_method(ctx,JS_UNDEFINED,1,&message.value,6) : JS_EXCEPTION;
    JS_FreeValue(ctx,message.value);
    if (JS_IsException(result)) report_callback_error(ctx,"onHost");
    int status = !JS_IsException(result) && JS_ToBool(ctx,result)>0 ? 1 : -2;
    JS_FreeValue(ctx,result);
    qjs_rt_drain_jobs(rt);
    return status;
}

static const JSCFunctionListEntry host_funcs[] = {
    JS_CGETSET_DEF("params", host_params, NULL),
    JS_CFUNC_MAGIC_DEF("available", 0, host_method, 1),
    JS_CFUNC_MAGIC_DEF("on", 2, host_method, 2),
    JS_CFUNC_MAGIC_DEF("call", 2, host_method, 3),
    JS_CFUNC_MAGIC_DEF("post", 2, host_method, 4),
};
