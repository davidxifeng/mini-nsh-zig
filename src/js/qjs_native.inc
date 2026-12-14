// The CLI registers trusted libraries before starting any engine. Descriptors
// are immutable and shared. Prototypes, JS references and instances are local
// to a single VM and never survive its teardown.
_Static_assert(sizeof(JSValue) == 16, "the native bridge requires 64-bit QuickJS");
typedef struct {
    MiniSet *set;
    const MiniExport *desc;
    JSValue proto;
    void *adapter;
    size_t created, dropped, peak;
} MiniType;
typedef struct MiniRef MiniRef;
struct MiniSet {
    JSContext *ctx;
    const MiniPlugin *plugin;
    MiniSet *next;
    JSValue values;
    void *context;
    MiniRef *refs;
    MiniType types[];
};
typedef struct {
    const MiniPlugin *plugin;
    void *instance;
} MiniObject;

// Keep the ordinary wrapper and its GC callbacks unchanged. Traced classes
// also retain the VM-local descriptor until JS_FreeRuntime has finalized them.
typedef struct {
    MiniObject object;
    MiniType *type;
} TracedObject;

void qjs_rt_trace_native(NshQjsRuntime *rt) {
    rt->trace_native = true;
}

static const MiniPlugin **plugins;
static size_t plugin_count;

static const MiniPlugin *native_lookup(const char *name) {
    for (size_t i = 0; i < plugin_count; i++)
        if (!strcmp(plugins[i]->specifier, name)) return plugins[i];
    return NULL;
}

const char *qjs_register_plugin(MiniLoad load) {
    const MiniPlugin *p = load();
    if (!p || (p->abi < 1 || p->abi > 7) || !p->specifier || !*p->specifier || !p->invoke || !p->drop_instance ||
        (p->abi >= 2 && (!p->open_context || !p->close_context)) ||
        (p->abi >= 3 && !p->trace_instance) || (p->abi >= 4 && !p->read_root) ||
        !p->exports || p->count > 65535) return "invalid native ABI";
    if (native_lookup(p->specifier) || !strcmp(p->specifier, "nsh") || !strncmp(p->specifier, "nsh:", 4) ||
        !strcmp(p->specifier, "nsh/base") || !strcmp(p->specifier, "nsh/desktop") || *p->specifier == '.')
        return "duplicate or reserved module";
    for (size_t i = 0; i < p->count; ++i) {
        const MiniExport *e = &p->exports[i];
        if (!e->name || e->kind > 3 || e->count > 65535 || (e->count && !e->members))
            return "invalid export";
        for (size_t j = 0; j < e->count; ++j) {
            const MiniMember *m = &e->members[j];
            if (m->mode > (p->abi >= 5 ? 3 : 1)) return "invalid native call mode";
            if (m->mode && (!p->poll || !p->drop_task)) return "missing async task support";
            if (!m->name || m->kind > 6 || m->arity > 255) return "invalid member";
        }
    }
    const MiniPlugin **next = realloc(plugins, (plugin_count + 1) * sizeof(*next));
    if (!next) return "registration allocation failed";
    plugins = next;
    plugins[plugin_count++] = p;
    return NULL;
}

// Plugin descriptors live until process exit. The CLI can generate types
// without opening a VM or invoking application code.
const char *qjs_plugin_declarations(size_t index, const char **specifier) {
    if (index >= plugin_count) return NULL;
    const MiniPlugin *p = plugins[index];
    *specifier = p->specifier;
    return p->declarations ? p->declarations : "";
}

static uint32_t native_kind(JSContext *ctx, JSValue v) {
    if (JS_IsUndefined(v)) return 0;
    if (JS_IsNull(v)) return 1;
    if (JS_IsBool(v)) return 2;
    if (JS_IsNumber(v)) return 3;
    if (JS_IsString(v)) return 4;
    if (JS_IsArray(v)) return 5;
    if (JS_IsFunction(ctx, v)) return 6;
    if (JS_IsObject(v)) return 7;
    return JS_IsException(v) ? 9 : 8;
}

