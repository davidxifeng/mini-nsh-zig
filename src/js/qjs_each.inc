// Match by SameValueZero, including object identity. The common append and
// replace-in-place paths never allocate a lookup table. On the first mismatch
// index the remaining suffix, chaining duplicates in original row order.
typedef struct {
    JSValue map, get, set;
    uint32_t* next;
} EachLookup;

static void free_each_lookup(JSContext* ctx, EachLookup* lookup) {
    JS_FreeValue(ctx, lookup->map);
    JS_FreeValue(ctx, lookup->get);
    JS_FreeValue(ctx, lookup->set);
    js_free(ctx, lookup->next);
}

static int each_lookup_set(JSContext* ctx, EachLookup* lookup, JSValue key, uint32_t index) {
    JSValue args[] = { key, JS_NewUint32(ctx, index) };
    JSValue result = JS_Call(ctx, lookup->set, lookup->map, 2, args);
    JS_FreeValue(ctx, args[1]);
    if (JS_IsException(result)) return -1;
    JS_FreeValue(ctx, result);
    return 0;
}

static int each_lookup_get(JSContext* ctx, EachLookup* lookup, JSValue key, uint32_t* index) {
    JSValue result = JS_Call(ctx, lookup->get, lookup->map, 1, &key);
    if (JS_IsException(result)) return -1;
    *index = UINT32_MAX;
    int status = JS_IsUndefined(result) ? 0 : JS_ToUint32(ctx, index, result);
    JS_FreeValue(ctx, result);
    return status;
}

static int each_lookup_init(JSContext* ctx, EachLookup* lookup, JSValue old, uint32_t first, uint32_t count) {
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue ctor = JS_GetPropertyStr(ctx, global, "Map");
    JS_FreeValue(ctx, global);
    if (JS_IsException(ctor)) return -1;
    lookup->map = JS_CallConstructor(ctx, ctor, 0, NULL);
    JS_FreeValue(ctx, ctor);
    if (JS_IsException(lookup->map)) return -1;
    lookup->get = JS_GetPropertyStr(ctx, lookup->map, "get");
    lookup->set = JS_GetPropertyStr(ctx, lookup->map, "set");
    lookup->next = js_malloc(ctx, sizeof(uint32_t) * count);
    if (!lookup->next) return -1;
    for (uint32_t j = count; j-- > first;) {
        JSValue entry = JS_GetPropertyUint32(ctx, old, j);
        JSValue key = JS_GetPropertyStr(ctx, entry, "key");
        JS_FreeValue(ctx, entry);
        int status = each_lookup_get(ctx, lookup, key, &lookup->next[j]);
        if (!status) status = each_lookup_set(ctx, lookup, key, j);
        JS_FreeValue(ctx, key);
        if (status) return -1;
    }
    return 0;
}

static void dispose_each_entry(JSContext* ctx, NshQjsRuntime* rt, JSValue entries, uint32_t index) {
    JSValue entry = JS_GetPropertyUint32(ctx, entries, index);
    JSValue owner = JS_GetPropertyStr(ctx, entry, "owner");
    uint32_t id = 0;
    JS_ToUint32(ctx, &id, owner);
    JS_FreeValue(ctx, owner);
    JS_FreeValue(ctx, entry);
    if (id) rt->cbs.owner_dispose(rt->userdata, id);
}

static JSValue create_each_entry(JSContext* ctx, NshQjsRuntime* rt, JSValue key, JSValue render,
                                 JSValue item, JSValue index, int accessors) {
    uint32_t owner = rt->cbs.owner_create(rt->userdata);
    uint32_t prior = rt->cbs.owner_enter(rt->userdata, owner);
    uint8_t tracking = rt->cbs.set_tracking(rt->userdata, 0);
    JSValue args[] = {item, index};
    JSValue entry = JS_NewObjectProto(ctx, JS_NULL);
    if (!JS_IsException(entry) && accessors) {
        args[0] = js_nsh_signal(ctx, JS_UNDEFINED, 1, &item);
        args[1] = js_nsh_signal(ctx, JS_UNDEFINED, 1, &index);
        JS_SetPropertyStr(ctx, entry, "item", args[0]);
        JS_SetPropertyStr(ctx, entry, "index", args[1]);
    }
    JSValue nodes = JS_HasException(ctx) ? JS_EXCEPTION : JS_Call(ctx, render, JS_UNDEFINED, 2, args);
    rt->cbs.set_tracking(rt->userdata, tracking);
    rt->cbs.owner_leave(rt->userdata, prior);
    if (JS_IsException(nodes)) {
        rt->cbs.owner_dispose(rt->userdata, owner);
        JS_FreeValue(ctx, entry);
        return JS_EXCEPTION;
    }
    JS_SetPropertyStr(ctx, entry, "key", JS_DupValue(ctx, key));
    JS_SetPropertyStr(ctx, entry, "owner", JS_NewUint32(ctx, owner));
    JS_SetPropertyStr(ctx, entry, "node", nodes);
    return entry;
}

