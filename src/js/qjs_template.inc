/* Internal nsh:rt ABI. Flat preorder pairs [childCount | text | null, props].
 * Decode plain literals into temporary storage. The resulting Zig template
 * owns all of its data and may outlive the VM while a commit is pending. */
enum { T_STYLE = 1, T_CLASS, T_TEST_ID, T_DISABLED };
typedef struct {
    uint32_t count;
    TemplateNode nodes[];
} HostTemplate;

typedef struct {
    void* tree;
    void (*release)(void*);
} TemplateHandle;

static void template_finalizer(JSRuntime* rt, JSValue obj) {
    TemplateHandle* handle = JS_GetOpaque(obj, JS_GetClassID(obj));
    if (handle) {
        handle->release(handle->tree);
        js_free_rt(rt, handle);
    }
}

static void free_scratch(JSRuntime* rt, HostTemplate* t) {
    for (uint32_t i = 0; i < t->count; i++) {
        TemplateNode* n = &t->nodes[i];
        if (n->text.ptr) JS_FreeCStringRT(rt, n->text.ptr);
        if (n->classes.ptr) JS_FreeCStringRT(rt, n->classes.ptr);
        if (n->test_id.ptr) JS_FreeCStringRT(rt, n->test_id.ptr);
        if (n->style) {
            if (n->style->grid) nsh_grid_release(n->style->grid);
            js_free_rt(rt,n->style->shadows);
            js_free_rt(rt,n->style->filters);
            js_free_rt(rt,n->style->gradients);
        }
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
        JSValue value = JS_GetPropertyUint32(ctx, props, i + 1);
        bool ok = false;
        switch (kind) {
        case T_STYLE:
            if (JS_IsObject(value)) {
                JSValue obj = style_object(ctx,value);
                if (!JS_IsException(obj)) {
                    n->style = js_malloc(ctx, sizeof(*n->style));
                    if (n->style) {
                        parse_style_obj(ctx,obj,n->style);
                        ok = !JS_HasException(ctx);
                    }
                    JS_FreeValue(ctx,obj);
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
    uint32_t remaining[65] = {1}, parents[65] = {UINT32_MAX};
    unsigned depth = 0;
    for (uint32_t i = 0; i < t->count; i++) {
        while (depth && !remaining[depth]) depth--;
        if (!remaining[depth]) return false;
        remaining[depth]--;
        TemplateNode* n = &t->nodes[i];
        n->parent = parents[depth];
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
            parents[depth] = i;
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
    if (!decode_template(ctx, argv[0], t)) {
        free_scratch(JS_GetRuntime(ctx), t);
        JS_FreeValue(ctx, obj);
        if (JS_HasException(ctx)) return JS_EXCEPTION;
        return JS_ThrowTypeError(ctx, "Invalid template descriptor");
    }
    NshQjsRuntime* rt = get_rt(ctx);
    TemplateHandle* handle = js_malloc(ctx, sizeof(*handle));
    if (handle) {
        handle->release = rt->cbs.release_template;
        handle->tree = rt->cbs.prepare_template(rt->userdata, t->nodes, t->count);
    }
    free_scratch(rt->js_rt, t);
    if (!handle || !handle->tree) {
        js_free(ctx, handle);
        JS_FreeValue(ctx, obj);
        return JS_ThrowOutOfMemory(ctx);
    }
    JS_SetOpaque(obj, handle);
    return obj;
}

static JSValue js_rt_clone(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    TemplateHandle* handle = argc ? JS_GetOpaque(argv[0], rt->template_class_id) : NULL;
    if (!handle) return JS_ThrowTypeError(ctx, "clone expects a host template");
    uint32_t id = rt->cbs.create_template(rt->userdata, handle->tree);
    if (!id) return JS_ThrowInternalError(ctx, "cannot reserve template nodes");
    return JS_NewUint32(ctx, id);
}
