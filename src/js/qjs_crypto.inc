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
