extern const char *nsh_codec_source(size_t *);
extern bool nsh_valid_utf8(const uint8_t *, size_t);
extern size_t nsh_repair_utf8(const uint8_t *, size_t, uint8_t *);

static void *binary_copy_release(JSRuntime *rt, void *opaque, void *ptr, size_t size) {
    if (!size) free(ptr);
    return NULL;
}

// Keep large model buffers outside the small QuickJS object heap. The JS
// buffer owns its bytes, so mutations can never affect a later fetch.
static JSValue copy_binary_slice(JSContext *ctx, const uint8_t *src, size_t len) {
    if (!len) return JS_NewArrayBufferCopy(ctx, NULL, 0);
    uint8_t *copy = malloc(len);
    if (!copy) return JS_ThrowOutOfMemory(ctx);
    memcpy(copy, src, len);
    JSValue result = JS_NewArrayBuffer(ctx, copy, len, 0, binary_copy_release, NULL, false);
    if (JS_IsException(result)) free(copy);
    return result;
}

extern const uint8_t *nsh_asset_bytes(void *, const char *, size_t, size_t *);

static JSValue js_asset(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t offset = 0, count = 0;
    if (argc == 3 && (JS_ToUint32(ctx, &offset, argv[1]) || JS_ToUint32(ctx, &count, argv[2])))
        return JS_EXCEPTION;
    size_t n, size;
    const char *url = JS_ToCStringLen(ctx, &n, argv[0]);
    if (!url) return JS_EXCEPTION;
    const uint8_t *bytes = nsh_asset_bytes(get_rt(ctx)->userdata, url, n, &size);
    JS_FreeCString(ctx, url);
    if (!bytes) return JS_ThrowTypeError(ctx, "bundled asset not found");
    if (argc == 1) return JS_NewInt64(ctx, size);
    if (offset > size || count > size - offset) return JS_ThrowRangeError(ctx, "invalid asset slice");
    return copy_binary_slice(ctx, bytes + offset, count);
}

static JSValue js_encode_utf8(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len;
    const char *str = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!str) return JS_EXCEPTION;
    JSValue result = JS_NewUint8ArrayCopy(ctx, (const uint8_t *)str, len);
    JS_FreeCString(ctx, str);
    return result;
}

static JSValue js_decode_utf8(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len;
    uint8_t *bytes = JS_GetUint8Array(ctx, &len, argv[0]);
    if (!bytes) return JS_EXCEPTION;
    if (nsh_valid_utf8(bytes, len)) return JS_NewStringLen(ctx, (const char *)bytes, len);
    if (JS_ToBool(ctx, argv[1])) return JS_ThrowTypeError(ctx, "invalid UTF-8");
    if (len > SIZE_MAX / 3) return JS_ThrowOutOfMemory(ctx);
    uint8_t *fixed = js_malloc(ctx, len * 3);
    if (!fixed) return JS_EXCEPTION;
    size_t n = nsh_repair_utf8(bytes, len, fixed);
    JSValue text = JS_NewStringLen(ctx, (const char *)fixed, n);
    js_free(ctx, fixed);
    return text;
}

// Avoid loading codecs in projects that never use them. Keep the constructors
// VM-local, outside the bytecode archive and shared with the buffer module.
static JSValue js_codec(JSContext *ctx, JSValue self, int index) {
    static const char *const names[] = {"Buffer", "TextEncoder", "TextDecoder", "Blob", "File", "nativeFile", "fetch", "btoa", "atob", "allocate"};
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->codecs)) {
        size_t len;
        const char *source = nsh_codec_source(&len);
        JSValue init = JS_Eval(ctx, source, len, "nsh:codecs", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return JS_EXCEPTION;
        // Same per-allocation ceiling as nsh-js/standard/bounds.rs.
        size_t limit = rt->mem_limit_bytes;
        if (!limit || limit > (1u << 30)) limit = 1u << 30;
        JSValue args[] = {JS_NewCFunction(ctx, js_encode_utf8, "encode", 1),
                          JS_NewCFunction(ctx, js_decode_utf8, "decode", 2),
                          JS_NewCFunction(ctx, js_asset, "asset", 1),
                          JS_NewUint32(ctx, (uint32_t)limit)};
        JSValue value = JS_IsException(args[0]) || JS_IsException(args[1]) || JS_IsException(args[2]) ? JS_EXCEPTION :
                        JS_Call(ctx, init, JS_UNDEFINED, 4, args);
        JS_FreeValue(ctx, args[2]);
        JS_FreeValue(ctx, args[0]);
        JS_FreeValue(ctx, args[1]);
        JS_FreeValue(ctx, init);
        if (JS_IsException(value)) return value;
        rt->codecs = value;
    }
    return JS_GetPropertyStr(ctx, rt->codecs, names[index]);
}

static const JSCFunctionListEntry codec_globals[] = {
    JS_CGETSET_MAGIC_DEF("Buffer", js_codec, NULL, 0),
    JS_CGETSET_MAGIC_DEF("TextEncoder", js_codec, NULL, 1),
    JS_CGETSET_MAGIC_DEF("TextDecoder", js_codec, NULL, 2),
    JS_CGETSET_MAGIC_DEF("Blob", js_codec, NULL, 3),
    JS_CGETSET_MAGIC_DEF("File", js_codec, NULL, 4),
    JS_CGETSET_MAGIC_DEF("btoa", js_codec, NULL, 7),
    JS_CGETSET_MAGIC_DEF("atob", js_codec, NULL, 8),
};

#if TARGET_OS_OSX
extern uint32_t nsh_compress(uint32_t, const uint8_t *, size_t, int32_t, size_t, void *,
                             void (*)(void *, const uint8_t *, size_t));
typedef struct { JSContext *ctx; JSValue result; } CodecOutput;
static void codec_output(void *opaque, const uint8_t *data, size_t len) {
    CodecOutput *out = opaque;
    out->result = JS_NewArrayBufferCopy(out->ctx, data, len);
}
#endif

static JSValue js_compress(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    uint32_t op, limit;
    int32_t level;
    if (argc != 4 || JS_ToUint32(ctx, &op, argv[0]) || op > 9 ||
        JS_ToInt32(ctx, &level, argv[2]) || JS_ToUint32(ctx, &limit, argv[3]))
        return JS_ThrowTypeError(ctx, "Invalid codec parameters");
    // Even operations compress. Odd operations must never expand beyond
    // either the caller's limit or the VM's ceiling, even via private calls.
    size_t heap = get_rt(ctx)->mem_limit_bytes;
    if (heap && heap < limit) limit = (uint32_t)heap;
    if ((op & 1) && limit > (64u << 20)) limit = 64u << 20;
    size_t len = 0;
    const uint8_t *bytes = JS_GetUint8Array(ctx, &len, argv[1]);
    if (!bytes && JS_HasException(ctx)) return JS_EXCEPTION;
    CodecOutput out = { ctx, JS_UNDEFINED };
    uint32_t status = nsh_compress(op, bytes ? bytes : (const uint8_t *)"", len, level, limit, &out, codec_output);
    if (status == 1) return JS_ThrowRangeError(ctx, "Cannot create a Buffer larger than %u bytes", limit);
    if (status) return JS_ThrowTypeError(ctx, "Invalid compression stream");
    return out.result;
#else
    return JS_ThrowTypeError(ctx, "Compression unavailable");
#endif
}
