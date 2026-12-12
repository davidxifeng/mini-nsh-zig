// Callback values and arguments stay charged to this QuickJS context. The
// scheduler owns one reference, and a running interval temporarily owns one
// more so clearInterval() can release its handle inside the callback.
typedef struct {
    JSContext* ctx;
    unsigned refs;
    int argc;
    JSValue fn;
    JSValue args[];
} NshTask;

void qjs_task_release(void* ptr) {
    NshTask* task = ptr;
    if (--task->refs) return;
    JS_FreeValue(task->ctx, task->fn);
    for (int i = 0; i < task->argc; ++i) JS_FreeValue(task->ctx, task->args[i]);
    js_free(task->ctx, task);
}

void qjs_task_run(void* ptr, double frame_ms) {
    NshTask* task = ptr;
    JSContext* ctx = task->ctx;
    ++task->refs;
    JSValue time = JS_NewFloat64(ctx, frame_ms);
    JSValue result = frame_ms >= 0
        ? invoke_callback(ctx, task->fn, 1, &time)
        : invoke_callback(ctx, task->fn, task->argc, task->args);
    if (JS_IsException(result)) report_callback_error(ctx, frame_ms >= 0 ? "animation frame" : "timer");
    JS_FreeValue(ctx, result);
    JS_FreeValue(ctx, time);
    qjs_task_release(task);
    qjs_rt_drain_jobs(get_rt(ctx));
}

static JSValue js_schedule(JSContext* ctx, JSValue self, int argc, JSValue* argv, int kind) {
    if (!argc || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "callback must be a function");
    double ms = 0;
    if (kind != 2 && argc > 1 && JS_ToFloat64(ctx, &ms, argv[1])) return JS_EXCEPTION;
    int count = kind != 2 && argc > 2 ? argc - 2 : 0;
    NshTask* task = js_malloc(ctx, sizeof(*task) + sizeof(JSValue) * count);
    if (!task) return JS_EXCEPTION;
    task->ctx = ctx;
    task->refs = 1;
    task->fn = capture_scope(ctx, argv[0]);
    if (JS_IsException(task->fn)) {
        js_free(ctx, task);
        return JS_EXCEPTION;
    }
    task->argc = count;
    for (int i = 0; i < count; ++i) task->args[i] = JS_DupValue(ctx, argv[2 + i]);
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = rt->cbs.schedule(rt->userdata, kind, ms, task);
    if (!id) {
        qjs_task_release(task);
        return JS_ThrowOutOfMemory(ctx);
    }
    return JS_NewUint32(ctx, id);
}

static JSValue js_cancel(JSContext* ctx, JSValue self, int argc, JSValue* argv, int frame) {
    if (!argc || !(JS_IsNumber(argv[0]) || JS_IsString(argv[0]))) return JS_UNDEFINED;
    double n;
    if (JS_ToFloat64(ctx, &n, argv[0])) return JS_EXCEPTION;
    if (n >= 1 && n < 4294967296.0) {
        NshQjsRuntime* rt = get_rt(ctx);
        rt->cbs.cancel(rt->userdata, (uint32_t)n, frame);
    }
    return JS_UNDEFINED;
}

static JSValue js_clock_now(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    return JS_NewFloat64(ctx, rt->cbs.clock_ms(rt->userdata));
}

static const JSCFunctionListEntry task_functions[] = {
    JS_CFUNC_MAGIC_DEF("setTimeout", 2, js_schedule, 0),
    JS_CFUNC_MAGIC_DEF("setInterval", 2, js_schedule, 1),
    JS_CFUNC_MAGIC_DEF("requestAnimationFrame", 1, js_schedule, 2),
    JS_CFUNC_MAGIC_DEF("clearTimeout", 1, js_cancel, 0),
    JS_CFUNC_MAGIC_DEF("clearInterval", 1, js_cancel, 0),
    JS_CFUNC_MAGIC_DEF("cancelAnimationFrame", 1, js_cancel, 1),
};
