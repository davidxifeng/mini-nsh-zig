#include "../core/canvas.h"

static JSValue js_canvas_color(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    float rgba[4];
    if (!argc || !parse_color(ctx, argv[0], rgba)) return JS_UNDEFINED;
    JSValue result = JS_NewArray(ctx);
    if (JS_IsException(result)) return result;
    for (int i = 0; i < 4; ++i) {
        if (JS_SetPropertyUint32(ctx, result, i, JS_NewFloat64(ctx, rgba[i])) < 0) {
            JS_FreeValue(ctx, result);
            return JS_EXCEPTION;
        }
    }
    return result;
}

typedef struct CanvasRecorder {
    JSValue methods, inputs;
    NshCanvasOp *ops;
    size_t len, cap;
    uint32_t slots;
} CanvasRecorder;

#define NSH_ARITY(name, arity) arity,
static const uint8_t canvas_arity[] = { NSH_CANVAS_METHODS(NSH_ARITY) };
#undef NSH_ARITY

// The headless inspector reads the same packed records as Quartz.
#define NSH_CANVAS_NAME(name, arity) #name,
const char *nsh_canvas_op_name(uint32_t code, uint8_t *arity) {
    static const char *const names[] = { NSH_CANVAS_METHODS(NSH_CANVAS_NAME) };
    if (code >= sizeof(canvas_arity)) return NULL;
    *arity = canvas_arity[code];
    return names[code];
}
#undef NSH_CANVAS_NAME

// Record directly into a flat native list. Only animated expressions pass
// through the animation descriptor decoder, never paths or ordinary numbers.
static JSValue canvas_record(JSContext *ctx, JSValue self, int argc, JSValue *argv, int code) {
    CanvasRecorder *r = get_rt(ctx)->recording;
    if (!r || !JS_IsStrictEqual(ctx, self, r->methods))
        return JS_ThrowTypeError(ctx, "Canvas commands require an active draw");
    NshCanvasOp op = {.code = code};
    for (int i = 0; i < argc && i < canvas_arity[code]; ++i) {
        if (JS_IsObject(argv[i])) {
            JSValue expr = JS_GetPropertyStr(ctx, argv[i], "_expr");
            if (JS_IsException(expr)) return expr;
            if (!JS_IsUndefined(expr)) {
                if (JS_SetPropertyUint32(ctx, r->inputs, r->slots, expr) < 0) return JS_EXCEPTION;
                op.slots[i] = ++r->slots;
                continue;
            }
        }
        double x;
        if (JS_ToFloat64(ctx, &x, argv[i])) return JS_EXCEPTION;
        op.args[i] = (float)x;
        if (!isfinite(op.args[i])) return JS_UNDEFINED;
    }
    if (r->len == r->cap) {
        size_t next = r->cap ? r->cap * 2 : 64;
        NshCanvasOp *ops = js_realloc(ctx, r->ops, next * sizeof(*ops));
        if (!ops) return JS_EXCEPTION;
        r->ops = ops;
        r->cap = next;
    }
    r->ops[r->len++] = op;
    return JS_UNDEFINED;
}

#define NSH_METHOD(name, arity) JS_CFUNC_MAGIC_DEF(#name, arity, canvas_record, Canvas_##name),
static const JSCFunctionListEntry canvas_methods[] = { NSH_CANVAS_METHODS(NSH_METHOD) };
#undef NSH_METHOD

extern bool nsh_canvas(void *, const char *, size_t, const NshCanvasOp *, size_t);
static JSValue js_canvas_draw(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    CanvasRecorder r = {.methods = JS_NewObject(ctx), .inputs = JS_NewArray(ctx)};
    JSValue result = JS_EXCEPTION;
    if (JS_IsException(r.methods) || JS_IsException(r.inputs) ||
        JS_SetPropertyFunctionList(ctx, r.methods, canvas_methods, sizeof(canvas_arity)) < 0) goto done;
    CanvasRecorder *previous = rt->recording;
    rt->recording = &r;
    JSValue descriptor = JS_Call(ctx, argv[0], JS_UNDEFINED, 2, (JSValue[]){r.methods, r.inputs});
    rt->recording = previous;
    if (JS_IsException(descriptor)) goto done;
    JSValue json = JS_JSONStringify(ctx, descriptor, JS_UNDEFINED, JS_UNDEFINED);
    JS_FreeValue(ctx, descriptor);
    if (JS_IsException(json)) goto done;
    size_t len;
    const char *src = JS_ToCStringLen(ctx, &len, json);
    JS_FreeValue(ctx, json);
    if (src) {
        result = nsh_canvas(rt->userdata, src, len, r.ops, r.len * sizeof(*r.ops))
            ? JS_UNDEFINED : JS_ThrowTypeError(ctx, "invalid Canvas drawing");
        JS_FreeCString(ctx, src);
    }
done:
    js_free(ctx, r.ops);
    JS_FreeValue(ctx, r.methods);
    JS_FreeValue(ctx, r.inputs);
    return result;
}

static JSValue js_canvas(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "Canvas", argc, argv);
}
