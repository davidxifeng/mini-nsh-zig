extern const char *nsh_keys_source(size_t *);
extern size_t nsh_keys_label(const char *, size_t, char *);
extern int64_t nsh_keys_add(void *, const char *, size_t, uint8_t, uint32_t);
extern void nsh_keys_remove(void *, uint32_t);

static JSValue js_key_label(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc) return JS_ThrowTypeError(ctx, "expected keystroke");
    size_t len;
    const char *text = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!text) return JS_EXCEPTION;
    char buf[24];
    size_t size = nsh_keys_label(text, len, buf);
    JSValue value = size ? JS_NewStringLen(ctx, buf, size) :
        JS_ThrowTypeError(ctx, "keymap.label: invalid keystroke '%s'", text);
    JS_FreeCString(ctx, text);
    return value;
}

static JSValue js_key_add(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t flags, scope, root = 0;
    if (JS_ToUint32(ctx, &flags, argv[1]) || JS_ToUint32(ctx, &scope, argv[2])) return JS_EXCEPTION;
    if (scope && !JS_IsNull(rt->scope)) {
        JSValue id = JS_GetPropertyStr(ctx, rt->scope, "windowRoot");
        if (JS_IsException(id)) return id;
        if (JS_IsNumber(id)) JS_ToUint32(ctx, &root, id);
        JS_FreeValue(ctx, id);
    }
    if (scope == 2 && !root) return JS_ThrowTypeError(ctx, "scope window requires a Window");
    size_t len;
    const char *text = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!text) return JS_EXCEPTION;
    int64_t id = nsh_keys_add(rt->userdata, text, len, flags, root);
    JSValue out;
    if (id > 0) out = JS_NewUint32(ctx, id);
    else if (id == -1) out = JS_ThrowOutOfMemory(ctx);
    else out = JS_ThrowTypeError(ctx, "keymap.bind: invalid or reserved shortcut '%s'", text);
    JS_FreeCString(ctx, text);
    return out;
}

static JSValue js_key_remove(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    nsh_keys_remove(get_rt(ctx)->userdata, id);
    return JS_UNDEFINED;
}

static JSValue js_key_capture(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return capture_scope(ctx, argv[0]);
}

static JSValue js_bind_keys(JSContext *ctx, int argc, JSValue *argv, const char *method) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->keymap)) {
        size_t len;
        const char *src = nsh_keys_source(&len);
        JSValue init = JS_Eval(ctx, src, len, "nsh:keymap", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return JS_EXCEPTION;
        JSValue args[] = {JS_NewCFunction(ctx, js_key_add, "add", 3),
                          JS_NewCFunction(ctx, js_key_remove, "remove", 1),
                          JS_NewCFunction(ctx, js_key_capture, "capture", 1),
                          JS_NewCFunction(ctx, js_nsh_cleanup, "cleanup", 1)};
        JSValue obj = JS_EXCEPTION;
        if (!JS_IsException(args[0]) && !JS_IsException(args[1]) &&
            !JS_IsException(args[2]) && !JS_IsException(args[3]))
            obj = JS_Call(ctx, init, JS_UNDEFINED, 4, args);
        for (int i = 0; i < 4; i++) JS_FreeValue(ctx, args[i]);
        JS_FreeValue(ctx, init);
        if (JS_IsException(obj)) return obj;
        rt->keymap = obj;
    }
    JSValue fn = JS_GetPropertyStr(ctx, rt->keymap, method);
    if (JS_IsException(fn)) return fn;
    JSValue out = JS_Call(ctx, fn, JS_UNDEFINED, argc, argv);
    JS_FreeValue(ctx, fn);
    return out;
}

static JSValue js_key_bind(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return js_bind_keys(ctx, argc, argv, "bind");
}

static JSValue js_bind_typeahead(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return js_bind_keys(ctx, argc, argv, "typeahead");
}

void qjs_rt_key(NshQjsRuntime *rt, uint32_t id, uint8_t key) {
    if (JS_IsUndefined(rt->keymap)) return;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_GetPropertyStr(ctx, rt->keymap, "dispatch");
    JSValue args[] = { JS_NewUint32(ctx, id), JS_NewUint32(ctx, key) };
    JSValue result = JS_IsException(fn) ? JS_EXCEPTION : invoke_callback(ctx, fn, 2, args);
    JS_FreeValue(ctx, fn);
    if (JS_IsException(result)) report_callback_error(ctx, "keymap");
    else JS_FreeValue(ctx, result);
    qjs_rt_drain_jobs(rt);
}

static const JSCFunctionListEntry keymap_funcs[] = {
    JS_CFUNC_DEF("bind", 3, js_key_bind),
    JS_CFUNC_DEF("label", 1, js_key_label),
};
