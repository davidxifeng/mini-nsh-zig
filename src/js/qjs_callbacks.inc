// Only a retained value and a VM-local module reference survive the original
// call. No borrowed argv, stack frame or QuickJS symbol escapes to the plugin.
struct MiniRef {
    MiniCall call;
    MiniRef *next, **link;
    bool releasing;
};

static void *native_hold(MiniSet *set, JSValue value) {
    MiniRef *ref = malloc(sizeof(*ref));
    if (!ref) { JS_ThrowOutOfMemory(set->ctx); return NULL; }
    ref->call = (MiniCall){&native_api, set->ctx, set, JS_DupValue(set->ctx, value), NULL, 0, set->context};
    ref->releasing = false;
    ref->link = &set->refs;
    ref->next = set->refs;
    if (ref->next) ref->next->link = &ref->next;
    set->refs = ref;
    return ref;
}

static const MiniCall *native_borrow(void *ptr) {
    MiniRef *ref = ptr;
    return ref->link ? &ref->call : NULL;
}

static void native_unlink(MiniRef *ref) {
    *ref->link = ref->next;
    if (ref->next) ref->next->link = ref->link;
    ref->link = NULL;
    // May finalize a class and in turn release more references, even this one.
    JS_FreeValue(ref->call.ctx, ref->call.self);
}

static void native_visit(void *ptr, void *state) {
    MiniRef *ref = ptr;
    if (!ref->link) return;
    MiniTrace *trace = state;
    if (trace) JS_MarkValue(trace->runtime, ref->call.self, trace->mark);
    else native_unlink(ref);
}

static void native_release(void *ptr) {
    MiniRef *ref = ptr;
    if (ref->releasing) return;
    ref->releasing = true;
    if (ref->link) native_unlink(ref);
    free(ref);
}

static void native_detach(MiniSet *set) {
    while (set->refs) native_unlink(set->refs);
}

typedef struct {
    MiniSet *set;
    void *state;
    MiniClosure run;
    void (*drop)(void*);
} MiniFn;

static void native_fn_drop(void *ptr) {
    MiniFn *fn = ptr;
    fn->drop(fn->state);
    free(fn);
}

static JSValue native_fn_run(JSContext *ctx, JSValue self, int argc, JSValue *args, int magic, void *ptr) {
    MiniFn *fn = ptr;
    MiniCall call = {&native_api, ctx, fn->set, self, args, (size_t)argc, fn->set->context};
    return fn->run(fn->state, &call);
}

static JSValue native_function(MiniSet *set, void *state, MiniClosure run, void (*drop)(void*)) {
    MiniFn *fn = malloc(sizeof(*fn));
    if (!fn) { drop(state); return JS_ThrowOutOfMemory(set->ctx); }
    *fn = (MiniFn){set, state, run, drop};
    JSValue value = JS_NewCClosure(set->ctx, native_fn_run, NULL, native_fn_drop, 0, 0, fn);
    if (JS_IsException(value)) native_fn_drop(fn);
    return value;
}

static int native_cleanup(JSContext *ctx, JSValue fn) {
    return JS_IsException(js_nsh_cleanup(ctx, JS_UNDEFINED, 1, &fn)) ? -1 : 0;
}

static JSValue native_job(JSContext *ctx, int argc, JSValue *args) {
    JSValue result = invoke_callback(ctx, args[0], 0, NULL);
    if (!JS_IsException(result)) return result;
    report_callback_error(ctx, "native callback");
    return JS_UNDEFINED;
}

static int native_enqueue(JSContext *ctx, JSValue fn) {
    return JS_EnqueueJob(ctx, native_job, 1, &fn);
}

static int native_is_promise(JSValue v) { return JS_IsPromise(v); }
