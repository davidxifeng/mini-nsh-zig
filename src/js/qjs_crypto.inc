extern size_t nsh_digest_size(uint32_t);
extern void nsh_digest_init(void *, uint32_t, const uint8_t *, size_t);
extern void nsh_digest_update(void *, const uint8_t *, size_t);
extern size_t nsh_digest_final(void *, uint8_t *, uint32_t *);
extern bool nsh_digest_equal(const uint8_t *, const uint8_t *, size_t);
extern void nsh_digest_clear(void *);

static void digest_finalizer(JSRuntime *rt, JSValue obj) {
    void *hash = JS_GetOpaque(obj, JS_GetClassID(obj));
    if (hash) {
        nsh_digest_clear(hash);
        js_free_rt(rt, hash);
    }
}

// The original zero-argument entry creates SHA-256 for M4 archives.
static JSValue js_digest(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (!argc || JS_IsNumber(argv[0])) {
        uint32_t kind = 0;
        size_t len = 0;
        const uint8_t *key = (const uint8_t *)"";
        if (argc && JS_ToUint32(ctx, &kind, argv[0])) return JS_EXCEPTION;
        size_t size = nsh_digest_size(kind);
        if (!size) return JS_ThrowTypeError(ctx, "unknown digest");
        if (kind >= 5 && kind < 10) {
            if (argc < 2) return JS_ThrowTypeError(ctx, "missing HMAC key");
            const uint8_t *bytes = JS_GetUint8Array(ctx, &len, argv[1]);
            if (!bytes && JS_HasException(ctx)) return JS_EXCEPTION;
            if (bytes) key = bytes;
        }
        if (!rt->hash_class_id) {
            JSClassID id = 0;
            JS_NewClassID(rt->js_rt, &id);
            JSClassDef def = {.class_name = "Digest", .finalizer = digest_finalizer};
            if (JS_NewClass(rt->js_rt, id, &def) < 0) return JS_ThrowOutOfMemory(ctx);
            rt->hash_class_id = id;
        }
        JSValue obj = JS_NewObjectClass(ctx, rt->hash_class_id);
        if (JS_IsException(obj)) return obj;
        void *hash = js_malloc(ctx, size);
        if (!hash) { JS_FreeValue(ctx, obj); return JS_EXCEPTION; }
        nsh_digest_init(hash, kind, key, len);
        JS_SetOpaque(obj, hash);
        return obj;
    }
    if (!rt->hash_class_id || JS_GetClassID(argv[0]) != rt->hash_class_id)
        return JS_ThrowTypeError(ctx, "expected hash");
    void *hash = JS_GetOpaque(argv[0], rt->hash_class_id);
    if (!hash) return JS_ThrowTypeError(ctx, "hash already finalized");
    if (argc == 2) {
        size_t len;
        const uint8_t *bytes = JS_GetUint8Array(ctx, &len, argv[1]);
        if (!bytes && JS_HasException(ctx)) return JS_EXCEPTION;
        if (bytes && len) nsh_digest_update(hash, bytes, len);
        return JS_UNDEFINED;
    }
    uint8_t digest[64];
    uint32_t crc;
    size_t len = nsh_digest_final(hash, digest, &crc);
    if (!len) return JS_NewUint32(ctx, crc);
    JS_SetOpaque(argv[0], NULL);
    nsh_digest_clear(hash);
    js_free(ctx, hash);
    if (argc == 3) {
        size_t n;
        const uint8_t *signature = JS_GetUint8Array(ctx, &n, argv[2]);
        if (!signature && JS_HasException(ctx)) return JS_EXCEPTION;
        return JS_NewBool(ctx, signature && len == n && nsh_digest_equal(digest, signature, len));
    }
    return JS_NewUint8ArrayCopy(ctx, digest, len);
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

static const char *const crypto_names[] = {"crypto", "Crypto", "CryptoKey", "SubtleCrypto"};

// Module imports stay stable even if an application replaces the global.
static JSValue js_crypto_api(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (!JS_IsUndefined(rt->crypto_api)) return JS_DupValue(ctx, rt->crypto_api);
    size_t len;
    const char *source = nsh_crypto_source(&len);
    JSValue init = JS_Eval(ctx, source, len, "nsh:crypto", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(init)) return init;
    JSValue args[] = { JS_NewCFunction(ctx, js_digest, "digest", 0),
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
    for (size_t i = 0; i < sizeof(crypto_names) / sizeof(crypto_names[0]); ++i) {
        const char *name = crypto_names[i];
        if (JS_DefinePropertyValueStr(ctx, global, name, JS_GetPropertyStr(ctx, obj, name), JS_PROP_C_W_E) < 0) {
            JS_FreeValue(ctx, global);
            JS_FreeValue(ctx, obj);
            return JS_EXCEPTION;
        }
    }
    JS_FreeValue(ctx, global);
    rt->crypto_api = JS_GetPropertyStr(ctx, obj, "api");
    JS_FreeValue(ctx, obj);
    return JS_DupValue(ctx, rt->crypto_api);
}

static JSValue js_crypto_global(JSContext *ctx, JSValue self, int index) {
    JSValue api = js_crypto_api(ctx, self, 0, NULL);
    if (JS_IsException(api)) return api;
    JS_FreeValue(ctx, api);
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue value = JS_GetPropertyStr(ctx, global, crypto_names[index]);
    JS_FreeValue(ctx, global);
    return value;
}

static JSValue js_set_crypto_global(JSContext *ctx, JSValue self, JSValue value, int index) {
    JSValue api = js_crypto_api(ctx, self, 0, NULL);
    if (JS_IsException(api)) return api;
    JS_FreeValue(ctx, api);
    JSValue global = JS_GetGlobalObject(ctx);
    int status = JS_SetPropertyStr(ctx, global, crypto_names[index], JS_DupValue(ctx, value));
    JS_FreeValue(ctx, global);
    return status < 0 ? JS_EXCEPTION : JS_UNDEFINED;
}

static const JSCFunctionListEntry crypto_globals[] = {
    JS_CGETSET_MAGIC_DEF("crypto", js_crypto_global, js_set_crypto_global, 0),
    JS_CGETSET_MAGIC_DEF("Crypto", js_crypto_global, js_set_crypto_global, 1),
    JS_CGETSET_MAGIC_DEF("CryptoKey", js_crypto_global, js_set_crypto_global, 2),
    JS_CGETSET_MAGIC_DEF("SubtleCrypto", js_crypto_global, js_set_crypto_global, 3),
};