static JSValue js_rt_each_cb(JSContext* ctx, JSValue self, int argc, JSValue* argv, int accessors, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t parent = 0, anchor = 0;
    JS_ToUint32(ctx, &parent, data[0]);
    JS_ToUint32(ctx, &anchor, data[1]);
    JSValue items = JS_Call(ctx, data[2], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(items)) return JS_EXCEPTION;
    JSValue key_fn = data[3], render = data[4], state = data[5];
    JSValue old = JS_GetPropertyStr(ctx, state, "entries");
    JSValue entries = JS_NewArray(ctx);
    EachLookup lookup = { JS_UNDEFINED, JS_UNDEFINED, JS_UNDEFINED, NULL };
    bool index_key = !accessors;
    if (JS_IsString(key_fn)) {
        const char* name = JS_ToCString(ctx, key_fn);
        index_key = name && !strcmp(name, "index");
        if (name) JS_FreeCString(ctx, name);
    }
    int64_t len = 0, old_len = 0;
    uint8_t* used = NULL;
    uint32_t* matched = NULL;
    uint32_t built = 0;
    JSValue result = JS_EXCEPTION;
    if ((JS_IsArray(items) && JS_GetLength(ctx, items, &len)) || JS_GetLength(ctx, old, &old_len)) goto done;
    if (old_len && !(used = js_mallocz(ctx, old_len))) goto done;
    if (len && !(matched = js_malloc(ctx, len * sizeof(*matched)))) goto done;
    // Keep old accessors intact until all key and render callbacks succeed.
    for (uint32_t i = 0; i < len; ++i) {
        JSValue item = JS_GetPropertyUint32(ctx, items, i);
        if (JS_IsException(item)) goto done;
        JSValue args[] = {item, JS_NewUint32(ctx, i)};
        JSValue key = JS_IsFunction(ctx, key_fn) ? JS_Call(ctx, key_fn, JS_UNDEFINED, 2, args)
                                                 : JS_DupValue(ctx, args[index_key]);
        uint32_t prev = UINT32_MAX;
        if (JS_IsException(key)) goto row_error;
        if (i < old_len && JS_IsUndefined(lookup.map)) {
            JSValue entry = JS_GetPropertyUint32(ctx, old, i);
            JSValue previous = JS_GetPropertyStr(ctx, entry, "key");
            if (JS_IsSameValueZero(ctx, key, previous)) prev = i;
            JS_FreeValue(ctx, previous);
            JS_FreeValue(ctx, entry);
            if (prev == UINT32_MAX && each_lookup_init(ctx, &lookup, old, i, (uint32_t)old_len)) goto row_error;
        }
        if (!JS_IsUndefined(lookup.map)) {
            if (each_lookup_get(ctx, &lookup, key, &prev)) goto row_error;
            if (prev != UINT32_MAX) {
                if (prev >= old_len || used[prev]) {
                    JS_ThrowTypeError(ctx, "invalid Each key map");
                    goto row_error;
                }
                if (each_lookup_set(ctx, &lookup, key, lookup.next[prev])) goto row_error;
            }
        }
        JSValue entry;
        if (prev == UINT32_MAX) {
            entry = create_each_entry(ctx, rt, key, render, item, args[1], accessors);
            if (JS_IsException(entry)) goto row_error;
        } else {
            used[prev] = 1;
            entry = JS_GetPropertyUint32(ctx, old, prev);
            if (accessors) JS_SetPropertyStr(ctx, entry, "next", JS_DupValue(ctx, item));
        }
        matched[i] = prev;
        JS_SetPropertyUint32(ctx, entries, i, entry);
        built++;
        JS_FreeValue(ctx, key);
        JS_FreeValue(ctx, item);
        JS_FreeValue(ctx, args[1]);
        continue;
    row_error:
        JS_FreeValue(ctx, key);
        JS_FreeValue(ctx, item);
        JS_FreeValue(ctx, args[1]);
        goto done;
    }
    for (uint32_t j = 0; j < old_len; j++) {
        if (!used[j]) dispose_each_entry(ctx, rt, old, j);
    }
    uint32_t min_kept = (uint32_t)old_len;
    for (uint32_t i = (uint32_t)len; i-- > 0;) {
        JSValue entry = JS_GetPropertyUint32(ctx, entries, i);
        JSValue nodes = JS_GetPropertyStr(ctx, entry, "node");
        uint32_t prev = matched[i];
        if (accessors && prev != UINT32_MAX) {
            JSValue item = JS_GetPropertyStr(ctx, entry, "item");
            JSValue next = JS_GetPropertyStr(ctx, entry, "next");
            JS_SetPropertyStr(ctx, entry, "next", JS_UNDEFINED);
            js_signal_set(ctx, item, 1, &next);
            JS_FreeValue(ctx, item);
            JS_FreeValue(ctx, next);
            if (prev != i) {
                JSValue index = JS_GetPropertyStr(ctx, entry, "index");
                JSValue value = JS_NewUint32(ctx, i);
                js_signal_set(ctx, index, 1, &value);
                JS_FreeValue(ctx, value);
                JS_FreeValue(ctx, index);
            }
        }
        if (prev == UINT32_MAX || prev > min_kept) rt_insert_one(ctx, rt, parent, nodes, anchor, 1);
        else min_kept = prev;
        uint32_t first = rt_first_node_id(ctx, nodes);
        if (first > 0) anchor = first;
        JS_FreeValue(ctx, nodes);
        JS_FreeValue(ctx, entry);
    }
    JS_SetPropertyStr(ctx, state, "entries", JS_DupValue(ctx, entries));
    result = JS_UNDEFINED;
done:
    if (JS_IsException(result)) {
        JSValue error = JS_GetException(ctx);
        for (uint32_t i = 0; i < built; ++i) {
            if (matched[i] == UINT32_MAX) dispose_each_entry(ctx, rt, entries, i);
            else if (accessors) {
                JSValue entry = JS_GetPropertyUint32(ctx, entries, i);
                JS_SetPropertyStr(ctx, entry, "next", JS_UNDEFINED);
                JS_FreeValue(ctx, entry);
            }
        }
        JS_Throw(ctx, error);
    }
    js_free(ctx, matched);
    js_free(ctx, used);
    free_each_lookup(ctx, &lookup);
    JS_FreeValue(ctx, entries);
    JS_FreeValue(ctx, old);
    JS_FreeValue(ctx, items);
    return result;
}

