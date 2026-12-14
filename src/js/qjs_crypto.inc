// The hash is opaque to JS. Its fixed-size state counts towards the VM limit.
// update borrows each view for the call and retains no input bytes.
extern size_t nsh_sha256_size(void);
extern void nsh_sha256_init(void *);
extern void nsh_sha256_update(void *, const uint8_t *, size_t);
extern void nsh_sha256_final(void *, uint8_t *);

static void sha256_finalizer(JSRuntime *rt, JSValue obj) {
    js_free_rt(rt, JS_GetOpaque(obj, JS_GetClassID(obj)));
}

static JSValue js_sha256(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (!argc) {
        if (!rt->hash_class_id) {
            JSClassID id = 0;
            JS_NewClassID(rt->js_rt, &id);
            JSClassDef def = {.class_name = "Sha256", .finalizer = sha256_finalizer};
            if (JS_NewClass(rt->js_rt, id, &def) < 0) return JS_ThrowOutOfMemory(ctx);
            rt->hash_class_id = id;
        }
        JSValue obj = JS_NewObjectClass(ctx, rt->hash_class_id);
        if (JS_IsException(obj)) return obj;
        void *hash = js_malloc(ctx, nsh_sha256_size());
        if (!hash) { JS_FreeValue(ctx, obj); return JS_EXCEPTION; }
        nsh_sha256_init(hash);
        JS_SetOpaque(obj, hash);
        return obj;
    }
    if (!rt->hash_class_id || JS_GetClassID(argv[0]) != rt->hash_class_id)
        return JS_ThrowTypeError(ctx, "expected hash");
    void *hash = JS_GetOpaque(argv[0], rt->hash_class_id);
    if (!hash) return JS_ThrowTypeError(ctx, "hash already finalized");
    if (argc > 1) {
        if (JS_GetTypedArrayType(argv[1]) != JS_TYPED_ARRAY_UINT8)
            return JS_ThrowTypeError(ctx, "expected Uint8Array");
        size_t len;
        const uint8_t *bytes = JS_GetUint8Array(ctx, &len, argv[1]);
        if (!bytes) return JS_EXCEPTION;
        nsh_sha256_update(hash, bytes, len);
        return JS_UNDEFINED;
    }
    uint8_t digest[32];
    nsh_sha256_final(hash, digest);
    JS_SetOpaque(argv[0], NULL);
    js_free(ctx, hash);
    return JS_NewUint8ArrayCopy(ctx, digest, sizeof(digest));
}

static JSValue js_random_uuid(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    static const char hex[] = "0123456789abcdef";
    uint8_t bytes[16];
    arc4random_buf(bytes, sizeof(bytes));
    bytes[6] = (bytes[6] & 15) | 0x40;
    bytes[8] = (bytes[8] & 63) | 0x80;
    char text[36];
    size_t pos = 0;
    for (int i = 0; i < 16; i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10) text[pos++] = '-';
        text[pos++] = hex[bytes[i] >> 4];
        text[pos++] = hex[bytes[i] & 15];
    }
    return JS_NewStringLen(ctx, text, pos);
}

// A borrowed byte view lives only for this synchronous system call.
static JSValue js_random_fill(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len = 0;
    uint8_t *bytes = JS_GetUint8Array(ctx, &len, argv[0]);
    if (!bytes && JS_HasException(ctx)) return JS_EXCEPTION;
    if (bytes && len) arc4random_buf(bytes, len);
    return JS_UNDEFINED;
}

static JSValue js_random_int(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc) return JS_ThrowTypeError(ctx, "expected a maximum");
    int64_t bounds[2] = {0, 0};
    int start = argc < 2 || JS_IsUndefined(argv[1]) ? 1 : 0;
    for (int i = start; i < 2; ++i) {
        JSValue arg = argv[i - start];
        double n;
        if (!JS_IsNumber(arg) || JS_ToFloat64(ctx, &n, arg) ||
            !(n >= -9007199254740991.0 && n <= 9007199254740991.0) || n != (int64_t)n)
            return JS_ThrowTypeError(ctx, "expected a safe integer");
        bounds[i] = (int64_t)n;
    }
    int64_t span = bounds[1] - bounds[0];
    if (span <= 0 || span >= (INT64_C(1) << 48))
        return JS_ThrowRangeError(ctx, "randomInt range must be positive and less than 2^48");
    // Reject the incomplete residue block before reducing to [min, max).
    uint64_t range = (uint64_t)span, threshold = -range % range, sample;
    do { arc4random_buf(&sample, sizeof(sample)); } while (sample < threshold);
    return JS_NewInt64(ctx, bounds[0] + (int64_t)(sample % range));
}

extern const char *nsh_crypto_source(size_t *);

// Replace the global getter on first use. The module and the global then
// share one set of functions and the global owns their lifetime.
static JSValue js_crypto(JSContext *ctx, JSValue self) {
    size_t len;
    const char *source = nsh_crypto_source(&len);
    JSValue init = JS_Eval(ctx, source, len, "nsh:crypto", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(init)) return init;
    JSValue args[] = { JS_NewCFunction(ctx, js_sha256, "sha256", 0),
                       JS_NewCFunction(ctx, js_random_uuid, "randomUUID", 0),
                       JS_NewCFunction(ctx, js_random_int, "randomInt", 1),
                       JS_NewCFunction(ctx, js_random_fill, "fill", 1),
                       js_codec(ctx, self, 9) };
    int count = sizeof(args) / sizeof(args[0]);
    bool failed = false;
    for (int i = 0; i < count; ++i) failed |= JS_IsException(args[i]);
    JSValue obj = failed ? JS_EXCEPTION : JS_Call(ctx, init, JS_UNDEFINED, count, args);
    for (int i = 0; i < count; ++i) JS_FreeValue(ctx, args[i]);
    JS_FreeValue(ctx, init);
    if (JS_IsException(obj)) return obj;
    JSValue global = JS_GetGlobalObject(ctx);
    int status = JS_DefinePropertyValueStr(ctx, global, "crypto", JS_DupValue(ctx, obj), JS_PROP_CONFIGURABLE);
    JS_FreeValue(ctx, global);
    if (status < 0) { JS_FreeValue(ctx, obj); return JS_EXCEPTION; }
    return obj;
}

static const JSCFunctionListEntry crypto_globals[] = { JS_CGETSET_DEF("crypto", js_crypto, NULL) };