static double native_number(JSContext *ctx, JSValue v) {
    double n;
    if (!JS_IsNumber(v) && !JS_IsBool(v) && !JS_IsDate(v)) return NAN;
    return JS_ToFloat64(ctx, &n, v) ? NAN : n;
}

static const char *native_string(JSContext *ctx, size_t *len, JSValue v) {
    return JS_ToCStringLen(ctx, len, v);
}

static const uint8_t *native_bytes(JSContext *ctx, size_t *len, JSValue v) {
    if (JS_GetTypedArrayType(v) != JS_TYPED_ARRAY_UINT8) return NULL;
    return JS_GetUint8Array(ctx, len, v);
}

static int64_t native_len(JSContext *ctx, JSValue v) {
    if (!JS_IsArray(v)) return -1;
    int64_t n;
    return JS_GetLength(ctx, v, &n) ? -2 : n;
}

static JSValue native_field(JSContext *ctx, JSValue obj, const char *key, size_t len) {
    JSAtom atom = JS_NewAtomLen(ctx, key, len);
    if (atom == JS_ATOM_NULL) return JS_EXCEPTION;
    JSValue result = JS_GetProperty(ctx, obj, atom);
    JS_FreeAtom(ctx, atom);
    return result;
}

static JSValue native_keys(JSContext *ctx, JSValue obj) {
    JSPropertyEnum *names;
    uint32_t count;
    if (!JS_IsObject(obj)) return JS_NewArray(ctx);
    if (JS_GetOwnPropertyNames(ctx, &names, &count, obj, JS_GPN_STRING_MASK | JS_GPN_ENUM_ONLY) < 0)
        return JS_EXCEPTION;
    JSValue out = JS_NewArray(ctx);
    for (uint32_t i = 0; !JS_IsException(out) && i < count; i++) {
        JSValue key = JS_AtomToValue(ctx, names[i].atom);
        if (JS_IsException(key) || JS_SetPropertyUint32(ctx, out, i, key) < 0) {
            JS_FreeValue(ctx, out);
            out = JS_EXCEPTION;
        }
    }
    JS_FreePropertyEnum(ctx, names, count);
    return out;
}

static JSValue native_stringify(JSContext *ctx, JSValue obj) {
    return JS_JSONStringify(ctx, obj, JS_UNDEFINED, JS_UNDEFINED);
}

static JSValue native_make(JSContext *ctx, uint32_t kind, double n, const void *ptr, size_t len) {
    switch (kind) {
        case 0: return JS_UNDEFINED;
        case 1: return JS_NULL;
        case 2: return JS_NewBool(ctx, n != 0);
        case 3: return JS_NewFloat64(ctx, n);
        case 4: return JS_NewStringLen(ctx, ptr, len);
        case 5: {
            JSValue out = JS_NewArray(ctx);
            const JSValue *values = ptr;
            for (size_t i = 0; i < len; ++i) {
                if (JS_IsException(out)) JS_FreeValue(ctx, values[i]);
                else if (JS_SetPropertyUint32(ctx, out, i, values[i]) < 0) {
                    JS_FreeValue(ctx, out);
                    out = JS_EXCEPTION;
                }
            }
            return out;
        }
        case 7: return JS_NewObject(ctx);
        case 10: return JS_NewUint8ArrayCopy(ctx, ptr, len);
        case 11: return JS_NewDate(ctx, n);
        case 12: {
            char *str = js_strndup(ctx, ptr, len);
            if (!str) return JS_EXCEPTION;
            JSValue result = JS_ParseJSON(ctx, str, len, "<native>");
            js_free(ctx, str);
            return result;
        }
        default: return JS_ThrowTypeError(ctx, "invalid native value");
    }
}

