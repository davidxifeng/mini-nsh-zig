// The root owns the entire document. All stack entries borrow an object already
// attached to it. Define own properties, even when JS modified Object.prototype.
typedef struct {
    JSContext *ctx;
    JSValue nodes[256];
    uint32_t next[256];
    unsigned depth;
} MdBuilder;

extern bool nsh_markdown(void *, MdBuilder *, const char *, size_t, uint32_t, const char *, size_t);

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

extern bool nsh_inline_span(void *, uint32_t);
static JSValue js_inline_span(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (!argc || !JS_IsNumber(argv[0])) return JS_FALSE;
    if (JS_ToUint32(ctx,&id,argv[0])) return JS_EXCEPTION;
    return JS_NewBool(ctx,nsh_inline_span(get_rt(ctx)->userdata,id));
}

static JSValue js_parse_markdown(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t flags = 0;
    if (argc < 1 || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx, "expected Markdown string");
    if (argc > 1 && JS_ToUint32(ctx, &flags, argv[1])) return JS_EXCEPTION;
    size_t n;
    const char *s = JS_ToCStringLen(ctx, &n, argv[0]);
    if (!s) return JS_EXCEPTION;
    const char *ext = NULL;
    size_t ext_len = 0;
    if (argc > 2 && JS_IsString(argv[2])) {
        ext = JS_ToCStringLen(ctx,&ext_len,argv[2]);
        if (!ext) { JS_FreeCString(ctx,s); return JS_EXCEPTION; }
    }
    MdBuilder b = { .ctx = ctx };
    JSValue doc = b.nodes[0] = JS_NewObject(ctx);
    bool ok = !JS_IsException(doc) && nsh_markdown(get_rt(ctx)->userdata, &b, s, n, flags, ext, ext_len);
    if (ext) JS_FreeCString(ctx,ext);
    JS_FreeCString(ctx, s);
    if (ok) return doc;
    JS_FreeValue(ctx, doc);
    return JS_HasException(ctx) ? JS_EXCEPTION :
        JS_ThrowRangeError(ctx,"Cannot parse %s or nesting limit exceeded", flags & 128 ? "HTML" : "Markdown");
}

#include "../core/text_run.h"
extern bool nsh_rich_text(void *, uint32_t, const char *, size_t, const NshTextRun *, size_t);

// Flat tuples avoid stringifying an entire block on every streaming update.
static JSValue js_rich_text(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    int64_t len;
    // Older archives embed the seven-field TextView formatter.
    uint32_t stride = 7;
    if (argc == 4 && JS_ToUint32(ctx, &stride, argv[3])) return JS_EXCEPTION;
    if ((argc != 3 && argc != 4) || (stride != 7 && stride != 8) || !JS_IsArray(argv[2]))
        return JS_ThrowTypeError(ctx, "expected text runs");
    if (JS_ToUint32(ctx, &id, argv[0]) || JS_GetLength(ctx, argv[2], &len)) return JS_EXCEPTION;
    size_t size;
    const char *text = JS_ToCStringLen(ctx, &size, argv[1]);
    if (!text) return JS_EXCEPTION;
    if (len <= 0 || len % stride || len > UINT32_MAX || len / stride > size + 1) {
        JS_FreeCString(ctx, text);
        return JS_ThrowRangeError(ctx, "invalid text runs");
    }
    size_t count = len / stride;
    NshTextRun local[12];
    NshTextRun *runs = count <= 12 ? local : js_malloc(ctx, count * sizeof(*runs));
    JSValue result = JS_EXCEPTION;
    if (!runs) goto done;
    for (size_t i = 0; i < count; ++i) {
        NshTextRun *r = runs + i;
        *r = (NshTextRun){0};
        for (unsigned j = 0; j < stride; ++j) {
            JSValue v = JS_GetPropertyUint32(ctx, argv[2], i * stride + j);
            if (JS_IsException(v)) goto done;
            int status = 0;
            if (j < 3) status = JS_ToUint32(ctx, j == 0 ? &r->end : j == 1 ? &r->flags : &r->link, v);
            else if (j < 5 || j == 7) {
                double num = 0;
                status = JS_ToFloat64(ctx, &num, v);
                float n = isfinite(num) && num > 0 ? fmin(2048, num) : 0;
                if (j == 3) r->size = n;
                else if (j == 4) r->line_height = n;
                else r->tracking = isfinite(num) ? fmax(-2048, fmin(2048, num)) : 0;
            } else if (parse_color(ctx, v, j == 5 ? r->color : r->background))
                r->flags |= j == 5 ? NSH_COLOR : NSH_BACKGROUND;
            JS_FreeValue(ctx, v);
            if (status || JS_HasException(ctx)) goto done;
        }
    }
    result = nsh_rich_text(get_rt(ctx)->userdata, id, text, size, runs, count)
        ? JS_UNDEFINED : JS_ThrowOutOfMemory(ctx);
done:
    if (runs && runs != local) js_free(ctx, runs);
    JS_FreeCString(ctx, text);
    return result;
}

static JSValue image_dimensions(JSContext *ctx, const double dims[2]) {
    JSValue size = JS_NewObject(ctx);
    if (JS_IsException(size)) return size;
    if (JS_DefinePropertyValueStr(ctx, size, "width", JS_NewFloat64(ctx,dims[0]), JS_PROP_C_W_E) < 0 ||
        JS_DefinePropertyValueStr(ctx, size, "height", JS_NewFloat64(ctx,dims[1]), JS_PROP_C_W_E) < 0) {
        JS_FreeValue(ctx, size);
        return JS_EXCEPTION;
    }
    return size;
}

extern bool nsh_document_size(void *, const char *, size_t, double *);
static JSValue js_document_size(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (argc < 1 || !JS_IsString(argv[0])) return JS_NULL;
    size_t len;
    const char *url = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!url) return JS_EXCEPTION;
    double dims[2];
    bool valid = nsh_document_size(get_rt(ctx)->userdata, url, len, dims);
    JS_FreeCString(ctx, url);
    if (!valid) return JS_NULL;
    return image_dimensions(ctx, dims);
}
