// The scope chain is private to this VM. A failure is boxed so even a
// falsy thrown value selects the fallback. Keep the first failure in a batch.
static JSValue catch_boundary(JSContext *ctx, JSValue scope) {
    JSValue error = JS_GetException(ctx);
    JSValue failed = JS_GetPropertyStr(ctx, scope, "boundary");
    if (JS_IsUndefined(failed)) return JS_Throw(ctx, error);
    if (JS_IsException(failed)) { JS_FreeValue(ctx, error); return JS_EXCEPTION; }
    JSValue prior = js_signal_peek(ctx, failed, 0, NULL);
    JSValue result = JS_UNDEFINED;
    if (JS_IsUndefined(prior)) {
        JSValue box = JS_NewObjectProto(ctx, JS_NULL);
        if (JS_IsException(box)) {
            JS_FreeValue(ctx, error);
            result = JS_EXCEPTION;
        } else if (JS_SetPropertyStr(ctx, box, "error", error) < 0) {
            result = JS_EXCEPTION;
        } else {
            result = js_signal_set(ctx, failed, 1, &box);
        }
        JS_FreeValue(ctx, box);
    } else JS_FreeValue(ctx, error);
    JS_FreeValue(ctx, prior);
    JS_FreeValue(ctx, failed);
    return result;
}

static JSValue boundary_reset(JSContext *ctx, JSValue self, int argc, JSValue *argv, int magic, JSValue *data) {
    return js_signal_set(ctx, data[0], 0, NULL);
}

static JSValue boundary_branch(JSContext *ctx, JSValue self, int argc, JSValue *argv, int fallback, JSValue *data) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (fallback) {
        // The fallback is outside its own boundary. An exception here
        // belongs to the enclosing boundary or to the global error overlay.
        JSValue value = JS_GetPropertyStr(ctx, data[1], "fallback");
        if (!JS_IsFunction(ctx, value)) return value;
        JSValue box = js_signal_peek(ctx, data[0], 0, NULL);
        JSValue args[] = { JS_GetPropertyStr(ctx, box, "error"),
                           JS_NewCFunctionData(ctx, boundary_reset, 0, 0, 1, data) };
        JSValue result = JS_IsException(args[1]) ? JS_EXCEPTION : JS_Call(ctx, value, JS_UNDEFINED, 2, args);
        JS_FreeValue(ctx, args[0]);
        JS_FreeValue(ctx, args[1]);
        JS_FreeValue(ctx, box);
        JS_FreeValue(ctx, value);
        return result;
    }

    JSValue scope = JS_NewObjectProto(ctx, rt->scope);
    if (JS_IsException(scope)) return scope;
    if (JS_SetPropertyStr(ctx, scope, "boundary", JS_DupValue(ctx, data[0])) < 0) {
        JS_FreeValue(ctx, scope);
        return JS_EXCEPTION;
    }
    JSValue outer = rt->scope;
    rt->scope = scope;
    JSValue result = JS_GetPropertyStr(ctx, data[1], "children");
    if (JS_IsFunction(ctx, result)) {
        JSValue fn = result;
        result = JS_Call(ctx, fn, JS_UNDEFINED, 0, NULL);
        JS_FreeValue(ctx, fn);
    }
    rt->scope = outer;
    if (JS_IsException(result)) result = catch_boundary(ctx, scope);
    JS_FreeValue(ctx, scope);
    return result;
}

static JSValue js_error_boundary(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc || !JS_IsObject(argv[0])) return JS_ThrowTypeError(ctx, "ErrorBoundary expects props");
    NshQjsRuntime *rt = get_rt(ctx);
    JSValue data[] = { js_nsh_signal(ctx, JS_UNDEFINED, 0, NULL), argv[0] };
    if (JS_IsException(data[0])) return JS_EXCEPTION;
    // Use the same layout-transparent region and branch ownership as If.
    JSValue region = JS_NewUint32(ctx, rt->cbs.create_node(rt->userdata, 7));
    JSValue args[] = { region, data[0],
                       JS_NewCFunctionData(ctx, boundary_branch, 0, 1, 2, data),
                       JS_NewCFunctionData(ctx, boundary_branch, 0, 0, 2, data) };
    JSValue result = JS_EXCEPTION;
    if (!JS_IsException(args[2]) && !JS_IsException(args[3])) {
        // Defer replacing a failed branch until construction has unwound.
        rt->cbs.batch_begin(rt->userdata);
        result = js_rt_cond(ctx, JS_UNDEFINED, 4, args);
        rt->cbs.batch_end(rt->userdata);
    }
    JS_FreeValue(ctx, args[1]);
    JS_FreeValue(ctx, args[2]);
    JS_FreeValue(ctx, args[3]);
    if (JS_IsException(result)) return result;
    JS_FreeValue(ctx, result);
    return region;
}