static int native_set(JSContext *ctx, JSValue obj, const char *key, size_t len, JSValue value) {
    JSAtom atom = JS_NewAtomLen(ctx, key, len);
    if (atom == JS_ATOM_NULL) { JS_FreeValue(ctx, value); return -1; }
    int rc = JS_DefinePropertyValue(ctx, obj, atom, value, JS_PROP_C_W_E | JS_PROP_THROW);
    JS_FreeAtom(ctx, atom);
    return rc;
}

static void native_visit(void *ref, void *state);

typedef struct {
    JSRuntime *runtime;
    JS_MarkFunc *mark;
} MiniTrace;

static void native_mark(JSRuntime *vm, JSValue value, JS_MarkFunc *mark) {
    MiniObject *object = JS_GetOpaque(value, JS_GetClassID(value));
    if (object && object->plugin->abi >= 3) {
        MiniTrace trace = {vm, mark};
        object->plugin->trace_instance(object->instance, native_visit, &trace);
    }
}

static void native_finalizer(JSRuntime *vm, JSValue value) {
    MiniObject *object = JS_GetOpaque(value, JS_GetClassID(value));
    if (object) {
        if (object->plugin->abi >= 3)
            object->plugin->trace_instance(object->instance, native_visit, NULL);
        object->plugin->drop_instance(object->instance);
        js_free_rt(vm, object);
    }
}

static void native_traced_finalizer(JSRuntime *vm, JSValue value) {
    TracedObject *handle = JS_GetOpaque(value, JS_GetClassID(value));
    if (!handle) return;
    MiniType *type = handle->type;
    native_finalizer(vm, value);
    type->dropped++;
}

static void *native_instance(MiniSet *set, JSValue value) {
    MiniObject *object = JS_GetOpaque(value, get_rt(set->ctx)->native_class_id);
    return object && object->plugin == set->plugin ? object->instance : NULL;
}

static JSValue native_wrap(MiniSet *set, const char *name, size_t len, void *instance) {
    JSContext *ctx = set->ctx;
    for (size_t i = 0; i < set->plugin->count; ++i) {
        MiniType *type = &set->types[i];
        if (type->desc->kind != 1 || strlen(type->desc->name) != len || memcmp(type->desc->name, name, len)) continue;
        JSValue obj = JS_NewObjectProtoClass(ctx, type->proto, get_rt(ctx)->native_class_id);
        if (JS_IsException(obj)) break;
        bool trace = get_rt(ctx)->trace_native;
        MiniObject *handle = js_malloc(ctx, trace ? sizeof(TracedObject) : sizeof(*handle));
        if (!handle) { JS_FreeValue(ctx, obj); break; }
        *handle = (MiniObject){set->plugin, instance};
        if (trace) {
            ((TracedObject *)handle)->type = type;
            size_t live = ++type->created - type->dropped;
            if (live > type->peak) type->peak = live;
        }
        JS_SetOpaque(obj, handle);
        return obj;
    }
    set->plugin->drop_instance(instance);
    return JS_HasException(ctx) ? JS_EXCEPTION : JS_ThrowTypeError(ctx, "unregistered native class");
}

static JSValue native_fail(JSContext *ctx, uint32_t kind, const char *s, size_t len) {
    if (JS_HasException(ctx)) return JS_EXCEPTION;
    int n = (int)(len > 4096 ? 4096 : len);
    if (kind == 1) return JS_ThrowTypeError(ctx, "%.*s", n, s);
    if (kind == 2) return JS_ThrowRangeError(ctx, "%.*s", n, s);
    return JS_ThrowPlainError(ctx, "%.*s", n, s);
}

static const MiniApi native_api;
static int native_background(MiniSet*, void*);
#include "qjs_callbacks.inc"

