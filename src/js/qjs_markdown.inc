// The root owns the entire document. All stack entries borrow an object already
// attached to it. Define own properties, even when JS modified Object.prototype.
typedef struct {
    JSContext *ctx;
    JSValue nodes[256];
    uint32_t next[256];
    unsigned depth;
} MdBuilder;

extern bool nsh_markdown(void *, MdBuilder *, const char *, size_t, uint32_t);

static bool md_put(MdBuilder *b, const char *key, JSValue value) {
    if (JS_IsException(value)) return false;
    JSValue parent = b->nodes[b->depth];
    return (key ? JS_DefinePropertyValueStr(b->ctx, parent, key, value, JS_PROP_C_W_E)
                : JS_DefinePropertyValueUint32(b->ctx, parent, b->next[b->depth]++, value, JS_PROP_C_W_E)) >= 0;
}

bool nsh_md_push(MdBuilder *b, const char *key, bool array) {
    if (b->depth >= 255) return false;
    JSValue value = array ? JS_NewArray(b->ctx) : JS_NewObject(b->ctx);
    if (!md_put(b, key, value)) return false;
    b->nodes[++b->depth] = value;
    b->next[b->depth] = 0;
    return true;
}
void nsh_md_pop(MdBuilder *b) { --b->depth; }
bool nsh_md_string(MdBuilder *b, const char *key, const char *s, size_t n) {
    return md_put(b, key, JS_NewStringLen(b->ctx, s, n));
}
bool nsh_md_number(MdBuilder *b, const char *key, uint32_t n) {
    return md_put(b, key, JS_NewUint32(b->ctx, n));
}
bool nsh_md_bool(MdBuilder *b, const char *key, bool value) {
    return md_put(b, key, JS_NewBool(b->ctx, value));
}

static JSValue js_parse_markdown(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t flags = 0;
    if (argc < 1 || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx, "expected Markdown string");
    if (argc > 1 && JS_ToUint32(ctx, &flags, argv[1])) return JS_EXCEPTION;
    size_t n;
    const char *s = JS_ToCStringLen(ctx, &n, argv[0]);
    if (!s) return JS_EXCEPTION;
    MdBuilder b = { .ctx = ctx };
    JSValue doc = b.nodes[0] = JS_NewObject(ctx);
    bool ok = !JS_IsException(doc) && nsh_markdown(get_rt(ctx)->userdata, &b, s, n, flags);
    JS_FreeCString(ctx, s);
    if (ok) return doc;
    JS_FreeValue(ctx, doc);
    return JS_HasException(ctx) ? JS_EXCEPTION : JS_ThrowRangeError(ctx, "Cannot parse Markdown or nesting limit exceeded");
}
