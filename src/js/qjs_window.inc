// Secondary windows share the VM. Each owns a detached reactive branch,
// independent of the lifetime of the component that called Window.open.
extern bool nsh_window_allowed(void *, const char *, const char *, bool);
extern bool nsh_window_surface(void *, uint32_t, float, float, int);

static JSValue js_rendering_window(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx, get_rt(ctx)->render_depth != 0);
}

extern bool nsh_window_owned(void *);
static JSValue js_window_owned(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx, nsh_window_owned(get_rt(ctx)->userdata));
}

extern int nsh_close_paired_window(void *);
static JSValue js_close_paired_window(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    int result = nsh_close_paired_window(get_rt(ctx)->userdata);
    return result < 0 ? JS_ThrowInternalError(ctx, "window close failed") : JS_NewBool(ctx, result);
}

extern bool nsh_application_allowed(void *);
static JSValue js_application_allowed(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx, nsh_application_allowed(get_rt(ctx)->userdata));
}

static JSValue js_window_allowed(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    const char *kind = JS_ToCString(ctx, argv[0]);
    if (!kind) return JS_EXCEPTION;
    const char *level = JS_ToCString(ctx, argv[1]);
    bool ok = level && nsh_window_allowed(get_rt(ctx)->userdata, kind, level, JS_ToBool(ctx, argv[2]));
    JS_FreeCString(ctx, kind);
    JS_FreeCString(ctx, level);
    return level ? JS_NewBool(ctx, ok) : JS_EXCEPTION;
}

static JSValue js_dispose_window(JSContext *ctx, JSValue self, int argc, JSValue *argv, int magic, JSValue *data) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t id;
    uint64_t owner;
    if (JS_ToUint32(ctx, &id, data[0]) || JS_ToBigUint64(ctx, &owner, data[1])) return JS_EXCEPTION;
    if (nsh_window_surface(rt->userdata, id, 0, 0, -1))
        rt->cbs.owner_dispose(rt->userdata, owner);
    return JS_UNDEFINED;
}

static JSValue js_resize_window(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double w, h;
    uint32_t id;
    if (JS_ToUint32(ctx, &id, argv[0]) || JS_ToFloat64(ctx, &w, argv[1]) || JS_ToFloat64(ctx, &h, argv[2]))
        return JS_EXCEPTION;
    if (!nsh_window_surface(get_rt(ctx)->userdata, id, w, h, JS_ToBool(ctx, argv[3])))
        return JS_ThrowRangeError(ctx, "Invalid window bounds");
    return JS_UNDEFINED;
}

// Keep window identity on the captured context chain. Effects and handlers
// see the same root when they register bindings long after initial render.
static JSValue js_primary_window(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    JSValue outer = rt->scope;
    JSValue scope = JS_NewObjectProto(ctx, outer);
    if (JS_IsException(scope)) return scope;
    if (JS_SetPropertyStr(ctx, scope, "windowRoot", JS_NewUint32(ctx, 1)) < 0) {
        JS_FreeValue(ctx, scope);
        return JS_EXCEPTION;
    }
    rt->scope = scope;
    JSValue result = JS_Call(ctx, argv[0], JS_UNDEFINED, 0, NULL);
    rt->scope = outer;
    JS_FreeValue(ctx, scope);
    return result;
}

static JSValue js_mount_window(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    double w, h;
    if (!JS_IsFunction(ctx, argv[0]) || !JS_IsFunction(ctx, argv[1]))
        return JS_ThrowTypeError(ctx, "Expected window content and size");
    if (JS_ToFloat64(ctx, &w, argv[2]) || JS_ToFloat64(ctx, &h, argv[3])) return JS_EXCEPTION;
    JSValue scope = JS_NewObjectProto(ctx, JS_NULL);
    if (JS_IsException(scope)) return scope;
    JS_SetPropertyStr(ctx, scope, "windowSize", JS_DupValue(ctx, argv[1]));
    uint64_t prev = rt->cbs.owner_enter(rt->userdata, 0);
    uint64_t owner = rt->cbs.owner_create(rt->userdata);
    if (!owner) {
        rt->cbs.owner_leave(rt->userdata, prev);
        JS_FreeValue(ctx, scope);
        return JS_ThrowOutOfMemory(ctx);
    }
    rt->cbs.owner_enter(rt->userdata, owner);
    uint32_t id = rt->cbs.create_node(rt->userdata, 0);
    JSValue result = JS_EXCEPTION;
    if (id && JS_SetPropertyStr(ctx, scope, "windowRoot", JS_NewUint32(ctx, id)) >= 0 &&
        nsh_window_surface(rt->userdata, id, w, h, 1)) {
        JSValue outer = rt->scope;
        rt->scope = scope;
        JSValue args[] = {JS_NewUint32(ctx, id), JS_NewBigUint64(ctx, owner)};
        rt->render_depth++;
        JSValue el = JS_Call(ctx, argv[0], JS_UNDEFINED, 1, args);
        rt->render_depth--;
        if (!JS_IsException(el)) {
            rt_insert_one(ctx, rt, id, el, 0, 0);
            JS_FreeValue(ctx, el);
            result = JS_NewCFunctionData(ctx, js_dispose_window, 0, 0, 2, args);
        }
        JS_FreeValue(ctx, args[1]);
        rt->scope = outer;
    } else JS_ThrowOutOfMemory(ctx);
    rt->cbs.owner_leave(rt->userdata, prev);
    JS_FreeValue(ctx, scope);
    if (JS_IsException(result)) {
        nsh_window_surface(rt->userdata, id, 0, 0, -1);
        rt->cbs.owner_dispose(rt->userdata, owner);
    }
    return result;
}