extern bool nsh_native_main_task(void *, void *, void (*)(void *, bool));
extern bool nsh_native_action(void *, uint32_t, const uint8_t *, size_t, const uint8_t *, size_t);
static bool native_main_task(JSContext *ctx, void *task, void (*finish)(void *, bool)) {
    // The VM owns cancellation, including after a batch has been published.
    return finish && nsh_native_main_task(get_rt(ctx)->userdata, task, finish);
}
static bool native_action(JSContext *ctx, uint32_t op, const uint8_t *data, size_t size,
                          const uint8_t *extra, size_t extra_size) {
    return nsh_native_action(get_rt(ctx)->userdata, op, data, size, extra, extra_size);
}

extern bool nsh_native_request(void *, uint32_t, const uint8_t *, size_t, const uint8_t *, size_t,
                               void *, uint32_t, MiniAnswer);
static bool native_request(MiniSet *set, uint32_t op, const uint8_t *data, size_t size,
                           const uint8_t *extra, size_t extra_size, uint32_t token, MiniAnswer answer) {
    return set->context && answer && nsh_native_request(get_rt(set->ctx)->userdata, op, data, size,
                                                       extra, extra_size, set->context, token, answer);
}

extern uint8_t nsh_native_scheme(void *, bool *);
static void native_environment(JSContext *ctx, uint32_t changes, MiniEnvironment *env) {
    NshQjsRuntime *rt = get_rt(ctx);
    if ((changes & 1) && env->appearance <= 2)
        rt->cbs.scheme(rt->userdata, env->appearance);
    if (changes & 2) {
        env->locale[sizeof(env->locale)-1] = 0;
        update_locale(rt,env->locale,strlen(env->locale),false);
    }
    env->appearance = nsh_native_scheme(rt->userdata, &env->system_dark);
    const char *tag = current_locale(rt);
    size_t len = strlen(tag);
    if (len >= sizeof(env->locale)) len = strcspn(tag, "-");
    memset(env->locale, 0, sizeof(env->locale));
    if (len < sizeof(env->locale)) memcpy(env->locale, tag, len);
}

static const MiniApi native_api = {
    native_kind, native_number, native_string, JS_FreeCString, native_bytes,
    native_len, JS_GetPropertyUint32, native_field, native_keys, native_stringify,
    JS_FreeValue, native_make, native_set, native_instance, native_wrap, native_fail,
    native_hold, native_borrow, native_release, JS_DupValue, native_function,
    native_cleanup, native_enqueue, JS_Call, JS_GetException, native_is_promise,
    JS_PromiseThen, native_background, native_main_task, native_action, native_request, native_environment,
};

typedef struct {
    MiniSet *set;
    void *state;
    JSValue settle[2];
    bool background, op;
} NativeTask;

static int native_background(MiniSet *set, void *state) {
    NshQjsRuntime *rt = get_rt(set->ctx);
    NativeTask *task = js_mallocz(set->ctx, sizeof(*task));
    if (!task) return -1;
    *task = (NativeTask){set, state, {JS_UNDEFINED, JS_UNDEFINED}, true};
    if (rt->cbs.native_start(rt->userdata, task)) return 0;
    js_free(set->ctx, task);
    return -1;
}

bool qjs_native_background(void *ptr) {
    return ((NativeTask *)ptr)->background;
}

void qjs_native_drop(void *ptr) {
    NativeTask *t = ptr;
    JSContext *ctx = t->set->ctx;
    if (t->state) t->set->plugin->drop_task(t->state);
    JS_FreeValue(ctx, t->settle[0]);
    JS_FreeValue(ctx, t->settle[1]);
    js_free(ctx, t);
}

static void native_settle(JSContext *ctx, NativeTask *t, JSValue value) {
    bool reject = JS_IsException(value);
    if (reject) value = JS_GetException(ctx);
    JSValue result = JS_Call(ctx, t->settle[reject], JS_UNDEFINED, 1, &value);
    JS_FreeValue(ctx, value);
    if (JS_IsException(result)) report_callback_error(ctx, "native");
    JS_FreeValue(ctx, result);
}

