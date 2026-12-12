/* Internal nsh:rt ABI. Flat preorder pairs [childCount | text | null, props].
 * The compiler supplies plain literals. Decode once into VM-owned memory so
 * cloning invokes the usual host callbacks without JS property reads. */
enum { T_STYLE = 1, T_CLASS, T_TEST_ID, T_DISABLED };
typedef struct {
    const char* ptr;
    size_t len;
} TemplateString;

typedef struct {
    uint32_t children;
    uint8_t text_node, disabled;
    uint8_t order[4];
    TemplateString text, classes, test_id;
    NshJsStyle* style;
} TemplateNode;

typedef struct {
    uint32_t count;
    TemplateNode nodes[];
} HostTemplate;

static void template_finalizer(JSRuntime* rt, JSValue obj) {
    HostTemplate* t = JS_GetOpaque(obj, JS_GetClassID(obj));
    if (!t) return;
    for (uint32_t i = 0; i < t->count; i++) {
        TemplateNode* n = &t->nodes[i];
        if (n->text.ptr) JS_FreeCStringRT(rt, n->text.ptr);
        if (n->classes.ptr) JS_FreeCStringRT(rt, n->classes.ptr);
        if (n->test_id.ptr) JS_FreeCStringRT(rt, n->test_id.ptr);
        js_free_rt(rt, n->style);
    }
    js_free_rt(rt, t);
}

static bool template_string(JSContext* ctx, TemplateString* s, JSValue v) {
    if (!JS_IsString(v)) return false;
    s->ptr = JS_ToCStringLen(ctx, &s->len, v);
    return s->ptr != NULL;
}

static bool template_props(JSContext* ctx, TemplateNode* n, JSValue props) {
    if (JS_IsNull(props)) return true;
    int64_t len;
    if (!JS_IsArray(props) || JS_GetLength(ctx, props, &len) < 0 ||
        len < 0 || len > 8 || len % 2) return false;
    unsigned seen = 0;
    for (uint32_t i = 0; i < len; i += 2) {
        JSValue key = JS_GetPropertyUint32(ctx, props, i);
        int kind = JS_VALUE_GET_TAG(key) == JS_TAG_INT ? JS_VALUE_GET_INT(key) : 0;
        JS_FreeValue(ctx, key);
        if (kind < T_STYLE || kind > T_DISABLED || (seen & (1u << kind))) return false;
        seen |= 1u << kind;
        n->order[i / 2] = (uint8_t)kind;
        JSValue value = JS_GetPropertyUint32(ctx, props, i + 1);
        bool ok = false;
        switch (kind) {
        case T_STYLE:
            if (JS_IsObject(value)) {
                n->style = js_malloc(ctx, sizeof(*n->style));
                if (n->style) {
                    parse_style_obj(ctx, value, n->style);
                    ok = !JS_HasException(ctx);
                }
            }
            break;
        case T_CLASS: ok = template_string(ctx, &n->classes, value); break;
        case T_TEST_ID: ok = template_string(ctx, &n->test_id, value); break;
        case T_DISABLED:
            ok = JS_IsBool(value);
            if (ok) n->disabled = JS_ToBool(ctx, value);
            break;
        }
        JS_FreeValue(ctx, value);
        if (!ok) return false;
    }
    return true;
}

static bool decode_template(JSContext* ctx, JSValue desc, HostTemplate* t) {
    uint32_t remaining[65] = {1};
    unsigned depth = 0;
    for (uint32_t i = 0; i < t->count; i++) {
        while (depth && !remaining[depth]) depth--;
        if (!remaining[depth]) return false;
        remaining[depth]--;
        TemplateNode* n = &t->nodes[i];
        JSValue head = JS_GetPropertyUint32(ctx, desc, 2 * i);
        bool ok;
        if (JS_VALUE_GET_TAG(head) == JS_TAG_INT) {
            n->children = (uint32_t)JS_VALUE_GET_INT(head);
            ok = n->children < t->count - i;
        } else {
            n->text_node = 1;
            ok = JS_IsNull(head) || template_string(ctx, &n->text, head);
        }
        JS_FreeValue(ctx, head);
        if (!ok) return false;
        JSValue props = JS_GetPropertyUint32(ctx, desc, 2 * i + 1);
        ok = template_props(ctx, n, props);
        JS_FreeValue(ctx, props);
        if (!ok) return false;
        if (n->children) {
            if (depth == 64) return false;
            remaining[++depth] = n->children;
        }
    }
    while (depth && !remaining[depth]) depth--;
    return !remaining[depth];
}

static JSValue js_rt_template(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    int64_t len;
    if (!argc || !JS_IsArray(argv[0]) || JS_GetLength(ctx, argv[0], &len) < 0 ||
        len <= 0 || len > UINT32_MAX || len % 2)
        return JS_ThrowTypeError(ctx, "Invalid template size");
    JSValue obj = JS_NewObjectClass(ctx, get_rt(ctx)->template_class_id);
    if (JS_IsException(obj)) return obj;
    HostTemplate* t = js_mallocz(ctx, sizeof(*t) + (size_t)(len / 2) * sizeof(TemplateNode));
    if (!t) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    t->count = (uint32_t)(len / 2);
    JS_SetOpaque(obj, t);
    if (!decode_template(ctx, argv[0], t)) {
        JS_FreeValue(ctx, obj);
        if (JS_HasException(ctx)) return JS_EXCEPTION;
        return JS_ThrowTypeError(ctx, "Invalid template descriptor");
    }
    return obj;
}

// The bounded depth and exact subtree sizes were validated at definition time.
// Insert a child after its descendants, matching ordinary JSX operation order.
static uint32_t clone_template_node(NshQjsRuntime* rt, const TemplateNode** cursor) {
    const TemplateNode* n = (*cursor)++;
    void* u = rt->userdata;
    uint32_t id = rt->cbs.create_node(u, n->text_node);
    for (unsigned j = 0; j < 4 && n->order[j]; j++) {
        switch (n->order[j]) {
        case T_STYLE: rt->cbs.set_style(u, id, n->style); break;
        case T_CLASS: rt->cbs.set_class(u, id, n->classes.ptr, n->classes.len); break;
        case T_TEST_ID:
            if (rt->cbs.set_test_id) rt->cbs.set_test_id(u, id, n->test_id.ptr, n->test_id.len);
            break;
        case T_DISABLED: rt->cbs.set_disabled(u, id, n->disabled); break;
        }
    }
    if (n->text.ptr) rt->cbs.set_text(u, id, n->text.ptr, n->text.len);
    for (uint32_t j = 0; j < n->children; j++) {
        uint32_t child = clone_template_node(rt, cursor);
        rt->cbs.insert_node(u, id, child, 0, 0);
    }
    return id;
}

static JSValue js_rt_clone(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    HostTemplate* t = argc ? JS_GetOpaque(argv[0], rt->template_class_id) : NULL;
    if (!t) return JS_ThrowTypeError(ctx, "clone expects a host template");
    const TemplateNode* cursor = t->nodes;
    return JS_NewUint32(ctx, clone_template_node(rt, &cursor));
}
