extern const char *nsh_process_source(size_t *);
extern bool nsh_process_env(void *, const char *, size_t);
#if TARGET_OS_OSX
#include <crt_externs.h>
#endif

static JSValue js_process_env(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return obj;
#if TARGET_OS_OSX
    for (char **p = *_NSGetEnviron(); *p; p++) {
        const char *eq = strchr(*p, '=');
        if (!eq || !nsh_process_env(get_rt(ctx)->userdata, *p, eq - *p)) continue;
        JSAtom key = JS_NewAtomLen(ctx, *p, eq - *p);
        int ok = key ? JS_DefinePropertyValue(ctx, obj, key, JS_NewString(ctx, eq+1), JS_PROP_C_W_E) : -1;
        JS_FreeAtom(ctx, key);
        if (ok < 0) { JS_FreeValue(ctx, obj); return JS_EXCEPTION; }
    }
#endif
    return obj;
}

typedef struct {
    JSContext *ctx;
    JSValue listener;
} ProcessTask;

typedef struct {
    ProcessTask *task;
    const char **argv;
    const char *cwd;
    double timeout_ms;
    bool capture, pipe;
    uint64_t id;
    int pid;
} ProcessRequest;

extern const char *nsh_process_start(void *, ProcessRequest *);
extern const char *nsh_process_control(void *, uint64_t, uint32_t, const char *, size_t);

static void process_event(ProcessTask *task, int stream, JSValue data, JSValue reason) {
    JSContext *ctx = task->ctx;
    JSValue args[] = {JS_NewInt32(ctx, stream), data, reason};
    JSValue result = JS_IsException(data) || JS_IsException(reason) ? JS_EXCEPTION :
                     JS_Call(ctx, task->listener, JS_UNDEFINED, 3, args);
    if (JS_IsException(result)) report_callback_error(ctx, "process");
    JS_FreeValue(ctx, result);
    JS_FreeValue(ctx, data);
    JS_FreeValue(ctx, reason);
}

void qjs_process_output(ProcessTask *task, uint32_t stream, const uint8_t *data, size_t len, bool capture) {
    JSContext *ctx = task->ctx;
    process_event(task, stream, capture ? JS_NewStringLen(ctx, (const char *)data, len) :
                  JS_NewUint8ArrayCopy(ctx, data, len), JS_UNDEFINED);
}

void qjs_process_finish(ProcessTask *task, int status, const char *failure, bool deliver) {
    JSContext *ctx = task->ctx;
    if (deliver) process_event(task, 2, JS_NewInt32(ctx, status), failure ? JS_NewString(ctx, failure) : JS_NULL);
    JS_FreeValue(ctx, task->listener);
    js_free(ctx, task);
}

static const char *process_string(JSContext *ctx, JSValue arg) {
    if (!JS_IsString(arg)) { JS_ThrowTypeError(ctx, "expected process string"); return NULL; }
    size_t len;
    const char *str = JS_ToCStringLen(ctx, &len, arg);
    if (str && memchr(str, 0, len)) {
        JS_FreeCString(ctx, str);
        JS_ThrowTypeError(ctx, "process argument contains NUL");
        return NULL;
    }
    return str;
}

// Arguments are copied only by posix_spawn before returning to the VM.
static JSValue js_process_start(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    int flags;
    ProcessRequest req = {0};
    if (argc < 5 || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "invalid process launch");
    if (JS_ToInt32(ctx, &flags, argv[1]) || JS_ToFloat64(ctx, &req.timeout_ms, argv[2])) return JS_EXCEPTION;
    req.capture = flags & 1;
    req.pipe = flags & 2;
    req.argv = js_mallocz(ctx, (size_t)(argc - 3) * sizeof(char *));
    if (!req.argv) return JS_EXCEPTION;
    JSValue result = JS_EXCEPTION;
    if (!JS_IsNull(argv[3]) && !(req.cwd = process_string(ctx, argv[3]))) goto cleanup;
    for (int i = 4; i < argc; ++i)
        if (!(req.argv[i-4] = process_string(ctx, argv[i]))) goto cleanup;
    req.task = js_malloc(ctx, sizeof(ProcessTask));
    if (!req.task) goto cleanup;
    *req.task = (ProcessTask){ctx, capture_scope(ctx, argv[0])};
    if (JS_IsException(req.task->listener)) { js_free(ctx, req.task); goto cleanup; }
    const char *code = nsh_process_start(get_rt(ctx)->userdata, &req);
    if (code) {
        qjs_process_finish(req.task, 0, NULL, false);
        result = JS_NewString(ctx, code);
    } else {
        result = JS_NewArray(ctx);
        if (JS_IsException(result) ||
            JS_DefinePropertyValueUint32(ctx, result, 0, JS_NewInt64(ctx, req.id), JS_PROP_C_W_E) < 0 ||
            JS_DefinePropertyValueUint32(ctx, result, 1, JS_NewInt32(ctx, req.pid), JS_PROP_C_W_E) < 0) {
            nsh_process_control(get_rt(ctx)->userdata, req.id, 2, "", 0);
            JS_FreeValue(ctx, result);
            result = JS_EXCEPTION;
        }
    }
cleanup:
    for (int i = 0; req.argv[i]; ++i) JS_FreeCString(ctx, req.argv[i]);
    if (req.cwd) JS_FreeCString(ctx, req.cwd);
    js_free(ctx, req.argv);
    return result;
}

static JSValue js_process_control(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    int64_t id;
    uint32_t op;
    if (argc < 2) return JS_ThrowTypeError(ctx, "invalid process operation");
    if (JS_ToInt64(ctx, &id, argv[0]) || JS_ToUint32(ctx, &op, argv[1])) return JS_EXCEPTION;
    size_t len = 0;
    const char *text = NULL;
    if (argc > 2 && !(text = JS_ToCStringLen(ctx, &len, argv[2]))) return JS_EXCEPTION;
    const char *code = nsh_process_control(get_rt(ctx)->userdata, id, op, text ? text : "", len);
    if (text) JS_FreeCString(ctx, text);
    return code ? JS_NewString(ctx, code) : JS_NULL;
}

// The standard module and global share one lazy instance per VM.
static JSValue js_process(JSContext *ctx, JSValue self) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->process)) {
        size_t len;
        const char *source = nsh_process_source(&len);
        JSValue init = JS_Eval(ctx, source, len, "nsh:process", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return init;
        JSValue args[] = { JS_NewCFunction(ctx, js_system_info, "systemInfo", 1),
                           JS_NewCFunction(ctx, js_process_env, "env", 0),
                           JS_NewCFunction(ctx, js_process_start, "start", 5),
                           JS_NewCFunction(ctx, js_process_control, "control", 2) };
        JSValue obj = JS_IsException(args[0]) || JS_IsException(args[1]) ||
                      JS_IsException(args[2]) || JS_IsException(args[3]) ? JS_EXCEPTION :
                      JS_Call(ctx, init, JS_UNDEFINED, 4, args);
        for (int i = 0; i < 4; i++) JS_FreeValue(ctx, args[i]);
        JS_FreeValue(ctx, init);
        if (JS_IsException(obj)) return obj;
        rt->process = obj;
    }
    return JS_DupValue(ctx, rt->process);
}

static const JSCFunctionListEntry process_globals[] = { JS_CGETSET_DEF("process", js_process, NULL) };