bool qjs_native_poll(void *ptr, uint64_t id) {
    NativeTask *t = ptr;
    JSContext *ctx = t->set->ctx;
    NshQjsRuntime *rt = get_rt(ctx);
    MiniCall call = {&native_api, ctx, t->set, JS_UNDEFINED, NULL, 0, t->set->context};
    JSValue value = JS_UNDEFINED;
    bool done = t->set->plugin->poll(&call, t->state, rt->cbs.native_wake, rt->userdata, id, &value);
    if (done && !t->background) native_settle(ctx, t, value);
    else if (JS_IsException(value)) report_callback_error(ctx, "native task");
    else JS_FreeValue(ctx, value);
    // A task can post callbacks and go back to sleep without ever settling.
    if (!t->op && (done || JS_IsJobPending(rt->js_rt))) qjs_rt_drain_jobs(rt);
    return done;
}

// Embedders may claim a synchronous namespace in one VM before loading
// user code. Nothing is changed in the shared library or other runtimes.
extern const char *nsh_adapter_invoke(void *, const char *, const char *, size_t, void *);
static JSValue native_adapt(JSContext *ctx, MiniType *type, const char *name, int argc, JSValue *argv) {
    HostResult result = {ctx, JS_UNDEFINED};
    // Polling isOpen and takeRequests normally needs no argument conversion.
    if (argc == 0) {
        const char *error = nsh_adapter_invoke(type->adapter, name, "[]", 2, &result);
        if (error) return JS_ThrowInternalError(ctx, "%s.%s: %s", type->desc->name, name, error);
        return result.value;
    }
    JSValue args = JS_NewArray(ctx);
    if (JS_IsException(args)) return args;
    for (int i = 0; i < argc; i++) {
        if (JS_SetPropertyUint32(ctx, args, i, JS_DupValue(ctx, argv[i])) < 0) {
            JS_FreeValue(ctx, args);
            return JS_EXCEPTION;
        }
    }
    JSValue json = JS_JSONStringify(ctx, args, JS_UNDEFINED, JS_UNDEFINED);
    JS_FreeValue(ctx, args);
    if (JS_IsException(json)) return json;
    size_t len;
    const char *bytes = JS_ToCStringLen(ctx, &len, json);
    JS_FreeValue(ctx, json);
    if (!bytes) return JS_EXCEPTION;
    const char *error = nsh_adapter_invoke(type->adapter, name, bytes, len, &result);
    JS_FreeCString(ctx, bytes);
    if (error) return JS_ThrowInternalError(ctx, "%s.%s: %s", type->desc->name, name, error);
    return result.value;
}

extern bool nsh_native_op(void *, void *);
static JSValue native_invoke(JSContext *ctx, JSValue self, int argc, JSValue *argv, int index, void *opaque) {
    MiniType *type = opaque;
    if (index < 0) return JS_ThrowTypeError(ctx, "%s has no public constructor", type->desc->name);
    const MiniMember *member = &type->desc->members[index];
    if (type->adapter) return native_adapt(ctx, type, member->name, argc, argv);
    const MiniPlugin *plugin = type->set->plugin;
    MiniCall call = {&native_api, ctx, type->set, self, argv, (size_t)argc, type->set->context};
    if (!member->mode) {
        void *unused = NULL;
        return plugin->invoke(&call, member->data, &unused);
    }

    NativeTask *task = js_mallocz(ctx, sizeof(*task));
    if (!task) return JS_EXCEPTION;
    task->set = type->set;
    task->op = member->mode >= 2;
    task->background = member->mode == 2;
    task->settle[0] = task->settle[1] = JS_UNDEFINED;
    JSValue promise = task->background ? JS_UNDEFINED : JS_NewPromiseCapability(ctx, task->settle);
    if (JS_IsException(promise)) { js_free(ctx, task); return promise; }
    JSValue value = plugin->invoke(&call, member->data, &task->state);
    if (task->state && !JS_IsException(value)) {
        JS_FreeValue(ctx, value);
        NshQjsRuntime *rt = get_rt(ctx);
        if (task->op ? nsh_native_op(rt->userdata, task) : rt->cbs.native_start(rt->userdata, task))
            return promise;
        value = JS_ThrowInternalError(ctx, "failed to schedule native task");
    }
    // A void module op throws a conversion failure synchronously.
    if (task->background) {
        qjs_native_drop(task);
        return value;
    }
    // Argument conversion errors obey the same promise contract.
    native_settle(ctx, task, value);
    qjs_native_drop(task);
    return promise;
}

