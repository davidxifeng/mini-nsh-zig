// Values never go through JSON on the JS call path. The store owns the
// borrowed bytes until the next mutation, QuickJS takes its own strings.
typedef struct {
    JSContext *ctx;
    JSValue value;
} StorageResult;

bool qjs_storage_string(void *ptr, int index, const char *s, size_t len) {
    StorageResult *out = ptr;
    JSValue v = JS_NewStringLen(out->ctx, s, len);
    if (JS_IsException(v)) return false;
    if (index < 0) out->value = v;
    else if (JS_DefinePropertyValueUint32(out->ctx, out->value, index, v, JS_PROP_C_W_E) < 0) return false;
    return true;
}

static JSValue storage_run(JSContext *ctx, int argc, JSValue *argv, int op) {
    NshQjsRuntime *rt = get_rt(ctx);
    const char *key = "", *value = "";
    size_t k = 0, n = 0;
    if (op <= 2) {
        if (!argc || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx, "expected a storage key string");
        if (op == 1 && (argc < 2 || !JS_IsString(argv[1]))) return JS_ThrowTypeError(ctx, "expected a storage value string");
        key = JS_ToCStringLen(ctx, &k, argv[0]);
        if (!key) return JS_EXCEPTION;
        if (op == 1) {
            value = JS_ToCStringLen(ctx, &n, argv[1]);
            if (!value) { JS_FreeCString(ctx, key); return JS_EXCEPTION; }
        }
    }
    StorageResult result = {ctx, op == 0 ? JS_NULL : op == 3 ? JS_NewArray(ctx) : JS_UNDEFINED};
    int status = JS_IsException(result.value) ? -1 : rt->cbs.storage(rt->userdata, op, key, k, value, n, &result);
    if (op <= 2) JS_FreeCString(ctx, key);
    if (op == 1) JS_FreeCString(ctx, value);
    if (!status) return result.value;
    JS_FreeValue(ctx, result.value);
    if (JS_HasException(ctx)) return JS_EXCEPTION;
    if (status != 1) return JS_ThrowPlainError(ctx, "storage unavailable");
    JSValue error = JS_NewError(ctx);
    if (JS_IsException(error)) return error;
    JS_DefinePropertyValueStr(ctx, error, "code", JS_NewString(ctx, "ERR_NSH_QUOTA_EXCEEDED"), JS_PROP_C_W_E);
    JS_DefinePropertyValueStr(ctx, error, "message", JS_NewString(ctx, "storage exceeds 5 MiB"), JS_PROP_C_W_E);
    return JS_Throw(ctx, error);
}

static JSValue js_storage(JSContext *ctx, JSValue self, int argc, JSValue *argv, int op) {
    JSValue result = storage_run(ctx, argc, argv, op);
    bool reject = JS_IsException(result);
    if (reject) result = JS_GetException(ctx);
    JSValue promise = JS_NewSettledPromise(ctx, reject, result);
    JS_FreeValue(ctx, result);
    return promise;
}

static JSValue storage_watch(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t through;
    if (!argc || JS_ToUint32(ctx, &through, argv[0])) return JS_EXCEPTION;
    if (!rt->cbs.storage_watch(rt->userdata, through)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

static JSValue storage_on(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    JSValue fn = listener_slot(ctx, &rt->storage_api, rt->cbs.storage_script, "nsh:storage", storage_watch, 1, 0);
    if (JS_IsException(fn)) return fn;
    JSValue result = JS_Call(ctx, fn, JS_UNDEFINED, argc, argv);
    JS_FreeValue(ctx, fn);
    return result;
}

void qjs_storage_change(NshQjsRuntime *rt, uint32_t through, const char *key, size_t kl, const char *value, size_t vl) {
    if (JS_IsUndefined(rt->storage_api)) return;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_GetPropertyUint32(ctx, rt->storage_api, 1);
    JSValue args[] = {JS_NewUint32(ctx, through), key ? JS_NewStringLen(ctx, key, kl) : JS_NULL,
                      value ? JS_NewStringLen(ctx, value, vl) : JS_NULL};
    JSValue result = JS_IsException(fn) || JS_IsException(args[1]) || JS_IsException(args[2])
        ? JS_EXCEPTION : JS_Call(ctx, fn, JS_UNDEFINED, 3, args);
    JS_FreeValue(ctx, fn);
    for (int i = 0; i < 3; i++) JS_FreeValue(ctx, args[i]);
    if (JS_IsException(result)) report_callback_error(ctx, "storage");
    JS_FreeValue(ctx, result);
    qjs_rt_drain_jobs(rt);
}

static const JSCFunctionListEntry storage_funcs[] = {
    JS_CFUNC_DEF("on", 2, storage_on),
    JS_CFUNC_MAGIC_DEF("getItem", 1, js_storage, 0),
    JS_CFUNC_MAGIC_DEF("setItem", 2, js_storage, 1),
    JS_CFUNC_MAGIC_DEF("removeItem", 1, js_storage, 2),
    JS_CFUNC_MAGIC_DEF("keys", 0, js_storage, 3),
    JS_CFUNC_MAGIC_DEF("clear", 0, js_storage, 4),
};