static JSValue js_rt_each(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t parent = 0;
    if (argc < 4 || JS_ToUint32(ctx, &parent, argv[0])) return JS_EXCEPTION;

    uint32_t anchor = rt->cbs.create_node(rt->userdata, 0);
    NshJsStyle anchor_st;
    memset(&anchor_st, 0, sizeof(anchor_st));
    anchor_st.has_display = 1;
    anchor_st.display = 2; /* display: none */
    rt->cbs.set_style(rt->userdata, anchor, &anchor_st);
    rt->cbs.insert_node(rt->userdata, parent, anchor, 0, 0);

    JSValue state_obj = JS_NewObject(ctx);
    JS_SetPropertyStr(ctx, state_obj, "entries", JS_NewArray(ctx));

    JSValue data[6] = {
        JS_NewUint32(ctx, parent),
        JS_NewUint32(ctx, anchor),
        argv[1],
        argv[2],
        argv[3],
        state_obj,
    };
    JSValue cb = JS_NewCFunctionData(ctx, js_rt_each_cb, 0, argc > 4 && JS_ToBool(ctx, argv[4]), 6, data);
    JS_FreeValue(ctx, data[0]);
    JS_FreeValue(ctx, data[1]);
    JS_FreeValue(ctx, state_obj);

    JSValue res = js_nsh_effect(ctx, JS_UNDEFINED, 1, &cb);
    JS_FreeValue(ctx, cb);
    return res;
}