static JSValue native_build_type(JSContext *ctx, MiniType *type) {
    const MiniExport *desc = type->desc;
    JSValue out;
    if (desc->kind == 1) {
        int ctor = -1;
        for (size_t i = 0; i < desc->count; i++)
            if (desc->members[i].kind == 4) ctor = (int)i;
        out = JS_NewCClosure(ctx, native_invoke, desc->name, NULL, ctor < 0 ? 0 : desc->members[ctor].arity, ctor, type);
        if (JS_IsException(out)) return out;
        JS_SetConstructorBit(ctx, out, true);
        if (JS_SetConstructor(ctx, out, type->proto) < 0) goto error;
    } else out = JS_NewObject(ctx);
    if (JS_IsException(out)) return out;
    for (size_t i = 0; i < desc->count; i++) {
        const MiniMember *m = &desc->members[i];
        if (m->kind == 4) continue;
        JSValue target = m->kind == 0 || m->kind == 2 || m->kind == 3 ? type->proto : out;
        JSValue value = m->kind == 6 ? native_invoke(ctx, out, 0, NULL, i, type)
            : JS_NewCClosure(ctx, native_invoke, m->name, NULL, m->arity, i, type);
        if (JS_IsException(value)) goto error;
        if (m->kind == 0 && !strcmp(m->name, "dispose")) {
            JSValue global = JS_GetGlobalObject(ctx);
            JSValue symbol = JS_GetPropertyStr(ctx, global, "Symbol");
            JS_FreeValue(ctx, global);
            JSValue key = JS_IsException(symbol) ? JS_EXCEPTION : JS_GetPropertyStr(ctx, symbol, "dispose");
            JS_FreeValue(ctx, symbol);
            JSAtom atom = JS_IsSymbol(key) ? JS_ValueToAtom(ctx, key) : JS_ATOM_NULL;
            JS_FreeValue(ctx, key);
            if (!atom || JS_DefinePropertyValue(ctx, target, atom, JS_DupValue(ctx, value), JS_PROP_CONFIGURABLE) < 0) {
                JS_FreeAtom(ctx, atom);
                JS_FreeValue(ctx, value);
                if (!JS_HasException(ctx)) JS_ThrowTypeError(ctx, "missing Symbol.dispose");
                goto error;
            }
            JS_FreeAtom(ctx, atom);
        }
        int status;
        if (m->kind == 2 || m->kind == 3 || m->kind == 5) {
            JSAtom key = JS_NewAtom(ctx, m->name);
            if (!key) { JS_FreeValue(ctx, value); goto error; }
            int flags = JS_PROP_CONFIGURABLE | JS_PROP_ENUMERABLE | (m->kind == 3 ? JS_PROP_HAS_SET : JS_PROP_HAS_GET);
            status = JS_DefineProperty(ctx, target, key, JS_UNDEFINED,
                m->kind == 3 ? JS_UNDEFINED : value, m->kind == 3 ? value : JS_UNDEFINED, flags);
            JS_FreeAtom(ctx, key);
            JS_FreeValue(ctx, value);
        } else status = JS_DefinePropertyValueStr(ctx, target, m->name, value, JS_PROP_C_W_E);
        if (status < 0) goto error;
    }
    return out;
error:
    JS_FreeValue(ctx, out);
    return JS_EXCEPTION;
}

static JSValue native_values(JSContext *ctx, const MiniPlugin *p);

bool qjs_native_bind(NshQjsRuntime *rt, const char *module, const char *name, void *adapter) {
    const MiniPlugin *plugin = native_lookup(module);
    if (!plugin) return false;
    size_t index = 0;
    while (index < plugin->count && strcmp(plugin->exports[index].name, name)) ++index;
    if (index == plugin->count) return false;
    const MiniExport *e = &plugin->exports[index];
    if (e->kind != 0 || !e->count) return false;
    for (size_t i = 0; i < e->count; ++i)
        if (e->members[i].mode || e->members[i].kind != 1) return false;
    JSValue values = native_values(rt->ctx, plugin);
    if (JS_IsException(values)) {
        JS_FreeValue(rt->ctx, JS_GetException(rt->ctx));
        return false;
    }
    JS_FreeValue(rt->ctx, values);
    for (MiniSet *s = rt->native_sets; s; s = s->next) {
        if (s->plugin != plugin) continue;
        if (s->types[index].adapter) return false;
        s->types[index].adapter = adapter;
        return true;
    }
    return false;
}

extern bool nsh_native_read_roots(void*, void*, MiniReadRoot);
static JSValue native_values(JSContext *ctx, const MiniPlugin *p) {
    NshQjsRuntime *rt = get_rt(ctx);
    for (MiniSet *s = rt->native_sets; s; s = s->next)
        if (p == s->plugin) return JS_DupValue(ctx, s->values);
    if (!rt->native_class_id) {
        JS_NewClassID(rt->js_rt, &rt->native_class_id);
        JSClassDef def = {.class_name = "NativeInstance", .finalizer = native_finalizer, .gc_mark = native_mark};
        if (rt->trace_native) def.finalizer = native_traced_finalizer;
        if (JS_NewClass(rt->js_rt, rt->native_class_id, &def) < 0) return JS_ThrowOutOfMemory(ctx);
    }
    MiniSet *s = calloc(1, sizeof(*s) + sizeof(MiniType) * p->count);
    if (!s) return JS_ThrowOutOfMemory(ctx);
    if (p->abi >= 2) {
        s->context = p->open_context(rt->cbs.system_info(rt->userdata, 2));
        if (s->context && p->abi >= 4 && !nsh_native_read_roots(rt->userdata, s->context, p->read_root)) {
            p->close_context(s->context);
            s->context = NULL;
        }
        if (!s->context) {
            free(s);
            return JS_ThrowInternalError(ctx, "failed to initialize %s", p->specifier);
        }
    }
    s->plugin = p;
    s->ctx = ctx;
    s->values = JS_NewObjectProto(ctx, JS_NULL);
    if (JS_IsException(s->values)) goto fail;
    for (size_t i = 0; i < p->count; ++i) {
        s->types[i] = (MiniType){s, &p->exports[i], p->exports[i].kind == 1 ? JS_NewObject(ctx) : JS_UNDEFINED, NULL, 0, 0, 0};
        if (JS_IsException(s->types[i].proto)) goto fail;
    }
    for (size_t i = 0; i < p->count; ++i) {
        const MiniExport *e = &p->exports[i];
        JSValue value = native_build_type(ctx, &s->types[i]);
        if (JS_IsException(value)) goto fail;
        if (e->kind >= 2) {
            for (size_t j = 0; j < e->count; ++j) {
                const char *name = e->members[j].name;
                JSValue item = JS_GetPropertyStr(ctx, value, name);
                if (JS_IsException(item) || JS_DefinePropertyValueStr(ctx, s->values, name, item, JS_PROP_ENUMERABLE) < 0) {
                    JS_FreeValue(ctx, value);
                    goto fail;
                }
            }
            if (e->kind == 2) { JS_FreeValue(ctx, value); continue; }
        }
        if (JS_DefinePropertyValueStr(ctx, s->values, e->kind == 3 ? "default" : e->name, value, JS_PROP_ENUMERABLE) < 0) goto fail;
    }
    s->next = rt->native_sets;
    rt->native_sets = s;
    return JS_DupValue(ctx, s->values);
fail:
    native_detach(s);
    JS_FreeValue(ctx, s->values);
    for (size_t i = 0; i < p->count; i++) JS_FreeValue(ctx, s->types[i].proto);
    if (s->context) p->close_context(s->context);
    free(s);
    return JS_EXCEPTION;
}

// NSH registers the base UI set even for an app with no static import.
// Reuse its ES namespace when the graph includes it. Otherwise evaluate
// the embedded module once on first access, without retaining graph hooks.
// Resolve imports in the current context. Never share live module state between runtimes.
static JSValue read_framework_module(JSContext *ctx, const uint8_t *data, size_t len) {
    JSValue obj = JS_ReadObject(ctx, data, len, JS_READ_OBJ_BYTECODE);
    if (!JS_IsException(obj) && JS_ResolveModule(ctx, obj) < 0) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    return obj;
}

extern const uint8_t *nsh_base_bytecode(size_t *);
static JSValue native_base(JSContext *ctx) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (!rt->base_module) {
        size_t len;
        const uint8_t *code = nsh_base_bytecode(&len);
        JSValue obj = read_framework_module(ctx, code, len);
        if (JS_IsException(obj)) return obj;
        JSModuleDef *module = JS_VALUE_GET_PTR(obj);
        JSValue result = JS_EvalFunction(ctx,obj);
        if (JS_IsException(result)) return result;
        if (JS_PromiseState(ctx,result) == JS_PROMISE_REJECTED) {
            JSValue error = JS_PromiseResult(ctx,result);
            JS_FreeValue(ctx,result);
            return JS_Throw(ctx,error);
        }
        JS_FreeValue(ctx,result);
        rt->base_module = module;
    }
    return JS_GetModuleNamespace(ctx,rt->base_module);
}

static JSValue js_nsh_native_module(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx, "expected native module specifier");
    size_t len;
    const char *name = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!name) return JS_EXCEPTION;
    if (len == sizeof("nsh/base")-1 && !memcmp(name,"nsh/base",len)) {
        JS_FreeCString(ctx,name);
        return native_base(ctx);
    }
    const MiniPlugin *p = strlen(name) == len ? native_lookup(name) : NULL;
    if (!p) JS_ThrowReferenceError(ctx, "unregistered native module '%s'", name);
    JS_FreeCString(ctx, name);
    return p ? native_values(ctx, p) : JS_EXCEPTION;
}

static int native_export(JSContext *ctx, JSModuleDef *m, JSValue values, const char *key) {
    if (JS_IsUndefined(values)) return JS_AddModuleExport(ctx, m, key);
    JSValue v = JS_GetPropertyStr(ctx, values, key);
    return JS_IsException(v) ? -1 : JS_SetModuleExport(ctx, m, key, v);
}

static int native_link(JSContext *ctx, JSModuleDef *m, const MiniPlugin *p, JSValue values) {
    for (size_t i = 0; i < p->count; ++i) {
        const MiniExport *e = &p->exports[i];
        if (e->kind >= 2) {
            for (size_t j = 0; j < e->count; ++j)
                if (native_export(ctx, m, values, e->members[j].name) < 0) return -1;
            if (e->kind == 2) continue;
        }
        if (native_export(ctx, m, values, e->kind == 3 ? "default" : e->name) < 0) return -1;
    }
    return 0;
}

static int native_init(JSContext *ctx, JSModuleDef *m) {
    JSAtom atom = JS_GetModuleName(ctx, m);
    const char *name = JS_AtomToCString(ctx, atom);
    JS_FreeAtom(ctx, atom);
    if (!name) return -1;
    const MiniPlugin *p = native_lookup(name);
    JS_FreeCString(ctx, name);
    if (!p) return -1;
    JSValue values = native_values(ctx, p);
    if (JS_IsException(values)) return -1;
    int rc = native_link(ctx, m, p, values);
    JS_FreeValue(ctx, values);
    return rc;
}
