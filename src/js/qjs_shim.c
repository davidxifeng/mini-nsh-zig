#include "qjs_shim.h"
#include "nsh_version.h"
#include "../core/touch.h"
#include "../core/input.h"
#include "quickjs.h"
#include "native.h"

#ifdef __APPLE__
#include <CoreFoundation/CFPreferences.h>
#include "../platform/apple/font_names.h"
#include <CoreFoundation/CFLocale.h>
#include <CoreFoundation/CFString.h>
#endif
#include <ctype.h>
#include <math.h>
#include <float.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    uint32_t node_id;
    uint8_t event_kind; /* press, input_change, scroll, submit, focus, blur, slider, menu_hover, hint */
    JSValue fn;
} NshHandlerEntry;

typedef struct {
    uint8_t created;
    uint64_t owner_id;
    uint32_t cell_node_id;
    JSValue index_sig_val;
    JSValue item_memo;
} NshListSlot;

typedef struct {
    uint32_t list_id;
    uint32_t count;
    bool configured, variable, initial_end;
    uint32_t initial_index;
    JSValue previous, key, load[2];
    float threshold[2];
    JSValue items_fn;
    JSValue render_fn, separator, viewable;
    float fixed_height;
    NshListSlot* slots;
    size_t slots_len;
    size_t slots_cap;
} NshListState;

typedef struct Rejection {
    JSValue promise;
    struct Rejection* next;
} Rejection;

typedef struct MeasureRequest {
    JSValue resolve;
    bool position;
    uint32_t id;
    struct MeasureRequest* next;
} MeasureRequest;

struct NshQjsRuntime {
    MeasureRequest *measures, *last_measure;
    Rejection* rejections;
    JSRuntime* js_rt;
    size_t mem_limit_bytes;
    JSContext* ctx;
    NshJsHostCallbacks cbs;
    void* userdata;

    JSValue process;
    void *audio;
    uint64_t audio_wake;
    JSValue audio_ready;
    void *http;
    uint64_t http_wake;
    JSValue http_api, http_handler, tcp_handler;
    MiniSet *native_sets;
    JSModuleDef *base_module; // borrowed from the QuickJS loaded module table
    bool trace_native;
    JSClassID native_class_id;
    JSClassID hash_class_id, terminal_class_id;
    JSClassID signal_class_id;
    JSClassID template_class_id;
    // Borrowed from a provider or captured callback during its synchronous call.
    JSValue insets_context, insets[2];
    float insets_value[2][4];
    JSValue scope, menu_handler, popup_handler, shell_handler, url_scheme, notifications;
    JSValue storage_api;
    JSValue channel;
    JSValue locale, locale_settings, i18n, intl, network;
    uint8_t network_bits;
    JSValue perf_snapshot;
    uint32_t perf_revision;
    char locale_tag[256], locale_override[16];
    JSValue codecs, crypto_api;
    JSValue picker;
    JSClassID canvas_class_id;
    JSValue canvas_protos;
    JSValue keymap, gpu, resource, images, fonts, log_formatter;
    JSValue mount_scrollbars;
    JSValue title_area;
    JSValue splitter_handlers, scroll_handlers, scroll_observers, legacy_scroll_handlers, layout_handlers, component_event_handlers, ready_handlers, animation_replies, animate_style, animate_uniforms, animate_layout, animated_views;
    JSValue host_fields;
    JSValue image_handlers[5];
    JSValue input_events[NshInputEventCount];
    JSValue pan_factory, touch_dispatch, touch_handlers[NshTouchHandlerCount];
    uint32_t responder_handlers;
    uint32_t render_depth;
    uint32_t next_context;
    int callback_failed;

    // Weak signal handles by graph slot. Setters check the generation.
    // Free effect entries store a one-based link instead of a function.
    JSValue* signal_objects;
    size_t signal_capacity;
    JSValue* effects;
    size_t effects_len;
    size_t effects_cap;
    uint32_t free_effect;

    NshHandlerEntry* handlers;
    size_t handlers_len;
    size_t handlers_cap;

    NshListState* lists;
    size_t lists_len;
    size_t lists_cap;
};

typedef struct {
    uint64_t sig_id;
    bool empty_undefined;
    JSValue value;
    NshQjsRuntime* owner_rt;
} NshSignalData;

static void write_err(JSContext* ctx, char* err_buf, size_t err_buf_len) {
    if (!err_buf || err_buf_len == 0) return;
    JSValue exc = JS_GetException(ctx);
    const char* str = JS_ToCString(ctx, exc);
    if (str) {
        snprintf(err_buf, err_buf_len, "%s", str);
        JS_FreeCString(ctx, str);
    } else {
        snprintf(err_buf, err_buf_len, "Unknown QuickJS exception");
    }
    if (JS_IsError(exc)) {
        JSValue stack = JS_GetPropertyStr(ctx, exc, "stack");
        if (JS_IsString(stack)) {
            const char* frames = JS_ToCString(ctx, stack);
            size_t used = strlen(err_buf);
            if (frames) snprintf(err_buf + used, err_buf_len - used, "\n%s", frames);
            JS_FreeCString(ctx, frames);
        }
        JS_FreeValue(ctx, stack);
    }
    JS_FreeValue(ctx, exc);
    // A thrown object's toString or stack getter can itself throw.
    if (JS_HasException(ctx)) JS_FreeValue(ctx, JS_GetException(ctx));
}

int qjs_rt_take_callback_failure(NshQjsRuntime* rt) {
    int failed = rt->callback_failed;
    rt->callback_failed = 0;
    return failed;
}

static void report_callback_error(JSContext* ctx, const char* kind) {
    NshQjsRuntime* rt = JS_GetContextOpaque(ctx);
    rt->callback_failed = 1;
    char buf[4096];
    write_err(ctx, buf, sizeof(buf));
    rt->cbs.report_error(rt->userdata, kind, buf);
}

static NshQjsRuntime* get_rt(JSContext* ctx) {
    return (NshQjsRuntime*)JS_GetContextOpaque(ctx);
}

static JSValue catch_boundary(JSContext *ctx, JSValue scope);

// Context chains live in the VM. Each provider shadows a single key and
// inherits other keys through its prototype. Deferred bindings and handlers
// capture the scope in which they were registered, including list renderers.
static JSValue call_scoped(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    JSValue outer = rt->scope;
    rt->scope = data[0];
    JSValue result = JS_Call(ctx, data[1], self, argc, argv);
    rt->scope = outer;
    if (JS_IsException(result)) return catch_boundary(ctx, data[0]);
    return result;
}

static JSValue capture_scope(JSContext* ctx, JSValue fn) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (JS_IsNull(rt->scope)) return JS_DupValue(ctx, fn);
    JSValue data[] = { rt->scope, fn };
    return JS_NewCFunctionData(ctx, call_scoped, 0, 0, 2, data);
}

// A root callback may be triggered by an event inside a provider.
static JSValue invoke_callback(JSContext* ctx, JSValue fn, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    JSValue outer = rt->scope;
    rt->scope = JS_NULL;
    JSValue held = JS_DupValue(ctx, fn);
    JSValue result = JS_Call(ctx, held, JS_UNDEFINED, argc, argv);
    JS_FreeValue(ctx, held);
    rt->scope = outer;
    return result;
}

#include "qjs_tasks.inc"

static JSValue read_context(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (JS_IsNull(rt->scope)) return JS_DupValue(ctx, data[1]);
    uint32_t key;
    if (JS_ToUint32(ctx, &key, data[0])) return JS_EXCEPTION;
    JSValue binding = JS_GetPropertyUint32(ctx, rt->scope, key);
    if (JS_IsException(binding)) return binding;
    if (JS_IsUndefined(binding)) return JS_DupValue(ctx, data[1]);
    // Resolve the value getter in its parent scope so it can read the same
    // context from an outer provider without recursing into itself.
    JSValue outer = rt->scope;
    rt->scope = JS_GetPropertyUint32(ctx, binding, 0);
    JSValue props = JS_GetPropertyUint32(ctx, binding, 1);
    JSValue value = JS_GetPropertyStr(ctx, props, "value");
    JS_FreeValue(ctx, props);
    JS_FreeValue(ctx, rt->scope);
    rt->scope = outer;
    JS_FreeValue(ctx, binding);
    return value;
}

static JSValue provide_context(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    if (!argc || !JS_IsObject(argv[0])) return JS_ThrowTypeError(ctx, "Provider expects props");
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t key;
    if (JS_ToUint32(ctx, &key, data[0])) return JS_EXCEPTION;
    JSValue scope = JS_NewObjectProto(ctx, rt->scope);
    if (JS_IsException(scope)) return scope;
    JSValue binding = JS_NewArray(ctx);
    if (JS_IsException(binding) ||
        JS_SetPropertyUint32(ctx, binding, 0, JS_DupValue(ctx, rt->scope)) < 0 ||
        JS_SetPropertyUint32(ctx, binding, 1, JS_DupValue(ctx, argv[0])) < 0) {
        JS_FreeValue(ctx, binding);
        JS_FreeValue(ctx, scope);
        return JS_EXCEPTION;
    }
    if (JS_SetPropertyUint32(ctx, scope, key, binding) < 0) {
        JS_FreeValue(ctx, scope);
        return JS_EXCEPTION;
    }
    JSValue outer = rt->scope;
    rt->scope = scope;
    JSValue child = JS_GetPropertyStr(ctx, argv[0], "children");
    rt->scope = outer;
    JS_FreeValue(ctx, scope);
    return child;
}

static JSValue js_nsh_context(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    JSValue data[] = { JS_NewUint32(ctx, get_rt(ctx)->next_context++), argc ? argv[0] : JS_UNDEFINED };
    JSValue read = JS_NewCFunctionData(ctx, read_context, 0, 0, 2, data);
    if (JS_IsException(read)) return read;
    JSValue provider = JS_NewCFunctionData(ctx, provide_context, 1, 0, 1, data);
    if (JS_IsException(provider) || JS_SetPropertyStr(ctx, read, "Provider", provider) < 0) {
        JS_FreeValue(ctx, read);
        return JS_EXCEPTION;
    }
    return read;
}

/* ---- Signal Class (callable: s(), s.get(), s.peek(), s.set(v), s.update(fn)) ---- */

static void signal_finalizer(JSRuntime* rt, JSValue val) {
    NshSignalData* data = (NshSignalData*)JS_GetOpaque(val, JS_GetClassID(val));
    if (data) {
        // An older wrapper may outlive the owner that created it.
        JSValue *entry = &data->owner_rt->signal_objects[(uint32_t)data->sig_id];
        if (JS_IsObject(*entry) && JS_VALUE_GET_PTR(*entry) == JS_VALUE_GET_PTR(val))
            *entry = JS_UNDEFINED;
        JS_FreeValueRT(rt, data->value);
        js_free_rt(rt, data);
    }
}

static void signal_mark(JSRuntime* rt, JSValue val, JS_MarkFunc* mark_func) {
    NshSignalData* data = (NshSignalData*)JS_GetOpaque(val, JS_GetClassID(val));
    if (data) {
        JS_MarkValue(rt, data->value, mark_func);
    }
}

static JSValue signal_call(JSContext* ctx, JSValue func_obj, JSValue this_val, int argc, JSValue* argv, int flags) {
    NshQjsRuntime* rt = get_rt(ctx);
    NshSignalData* data = (NshSignalData*)JS_GetOpaque(func_obj, rt->signal_class_id);
    if (!data) return JS_EXCEPTION;
    rt->cbs.signal_track(rt->userdata, data->sig_id);
    return JS_DupValue(ctx, data->value);
}

static JSValue js_signal_get(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    NshSignalData* data = (NshSignalData*)JS_GetOpaque2(ctx, this_val, rt->signal_class_id);
    if (!data) return JS_EXCEPTION;
    rt->cbs.signal_track(rt->userdata, data->sig_id);
    return JS_DupValue(ctx, data->value);
}

static JSValue js_signal_peek(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    NshSignalData* data = (NshSignalData*)JS_GetOpaque2(ctx, this_val, rt->signal_class_id);
    if (!data) return JS_EXCEPTION;
    return JS_DupValue(ctx, data->value);
}

static JSValue js_signal_set(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    NshSignalData* data = (NshSignalData*)JS_GetOpaque2(ctx, this_val, rt->signal_class_id);
    if (!data) return JS_EXCEPTION;
    JSValue next = (argc > 0) ? argv[0] : JS_UNDEFINED;
    if (JS_IsStrictEqual(ctx, data->value, next)) {
        return JS_UNDEFINED;
    }
    JS_FreeValue(ctx, data->value);
    data->value = JS_DupValue(ctx, next);
    rt->cbs.signal_notify(rt->userdata, data->sig_id);
    return JS_UNDEFINED;
}

static JSValue js_signal_update(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    NshSignalData* data = (NshSignalData*)JS_GetOpaque2(ctx, this_val, rt->signal_class_id);
    if (!data) return JS_EXCEPTION;
    if (argc < 1 || !JS_IsFunction(ctx, argv[0])) {
        return JS_ThrowTypeError(ctx, "signal.update expects a function");
    }
    JSValue cur = JS_DupValue(ctx, data->value);
    JSValue next = JS_Call(ctx, argv[0], JS_UNDEFINED, 1, &cur);
    JS_FreeValue(ctx, cur);
    if (JS_IsException(next)) return JS_EXCEPTION;
    if (!JS_IsStrictEqual(ctx, data->value, next)) {
        JS_FreeValue(ctx, data->value);
        data->value = next;
        rt->cbs.signal_notify(rt->userdata, data->sig_id);
    } else {
        JS_FreeValue(ctx, next);
    }
    return JS_UNDEFINED;
}

// As in nsh, reading a setter binds it to its own signal. A handler kept
// after teardown does not keep the signal or its last value alive.
static JSValue bound_signal_write(JSContext* ctx, JSValue self, int argc, JSValue* argv, int update, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t slot, generation;
    if (JS_ToUint32(ctx, &slot, data[0]) || JS_ToUint32(ctx, &generation, data[1])) return JS_EXCEPTION;
    JSValue weak = rt->signal_objects[slot];
    NshSignalData *target = JS_GetOpaque(weak, rt->signal_class_id);
    if (!target || (target->sig_id >> 32) != generation) return JS_UNDEFINED;
    JSValue signal = JS_DupValue(ctx, weak);
    JSValue result = update ? js_signal_update(ctx, signal, argc, argv) : js_signal_set(ctx, signal, argc, argv);
    JS_FreeValue(ctx, signal);
    return result;
}

static JSValue bind_signal_write(JSContext* ctx, JSValue self, int update) {
    NshQjsRuntime* rt = get_rt(ctx);
    NshSignalData* signal = JS_GetOpaque2(ctx, self, rt->signal_class_id);
    if (!signal) return JS_EXCEPTION;
    const char* name = update ? "update" : "set";
    JSValue id[] = {JS_NewUint32(ctx, (uint32_t)signal->sig_id), JS_NewUint32(ctx, signal->sig_id >> 32)};
    JSValue fn = JS_NewCFunctionData2(ctx, bound_signal_write, name, 1, update, 2, id);
    if (JS_IsException(fn)) return JS_EXCEPTION;
    JS_DefinePropertyValueStr(ctx, self, name, JS_DupValue(ctx, fn), JS_PROP_CONFIGURABLE);
    return fn;
}

static const JSCFunctionListEntry signal_methods[] = {
    JS_CFUNC_DEF("get", 0, js_signal_get),
    JS_CFUNC_DEF("peek", 0, js_signal_peek),
    JS_CGETSET_MAGIC_DEF("set", bind_signal_write, NULL, 0),
    JS_CGETSET_MAGIC_DEF("update", bind_signal_write, NULL, 1),
};

#include "qjs_theme.inc"

// Resolve lazily per VM. Foundation locale identifiers use underscores
// and can carry calendar or currency preferences after the tag.
extern bool nsh_test_device(void *);
extern void nsh_region_dependency(void *, bool);
extern void nsh_locale_dependency(void *, const char *);
static void normalize_locale(char *tag) {
    tag[strcspn(tag, "@.")] = 0;
    for (char *p = tag; *p; p++) if (*p == '_') *p = '-';
}

static const char *current_locale(NshQjsRuntime *rt) {
    if (rt->locale_override[0]) return rt->locale_override;
    if (!rt->locale_tag[0]) {
        char *tag = rt->locale_tag;
        if (nsh_test_device(rt->userdata)) return strcpy(tag, "en-US");
#ifdef __APPLE__
        CFLocaleRef locale = CFLocaleCopyCurrent();
        if (locale) {
            if (!CFStringGetCString(CFLocaleGetIdentifier(locale), tag, sizeof(rt->locale_tag), kCFStringEncodingUTF8))
                tag[0] = 0;
            CFRelease(locale);
        }
#endif
        normalize_locale(tag);
        if (!tag[0]) strcpy(tag, "und");
    }
    return rt->locale_tag;
}

// Keep following system changes under an explicit module override. Clearing
// the override must immediately reveal the latest system tag.
static void update_locale(NshQjsRuntime *rt, const char *tag, size_t len, bool system) {
    if (len >= (system ? sizeof(rt->locale_tag) : sizeof(rt->locale_override))) return;
    char *slot = system ? rt->locale_tag : rt->locale_override;
    if (!system && strlen(slot) == len && !memcmp(slot,tag,len)) return;
    const bool first = !rt->locale_tag[0] && !rt->locale_override[0];
    char before[sizeof(rt->locale_tag)];
    strcpy(before, current_locale(rt));
    memcpy(slot,tag,len);
    slot[len] = 0;
    const char *after = current_locale(rt);
    const bool changed = first || strcmp(before, after);
    if (changed) {
        JS_FreeValue(rt->ctx, rt->locale);
        rt->locale = JS_UNDEFINED;
    }
    JS_FreeValue(rt->ctx, rt->locale_settings);
    rt->locale_settings = JS_UNDEFINED;
    nsh_region_dependency(rt->userdata, true);
    if (changed) nsh_locale_dependency(rt->userdata, after);
}

void qjs_system_locale(NshQjsRuntime *rt, const char *tag, size_t len) {
    if (!len || len >= sizeof(rt->locale_tag)) return;
    char language[sizeof(rt->locale_tag)];
    memcpy(language,tag,len);
    language[len] = 0;
    normalize_locale(language);
    if (language[0]) update_locale(rt,language,strlen(language),true);
}

static JSValue js_nsh_locale(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    nsh_locale_dependency(rt->userdata, NULL);
    if (JS_IsUndefined(rt->locale)) {
        JSValue value = JS_NewString(ctx, current_locale(rt));
        if (JS_IsException(value)) return value;
        rt->locale = value;
    }
    return JS_DupValue(ctx, rt->locale);
}

extern const char *nsh_i18n_bundle(void *, size_t *);

// Cache only on demand. At VM creation the new archive is not yet installed.
static JSValue js_i18n_data(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->i18n)) {
        size_t size;
        const char *data = nsh_i18n_bundle(rt->userdata, &size);
        JSValue value;
        if (data) {
            char *copy = js_strndup(ctx, data, size);
            if (!copy) return JS_EXCEPTION;
            value = JS_ParseJSON(ctx, copy, size, "nsh:i18n");
            js_free(ctx, copy);
        } else value = JS_NewObject(ctx);
        if (JS_IsException(value)) return value;
        rt->i18n = value;
    }
    return JS_DupValue(ctx, rt->i18n);
}

#include "qjs_intl.inc"

static JSValue js_languages(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    nsh_region_dependency(rt->userdata, false);
    JSValue list = JS_NewArray(ctx);
    if (JS_IsException(list)) return JS_EXCEPTION;
    unsigned count = 0;
    if (rt->locale_override[0])
        JS_SetPropertyUint32(ctx, list, count++, JS_NewString(ctx, rt->locale_override));
#ifdef __APPLE__
    if (!nsh_test_device(rt->userdata)) {
        CFArrayRef prefs = CFLocaleCopyPreferredLanguages();
        if (prefs) {
            for (CFIndex i = 0; i < CFArrayGetCount(prefs) && count < 8; ++i) {
                char tag[256];
                if (!CFStringGetCString(CFArrayGetValueAtIndex(prefs, i), tag, sizeof(tag), kCFStringEncodingUTF8)) continue;
                normalize_locale(tag);
                if (*tag && strcmp(tag, rt->locale_override))
                    JS_SetPropertyUint32(ctx, list, count++, JS_NewString(ctx, tag));
            }
            CFRelease(prefs);
        }
    }
#endif
    if (!count) JS_SetPropertyUint32(ctx, list, 0, JS_NewString(ctx, current_locale(rt)));
    return list;
}

static JSValue js_show_locale(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    size_t size;
    const char *tag = JS_ToCStringLen(ctx, &size, argc ? argv[0] : JS_UNDEFINED);
    if (!tag) return JS_EXCEPTION;
    update_locale(rt, tag, size, false);
    JS_FreeCString(ctx, tag);
    return JS_UNDEFINED;
}

static JSValue js_nsh_signal(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    JSValue obj = JS_NewObjectClass(ctx, rt->signal_class_id);
    if (JS_IsException(obj)) return obj;

    NshSignalData* data = (NshSignalData*)js_mallocz(ctx, sizeof(NshSignalData));
    if (!data) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    data->sig_id = rt->cbs.signal_create(rt->userdata);
    if (data->sig_id == UINT64_MAX) {
        js_free(ctx, data);
        JS_FreeValue(ctx, obj);
        return JS_ThrowOutOfMemory(ctx);
    }
    uint32_t slot = (uint32_t)data->sig_id;
    if (slot >= rt->signal_capacity) {
        size_t cap = ((size_t)slot + 16) * 2;
        JSValue* next = realloc(rt->signal_objects, cap * sizeof(*next));
        if (!next) {
            js_free(ctx, data);
            JS_FreeValue(ctx, obj);
            return JS_ThrowOutOfMemory(ctx);
        }
        rt->signal_objects = next;
        rt->signal_capacity = cap;
    }
    rt->signal_objects[slot] = obj;
    data->empty_undefined = argc == 0 || JS_IsUndefined(argv[0]);
    data->value = JS_DupValue(ctx, argc > 0 ? argv[0] : JS_UNDEFINED);
    data->owner_rt = rt;
    JS_SetOpaque(obj, data);

    return obj;
}

static JSValue save_effect(JSContext* ctx, JSValue fn, uint32_t* out) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (!rt->free_effect && rt->effects_len == rt->effects_cap) {
        if (rt->effects_len > INT32_MAX) return JS_ThrowOutOfMemory(ctx);
        size_t new_cap = rt->effects_cap ? rt->effects_cap * 2 : 16;
        JSValue* next = realloc(rt->effects, new_cap * sizeof(JSValue));
        if (!next) return JS_ThrowOutOfMemory(ctx);
        rt->effects = next;
        rt->effects_cap = new_cap;
    }
    JSValue saved = capture_scope(ctx, fn);
    if (JS_IsException(saved)) return saved;
    uint32_t handle;
    if (rt->free_effect) {
        handle = rt->free_effect - 1;
        rt->free_effect = (uint32_t)JS_VALUE_GET_INT(rt->effects[handle]);
    } else {
        handle = (uint32_t)rt->effects_len++;
    }
    rt->effects[handle] = saved;
    *out = handle;
    return JS_UNDEFINED;
}


static JSValue register_effect(JSContext* ctx, JSValue fn, uint64_t output) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t handle;
    if (JS_IsException(save_effect(ctx, fn, &handle))) return JS_EXCEPTION;
    if (rt->cbs.effect_create(rt->userdata, handle, output)) {
        qjs_rt_release_effect(rt, handle);
        return JS_ThrowOutOfMemory(ctx);
    }
    return JS_UNDEFINED;
}

static JSValue js_nsh_effect(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    if (!argc || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "effect expects a function");
    return register_effect(ctx, argv[0], UINT64_MAX);
}

static JSValue compute_value(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    JSValue prev = js_signal_peek(ctx, data[1], 0, NULL);
    JSValue next = JS_Call(ctx, data[0], JS_UNDEFINED, 1, &prev);
    JS_FreeValue(ctx, prev);
    if (JS_IsException(next)) return next;
    JSValue result = js_signal_set(ctx, data[1], 1, &next);
    JS_FreeValue(ctx, next);
    return result;
}

static JSValue read_computed(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    return js_signal_get(ctx, data[0], 0, NULL);
}

static JSValue js_nsh_computed(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    if (!argc || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "computed expects a function");
    JSValue output = js_nsh_signal(ctx, JS_UNDEFINED, 0, NULL);
    if (JS_IsException(output)) return output;
    NshSignalData* sig = JS_GetOpaque(output, get_rt(ctx)->signal_class_id);
    JSValue data[] = { argv[0], output };
    JSValue update = JS_NewCFunctionData(ctx, compute_value, 0, 0, 2, data);
    JSValue result = JS_EXCEPTION;
    if (!JS_IsException(update) && !JS_IsException(register_effect(ctx, update, sig->sig_id))) {
        result = JS_NewCFunctionData(ctx, read_computed, 0, 0, 1, &output);
    }
    JS_FreeValue(ctx, update);
    JS_FreeValue(ctx, output);
    return result;
}

static JSValue js_nsh_untracked(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    if (!argc || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "untracked expects a function");
    NshQjsRuntime* rt = get_rt(ctx);
    uint8_t previous = rt->cbs.set_tracking(rt->userdata, 0);
    JSValue result = JS_Call(ctx, argv[0], JS_UNDEFINED, 0, NULL);
    rt->cbs.set_tracking(rt->userdata, previous);
    return result;
}

typedef struct {
    JSContext* ctx;
    JSValue fn;
} NshCleanup;

void qjs_run_cleanup(void* callback) {
    NshCleanup* cleanup = callback;
    JSContext* ctx = cleanup->ctx;
    JSValue result = invoke_callback(ctx, cleanup->fn, 0, NULL);
    if (JS_IsException(result)) {
        report_callback_error(ctx, "cleanup");
    }
    JS_FreeValue(ctx, result);
    JS_FreeValue(ctx, cleanup->fn);
    js_free(ctx, cleanup);
}

static JSValue js_nsh_cleanup(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    if (!argc || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "cleanup expects a function");
    NshQjsRuntime* rt = get_rt(ctx);
    NshCleanup* cleanup = js_malloc(ctx, sizeof(*cleanup));
    if (!cleanup) return JS_EXCEPTION;
    cleanup->ctx = ctx;
    cleanup->fn = capture_scope(ctx, argv[0]);
    if (JS_IsException(cleanup->fn)) {
        js_free(ctx, cleanup);
        return JS_EXCEPTION;
    }
    if (rt->cbs.on_cleanup(rt->userdata, cleanup)) {
        JS_FreeValue(ctx, cleanup->fn);
        js_free(ctx, cleanup);
        return JS_ThrowOutOfMemory(ctx);
    }
    return JS_UNDEFINED;
}

static JSValue js_nsh_batch(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (argc < 1 || !JS_IsFunction(ctx, argv[0])) {
        return JS_ThrowTypeError(ctx, "batch expects a function");
    }
    rt->cbs.batch_begin(rt->userdata);
    JSValue res = JS_Call(ctx, argv[0], JS_UNDEFINED, 0, NULL);
    rt->cbs.batch_end(rt->userdata);
    return res;
}

// Compile the helper once, only in VMs that actually construct resources.
// Signals and effect ownership stay in the same Zig graph as JSX bindings.
extern const char *nsh_resource_source(size_t *);
static JSValue resource_source(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (argc && JS_GetOpaque(argv[0], get_rt(ctx)->signal_class_id))
        return JS_DupValue(ctx, argv[0]);
    return js_nsh_computed(ctx, self, argc, argv);
}

static JSValue js_nsh_resource(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->resource)) {
        size_t len;
        const char *src = nsh_resource_source(&len);
        JSValue factory = JS_Eval(ctx, src, len, "nsh:resource", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return factory;
        JSValue args[] = {
            JS_NewCFunction(ctx, js_nsh_signal, "signal", 1),
            JS_NewCFunction(ctx, resource_source, "source", 1),
            JS_NewCFunction(ctx, js_nsh_effect, "effect", 1),
            JS_NewCFunction(ctx, js_nsh_cleanup, "cleanup", 1),
            JS_NewCFunction(ctx, js_nsh_untracked, "untracked", 1),
            JS_NewCFunction(ctx, js_nsh_batch, "batch", 1),
        };
        const int count = sizeof(args) / sizeof(args[0]);
        bool ok = true;
        for (int i = 0; i < count; ++i) ok &= !JS_IsException(args[i]);
        JSValue fn = ok ? JS_Call(ctx, factory, JS_UNDEFINED, count, args) : JS_EXCEPTION;
        for (int i = 0; i < count; ++i) JS_FreeValue(ctx, args[i]);
        JS_FreeValue(ctx, factory);
        if (JS_IsException(fn)) return fn;
        rt->resource = fn;
    }
    return JS_Call(ctx, rt->resource, JS_UNDEFINED, argc, argv);
}

/* ---- Style Parsing (Zero-JSON C decoding directly from JSObject) ---- */

extern bool nsh_parse_color(const char *, size_t, float *);

static int parse_color(JSContext* ctx, JSValue v, float out_rgba[4]) {
    if (JS_IsNumber(v)) {
        uint32_t hex = 0;
        if (JS_ToUint32(ctx, &hex, v) != 0) return 0;
        out_rgba[0] = (float)((hex >> 16) & 0xFF) / 255.0f;
        out_rgba[1] = (float)((hex >> 8) & 0xFF) / 255.0f;
        out_rgba[2] = (float)(hex & 0xFF) / 255.0f;
        out_rgba[3] = 1.0f;
        return 1;
    }
    if (JS_IsString(v)) {
        size_t len = 0;
        const char* s = JS_ToCStringLen(ctx, &len, v);
        if (!s) return 0;
        bool ok = nsh_parse_color(s, len, out_rgba);
        JS_FreeCString(ctx, s);
        return ok;
    }
    return 0;
}

static void set_env_edge(NshJsStyle *style, unsigned edge, uint8_t kind) {
    unsigned shift = 4*edge;
    style->environment = (style->environment & ~(15u<<shift)) | ((kind>2 ? kind-2u : 0)<<shift);
}

extern uint8_t nsh_parse_spacing(const char *, size_t, float *);

static int read_f32_prop(JSContext* ctx, JSValue obj, const char* name, float* out) {
    JSValue v = JS_GetPropertyStr(ctx, obj, name);
    if (JS_IsUndefined(v) || JS_IsNull(v)) {
        JS_FreeValue(ctx, v);
        return 0;
    }
    double d = 0;
    int ok = JS_ToFloat64(ctx, &d, v) == 0 && isfinite((float)d);
    JS_FreeValue(ctx, v);
    if (ok) *out = (float)d;
    return ok;
}

static uint32_t animated_input(JSContext *,JSValue);
static int read_dimension(JSContext* ctx, JSValue obj, const char* name, uint8_t* kind, float* val, uint32_t *binding) {
    JSValue v = JS_GetPropertyStr(ctx, obj, name);
    if (binding && JS_IsObject(v)) *binding = animated_input(ctx,v);
    if (JS_IsUndefined(v) || JS_IsNull(v)) {
        JS_FreeValue(ctx, v);
        return 0;
    }
    if (JS_IsNumber(v)) {
        double d = 0;
        int ok = JS_ToFloat64(ctx, &d, v) == 0 && isfinite((float)d);
        JS_FreeValue(ctx, v);
        if (ok) {
            *kind = 1;
            *val = (float)d;
            return 1;
        }
        return 0;
    }
    if (JS_IsString(v)) {
        size_t len = 0;
        const char* s = JS_ToCStringLen(ctx, &len, v);
        int ok = 0;
        if (s) {
            if (strcmp(s, "auto") == 0) {
                *kind = 0;
                *val = 0;
                ok = 1;
            } else if (len > 1 && s[len - 1] == '%') {
                char *end;
                float value = strtof(s, &end);
                if (end == s + len - 1 && isfinite(value)) {
                    *kind = 2;
                    *val = value / 100.0f;
                    ok = 1;
                }
            } else if ((!strncmp(name, "margin", 6) || !strncmp(name,"padding",7)) && (*kind = nsh_parse_spacing(s, len, val))) {
                // 0 auto, 1 points, 2 percent, 3..7 a physical env() term.
                if (*kind > 2 && (strstr(name,"Start") || strstr(name,"End"))) *kind = 1;
                ok = 1;
            }
            JS_FreeCString(ctx, s);
        }
        JS_FreeValue(ctx, v);
        return ok;
    }
    JS_FreeValue(ctx, v);
    return 0;
}

static int read_dim_prop(JSContext* ctx, JSValue obj, const char* name, uint8_t* kind, float* val) {
    return read_dimension(ctx,obj,name,kind,val,NULL);
}

static void parse_outline(JSContext *ctx, JSValue obj, NshOutline *out) {
    float value;
    if (read_f32_prop(ctx,obj,"outlineWidth",&value) && isfinite(value)) {
        out->width = fmaxf(0,value);
        out->mask |= NshOutlineWidth;
    }
    if (read_f32_prop(ctx,obj,"outlineOffset",&value) && isfinite(value)) {
        out->offset = value;
        out->mask |= NshOutlineOffset;
    }
    float rgba[4];
    JSValue color = JS_GetPropertyStr(ctx, obj, "outlineColor");
    if (parse_color(ctx, color, rgba)) {
        for (int i=0; i<4; ++i) out->rgba[i] = (uint8_t)roundf(fminf(1,fmaxf(0,rgba[i])) * 255);
        out->mask |= NshOutlineColor;
    }
    JS_FreeValue(ctx, color);
    JSValue style = JS_GetPropertyStr(ctx, obj, "outlineStyle");
    if (JS_IsString(style)) {
        const char *name = JS_ToCString(ctx,style);
        if (name && !strcmp(name,"hidden")) {
            out->style = NshOutlineNone;
            out->mask |= NshOutlineStyle;
        }
        const char *const names[] = {"solid","dashed","dotted","none"};
        for (int i=0; name && i<4; ++i) if (!strcmp(name,names[i])) {
            out->style = i;
            out->mask |= NshOutlineStyle;
            break;
        }
        JS_FreeCString(ctx,name);
    }
    JS_FreeValue(ctx,style);
}

// NSH protocol::style_entries. Only lists need a merge table. Use atom keys
// and an object without a prototype so "__proto__" is a normal declaration.
static int style_entries(JSContext *ctx, JSValue out, JSValue value, unsigned depth, int64_t *left) {
    if (!JS_IsObject(value)) return 0;
    if (JS_IsArray(value)) {
        if (depth > 64) {
            JS_ThrowTypeError(ctx,"nsh: styles nested too deeply");
            return -1;
        }
        int64_t len;
        if (JS_GetLength(ctx,value,&len) < 0) return -1;
        if (len < 0 || len > *left) {
            JS_ThrowRangeError(ctx,"nsh: too many style array items");
            return -1;
        }
        *left -= len;
        for (uint32_t i=0;i<len;i++) {
            JSValue v = JS_GetPropertyUint32(ctx,value,i);
            if (JS_IsException(v)) return -1;
            int result = style_entries(ctx,out,v,depth+1,left);
            JS_FreeValue(ctx,v);
            if (result < 0) return -1;
        }
        return 0;
    }
    JSPropertyEnum *names;
    uint32_t count;
    if (JS_GetOwnPropertyNames(ctx,&names,&count,value,JS_GPN_STRING_MASK|JS_GPN_ENUM_ONLY) < 0) return -1;
    int result = 0;
    for (uint32_t i=0;i<count;i++) {
        JSAtom key = names[i].atom;
        JSValue v = JS_GetProperty(ctx,value,key);
        if (JS_IsException(v) || JS_DefinePropertyValue(ctx,out,key,v,JS_PROP_C_W_E|JS_PROP_THROW) < 0) {
            result = -1;
            break;
        }
    }
    JS_FreePropertyEnum(ctx,names,count);
    return result;
}

static JSValue style_object(JSContext *ctx, JSValue value) {
    if (!JS_IsArray(value)) return JS_DupValue(ctx,value);
    JSValue out = JS_NewObjectProto(ctx,JS_NULL);
    int64_t left = 1 << 20;
    if (!JS_IsException(out) && style_entries(ctx,out,value,0,&left) < 0) {
        JS_FreeValue(ctx,out);
        return JS_EXCEPTION;
    }
    return out;
}

static JSValue js_flatten_style(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return argc ? style_object(ctx,argv[0]) : JS_UNDEFINED;
}

static void parse_state_style_obj(JSContext* ctx, JSValue obj, NshJsStateStyle* st) {
    memset(st, 0, sizeof(*st));
    if (!JS_IsObject(obj)) return;
    if (JS_IsArray(obj)) {
        JSValue merged = style_object(ctx,obj);
        if (!JS_IsException(merged)) parse_state_style_obj(ctx,merged,st);
        JS_FreeValue(ctx,merged);
        return;
    }
    st->present = 1;
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "color");
        if (parse_color(ctx, v, st->color_rgba)) st->has_color = 1;
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "backgroundColor");
        if (parse_color(ctx, v, st->bg_rgba)) st->has_bg = 1;
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "borderColor");
        if (parse_color(ctx, v, st->border_rgba)) st->has_border_color = 1;
        JS_FreeValue(ctx, v);
    }
    parse_outline(ctx,obj,&st->outline);
    if (read_f32_prop(ctx, obj, "borderWidth", &st->border_width)) st->has_border_width = 1;
    if (read_f32_prop(ctx, obj, "borderRadius", &st->corner_radius)) st->has_corner_radius = 1;
    if (read_f32_prop(ctx, obj, "opacity", &st->opacity)) st->has_opacity = 1;
    {
        float tms = 0.0f;
        if (read_f32_prop(ctx, obj, "transitionMs", &tms)) {
            st->has_transition_ms = 1;
            st->transition_ms = (tms > 0.0f) ? (uint16_t)tms : 0;
        }
    }
}

static int paint_color(JSContext *ctx,JSValue value,float rgba[4],NshCurrentColor *dynamic) {
    if (!JS_IsString(value)) return parse_color(ctx,value,rgba);
    extern bool nsh_parse_current(const char *,size_t,NshCurrentColor *);
    size_t len;
    const char *str=JS_ToCStringLen(ctx,&len,value);
    if (!str) return 0;
    int result=nsh_parse_color(str,len,rgba) ? 1 : nsh_parse_current(str,len,dynamic) ? 2 : 0;
    JS_FreeCString(ctx,str);
    return result;
}

static int style_enum(JSContext *ctx, JSValue obj, const char *key, const char *const *names, uint8_t *out) {
    JSValue value = JS_GetPropertyStr(ctx, obj, key);
    const char *s = JS_IsString(value) ? JS_ToCString(ctx, value) : NULL;
    int found = 0;
    if (s) {
        for (uint8_t i = 0; names[i]; i++) {
            if (strcmp(s, names[i]) == 0) { *out = i; found = 1; break; }
        }
        JS_FreeCString(ctx, s);
    }
    JS_FreeValue(ctx, value);
    return found;
}

// Absolute points or em units relative to the final cascaded font size.
static bool text_length(JSContext *ctx, JSValue obj, const char *key, float *out, uint8_t *em) {
    JSValue value = JS_GetPropertyStr(ctx,obj,key);
    bool valid = false;
    double number = 0;
    if (JS_IsNumber(value)) {
        valid = !JS_ToFloat64(ctx,&number,value);
    } else if (JS_IsString(value)) {
        size_t len;
        const char *s = JS_ToCStringLen(ctx,&len,value);
        if (s) {
            char *end;
            number = strtod(s,&end);
            if (len>2 && end == s+len-2 && !memcmp(end,"em",2)) {
                *em = 1;
                valid = true;
            }
            JS_FreeCString(ctx,s);
        }
    }
    JS_FreeValue(ctx,value);
    if (!valid || !isfinite((float)number)) return false;
    *out = (float)number;
    return true;
}

static int font_argument(JSContext *ctx, JSValue value, bool variant) {
    extern int32_t nsh_parse_font_arg(const char *,size_t,bool);
    size_t len;
    const char *s = JS_IsString(value) ? JS_ToCStringLen(ctx,&len,value) : NULL;
    if (!s) return -1;
    int result = nsh_parse_font_arg(s,len,variant);
    JS_FreeCString(ctx,s);
    return result;
}

static int font_variant(JSContext *ctx, JSValue value) {
    if (!JS_IsArray(value)) return font_argument(ctx,value,true);
    int64_t count;
    if (JS_GetLength(ctx,value,&count) < 0 || count > UINT32_MAX) return -1;
    int mask = 0;
    for (uint32_t i=0; i<count; i++) {
        JSValue item = JS_GetPropertyUint32(ctx,value,i);
        int part = font_argument(ctx,item,true);
        JS_FreeValue(ctx,item);
        if (part < 0) return -1;
        mask |= part;
    }
    return mask;
}

static void parse_paragraph(JSContext *ctx, JSValue obj, NshJsStyle *st) {
    static const char *const horizontal[] = {"auto","left","center","right","justify","start","end",NULL};
    static const char *const vertical[] = {"top","center","bottom","auto",NULL};
    static const char *const overflow[] = {"ellipsis","clip","ellipsis-start","ellipsis-middle",NULL};
    float v;
    NshParagraph *p = &st->paragraph;
    if (read_f32_prop(ctx,obj,"numberOfLines",&v) && isfinite(v)) {
        p->lines = (uint32_t)fmin(UINT32_MAX, fmax(0, v));
        st->paragraph_mask |= 1;
    }
    if (read_f32_prop(ctx,obj,"lineHeight",&v) && isfinite(v)) {
        p->line_height = fmaxf(0,v);
        st->paragraph_mask |= 2;
    }
    if (text_length(ctx,obj,"letterSpacing",&p->tracking,&st->tracking_em)) st->paragraph_mask |= 4;
    if (text_length(ctx,obj,"textIndent",&p->indent,&st->indent_em)) st->paragraph_mask |= 256;
    static const char *const direction[] = {"auto","ltr","rtl",NULL};
    if (style_enum(ctx,obj,"writingDirection",direction,&p->writing)) st->paragraph_mask |= 4096;
    if (style_enum(ctx,obj,"textAlign",horizontal,&p->horizontal)) st->paragraph_mask |= 8;
    if (style_enum(ctx,obj,"textAlignVertical",vertical,&p->vertical)) {
        if (p->vertical == 3) p->vertical = NSH_TOP;
        st->paragraph_mask |= 16;
    }
    if (style_enum(ctx,obj,"textOverflow",overflow,&p->overflow)) st->paragraph_mask |= 32;
    JSValue family = JS_GetPropertyStr(ctx, obj, "fontFamily");
    if (JS_IsString(family)) {
        const char *s = JS_ToCString(ctx, family);
        if (s) {
            p->mono = !!(strstr(s,"Mono") || !strcmp(s,"monospace") || !strcmp(s,"Menlo"));
#ifdef __APPLE__
            if (strcmp(s,"monospace") && strcmp(s,"system") && strcmp(s,"system-ui") && strcmp(s,"sans-serif"))
                p->family = nsh_font_name(s,strlen(s));
#endif
            st->paragraph_mask |= 64 | 128;
            JS_FreeCString(ctx,s);
        }
    }
    JS_FreeValue(ctx, family);
    JSValue variant = JS_GetPropertyStr(ctx,obj,"fontVariant");
    int bits = font_variant(ctx,variant);
    if (bits >= 0) { p->variant = bits; st->paragraph_mask |= 1024; }
    JS_FreeValue(ctx,variant);
    JSValue settings = JS_GetPropertyStr(ctx,obj,"fontFeatureSettings");
    int key = font_argument(ctx,settings,false);
    if (key >= 0) { p->features = key; st->paragraph_mask |= 512; }
    JS_FreeValue(ctx,settings);
}

extern size_t nsh_parse_shadows(const char *,size_t,NshShadow *,size_t);
static bool shadow_number(JSContext *ctx,JSValue obj,const char *name,float *out,bool optional) {
    JSValue v = JS_GetPropertyStr(ctx,obj,name);
    double d = 0;
    bool ok = (optional && JS_IsUndefined(v)) || (JS_IsNumber(v) && !JS_ToFloat64(ctx,&d,v) && isfinite((float)d));
    JS_FreeValue(ctx,v);
    *out = (float)d;
    return ok;
}

static bool shadow_layer(JSContext *ctx, JSValue obj,NshShadow *out) {
    if (!JS_IsObject(obj) || !shadow_number(ctx,obj,"x",&out->x,false) ||
        !shadow_number(ctx,obj,"y",&out->y,false) || !shadow_number(ctx,obj,"blur",&out->blur,true) ||
        !shadow_number(ctx,obj,"spread",&out->spread,true)) return false;
    out->blur = fmaxf(0,out->blur);
    JSValue inset = JS_GetPropertyStr(ctx,obj,"inset");
    out->inset = JS_IsBool(inset) && JS_ToBool(ctx,inset);
    JS_FreeValue(ctx,inset);
    JSValue color = JS_GetPropertyStr(ctx,obj,"color");
    out->current = JS_IsUndefined(color) || JS_IsNull(color);
    float rgba[4] = {0,0,0,1};
    bool ok = out->current || parse_color(ctx,color,rgba);
    JS_FreeValue(ctx,color);
    for (int i=0;i<4;i++) out->rgba[i] = (uint8_t)roundf(rgba[i]*255);
    return ok;
}

static void parse_shadows(JSContext *ctx, JSValue v,NshShadow **layers, size_t *count) {
    *count = 0;
    if (JS_IsString(v)) {
        size_t len;
        const char *s = JS_ToCStringLen(ctx,&len,v);
        if (!s) return;
        if (len && strcmp(s,"none")) {
            size_t cap = 1;
            for (size_t i=0;i<len;i++) if (s[i] == ',') cap++;
            (*layers) = js_malloc(ctx,sizeof(NshShadow)*cap);
            if ((*layers)) *count = nsh_parse_shadows(s,len,(*layers),cap);
        }
        JS_FreeCString(ctx,s);
    } else if (JS_IsArray(v)) {
        int64_t len;
        if (JS_GetLength(ctx,v,&len) < 0 || len <= 0 || len > UINT32_MAX) return;
        (*layers) = js_mallocz(ctx,sizeof(NshShadow)*len);
        if (!(*layers)) return;
        for (uint32_t i=0;i<(uint32_t)len;i++) {
            JSValue layer = JS_GetPropertyUint32(ctx,v,i);
            bool ok = shadow_layer(ctx,layer,&(*layers)[i]);
            JS_FreeValue(ctx,layer);
            if (!ok) return;
        }
        *count = len;
    }
}

typedef struct { const char *ptr; size_t len; } GridString;
extern void *nsh_grid_parse(const GridString *);
extern void nsh_grid_release(void *);
static void *grid_style(JSContext *ctx, JSValue obj) {
    static const char *const keys[] = {
        "gridTemplateColumns","gridTemplateRows","gridAutoColumns","gridAutoRows","gridAutoFlow",
        "gridColumn","gridColumnStart","gridColumnEnd","gridRow","gridRowStart","gridRowEnd"
    };
    GridString values[11] = {0};
    bool any = false;
    for (unsigned i=0; i<11; ++i) {
        JSValue v = JS_GetPropertyStr(ctx,obj,keys[i]);
        if (JS_IsString(v) || (i>=5 && JS_IsNumber(v))) {
            values[i].ptr = JS_ToCStringLen(ctx,&values[i].len,v);
            any |= values[i].ptr != NULL;
        }
        JS_FreeValue(ctx,v);
    }
    if (!any) return NULL;
    void *result = nsh_grid_parse(values);
    for (unsigned i=0; i<11; ++i) if (values[i].ptr) JS_FreeCString(ctx,values[i].ptr);
    if (!result) JS_ThrowOutOfMemory(ctx);
    return result;
}

#include "qjs_transform.inc"
extern bool nsh_parse_ratio(const char *,size_t,float *);
extern bool nsh_parse_flex(const char *,size_t,float *,float *,uint8_t *,float *);
static void parse_style_obj(JSContext* ctx, JSValue obj, NshJsStyle* st) {
    memset(st, 0, sizeof(*st));
    if (!JS_IsObject(obj)) return;

    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "display");
        if (JS_IsString(v)) {
            const char* s = JS_ToCString(ctx, v);
            if (s) {
                st->has_display = 1;
                if (strcmp(s, "none") == 0) st->display = 2;
                else if (strcmp(s, "grid") == 0) st->display = 3;
                else if (strcmp(s, "block") == 0) st->display = 1;
                else st->display = 0;
                JS_FreeCString(ctx, s);
            }
        }
        JS_FreeValue(ctx, v);
    }
    static const char *const directions[] = {"row","column","row-reverse","column-reverse",NULL};
    static const char *const selection[] = {"auto","none","text",NULL};
    static const char *const clipping[] = {"visible","hidden",NULL};
    static const char *const wraps[] = {"nowrap","wrap","wrap-reverse",NULL};
    static const char *const alignments[] = {"auto","flex-start","flex-end","center","stretch","baseline",
                                             "start","end","self-start","self-end","normal",NULL};
    uint8_t option;
    st->grid = grid_style(ctx,obj);
    transform_style(ctx,obj,&st->transform);
    style_enum(ctx,obj,"justifyItems",alignments,&st->justify_items);
    style_enum(ctx,obj,"justifySelf",alignments,&st->justify_self);
    if (style_enum(ctx,obj,"flexDirection",directions,&st->flex_direction)) st->has_flex_direction = 1;
    static const char *const widths[] = {"borderTopWidth","borderRightWidth","borderBottomWidth","borderLeftWidth"};
    static const char *const colors[] = {"borderTopColor","borderRightColor","borderBottomColor","borderLeftColor"};
    for (int i=0; i<4; i++) {
        float w, rgba[4];
        if (read_f32_prop(ctx,obj,widths[i],&w) && isfinite(w)) {
            st->sides.width_mask |= 1<<i;
            st->sides.widths[i] = fmaxf(0,w);
        }
        JSValue color = JS_GetPropertyStr(ctx,obj,colors[i]);
        if (parse_color(ctx,color,rgba)) {
            st->sides.color_mask |= 1<<i;
            for (int j=0;j<4;j++) st->sides.colors[i][j] = (uint8_t)roundf(rgba[j]*255);
        }
        JS_FreeValue(ctx,color);
    }
    static const char *const patterns[] = {"solid","dashed","dotted","none","hidden",NULL};
    static const char *const curves[] = {"circular","continuous",NULL};
    uint8_t pattern;
    if (style_enum(ctx,obj,"borderStyle",patterns,&pattern)) st->sides.pattern = pattern+1;
    if (style_enum(ctx,obj,"borderCurve",curves,&pattern)) st->sides.curve = pattern+1;
    static const char *const corners[] = {"borderTopLeftRadius","borderTopRightRadius","borderBottomLeftRadius","borderBottomRightRadius",
        "borderTopStartRadius","borderTopEndRadius","borderBottomStartRadius","borderBottomEndRadius"};
    for (unsigned i=0;i<8;i++) {
        float radius;
        if (read_f32_prop(ctx,obj,corners[i],&radius) && isfinite(radius)) {
            NshBorderSides *dest = i<4 ? &st->sides : &st->logical.borders;
            dest->corner_mask |= 1<<(i&3);
            dest->radii[i&3] = fmaxf(radius,0);
        }
    }
    NshBorderSides *edges = &st->logical.borders;
    for (unsigned i=0;i<2;i++) {
        float width,rgba[4];
        if (read_f32_prop(ctx,obj,i?"borderEndWidth":"borderStartWidth",&width) && isfinite(width)) {
            edges->width_mask |= 1<<i;
            edges->widths[i] = fmaxf(width,0);
        }
        JSValue value = JS_GetPropertyStr(ctx,obj,i?"borderEndColor":"borderStartColor");
        if (parse_color(ctx,value,rgba)) {
            edges->color_mask |= 1<<i;
            for (unsigned j=0;j<4;j++) edges->colors[i][j] = (uint8_t)roundf(rgba[j]*255);
        }
        JS_FreeValue(ctx,value);
    }
    if (edges->width_mask || edges->color_mask || edges->corner_mask) st->has_logical=1;
    static const char *const effects[] = {"filter","backdropFilter","glassEffect"};
    for (uint8_t i=0;i<3;i++) {
        JSValue value = JS_GetPropertyStr(ctx,obj,effects[i]);
        if (i==0 && !JS_IsUndefined(value)) st->has_filters=1;
        if (JS_IsString(value)) {
            size_t len;
            const char *s = JS_ToCStringLen(ctx,&len,value);
            if (s) {
                if (i==2) nsh_glass_parse(&st->backdrop,s,len);
                else {
                    extern size_t nsh_parse_filters(const char *,size_t,NshFilter *,size_t);
                    if (i==1) st->backdrop.specified|=1;
                    size_t cap=0;
                    for (size_t j=0;j<len;j++) if (s[j]=='(') ++cap;
                    if (cap) {
                        NshFilter *ptr=js_realloc(ctx,st->filters,sizeof(*ptr)*(st->filter_total+cap));
                        if (ptr) {
                            st->filters=ptr;
                            size_t n=nsh_parse_filters(s,len,ptr+st->filter_total,cap);
                            if (i==0) st->filter_count=n;
                            st->filter_total+=n;
                        }
                    }
                }
                JS_FreeCString(ctx,s);
            }
        } else if (JS_IsNull(value)) st->backdrop.specified |= i;
        JS_FreeValue(ctx,value);
    }
    static const char *const modes[] = {"normal","multiply","screen","overlay","darken","lighten",
        "color-dodge","color-burn","hard-light","soft-light","difference","exclusion","hue","saturation",
        "color","luminosity","plus-darker","plus-lighter",NULL};
    if (style_enum(ctx,obj,"mixBlendMode",modes,&st->backdrop.blend)) st->backdrop.specified |= 8;
    JSValue tint = JS_GetPropertyStr(ctx,obj,"glassTintColor");
    if (!JS_IsUndefined(tint)) {
        st->backdrop.specified |= 4;
        float rgba[4];
        if (parse_color(ctx,tint,rgba)) {
            st->backdrop.has_tint = 1;
            for (int i=0;i<4;i++) st->backdrop.tint[i] = (uint8_t)lroundf(fminf(1,fmaxf(0,rgba[i]))*255);
        }
    }
    JS_FreeValue(ctx,tint);
    static const char *const transitionKeys[] = {
        "transitionDuration", "transitionDelay", "transitionProperty", "transitionTimingFunction"
    };
    for (uint8_t i=0;i<4;i++) {
        JSValue value = JS_GetPropertyStr(ctx,obj,transitionKeys[i]);
        if (JS_IsString(value) || (i < 2 && JS_IsNumber(value))) {
            size_t len;
            const char *s = JS_ToCStringLen(ctx,&len,value);
            if (s) {
                nsh_transition_parse(&st->transition,i,s,len);
                JS_FreeCString(ctx,s);
            }
        }
        JS_FreeValue(ctx,value);
    }
    static const char *const animationKeys[] = {
        "animationName", "animationDuration", "animationDelay", "animationTimingFunction",
        "animationIterationCount", "animationFrameRate"
    };
    for (uint8_t i = 0; i < 6; ++i) {
        JSValue value = JS_GetPropertyStr(ctx,obj,animationKeys[i]);
        if (JS_IsString(value) || JS_IsNumber(value)) {
            size_t len;
            const char *s = JS_ToCStringLen(ctx,&len,value);
            if (s) {
                nsh_keyframes_parse(&st->animation,i,s,len);
                JS_FreeCString(ctx,s);
            }
        }
        JS_FreeValue(ctx,value);
    }
    JSValue clip = JS_GetPropertyStr(ctx,obj,"clipPath");
    if (JS_IsString(clip)) {
        extern void nsh_parse_clip(NshClipInset *, const char *,size_t);
        size_t len;
        const char *raw=JS_ToCStringLen(ctx,&len,clip);
        if (raw) {
            nsh_parse_clip(&st->inset_clip,raw,len);
            JS_FreeCString(ctx,raw);
        }
    } else if (JS_IsNull(clip)) st->inset_clip.enabled=0;
    JS_FreeValue(ctx,clip);
    // One owned stop buffer. Masks follow paint layers and share their
    // color resolution and lifetime in templates and mount batches.
    for (unsigned mask=0;mask<2;mask++) {
        JSValue image = JS_GetPropertyStr(ctx,obj,mask?"maskImage":"backgroundImage");
        if (!mask && !JS_IsUndefined(image)) st->has_gradients=1;
        if (JS_IsString(image)) {
            size_t len;
            const char *s = JS_ToCStringLen(ctx,&len,image);
            if (s && len && strcmp(s,"none")) {
                size_t cap = 2;
                for (size_t i=0;i<len;i++) if (s[i] == ',') cap+=2;
                NshGradientStop *stops=js_realloc(ctx,st->gradients,sizeof(*stops)*(st->gradient_count+cap));
                if (stops) {
                    st->gradients=stops;
                    size_t n=nsh_parse_gradients(s,len,stops+st->gradient_count,cap);
                    if (mask) st->mask_count=n;
                    st->gradient_count+=n;
                }
            }
            if (s) JS_FreeCString(ctx,s);
        }
        JS_FreeValue(ctx,image);
    }
    JSValue shadows = JS_GetPropertyStr(ctx,obj,"boxShadow");
    if (!JS_IsUndefined(shadows)) {
        js_free(ctx,st->shadows);
        st->shadows = NULL;
        st->has_shadows = 1;
        parse_shadows(ctx,shadows,&st->shadows,&st->shadow_count);
    }
    JS_FreeValue(ctx,shadows);
    JSValue textShadow = JS_GetPropertyStr(ctx,obj,"textShadow");
    if (!JS_IsUndefined(textShadow)) {
        NshShadow *layers = NULL;
        size_t count;
        parse_shadows(ctx,textShadow,&layers,&count);
        // NSH draws one text shadow. The last widest layer wins.
        st->text_shadow_state = 1;
        for (size_t i=0;i<count;i++) {
            if (layers[i].inset || layers[i].spread != 0) {
                st->text_shadow_state = 1;
                break;
            }
            if (st->text_shadow_state == 1 || layers[i].blur >= st->text_shadow.blur) {
                st->text_shadow_state = 2;
                st->text_shadow = layers[i];
            }
        }
        js_free(ctx,layers);
    }
    JS_FreeValue(ctx,textShadow);
    float z;
    if (read_f32_prop(ctx,obj,"zIndex",&z) && isfinite(z)) {
        st->has_z_index = 1;
        st->z_index = (int32_t)fmin(INT32_MAX,fmax(INT32_MIN,z));
    }
    if (style_enum(ctx,obj,"userSelect",selection,&option)) st->user_select = option + 1;
    if (style_enum(ctx,obj,"overflow",clipping,&option)) st->overflow = option + 1;
    if (style_enum(ctx,obj,"flexWrap",wraps,&option)) st->flex_wrap = option + 1;
    if (style_enum(ctx,obj,"alignItems",alignments,&st->align_items)) st->has_align_items = 1;
    if (style_enum(ctx,obj,"alignSelf",alignments,&option)) st->align_self = option + 1;
    static const char *const justify[] = {"flex-start","flex-end","center","space-between","space-around",
                                           "space-evenly","normal","stretch","start","end",NULL};
    st->has_justify_content = style_enum(ctx,obj,"justifyContent",justify,&st->justify_content);
    static const char *const sizing[] = {"border-box","content-box",NULL};
    if (style_enum(ctx,obj,"boxSizing",sizing,&option)) st->box_sizing=option+1;
    JSValue ratio = JS_GetPropertyStr(ctx,obj,"aspectRatio");
    if (JS_IsNumber(ratio)) {
        double n;
        if (!JS_ToFloat64(ctx,&n,ratio) && isfinite((float)n) && n>0) {
            st->aspect_ratio = n;
            st->has_ratio = 1;
        }
    } else if (JS_IsString(ratio)) {
        size_t len;
        const char *s = JS_ToCStringLen(ctx,&len,ratio);
        if (s) {
            st->has_ratio = nsh_parse_ratio(s,len,&st->aspect_ratio);
            JS_FreeCString(ctx,s);
        }
    }
    JS_FreeValue(ctx,ratio);
    static const char *const content[] = {"normal","flex-start","flex-end","center","space-between",
                                          "space-around","space-evenly","stretch","start","end",NULL};
    if (style_enum(ctx,obj,"alignContent",content,&option)) st->align_content = option+1;
    JSValue flex = JS_GetPropertyStr(ctx,obj,"flex");
    if (JS_IsNumber(flex)) {
        double n;
        if (!JS_ToFloat64(ctx,&n,flex) && isfinite((float)n) && n>=0) {
            st->has_flex_grow = st->has_flex_shrink = 1;
            st->flex_grow = n;
            st->flex_shrink = 1;
            st->basis_kind = 2;
        }
    } else if (JS_IsString(flex)) {
        size_t len;
        const char *s = JS_ToCStringLen(ctx,&len,flex);
        if (s && nsh_parse_flex(s,len,&st->flex_grow,&st->flex_shrink,&st->basis_kind,&st->basis))
            st->has_flex_grow = st->has_flex_shrink = 1;
        if (s) JS_FreeCString(ctx,s);
    }
    JS_FreeValue(ctx,flex);
    uint8_t kind;
    static const char *const layout_directions[] = {"inherit","ltr","rtl",NULL};
    if (style_enum(ctx,obj,"direction",layout_directions,&option)) st->direction = option + 1;
    static const char *const logical[] = {"start","end","marginStart","marginEnd","paddingStart","paddingEnd"};
    for (int i = 0; i < 6; i++) {
        if (read_dim_prop(ctx,obj,logical[i],&kind,&st->logical.values[i]) &&
            (i < 4 || (kind != 0 && st->logical.values[i] >= 0))) {
            st->logical.kinds[i] = kind + 1;
            st->has_logical = 1;
        }
    }
    if (read_dim_prop(ctx, obj, "flexBasis", &kind, &st->basis)) st->basis_kind = kind + 1;
    static const char *const visibility[]={"visible","hidden","collapse",NULL};
    uint8_t shown;
    if (style_enum(ctx,obj,"visibility",visibility,&shown)) st->visibility=shown?2:1;
    JSValue cursor = JS_GetPropertyStr(ctx,obj,"cursor");
    if (JS_IsString(cursor)) {
        extern uint8_t nsh_cursor_key(const char *,size_t);
        size_t len;
        const char *raw=JS_ToCStringLen(ctx,&len,cursor);
        if (raw) {
            st->cursor=nsh_cursor_key(raw,len);
            JS_FreeCString(ctx,raw);
        }
    }
    JS_FreeValue(ctx,cursor);
    JSValue pointer = JS_GetPropertyStr(ctx, obj, "pointerEvents");
    if (JS_IsString(pointer)) {
        const char *value = JS_ToCString(ctx, pointer);
        if (value) {
            if (!strcmp(value, "auto")) st->pointer_events = 1;
            else if (!strcmp(value, "none")) st->pointer_events = 2;
            else if (!strcmp(value, "box-none")) st->pointer_events = 3;
            else if (!strcmp(value, "box-only")) st->pointer_events = 4;
            JS_FreeCString(ctx, value);
        }
    }
    JS_FreeValue(ctx, pointer);
    static const char *const positions[] = {"relative","absolute","sticky","static","fixed",NULL};
    if (style_enum(ctx,obj,"position",positions,&option)) st->position = option + 1;
    static const char *const sides[] = {"top", "right", "bottom", "left"};
    float inset;
    if (read_dim_prop(ctx, obj, "inset", &kind, &inset)) {
        for (int i = 0; i < 4; ++i) { st->inset_kind[i] = kind + 1; st->inset[i] = inset; }
    }
    for (int i = 0; i < 4; ++i) {
        uint32_t *binding = i == 0 || i == 3 ? &st->sticky_binding[i == 3] : NULL;
        if (read_dimension(ctx,obj,sides[i],&kind,&st->inset[i],binding))
            st->inset_kind[i] = kind + 1;
        else if (binding && *binding) st->inset_kind[i] = 1;
    }
    float factor;
    if (read_f32_prop(ctx,obj,"flexGrow",&factor) && factor>=0) { st->flex_grow = factor; st->has_flex_grow = 1; }
    if (read_f32_prop(ctx,obj,"flexShrink",&factor) && factor>=0) { st->flex_shrink = factor; st->has_flex_shrink = 1; }
    static const char *sizes[] = {"width", "height", "minWidth", "minHeight", "maxWidth", "maxHeight"};
    for (int i = 0; i < 6; ++i) {
        if (read_dim_prop(ctx, obj, sizes[i], &kind, &st->sizes[i])) st->size_kind[i] = kind + 1;
    }

    static const char *const padding[] = {"padding", "paddingHorizontal", "paddingVertical",
        "paddingTop", "paddingRight", "paddingBottom", "paddingLeft"};
    static const char *const margins[] = {"margin", "marginHorizontal", "marginVertical",
        "marginTop", "marginRight", "marginBottom", "marginLeft"};
    static const uint8_t masks[] = {15,10,5,1,2,4,8};
    for (int i = 0; i < 7; ++i) {
        float value;
        if (read_dim_prop(ctx,obj,padding[i],&kind,&value) && kind!=0 && value>=0) {
            st->has_padding |= masks[i];
            st->percent_padding = (st->percent_padding & ~masks[i]) | (kind==2 ? masks[i] : 0);
            for (int edge=0;edge<4;edge++) if (masks[i] & (1<<edge)) {
                st->padding[edge] = value;
                set_env_edge(st,edge,kind);
            }
        }
        if (!read_dim_prop(ctx, obj, margins[i], &kind, &value)) continue;
        for (int edge = 0; edge < 4; ++edge) if (masks[i] & (1 << edge)) {
            set_env_edge(st,edge+4,kind);
            st->margin_kind[edge] = kind > 2 ? 2 : kind + 1;
            st->margin[edge] = value;
        }
    }

    float gap_all = 0;
    if (read_f32_prop(ctx, obj, "gap", &gap_all)) {
        st->has_gap |= 3;
        st->gap_w = st->gap_h = gap_all;
    }
    if (read_f32_prop(ctx, obj, "columnGap", &st->gap_w)) st->has_gap |= 1;
    if (read_f32_prop(ctx, obj, "rowGap", &st->gap_h)) st->has_gap |= 2;

    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "backgroundColor");
        st->has_bg = paint_color(ctx,v,st->bg_rgba,&st->current_bg);
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "hoverBg");
        if (parse_color(ctx, v, st->hover_bg_rgba)) st->has_hover_bg = 1;
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "activeBg");
        if (parse_color(ctx, v, st->active_bg_rgba)) st->has_active_bg = 1;
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "borderColor");
        st->has_border_color = paint_color(ctx,v,st->border_rgba,&st->current_border);
        JS_FreeValue(ctx, v);
    }
    parse_outline(ctx,obj,&st->outline);
    if (read_f32_prop(ctx, obj, "borderWidth", &st->border_width)) st->has_border_width = 1;
    if (read_f32_prop(ctx, obj, "borderRadius", &st->corner_radius)) st->has_corner_radius = 1;
    if (read_f32_prop(ctx, obj, "opacity", &st->opacity)) st->has_opacity = 1;
    {
        float tms = 0.0f;
        if (read_f32_prop(ctx, obj, "transitionMs", &tms)) {
            st->has_transition_ms = 1;
            st->transition_ms = (tms > 0.0f) ? (uint16_t)tms : 0;
        }
    }

    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "tintColor");
        if (parse_color(ctx, v, st->tint_rgba)) st->has_tint = 1;
        JS_FreeValue(ctx, v);
        static const char *const fields[]={"selectionColor","caretColor","placeholderColor"};
        for (int i=0;i<3;++i) {
            v=JS_GetPropertyStr(ctx,obj,fields[i]);
            if (parse_color(ctx,v,st->edit_colors[i])) st->edit_mask |= 1<<i;
            JS_FreeValue(ctx,v);
        }
        v = JS_GetPropertyStr(ctx, obj, "objectPosition");
        if (JS_IsString(v)) {
            extern void nsh_object_position(NshObjectPosition *,const char *,size_t);
            size_t len;
            const char *raw=JS_ToCStringLen(ctx,&len,v);
            if (raw) {
                nsh_object_position(&st->image_position,raw,len);
                JS_FreeCString(ctx,raw);
            }
        }
        JS_FreeValue(ctx,v);
        static const char *const rendering[]={"auto","pixelated",NULL};
        uint8_t render;
        if (style_enum(ctx,obj,"imageRendering",rendering,&render)) st->image_position.rendering=render+1;
        v = JS_GetPropertyStr(ctx, obj, "objectFit");
        if (JS_IsString(v)) {
            const char* fit = JS_ToCString(ctx, v);
            if (fit) {
                if (!strcmp(fit, "contain")) st->object_fit = 1;
                else if (!strcmp(fit, "cover")) st->object_fit = 2;
                else if (!strcmp(fit, "fill")) st->object_fit = 3;
                else if (!strcmp(fit, "none")) st->object_fit = 4;
                else if (!strcmp(fit, "scale-down")) st->object_fit = 5;
                JS_FreeCString(ctx, fit);
            }
        }
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "color");
        if (parse_color(ctx, v, st->text_rgba)) st->has_text_color = 1;
        JS_FreeValue(ctx, v);
    }
    static const char *const transforms[] = {"none","uppercase","lowercase","capitalize",NULL};
    if (style_enum(ctx,obj,"textTransform",transforms,&option)) st->text_transform = option + 1;
    extern void nsh_vertical_align(void *, const char *, size_t, float);
    JSValue align = JS_GetPropertyStr(ctx,obj,"verticalAlign");
    if (JS_IsString(align)) {
        size_t len;
        const char *s = JS_ToCStringLen(ctx,&len,align);
        if (s) {
            nsh_vertical_align(&st->vertical_align,s,len,0);
            JS_FreeCString(ctx,s);
        }
    } else if (JS_IsNumber(align)) {
        double offset;
        if (!JS_ToFloat64(ctx,&offset,align)) nsh_vertical_align(&st->vertical_align,NULL,0,offset);
    } else if (JS_IsNull(align)) nsh_vertical_align(&st->vertical_align,"baseline",8,0);
    JS_FreeValue(ctx,align);
    static const char *const font_styles[] = {"normal","italic",NULL};
    static const char *const decorations[] = {"none","underline","line-through","underline line-through","line-through underline",NULL};
    static const char *const decoration_patterns[] = {"solid","double","dotted","dashed","wavy",NULL};
    if (style_enum(ctx,obj,"fontStyle",font_styles,&option)) st->italic = option + 1;
    NshDecoration *decoration = &st->decoration;
    if (style_enum(ctx,obj,"textDecorationLine",decorations,&option)) decoration->lines = option > 3 ? NshLineBoth : option + 1;
    if (style_enum(ctx,obj,"textDecorationStyle",decoration_patterns,&option)) decoration->pattern = option + 1;
    JSValue ink = JS_GetPropertyStr(ctx,obj,"textDecorationColor");
    float lineColor[4];
    if (parse_color(ctx,ink,lineColor)) {
        for (int i=0;i<4;i++) decoration->rgba[i]=(uint8_t)lroundf(fminf(1,fmaxf(0,lineColor[i]))*255);
        decoration->fields |= NshLineColor;
    }
    JS_FreeValue(ctx,ink);
    for (int i=0;i<2;i++) {
        JSValue v = JS_GetPropertyStr(ctx,obj,i ? "textUnderlineOffset" : "textDecorationThickness");
        double n;
        if (JS_IsNumber(v) && !JS_ToFloat64(ctx,&n,v) && isfinite((float)n)) {
            if (i) decoration->offset = (float)n;
            else decoration->thickness = fmaxf(0,(float)n);
            decoration->fields |= i ? NshLineOffset : NshLineWeight;
        } else if (JS_IsString(v)) {
            const char *s = JS_ToCString(ctx,v);
            if (s && (!strcmp(s,"auto") || (!i && !strcmp(s,"from-font"))))
                decoration->fields |= i ? NshLineAutoOffset : NshLineWeight;
            if (s) JS_FreeCString(ctx,s);
        }
        JS_FreeValue(ctx,v);
    }
    parse_paragraph(ctx, obj, st);
    if (read_f32_prop(ctx, obj, "fontSize", &st->font_size)) st->has_font_size = 1;
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "fontWeight");
        if (JS_IsString(v) || JS_IsNumber(v)) {
            const char* s = JS_ToCString(ctx, v);
            if (s) {
                st->has_font_bold = 1;
                char *end;
                long weight = strtol(s, &end, 10);
                st->font_bold = strcmp(s, "bold") == 0 || (!*end && weight >= 600);
                st->paragraph.semibold = !*end && weight >= 600 && weight < 700;
                st->paragraph_mask |= 1u << 14;
                JS_FreeCString(ctx, s);
            }
        }
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "hoverStyle");
        parse_state_style_obj(ctx, v, &st->hover_style);
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "activeStyle");
        parse_state_style_obj(ctx, v, &st->active_style);
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "focusStyle");
        parse_state_style_obj(ctx, v, &st->focus_style);
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "disabledStyle");
        parse_state_style_obj(ctx, v, &st->disabled_style);
        JS_FreeValue(ctx, v);
    }
}

/* ---- Native UI Ops Exposed to JS ("nsh" ES module) ---- */

static JSValue js_create_view(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    return JS_NewUint32(ctx, rt->cbs.create_node(rt->userdata, 0));
}

static JSValue js_create_text(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = rt->cbs.create_node(rt->userdata, 1);
    if (argc > 0 && !JS_IsUndefined(argv[0])) {
        size_t len = 0;
        const char* s = JS_ToCStringLen(ctx, &len, argv[0]);
        if (s) {
            rt->cbs.set_text(rt->userdata, id, s, len);
            JS_FreeCString(ctx, s);
        }
    }
    return JS_NewUint32(ctx, id);
}

static JSValue js_create_input(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = rt->cbs.create_node(rt->userdata, 2);
    if (argc > 0 && !JS_IsUndefined(argv[0])) {
        size_t len = 0;
        const char* s = JS_ToCStringLen(ctx, &len, argv[0]);
        if (s) {
            rt->cbs.set_input_placeholder(rt->userdata, id, s, len);
            JS_FreeCString(ctx, s);
        }
    }
    return JS_NewUint32(ctx, id);
}

static JSValue js_insert(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t parent = 0, child = 0, before = 0;
    uint8_t has_before = 0;
    if (argc < 2) return JS_ThrowTypeError(ctx, "insert(parent, child, before?)");
    if (JS_ToUint32(ctx, &parent, argv[0]) || JS_ToUint32(ctx, &child, argv[1])) return JS_EXCEPTION;
    if (argc >= 3 && !JS_IsUndefined(argv[2]) && !JS_IsNull(argv[2])) {
        if (JS_ToUint32(ctx, &before, argv[2])) return JS_EXCEPTION;
        has_before = 1;
    }
    rt->cbs.insert_node(rt->userdata, parent, child, before, has_before);
    return JS_UNDEFINED;
}

static JSValue js_remove(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 1 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    rt->cbs.remove_node(rt->userdata, id);
    return JS_UNDEFINED;
}

static JSValue js_delete_node(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 1 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    rt->cbs.delete_node(rt->userdata, id);
    return JS_UNDEFINED;
}

static JSValue js_set_text(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    size_t len = 0;
    const char* s = JS_ToCStringLen(ctx, &len, argv[1]);
    if (!s) return JS_EXCEPTION;
    rt->cbs.set_text(rt->userdata, id, s, len);
    JS_FreeCString(ctx, s);
    return JS_UNDEFINED;
}

static JSValue js_set_input_value(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    size_t len = 0;
    const char* s = JS_ToCStringLen(ctx, &len, argv[1]);
    if (!s) return JS_EXCEPTION;
    rt->cbs.set_input_value(rt->userdata, id, s, len);
    JS_FreeCString(ctx, s);
    return JS_UNDEFINED;
}

static JSValue js_set_input_placeholder(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    size_t len = 0;
    const char* s = JS_ToCStringLen(ctx, &len, argv[1]);
    if (!s) return JS_EXCEPTION;
    rt->cbs.set_input_placeholder(rt->userdata, id, s, len);
    JS_FreeCString(ctx, s);
    return JS_UNDEFINED;
}

static uint32_t animated_input(JSContext *ctx, JSValue value) {
    if (!JS_IsObject(value)) return 0;
    uint32_t binding = 0;
    JSValue expr = JS_GetPropertyStr(ctx,value,"_expr");
    if (JS_IsObject(expr)) {
        JSValue node = JS_GetPropertyStr(ctx,expr,"node");
        if (JS_IsNumber(node)) JS_ToUint32(ctx,&binding,node);
        JS_FreeValue(ctx,node);
    }
    JS_FreeValue(ctx,expr);
    return binding;
}

// core/scroll.zig Field. Policy is decoded only when a prop changes.
enum {
    ScRefreshing, ScIndicator, ScPullValue, ScScrollValue, ScThrottle,
    ScScrollable, ScBounces, ScLine, ScTaps, ScDismiss, ScContent, ScBar,
    ScInitial, ScTop, ScPaging, ScInterval, ScAlignment, ScRate, ScSingle,
    ScSmooth
};
extern bool nsh_snap_offsets(void*,uint32_t,const float*,size_t);
extern bool nsh_scroll_vector(void*,uint32_t,uint8_t,const float*);
extern bool nsh_scroll_config(void*,uint32_t,uint8_t,float,uint32_t);
extern bool nsh_scroll_zoom(void*,uint32_t,uint8_t,float,float,float,bool);
static void bind_animated_style(NshQjsRuntime *, uint32_t, JSValue, NshJsStyle *);

extern void nsh_list_content(void *, uint32_t, const NshJsStyle *, const char *, size_t);
static void apply_style(JSContext *ctx, NshQjsRuntime *rt, uint32_t id, JSValue value, bool patch, bool content) {
    JSValue obj = style_object(ctx,value);
    if (JS_IsException(obj)) return;
    NshJsStyle st;
    parse_style_obj(ctx,obj,&st);
    st.patch = patch;
    if (!JS_HasException(ctx)) {
        if (content) nsh_list_content(rt->userdata,id,&st,"",0);
        else {
            bind_animated_style(rt,id,obj,&st);
            rt->cbs.set_style(rt->userdata,id,&st);
        }
    }
    if (st.grid) nsh_grid_release(st.grid);
    js_free(ctx,st.shadows);
    js_free(ctx,st.filters);
    js_free(ctx,st.gradients);
    JS_FreeValue(ctx,obj);
}

static JSValue js_set_style(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    uint32_t id;
    if (argc < 2 || JS_ToUint32(ctx,&id,argv[0])) return JS_EXCEPTION;
    apply_style(ctx,get_rt(ctx),id,argv[1],true,false);
    return JS_HasException(ctx) ? JS_EXCEPTION : JS_UNDEFINED;
}

static JSValue js_set_class(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    size_t len = 0;
    const char* s = JS_ToCStringLen(ctx, &len, argv[1]);
    if (s) {
        rt->cbs.set_class(rt->userdata, id, s, len);
        JS_FreeCString(ctx, s);
    }
    return JS_UNDEFINED;
}

static JSValue js_set_disabled(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    int dis = JS_ToBool(ctx, argv[1]);
    if (dis < 0) return JS_EXCEPTION;
    rt->cbs.set_disabled(rt->userdata, id, dis ? 1 : 0);
    return JS_UNDEFINED;
}

static JSValue js_set_input_max_length(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0, ml = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0]) || JS_ToUint32(ctx, &ml, argv[1])) return JS_EXCEPTION;
    rt->cbs.set_input_max_length(rt->userdata, id, ml);
    return JS_UNDEFINED;
}

static void register_handler(NshQjsRuntime* rt, uint32_t id, uint8_t kind, JSValue fn) {
    for (size_t i = 0; i < rt->handlers_len; i++) {
        if (rt->handlers[i].node_id == id && rt->handlers[i].event_kind == kind) {
            JS_FreeValue(rt->ctx, rt->handlers[i].fn);
            rt->handlers[i].fn = capture_scope(rt->ctx, fn);
            return;
        }
    }
    if (rt->handlers_len == rt->handlers_cap) {
        size_t new_cap = rt->handlers_cap ? rt->handlers_cap * 2 : 16;
        rt->handlers = (NshHandlerEntry*)realloc(rt->handlers, new_cap * sizeof(NshHandlerEntry));
        rt->handlers_cap = new_cap;
    }
    rt->handlers[rt->handlers_len++] = (NshHandlerEntry){
        .node_id = id,
        .event_kind = kind,
        .fn = capture_scope(rt->ctx, fn),
    };
}

static bool bind_indexed(JSContext *, JSValue *, uint32_t, JSValue);
static JSValue js_on_press(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0]) || !JS_IsFunction(ctx, argv[1])) {
        return JS_ThrowTypeError(ctx, "onPress(nodeId, fn)");
    }
    rt->cbs.listen(rt->userdata, id, 0, bind_indexed(ctx,&rt->input_events[NshPressActivate - NshFileEnter],id,argv[1]));
    return JS_UNDEFINED;
}

static JSValue js_on_input_change(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0]) || !JS_IsFunction(ctx, argv[1])) {
        return JS_ThrowTypeError(ctx, "onInputChange(nodeId, fn)");
    }
    register_handler(rt, id, 1, argv[1]);
    rt->cbs.listen(rt->userdata, id, 1, 1);
    return JS_UNDEFINED;
}

extern void nsh_console_log(void *, const char *, size_t);
static JSValue js_console_log(JSContext* ctx, JSValue self, int argc, JSValue* argv, int level) {
    NshQjsRuntime *rt = get_rt(ctx);
    JSValue line;
    if (argc == 1 && JS_IsString(argv[0])) {
        line = JS_DupValue(ctx, argv[0]);
    } else {
        if (JS_IsUndefined(rt->log_formatter)) {
            static const char src[] =
                "((...args) => args.map(v => { try {"
                " if (typeof v === 'function') return '[Function ' + (v.name || '(anonymous)') + ']';"
                " if (v instanceof Error) return String(v) + (v.stack ? '\\n' + v.stack : '');"
                " if (v && typeof v === 'object') { const s = JSON.stringify(v); if (s !== undefined) return s; }"
                " } catch {} try { return String(v); } catch { return ''; } }).join(' '))";
            JSValue format = JS_Eval(ctx, src, sizeof(src)-1, "nsh:console", JS_EVAL_TYPE_GLOBAL);
            if (JS_IsException(format)) return format;
            rt->log_formatter = format;
        }
        line = JS_Call(ctx, rt->log_formatter, JS_UNDEFINED, argc, argv);
        if (JS_IsException(line)) return line;
    }
    size_t len;
    const char *bytes = JS_ToCStringLen(ctx, &len, line);
    JS_FreeValue(ctx, line);
    if (!bytes) return JS_EXCEPTION;
    static const char *prefix[] = {"", "", "[debug] ", "[warn] ", "[error] "};
    fprintf(stderr, "%s%s\n", prefix[level], bytes);
    nsh_console_log(rt->userdata, bytes, len);
    JS_FreeCString(ctx, bytes);
    return JS_UNDEFINED;
}

/* ---- "nsh:rt" Compiled-JSX Renderer Module ---- */

#include "qjs_template.inc"

static JSValue js_rt_element(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint8_t tag = 0;
    if (argc > 0 && JS_IsString(argv[0])) {
        const char* s = JS_ToCString(ctx, argv[0]);
        if (s) {
            if (strcmp(s, "text") == 0) tag = 1;
            else if (strcmp(s, "input") == 0) tag = 2;
            else if (strcmp(s, "editor") == 0) tag = 11;
            else if (strcmp(s, "span") == 0) tag = 12;
            else if (strcmp(s, "viewport") == 0) tag = 13;
            else if (strcmp(s, "scroll") == 0) tag = 3;
            else if (strcmp(s, "image") == 0) tag = 4;
            else if (strcmp(s, "overlay") == 0) tag = 5;
            else if (strcmp(s, "list") == 0) tag = 6;
            else if (strcmp(s, "region") == 0) tag = 7;
            else if (strcmp(s, "slot") == 0) tag = 14;
            else if (strcmp(s, "dialog") == 0) tag = 8;
            else if (strcmp(s, "alertdialog") == 0) tag = 9;
            else if (strcmp(s, "popup") == 0) tag = 10;
            JS_FreeCString(ctx, s);
        }
    }
    return JS_NewUint32(ctx, rt->cbs.create_node(rt->userdata, tag));
}

static JSValue js_rt_region(JSContext*, int, JSValue*, int, uint32_t);

static void rt_insert_one(JSContext* ctx, NshQjsRuntime* rt, uint32_t parent, JSValue child, uint32_t before, uint8_t has_before) {
    if (JS_IsUndefined(child) || JS_IsNull(child) || JS_IsBool(child)) return;
    // A fragment can contain reactive factories alongside concrete siblings.
    // Give each one its own owner and anchor at the current insertion point.
    if (JS_IsFunction(ctx, child)) {
        // Only synchronous factories can produce children for this region.
        if (JS_IsAsyncFunction(child)) return;
        JSValue args[] = {JS_NewUint32(ctx, parent), child, JS_FALSE};
        JSValue result = js_rt_region(ctx, 3, args, 1, has_before ? before : 0);
        if (JS_IsException(result)) report_callback_error(ctx, "fragment child");
        JS_FreeValue(ctx, result);
        return;
    }
    if (JS_IsString(child)) {
        JSValue text = js_create_text(ctx, JS_UNDEFINED, 1, &child);
        rt_insert_one(ctx, rt, parent, text, before, has_before);
        JS_FreeValue(ctx, text);
        return;
    }
    if (JS_IsArray(child)) {
        JSValue len_v = JS_GetPropertyStr(ctx, child, "length");
        uint32_t len = 0;
        JS_ToUint32(ctx, &len, len_v);
        JS_FreeValue(ctx, len_v);
        for (uint32_t i = 0; i < len; i++) {
            JSValue item = JS_GetPropertyUint32(ctx, child, i);
            rt_insert_one(ctx, rt, parent, item, before, has_before);
            JS_FreeValue(ctx, item);
        }
        return;
    }
    uint32_t cid = 0;
    if (JS_ToUint32(ctx, &cid, child) == 0 && cid > 0) {
        rt->cbs.insert_node(rt->userdata, parent, cid, before, has_before);
    }
}

static JSValue js_rt_insert(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t parent = 0, before = 0;
    uint8_t has_before = 0;
    if (argc < 2 || JS_ToUint32(ctx, &parent, argv[0])) return JS_EXCEPTION;
    if (argc >= 3 && !JS_IsUndefined(argv[2]) && !JS_IsNull(argv[2])) {
        if (JS_ToUint32(ctx, &before, argv[2])) return JS_EXCEPTION;
        has_before = 1;
    }
    rt_insert_one(ctx, rt, parent, argv[1], before, has_before);
    return JS_UNDEFINED;
}

// Geometry events can reach many nodes in a single layout. Index listeners
// by ID in a VM-local dictionary rather than scanning every press handler.
static void remove_indexed(JSContext *ctx, JSValue table, uint32_t id) {
    if (JS_IsUndefined(table)) return;
    JSAtom key = JS_NewAtomUInt32(ctx, id);
    JS_DeleteProperty(ctx, table, key, 0);
    JS_FreeAtom(ctx, key);
}

static bool bind_indexed(JSContext *ctx, JSValue *table, uint32_t id, JSValue val) {
    if (!JS_IsFunction(ctx, val)) {
        remove_indexed(ctx, *table, id);
        return false;
    }
    if (JS_IsUndefined(*table)) {
        JSValue obj = JS_NewObjectProto(ctx, JS_NULL);
        if (JS_IsException(obj)) { report_callback_error(ctx, "listener"); return false; }
        *table = obj;
    }
    JSValue fn = capture_scope(ctx, val);
    if (JS_IsException(fn) || JS_SetPropertyUint32(ctx, *table, id, fn) < 0) {
        report_callback_error(ctx, "listener");
        return false;
    }
    return true;
}

// Host payloads are borrowed Zig slices. QuickJS requires a readable
// trailing NUL even with an explicit length.
static JSValue parse_host_json(JSContext *ctx, const char *bytes, size_t len, const char *name) {
    char *z = js_strndup(ctx, bytes, len);
    if (!z) return JS_EXCEPTION;
    JSValue value = JS_ParseJSON(ctx, z, len, name);
    js_free(ctx, z);
    return value;
}

// An upstream fixture raises individual native events. Use the mounted
// callbacks, without synthesizing the rest of a real transfer (e.g. end).
static int dispatch_media(NshQjsRuntime *rt, uint32_t id, const char *name, size_t n,
                          const char *payload, size_t length) {
    if (!payload || n < 3 || n > 32 || name[0] != 'o' || name[1] != 'n') return -1;
    JSContext *ctx = rt->ctx;
    static const char *events[] = {"onLoadStart","onLoad","onError","onLoadEnd","onProgress"};
    JSValue fn = JS_UNDEFINED;
    int argc = 1;
    for (int i = 0; i < 5; ++i) {
        if (strlen(events[i]) == n && !memcmp(events[i],name,n) && !JS_IsUndefined(rt->image_handlers[i])) {
            fn = JS_GetPropertyUint32(ctx,rt->image_handlers[i],id);
            if ((i == 0 || i == 3) && JS_IsFunction(ctx,fn)) argc = 0;
            break;
        }
    }
    const bool component = !JS_IsFunction(ctx,fn);
    if (component) {
        JS_FreeValue(ctx,fn);
        if (JS_IsUndefined(rt->component_event_handlers)) return -1;
        fn = JS_GetPropertyUint32(ctx,rt->component_event_handlers,id);
        if (!JS_IsFunction(ctx,fn)) { JS_FreeValue(ctx,fn); return -1; }
    }
    JSValue arg = parse_host_json(ctx,payload,length,"<media>");
    if (component && !JS_IsException(arg)) {
        char key[32];
        memcpy(key,name+2,n-2);
        if (key[0] >= 'A' && key[0] <= 'Z') key[0] += 'a'-'A';
        JSValue pair = JS_NewArray(ctx);
        JS_SetPropertyUint32(ctx,pair,0,JS_NewStringLen(ctx,key,n-2));
        JS_SetPropertyUint32(ctx,pair,1,arg);
        arg = pair;
    }
    JSValue result = JS_IsException(arg) ? JS_EXCEPTION : invoke_callback(ctx,fn,argc,&arg);
    JS_FreeValue(ctx,arg);
    JS_FreeValue(ctx,fn);
    int status = 1;
    if (JS_IsException(result)) { report_callback_error(ctx,"media event"); status = -2; }
    else if (component && JS_ToBool(ctx,result) <= 0) status = -1;
    JS_FreeValue(ctx,result);
    qjs_rt_drain_jobs(rt);
    return status;
}

static int platform_host_event(NshQjsRuntime *rt, const char *payload, size_t length);

// Rare host controls expose a read/dispatch function. Its scope and lifetime
// follow the mounted node, just like scroll and input listeners. Do not copy
// a property dictionary per view or resolve any JS on the platform thread.
int qjs_rt_host_field(NshQjsRuntime *rt, uint32_t id, const char *key, size_t n,
                      const char *payload, size_t length, char *out, size_t capacity) {
    if (id==1 && payload && n==6 && !memcmp(key,"onHost",6))
        return platform_host_event(rt,payload,length);
    int media = dispatch_media(rt,id,key,n,payload,length);
    if (media != -1 || JS_IsUndefined(rt->host_fields)) return media;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_GetPropertyUint32(ctx, rt->host_fields, id);
    if (!JS_IsFunction(ctx, fn)) { JS_FreeValue(ctx, fn); return -1; }
    JSValue args[] = { JS_NewStringLen(ctx,key,n),
        payload ? parse_host_json(ctx,payload,length,"<host event>") : JS_UNDEFINED };
    JSValue result = JS_IsException(args[0]) || JS_IsException(args[1]) ? JS_EXCEPTION :
        invoke_callback(ctx,fn,payload ? 2 : 1,args);
    JS_FreeValue(ctx,fn);
    JS_FreeValue(ctx,args[0]);
    JS_FreeValue(ctx,args[1]);
    int status = -1;
    if (JS_IsException(result)) {
        report_callback_error(ctx,"host field");
        status = -2;
    } else if (payload) {
        if (JS_ToBool(ctx,result) > 0) status = 1;
    } else if (JS_IsNull(result)) {
        status = -3; // known and absent
    } else if (!JS_IsUndefined(result)) {
        size_t size;
        const char *s = JS_ToCStringLen(ctx,&size,result);
        if (!s) { report_callback_error(ctx,"host field"); status = -2; }
        else if (size > capacity) status = -2;
        else { memcpy(out,s,size); status = (int)size; }
        JS_FreeCString(ctx,s);
    }
    JS_FreeValue(ctx,result);
    if (payload) qjs_rt_drain_jobs(rt);
    return status;
}

// The engine has already discarded completions for removed nodes or
// superseded sources. Read handlers at delivery time, including onLoadEnd.
void qjs_rt_image_load(NshQjsRuntime *rt, uint32_t id, uint8_t phase, double w, double h) {
    JSContext *ctx = rt->ctx;
    const int slots[] = {phase < 2 ? phase : 2, 3};
    const int count = phase == 0 ? 1 : 2;
    for (int i = 0; i < count; ++i) {
        const int slot = slots[i];
        if (JS_IsUndefined(rt->image_handlers[slot])) continue;
        JSValue fn = JS_GetPropertyUint32(ctx, rt->image_handlers[slot], id);
        if (JS_IsFunction(ctx, fn)) {
            JSValue arg = JS_UNDEFINED;
            if (slot == 1) {
                arg = JS_NewObject(ctx);
                JSValue size = JS_NewObject(ctx);
                JS_SetPropertyStr(ctx, size, "width", JS_NewFloat64(ctx,w));
                JS_SetPropertyStr(ctx, size, "height", JS_NewFloat64(ctx,h));
                JS_SetPropertyStr(ctx, arg, "size", size);
            } else if (slot == 2) {
                arg = JS_NewObject(ctx);
                JS_SetPropertyStr(ctx, arg, "message", JS_NewString(ctx, phase == 3 ?
                    "Remote image access denied" : "Could not load image"));
                if (phase == 3) JS_SetPropertyStr(ctx, arg, "code", JS_NewString(ctx,"ERR_ACCESS_DENIED"));
            }
            JSValue result = invoke_callback(ctx, fn, JS_IsUndefined(arg) ? 0 : 1, &arg);
            JS_FreeValue(ctx,arg);
            if (JS_IsException(result)) report_callback_error(ctx,"image");
            JS_FreeValue(ctx,result);
        }
        JS_FreeValue(ctx,fn);
    }
    qjs_rt_drain_jobs(rt);
}

#include "qjs_slider.inc"
#include "qjs_emoji.inc"

extern void nsh_splitter(void *, uint32_t, bool, double, double, double);
static JSValue js_splitter(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    double min, max, value;
    if (argc != 5) return JS_ThrowTypeError(ctx, "expected handle, axis, limits and value");
    if (JS_ToUint32(ctx, &id, argv[0]) || JS_ToFloat64(ctx, &min, argv[2]) ||
        JS_ToFloat64(ctx, &max, argv[3]) || JS_ToFloat64(ctx, &value, argv[4])) return JS_EXCEPTION;
    nsh_splitter(get_rt(ctx)->userdata, id, JS_ToBool(ctx, argv[1]), min, max, value);
    return JS_UNDEFINED;
}

void qjs_rt_splitter(NshQjsRuntime *rt, uint32_t id, uint8_t action) {
    if (JS_IsUndefined(rt->splitter_handlers)) return;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_GetPropertyUint32(ctx, rt->splitter_handlers, id);
    if (JS_IsFunction(ctx, fn)) {
        JSValue arg = JS_NewUint32(ctx, action);
        JSValue result = invoke_callback(ctx, fn, 1, &arg);
        if (JS_IsException(result)) report_callback_error(ctx, "resize handle");
        JS_FreeValue(ctx, result);
        qjs_rt_drain_jobs(rt);
    }
    JS_FreeValue(ctx, fn);
}

extern double nsh_settle_ms(double, double, double);
static JSValue js_settle_ms(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double k,d,m;
    if (argc!=3) return JS_ThrowTypeError(ctx,"expected spring coefficients");
    if (JS_ToFloat64(ctx,&k,argv[0]) || JS_ToFloat64(ctx,&d,argv[1]) || JS_ToFloat64(ctx,&m,argv[2])) return JS_EXCEPTION;
    return JS_NewFloat64(ctx,nsh_settle_ms(k,d,m));
}

extern uint32_t nsh_tree_rows(const uint32_t *,size_t,const uint32_t *,size_t,uint32_t *,size_t);
static JSValue js_tree_rows(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (argc<1 || argc>3) return JS_ThrowTypeError(ctx,"expected tree index and optional snapshots");
    uint32_t *data[3] = {0};
    size_t count[3] = {0};
    for (int i=0; i<argc; ++i) {
        size_t len;
        data[i] = (uint32_t *)JS_GetArrayBuffer(ctx,&len,argv[i]);
        if (!data[i] && JS_HasException(ctx)) return JS_EXCEPTION;
        if (len%sizeof(uint32_t) || (uintptr_t)data[i]%_Alignof(uint32_t) ||
            (i && len<2*sizeof(uint32_t)) || (i && (data[i]==data[0] || (i==2 && data[i]==data[1]))))
            return JS_ThrowTypeError(ctx,"invalid Tree buffer");
        count[i] = len/sizeof(uint32_t);
    }
    uint32_t n = nsh_tree_rows(data[0],count[0],data[2] ? data[2]+2 : NULL,
        data[2] ? count[2]-2 : 0,data[1],count[1]);
    if (n == UINT32_MAX) return JS_ThrowRangeError(ctx,"invalid Tree index");
    return JS_NewUint32(ctx,n);
}

extern uint32_t nsh_month_dates(uint32_t, uint32_t, uint32_t *);
extern void nsh_data_flags(void *, uint32_t, uint16_t);
static JSValue js_month_dates(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t page, weekday;
    if (argc!=3 || !JS_IsNumber(argv[0]) || !JS_IsNumber(argv[1]))
        return JS_ThrowTypeError(ctx,"expected month, weekday and dates buffer");
    if (JS_ToUint32(ctx,&page,argv[0]) || JS_ToUint32(ctx,&weekday,argv[1])) return JS_EXCEPTION;
    size_t len;
    uint8_t *data = JS_GetArrayBuffer(ctx,&len,argv[2]);
    if (!data) return JS_EXCEPTION;
    if (len!=42*sizeof(uint32_t) || (uintptr_t)data%_Alignof(uint32_t))
        return JS_ThrowTypeError(ctx,"invalid date buffer");
    return JS_NewUint32(ctx,nsh_month_dates(page,weekday,(uint32_t *)data));
}

extern void nsh_time_edit(uint32_t *,uint32_t);
static JSValue js_time_edit(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t action;
    if (argc != 2 || !JS_IsNumber(argv[1])) return JS_ThrowTypeError(ctx,"expected editor state and key");
    if (JS_ToUint32(ctx,&action,argv[1])) return JS_EXCEPTION;
    size_t len;
    uint8_t *data = JS_GetArrayBuffer(ctx,&len,argv[0]);
    if (!data) return JS_EXCEPTION;
    if (len!=7*sizeof(uint32_t) || (uintptr_t)data%_Alignof(uint32_t))
        return JS_ThrowTypeError(ctx,"invalid editor state");
    nsh_time_edit((uint32_t *)data,action);
    return JS_UNDEFINED;
}

// JS keeps both the small axis record and the cumulative column offsets.
// No callback or per-column marshalling on a scroll.
extern void nsh_table_axis(double *,const double *,size_t);
static JSValue js_table_axis(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    size_t len = 0, bytes = 0;
    if (argc < 1) return JS_ThrowTypeError(ctx,"table axis expected");
    uint8_t *record = JS_GetArrayBuffer(ctx,&len,argv[0]);
    if (!record) return JS_EXCEPTION;
    uint8_t *starts = argc > 1 ? JS_GetArrayBuffer(ctx,&bytes,argv[1]) : NULL;
    if (argc > 1 && !starts && JS_HasException(ctx)) return JS_EXCEPTION;
    if (len != 9*sizeof(double) || bytes%sizeof(double) || record == starts ||
        (uintptr_t)record % _Alignof(double) || (uintptr_t)starts % _Alignof(double))
        return JS_ThrowTypeError(ctx,"invalid table geometry");
    nsh_table_axis((double *)record,(double *)starts,bytes/sizeof(double));
    return JS_UNDEFINED;
}
extern float nsh_table_width(void *,const char *,size_t,float,bool);
static JSValue js_table_width(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double font;
    if (argc != 3 || !JS_IsString(argv[0]) || !JS_IsNumber(argv[1])) return JS_ThrowTypeError(ctx,"expected text, font and mono");
    if (JS_ToFloat64(ctx,&font,argv[1])) return JS_EXCEPTION;
    if (!(font>0 && font<=4096)) return JS_ThrowRangeError(ctx,"invalid font size");
    size_t len;
    const char *text = JS_ToCStringLen(ctx,&len,argv[0]);
    if (!text) return JS_EXCEPTION;
    float width = nsh_table_width(get_rt(ctx)->userdata,text,len,(float)font,JS_ToBool(ctx,argv[2]));
    JS_FreeCString(ctx,text);
    return JS_NewFloat64(ctx,width);
}

// Buffer layout matches resizable.Panel, owned by JS for the gesture.
extern int32_t nsh_page_slots(uint32_t *, size_t, uint32_t, uint32_t, uint32_t);
static JSValue js_page_slots(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t page, total, visible;
    if (argc != 4 || JS_ToUint32(ctx,&page,argv[1]) || JS_ToUint32(ctx,&total,argv[2]) || JS_ToUint32(ctx,&visible,argv[3]))
        return JS_ThrowTypeError(ctx,"expected page buffer, current page, total and visible pages");
    size_t len;
    uint8_t *data = JS_GetArrayBuffer(ctx,&len,argv[0]);
    if (!data) return JS_EXCEPTION;
    if (len > 4098*sizeof(uint32_t) || (uintptr_t)data%_Alignof(uint32_t))
        return JS_ThrowRangeError(ctx,"invalid page buffer");
    int32_t n = nsh_page_slots((uint32_t *)data,len/sizeof(uint32_t),page,total,visible);
    if (n < 0) return JS_ThrowRangeError(ctx,"too few pagination slots");
    return JS_NewInt32(ctx,n);
}

extern bool nsh_layout_rtl(void *, uint32_t);
static JSValue js_layout_rtl(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (JS_ToUint32(ctx,&id,argv[0])) return JS_EXCEPTION;
    return JS_NewBool(ctx,nsh_layout_rtl(get_rt(ctx)->userdata,id));
}

extern bool nsh_picker_color(double *,const char *,size_t,uint32_t,double,double,uint32_t *);
static JSValue js_picker_color(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t index=0, rgba;
    double a=0, b=0;
    const char *text=NULL;
    size_t len=0, bytes;
    if (JS_IsString(argv[1])) {
        text=JS_ToCStringLen(ctx,&len,argv[1]);
        if (!text) return JS_EXCEPTION;
    } else if (JS_ToUint32(ctx,&index,argv[1]) || JS_ToFloat64(ctx,&a,argv[2]) ||
            (index==13 && JS_ToFloat64(ctx,&b,argv[3]))) return JS_EXCEPTION;
    uint8_t *data=JS_GetArrayBuffer(ctx,&bytes,argv[0]);
    bool ok=data && bytes==13*sizeof(double) && (uintptr_t)data%_Alignof(double)==0 &&
        nsh_picker_color((double *)data,text,len,index,a,b,&rgba);
    if (text) JS_FreeCString(ctx,text);
    if (!data) return JS_EXCEPTION;
    return ok ? JS_NewUint32(ctx,rgba) : JS_UNDEFINED;
}

extern bool nsh_carousel_layout(void *, uint32_t, bool, double *, size_t);
static JSValue js_carousel_layout(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (JS_ToUint32(ctx,&id,argv[0])) return JS_EXCEPTION;
    size_t len;
    uint8_t *data = JS_GetArrayBuffer(ctx,&len,argv[2]);
    if (!data) return JS_EXCEPTION;
    if (len%(3*sizeof(double)) || (uintptr_t)data%_Alignof(double))
        return JS_ThrowRangeError(ctx,"invalid carousel geometry");
    return JS_NewBool(ctx,nsh_carousel_layout(get_rt(ctx)->userdata,id,JS_ToBool(ctx,argv[1])>0,
        (double *)data,len/(3*sizeof(double))));
}

extern double nsh_toast_layout(double *, size_t, double, double, double, uint32_t, bool, bool);
static JSValue js_toast_layout(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double peek, gap, step;
    uint32_t visible;
    if (JS_ToFloat64(ctx,&peek,argv[1]) || JS_ToFloat64(ctx,&gap,argv[2]) ||
        JS_ToFloat64(ctx,&step,argv[3]) || JS_ToUint32(ctx,&visible,argv[4])) return JS_EXCEPTION;
    size_t len;
    uint8_t *data = JS_GetArrayBuffer(ctx,&len,argv[0]);
    if (!data) return JS_EXCEPTION;
    if (len%(4*sizeof(double)) || (uintptr_t)data%_Alignof(double))
        return JS_ThrowRangeError(ctx,"invalid toast geometry");
    return JS_NewFloat64(ctx,nsh_toast_layout((double *)data,len/(4*sizeof(double)),peek,gap,step,
        visible,JS_ToBool(ctx,argv[5])>0,JS_ToBool(ctx,argv[6])>0));
}

extern double nsh_number_delta(double, double);
extern size_t nsh_number_text(char *, size_t, const char *, size_t, bool, double, double, bool);
static JSValue js_number_delta(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double step, count;
    if (JS_ToFloat64(ctx,&step,argv[0]) || JS_ToFloat64(ctx,&count,argv[1])) return JS_EXCEPTION;
    return JS_NewFloat64(ctx,nsh_number_delta(step,count));
}

static JSValue js_number_text(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    bool edit = JS_IsString(argv[0]);
    double value = 0, step = 0;
    if (!edit && JS_ToFloat64(ctx,&value,argv[0])) return JS_EXCEPTION;
    if (argc >= 3 && JS_ToFloat64(ctx,&step,argv[2])) return JS_EXCEPTION;
    size_t len = 0;
    const char *src = edit || argc >= 3 ? JS_ToCStringLen(ctx,&len,argv[edit ? 0 : 1]) : NULL;
    if (!src && (edit || argc >= 3)) return JS_EXCEPTION;
    // Space for a finite f64 and padding from the input fraction.
    char scratch[768];
    size_t cap = edit ? len : len + 704;
    char *out = cap <= sizeof(scratch) ? scratch : js_malloc(ctx,cap);
    JSValue result = JS_EXCEPTION;
    if (out) {
        size_t n = nsh_number_text(out,cap,src ? src : "",len,edit,value,step,argc >= 4 && JS_ToBool(ctx,argv[3]) > 0);
        result = n == SIZE_MAX ? JS_NULL : JS_NewStringLen(ctx,out,n);
        if (out != scratch) js_free(ctx,out);
    }
    if (src) JS_FreeCString(ctx,src);
    return result;
}

extern const char *nsh_otp_edit(const char *, size_t, const char *, size_t, uint32_t, bool, char *, size_t *);
static JSValue js_otp_edit(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t limit;
    if (argc < 4 || JS_ToUint32(ctx,&limit,argv[2]) || limit>4096)
        return JS_ThrowRangeError(ctx,"invalid number of OTP cells");
    size_t n, m, size = 0;
    const char *before = JS_ToCStringLen(ctx,&n,argv[0]);
    if (!before) return JS_EXCEPTION;
    const char *after = JS_ToCStringLen(ctx,&m,argv[1]);
    JSValue result = JS_EXCEPTION;
    if (after) {
        char scratch[96];
        size_t capacity = n + (m < limit ? m : limit);
        char *storage = capacity <= sizeof(scratch) ? scratch : js_malloc(ctx,capacity);
        if (storage) {
            const char *next = nsh_otp_edit(before,n,after,m,limit,JS_ToBool(ctx,argv[3])>0,storage,&size);
            result = next ? JS_NewStringLen(ctx,next,size) : JS_ThrowTypeError(ctx,"invalid OTP text");
            if (storage != scratch) js_free(ctx,storage);
        }
        JS_FreeCString(ctx,after);
    }
    JS_FreeCString(ctx,before);
    return result;
}

extern int32_t nsh_sheet_settle(const double *, size_t, double, double, double, bool);
static JSValue js_sheet_settle(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double height,at,velocity;
    if (JS_ToFloat64(ctx,&height,argv[1]) || JS_ToFloat64(ctx,&at,argv[2]) ||
        JS_ToFloat64(ctx,&velocity,argv[3])) return JS_EXCEPTION;
    size_t len;
    uint8_t *data = JS_GetArrayBuffer(ctx,&len,argv[0]);
    if (!data) return JS_EXCEPTION;
    if (len % sizeof(double) || (uintptr_t)data % _Alignof(double) || len / sizeof(double) > INT32_MAX)
        return JS_ThrowTypeError(ctx,"invalid sheet offsets");
    return JS_NewInt32(ctx,nsh_sheet_settle((const double *)data,len/sizeof(double),height,at,velocity,JS_ToBool(ctx,argv[4])));
}

extern void nsh_resize_panels(double *, size_t, uint32_t, double);
static JSValue js_resize_panels(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t index;
    double delta;
    if (argc != 3) return JS_ThrowTypeError(ctx, "expected panel sizes, index and offset");
    if (JS_ToUint32(ctx, &index, argv[1]) || JS_ToFloat64(ctx, &delta, argv[2])) return JS_EXCEPTION;
    size_t len;
    uint8_t *data = JS_GetArrayBuffer(ctx, &len, argv[0]);
    if (!data) return JS_EXCEPTION;
    if (len % (5 * sizeof(double)) || (uintptr_t)data % _Alignof(double))
        return JS_ThrowTypeError(ctx, "invalid panel buffer");
    nsh_resize_panels((double *)data, len / (5 * sizeof(double)), index, delta);
    return JS_UNDEFINED;
}
extern void nsh_described_by(void *, uint32_t, uint32_t);
extern void nsh_accessibility_label(void *, uint32_t, const char *, size_t, uint8_t);
extern bool nsh_editor_update(void *, uint32_t, bool, const char *, size_t);
extern void nsh_request_focus(void *, uint32_t);
extern bool nsh_request_blur(void *, uint32_t);
#include "../core/accessibility.h"
extern void nsh_set_accessibility(void *,uint32_t,uint8_t,uint8_t);

static void apply_accessibility_state(JSContext *ctx,NshQjsRuntime *rt,uint32_t id,JSValue val) {
    static const struct { const char *key; uint8_t bit; } fields[] = {
        {"selected",NshAxSelected},{"expanded",NshAxExpanded},{"disabled",NshAxDisabled},
        {"invalid",NshAxInvalid},{"checked",NshAxChecked},{"current",NshAxCurrent}
    };
    uint8_t state = 0, details = 0;
    if (JS_IsObject(val)) for (size_t i=0; i<sizeof(fields)/sizeof(fields[0]); i++) {
        JSValue field = JS_GetPropertyStr(ctx,val,fields[i].key);
        if (JS_IsException(field)) { report_callback_error(ctx,"accessibilityState"); return; }
        if (JS_IsBool(field) && fields[i].bit == NshAxChecked) details |= 1;
        if (JS_IsBool(field) && fields[i].bit == NshAxExpanded) details |= 2;
        if (JS_IsBool(field) && JS_ToBool(ctx,field)) state |= fields[i].bit;
        else if ((fields[i].bit == NshAxChecked || fields[i].bit == NshAxCurrent) && JS_IsString(field)) {
            const char *text = JS_ToCString(ctx,field);
            if (fields[i].bit == NshAxChecked && text && !strcmp(text,"mixed")) state |= NshAxMixed;
            if (fields[i].bit == NshAxCurrent && text && !strcmp(text,"page")) state |= NshAxCurrent;
            JS_FreeCString(ctx,text);
        }
        JS_FreeValue(ctx,field);
    }
    if (JS_IsObject(val)) for (int i = 0; i < 2; ++i) {
        JSValue field = JS_GetPropertyStr(ctx,val,i ? "hasPopup" : "busy");
        if (JS_IsException(field)) { report_callback_error(ctx,"accessibilityState"); return; }
        if (JS_IsBool(field) && JS_ToBool(ctx,field)) details |= 4 << i;
        JS_FreeValue(ctx,field);
    }
    if (JS_IsObject(val)) {
        JSValue pressed = JS_GetPropertyStr(ctx,val,"pressed");
        if (JS_IsException(pressed)) { report_callback_error(ctx,"accessibilityState"); return; }
        if (JS_IsBool(pressed)) details |= 32 | (JS_ToBool(ctx,pressed) ? 16 : 0);
        JS_FreeValue(ctx,pressed);
    }
    nsh_set_accessibility(rt->userdata,id,1,state);
    nsh_set_accessibility(rt->userdata,id,5,details);
}

extern void nsh_press_delay(void *, uint32_t, float);
extern void nsh_set_hit_slop(void *, uint32_t, const float *);
extern void nsh_selectable(void *, uint32_t, bool);
extern void nsh_macos_backdrop(void *,uint32_t,uint8_t,uint8_t,uint8_t);
extern void nsh_window_parts(void *, uint32_t, uint8_t);
extern void nsh_list_alignment(void *, uint32_t, bool);
extern void nsh_list_follow(void *, uint32_t, float, bool);
extern void nsh_choice(void *, uint32_t, int);
#include "qjs_touch.inc"

// Keep these indices in sync with ops.StateSlot.
static int state_slot(const char *name) {
    static const char *const props[] = {
        "hoverStyle", "activeStyle", "focusStyle", "disabledStyle",
        "selectedStyle", "checkedStyle", "indeterminateStyle", "expandedStyle", "pressedStyle", "focusWithinStyle", "focusVisibleStyle"
    };
    if (!strstr(name, "Style")) return -1;
    for (size_t i = 0; i < sizeof(props)/sizeof(*props); ++i)
        if (!strcmp(name,props[i])) return (int)i;
    return -1;
}

static uint32_t animated_axis(JSContext *ctx, JSValue obj,const char *axis) {
    JSValue field=JS_GetPropertyStr(ctx,obj,axis);
    uint32_t id=animated_input(ctx,field);
    JS_FreeValue(ctx,field);
    return id;
}

static void gesture_prop(JSContext *ctx,NshQjsRuntime *rt,uint32_t id,const char *name,JSValue value) {
    extern bool nsh_gesture_config(void *,uint32_t,uint8_t,const NshGestures *);
    NshGestures cfg={.activation={-1,-1,-1,-1}};
    uint8_t field=0;
    if (name[0]=='o') {
        static const char *const names[]={"onPanStart","onPanEnd","onPinchStart","onPinchEnd","onRotationStart","onRotationEnd","onPinch"};
        unsigned i=0;
        while (i<7 && strcmp(name,names[i])) ++i;
        if (i==7) return;
        field=4;
        cfg.listeners=1<<i;
        cfg.gated=bind_indexed(ctx,&rt->input_events[NshPanStart+i-NshFileEnter],id,value);
    } else {
        field=!strcmp(name,"pan") ? 1 : !strcmp(name,"pinch") ? 2 : !strcmp(name,"rotation") ? 3 : 0;
        if (JS_IsObject(value)) switch(field) {
            case 0: {
                NshActivation *a=&cfg.activation;
                static const char *const dir[]={"none","left","right","up","down",NULL};
                static const char *const edges[]={"none","left","right","top","bottom",NULL};
                read_f32_prop(ctx,value,"activeOffsetX",&a->active_x);
                read_f32_prop(ctx,value,"activeOffsetY",&a->active_y);
                read_f32_prop(ctx,value,"failOffsetX",&a->fail_x);
                read_f32_prop(ctx,value,"failOffsetY",&a->fail_y);
                style_enum(ctx,value,"direction",dir,&a->direction);
                style_enum(ctx,value,"edge",edges,&a->edge);
                cfg.gated=true;
                break;
            }
            case 1: cfg.x=animated_axis(ctx,value,"x"); cfg.y=animated_axis(ctx,value,"y"); break;
            case 2: cfg.scale=animated_axis(ctx,value,"scale"); break;
            case 3: cfg.angle=animated_axis(ctx,value,"angle"); break;
        }
    }
    if (!JS_HasException(ctx) && !nsh_gesture_config(rt->userdata,id,field,&cfg)) JS_ThrowOutOfMemory(ctx);
}

extern bool nsh_clears_keyboard(void *, uint32_t, bool);
extern bool nsh_safe_insets(void *, uint32_t, float, float, float, float);
extern bool nsh_status_bar(void *, uint32_t, bool, uint8_t, uint8_t, uint8_t);

static uint8_t status_flag(JSContext *ctx, JSValue obj, const char *key) {
    JSValue value = JS_GetPropertyStr(ctx,obj,key);
    uint8_t state = !JS_IsBool(value) ? 0 : JS_ToBool(ctx,value) ? 1 : 2;
    JS_FreeValue(ctx,value);
    return state;
}

static void apply_rt_prop(JSContext* ctx, NshQjsRuntime* rt, uint32_t id, const char* name, JSValue val) {
    int slot;
    if (!strcmp(name, "__host")) {
        bind_indexed(ctx, &rt->host_fields, id, val);
    } else if (!strcmp(name, "__clearsKeyboard")) {
        if (!nsh_clears_keyboard(rt->userdata,id,JS_ToBool(ctx,val)>0)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name, "__safeInsets") && JS_IsObject(val)) {
        float top = 0, right = 0, bottom = 0, left = 0;
        read_f32_prop(ctx,val,"top",&top);
        read_f32_prop(ctx,val,"right",&right);
        read_f32_prop(ctx,val,"bottom",&bottom);
        read_f32_prop(ctx,val,"left",&left);
        if (!JS_HasException(ctx) && !nsh_safe_insets(rt->userdata,id,top,right,bottom,left))
            JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name, "statusBar")) {
        static const char *const names[] = {"auto","light","dark",NULL};
        uint8_t foreground = 0, hidden = 0, animated = 0;
        bool present = JS_IsObject(val);
        if (present) {
            if (style_enum(ctx,val,"foreground",names,&foreground)) foreground++;
            if (!JS_HasException(ctx)) hidden = status_flag(ctx,val,"hidden");
            if (!JS_HasException(ctx)) animated = status_flag(ctx,val,"animated");
        }
        if (!JS_HasException(ctx) && !nsh_status_bar(rt->userdata,id,present,foreground,hidden,animated))
            JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name, "__dataFlags") && JS_IsNumber(val)) {
        uint32_t flags;
        if (!JS_ToUint32(ctx, &flags, val)) nsh_data_flags(rt->userdata, id, (uint16_t)flags);
    } else if (!strcmp(name, "__sliderPart") && JS_IsNumber(val)) {
        uint32_t role;
        if (!JS_ToUint32(ctx, &role, val)) nsh_slider_part(rt->userdata, id, role);
    } else if (!strcmp(name, "__hint") && JS_IsFunction(ctx,val)) {
        register_handler(rt,id,9,val);
        rt->cbs.listen(rt->userdata,id,8,1);
    } else if (!strcmp(name, "__menuHover") && JS_IsFunction(ctx,val)) {
        register_handler(rt,id,8,val);
    } else if (!strcmp(name, "__outside") && JS_IsFunction(ctx,val)) {
        bind_indexed(ctx,&rt->input_events[NshPressOutside - NshFileEnter],id,val);
    } else if (!strcmp(name, "__onSplitter")) {
        bind_indexed(ctx, &rt->splitter_handlers, id, val);
    } else if (!strcmp(name, "__onSlider") && JS_IsFunction(ctx, val)) {
        register_handler(rt, id, 6, val);
    } else if (!strcmp(name, "__focus") && JS_ToBool(ctx, val)) {
        nsh_request_focus(rt->userdata, id);
    } else if (!strncmp(name,"onScrollDrag",12) || !strncmp(name,"onMomentum",10) ||
               !strcmp(name,"onScrollEnd") || !strcmp(name,"onRefresh")) {
        static const char *events[] = {"onScrollDragStart","onScrollDragEnd","onMomentumStart","onMomentumEnd","onScrollEnd","onRefresh"};
        for (int i=0; i<6; i++) if (!strcmp(name,events[i])) {
            bool enabled = bind_indexed(ctx,&rt->input_events[NshDragStart-NshFileEnter+i],id,val);
            rt->cbs.listen(rt->userdata,id,34+i,enabled);
            break;
        }
    } else if (!strcmp(name,"onPrefetch")) {
        rt->cbs.listen(rt->userdata,id,33,bind_indexed(ctx,&rt->input_events[NshPrefetch - NshFileEnter],id,val));
    } else if (!strcmp(name,"delayLongPress")) {
        double ms;
        bool valid = JS_IsNumber(val) && !JS_ToFloat64(ctx,&ms,val) && isfinite((float)ms);
        nsh_press_delay(rt->userdata,id,valid ? fmax(0,ms) : -1);
    } else if (!strcmp(name,"onLongPress")) {
        rt->cbs.listen(rt->userdata,id,32,bind_indexed(ctx,&rt->input_events[NshPressLong - NshFileEnter],id,val));
    } else if (!strcmp(name,"hitSlop")) {
        static const char *const keys[] = {"top","right","bottom","left"};
        float sides[4] = {0};
        for (int i = 0; i < 4; ++i) {
            JSValue item = JS_IsObject(val) ? JS_GetPropertyStr(ctx,val,keys[i]) : JS_DupValue(ctx,val);
            if (JS_IsException(item)) { report_callback_error(ctx,"hitSlop"); return; }
            double x;
            if (JS_IsNumber(item) && !JS_ToFloat64(ctx,&x,item) && isfinite((float)x)) sides[i] = (float)x;
            JS_FreeValue(ctx,item);
        }
        nsh_set_hit_slop(rt->userdata,id,sides);
    } else if (!strcmp(name,"role")) {
        static const char *const roles[] = {NULL,"button","header","tab","image","text","link","checkbox","radio","group","switch",
            "listbox","option","region","navigation","tree","treeitem","menuitemcheckbox","menuitemradio","dialog","alertdialog","textbox","tabpanel","status","toolbar","radiogroup","tablist","slider","menu","menuitem","combobox","spinbutton","alert","progressbar","grid","row","cell","table","rowgroup","columnheader","adjustable"};
        const char *role = JS_IsString(val) ? JS_ToCString(ctx,val) : NULL;
        uint8_t code = NshAxAuto;
        if (role) for (uint8_t i=1; i<sizeof(roles)/sizeof(roles[0]); ++i) {
            if (!strcmp(roles[i],role)) { code = i; break; }
        }
        JS_FreeCString(ctx,role);
        nsh_set_accessibility(rt->userdata,id,0,code);
    } else if (!strcmp(name,"importantForAccessibility") || !strcmp(name,"accessibilityLiveRegion")) {
        bool importance = name[0] == 'i';
        const char *key = JS_IsString(val) ? JS_ToCString(ctx,val) : NULL;
        uint8_t code = 0;
        if (key && importance)
            code = !strcmp(key,"yes") ? 1 : !strcmp(key,"no") ? 2 : !strcmp(key,"no-hide-descendants") ? 3 : 0;
        else if (key)
            code = !strcmp(key,"polite") ? 1 : !strcmp(key,"assertive") ? 2 : 0;
        JS_FreeCString(ctx,key);
        nsh_set_accessibility(rt->userdata,id,importance ? 6 : 7,code);
    } else if (!strcmp(name,"accessibilityLevel")) {
        int32_t level = 0;
        if (JS_IsNumber(val)) JS_ToInt32(ctx,&level,val);
        nsh_set_accessibility(rt->userdata,id,8,level > 0 && level <= 255 ? level : 0);
    } else if (!strcmp(name,"accessibilityActions") || !strcmp(name,"accessibilityValue")) {
        JSValue json = JS_IsObject(val) ? JS_JSONStringify(ctx,val,JS_UNDEFINED,JS_UNDEFINED) : JS_UNDEFINED;
        if (JS_IsException(json)) { report_callback_error(ctx,name); return; }
        size_t len = 0;
        const char *bytes = JS_IsString(json) ? JS_ToCStringLen(ctx,&len,json) : NULL;
        nsh_accessibility_label(rt->userdata,id,bytes ? bytes : "",len,!strcmp(name,"accessibilityActions") ? 4 : 5);
        JS_FreeCString(ctx,bytes);
        JS_FreeValue(ctx,json);
    } else if (!strcmp(name,"pan") || !strcmp(name,"panActivation") || !strcmp(name,"pinch") ||
               !strcmp(name,"rotation") || !strncmp(name,"onPan",5) || !strncmp(name,"onPinch",7) || !strncmp(name,"onRotation",10)) {
        gesture_prop(ctx,rt,id,name,val);
    } else if (!strcmp(name,"captureKeys")) {
        extern uint16_t nsh_key_stroke(const char *,size_t);
        extern bool nsh_capture_keys(void *,uint32_t,uint8_t,const uint16_t *,size_t);
        uint8_t mode=0;
        if (JS_IsString(val)) {
            const char *s=JS_ToCString(ctx,val);
            if (!s) return;
            if (!strcmp(s,"all")) mode=1;
            else if (!strcmp(s,"text")) mode=2;
            else if (strcmp(s,"none")) fprintf(stderr,"captureKeys: unknown mode '%s'\n",s);
            JS_FreeCString(ctx,s);
        }
        int64_t len=0;
        if (JS_IsArray(val) && JS_GetLength(ctx,val,&len)<0) return;
        if (len<0 || len>65536) { JS_ThrowRangeError(ctx,"captureKeys: too many keys"); return; }
        uint16_t *keys=len ? js_malloc(ctx,len*sizeof(*keys)) : NULL;
        if (len && !keys) return;
        size_t count=0;
        for (uint32_t i=0;i<len;++i) {
            JSValue entry=JS_GetPropertyUint32(ctx,val,i);
            if (JS_IsException(entry)) { js_free(ctx,keys); return; }
            size_t n;
            const char *s=JS_IsString(entry) ? JS_ToCStringLen(ctx,&n,entry) : NULL;
            uint16_t stroke=s ? nsh_key_stroke(s,n) : 0;
            if (stroke) keys[count++]=stroke;
            else fprintf(stderr,"captureKeys[%u]: invalid keystroke\n",i);
            JS_FreeCString(ctx,s);
            JS_FreeValue(ctx,entry);
        }
        if (!nsh_capture_keys(rt->userdata,id,mode,keys,count)) JS_ThrowOutOfMemory(ctx);
        js_free(ctx,keys);
    } else if (!strcmp(name,"onKeyDown") || !strcmp(name,"onKeyUp")) {
        unsigned up=name[5]=='U';
        rt->cbs.listen(rt->userdata,id,41+up,bind_indexed(ctx,&rt->input_events[NshKeyDown+up-NshFileEnter],id,val));
    } else if (!strcmp(name,"onSelectionChange")) {
        rt->cbs.listen(rt->userdata,id,40,bind_indexed(ctx,&rt->input_events[NshSelectionChange - NshFileEnter],id,val));
    } else if (!strcmp(name,"onAccessibilityAction")) {
        rt->cbs.listen(rt->userdata,id,31,bind_indexed(ctx,&rt->input_events[NshAxAction - NshFileEnter],id,val));
    } else if (!strcmp(name,"accessibilityState")) {
        apply_accessibility_state(ctx,rt,id,val);
    } else if (!strcmp(name,"accessible") || !strcmp(name,"focusable")) {
        const uint8_t state = !JS_IsBool(val) ? 0 : JS_ToBool(ctx,val) ? 1 : 2;
        nsh_set_accessibility(rt->userdata,id,name[0] == 'a' ? 3 : 4,state);
    } else if (!strcmp(name,"accessibilityDescribedBy")) {
        JSValue ref = JS_IsObject(val) ? JS_GetPropertyStr(ctx,val,"id") : JS_UNDEFINED;
        uint32_t target = 0;
        if (JS_IsException(ref) || (JS_IsNumber(ref) && JS_ToUint32(ctx,&target,ref)))
            report_callback_error(ctx,"accessibilityDescribedBy");
        JS_FreeValue(ctx,ref);
        nsh_described_by(rt->userdata,id,target);
    } else if (!strcmp(name,"accessibilityElementsHidden")) {
        nsh_set_accessibility(rt->userdata,id,2,JS_ToBool(ctx,val) > 0);
    } else if (!strcmp(name, "selectable")) {
        nsh_selectable(rt->userdata,id,JS_ToBool(ctx,val) > 0);
    } else if (!strcmp(name, "macos")) {
        static const char *const materials[] = {"popover","titlebar","selection","menu","sidebar",
            "headerView","sheet","windowBackground","hudWindow","fullScreenUI","toolTip",
            "contentBackground","underWindowBackground","underPageBackground",NULL};
        static const char *const blendings[] = {"withinWindow","behindWindow",NULL};
        static const char *const states[] = {"active","inactive","followsWindowActiveState",NULL};
        JSValue spec = JS_IsObject(val) ? JS_GetPropertyStr(ctx,val,"backdrop") : JS_UNDEFINED;
        uint8_t material = 0, blending = 0, state = 0;
        if (JS_IsException(spec)) report_callback_error(ctx,"macos.backdrop");
        if (JS_IsObject(spec)) {
            style_enum(ctx,spec,"material",materials,&material);
            material++; // zero is absent, an empty object selects popover
            style_enum(ctx,spec,"blending",blendings,&blending);
            style_enum(ctx,spec,"state",states,&state);
        }
        JS_FreeValue(ctx,spec);
        nsh_macos_backdrop(rt->userdata,id,material,blending,state);
    } else if (!strcmp(name, "desktop")) {
        static const char *const controls[] = {"none","minimize","maximize","close",NULL};
        static const char *const edges[] = {"none","top","bottom","left","right",
                                            "topLeft","topRight","bottomLeft","bottomRight",NULL};
        uint8_t drag = 0, control = 0, edge = 0;
        if (JS_IsObject(val)) {
            JSValue value = JS_GetPropertyStr(ctx,val,"windowDrag");
            if (JS_IsException(value)) report_callback_error(ctx,"windowDrag");
            if (JS_IsBool(value)) drag = JS_ToBool(ctx,value) ? 2 : 1;
            JS_FreeValue(ctx,value);
            style_enum(ctx,val,"windowControl",controls,&control);
            style_enum(ctx,val,"windowResize",edges,&edge);
        }
        nsh_window_parts(rt->userdata,id,drag | (control << 2) | (edge << 4));
    } else if (!strcmp(name, "__choice") && JS_IsNumber(val)) {
        int32_t role;
        if (!JS_ToInt32(ctx, &role, val)) nsh_choice(rt->userdata, id, role);
    } else if (!strcmp(name, "alignment")) {
        const char *s = JS_IsString(val) ? JS_ToCString(ctx, val) : NULL;
        nsh_list_alignment(rt->userdata, id, s && !strcmp(s, "bottom"));
        if (s) JS_FreeCString(ctx, s);
    } else if (!strcmp(name, "maintainVisibleContentPosition")) {
        float threshold = -1;
        bool animated = false;
        if (JS_IsObject(val)) {
            float distance;
            if (read_f32_prop(ctx, val, "autoscrollToBottomThreshold", &distance) && isfinite(distance))
                threshold = fmaxf(0, distance);
            JSValue flag = JS_GetPropertyStr(ctx, val, "animated");
            if (JS_IsException(flag)) report_callback_error(ctx, "animated");
            else animated = JS_IsBool(flag) && JS_ToBool(ctx, flag);
            JS_FreeValue(ctx, flag);
        }
        nsh_list_follow(rt->userdata, id, threshold, animated);
    } else if (!strcmp(name, "contentClass")) {
        size_t len = 0;
        const char *s = JS_IsString(val) ? JS_ToCStringLen(ctx, &len, val) : NULL;
        nsh_list_content(rt->userdata, id, NULL, s ? s : "", len);
        if (s) JS_FreeCString(ctx, s);
    } else if (!strcmp(name, "contentStyle")) {
        apply_style(ctx,rt,id,val,false,true);
    } else if (!strcmp(name, "style")) {
        apply_style(ctx,rt,id,val,false,false);
    } else if (!strcmp(name, "accessibilityLabel") || !strcmp(name, "accessibilityDescription") ||
               !strcmp(name, "accessibilityHint") || !strcmp(name, "__choiceValue") || !strcmp(name, "copyText")) {
        size_t len = 0;
        const char *s = JS_IsString(val) ? JS_ToCStringLen(ctx, &len, val) : NULL;
        const uint8_t kind = !strcmp(name, "accessibilityHint") ? 3 : !strcmp(name, "__choiceValue") ? 2 :
                             !strcmp(name, "accessibilityDescription") ? 1 : !strcmp(name, "copyText") ? 6 : 0;
        nsh_accessibility_label(rt->userdata, id, s ? s : "", len, kind);
        if (s) JS_FreeCString(ctx, s);
    } else if (rt->cbs.set_test_id && !strcmp(name, "testID")) {
        size_t len = 0;
        const char* text = JS_IsString(val) ? JS_ToCStringLen(ctx, &len, val) : NULL;
        rt->cbs.set_test_id(rt->userdata, id, text ? text : "", len);
        if (text) JS_FreeCString(ctx, text);
    } else if (strcmp(name, "class") == 0 || strcmp(name, "className") == 0) {
        size_t len = 0;
        const char* s = JS_ToCStringLen(ctx, &len, val);
        if (s) {
            rt->cbs.set_class(rt->userdata, id, s, len);
            JS_FreeCString(ctx, s);
        } else {
            rt->cbs.set_class(rt->userdata, id, "", 0);
        }
    } else if ((slot = state_slot(name)) >= 0) {
        NshJsStateStyle ss;
        parse_state_style_obj(ctx, val, &ss);
        if (!JS_HasException(ctx)) rt->cbs.set_state_style(rt->userdata, id, (uint8_t)slot, &ss);
    } else if (strcmp(name, "disabled") == 0) {
        int b = JS_ToBool(ctx, val);
        rt->cbs.set_disabled(rt->userdata, id, b > 0 ? 1 : 0);
    } else if (strcmp(name, "autoFocus") == 0) {
        rt->cbs.listen(rt->userdata, id, 5, JS_ToBool(ctx, val) > 0);
    } else if (!strcmp(name,"keyboardType") || !strcmp(name,"returnKeyType") || !strcmp(name,"autoCapitalize") ||
               !strcmp(name,"autoComplete") || !strcmp(name,"masked") || !strcmp(name,"selectTextOnFocus") ||
               !strcmp(name,"caret") || !strcmp(name,"selectedRange") || !strcmp(name,"submitBehavior")) {
        extern bool nsh_input_config(void *,uint32_t,const char *,const char *,bool,uint32_t,uint32_t);
        bool flag=JS_IsBool(val) ? JS_ToBool(ctx,val)>0 : !strcmp(name,"caret");
        uint32_t start=0,end=0;
        if (!strcmp(name,"selectedRange") && JS_IsObject(val)) {
            JSValue a=JS_GetPropertyStr(ctx,val,"start"),b=JS_GetPropertyStr(ctx,val,"end");
            flag=JS_IsNumber(a) && JS_IsNumber(b) && !JS_ToUint32(ctx,&start,a) && !JS_ToUint32(ctx,&end,b);
            JS_FreeValue(ctx,a); JS_FreeValue(ctx,b);
        }
        const char *behavior = JS_IsString(val) ? JS_ToCString(ctx, val) : NULL;
        if (!nsh_input_config(rt->userdata,id,name,behavior,flag,start,end)) JS_ThrowOutOfMemory(ctx);
        if (strcmp(name,"submitBehavior")) { JS_FreeCString(ctx,behavior); return; }
        rt->cbs.listen(rt->userdata, id, 4, behavior && !strcmp(behavior, "submit"));
        rt->cbs.listen(rt->userdata, id, 19, behavior && !strcmp(behavior, "blurAndSubmit"));
        if (behavior) JS_FreeCString(ctx, behavior);
    } else if (!strcmp(name, "autoCorrect")) {
        rt->cbs.listen(rt->userdata, id, 18, JS_IsBool(val) && !JS_ToBool(ctx,val));
    } else if (!strcmp(name, "multiline")) {
        rt->cbs.listen(rt->userdata, id, 16, JS_ToBool(ctx,val) > 0);
    } else if (!strcmp(name, "onContentSizeChange")) {
        rt->cbs.listen(rt->userdata, id, 17, bind_indexed(ctx, &rt->input_events[NshContentSize - NshFileEnter], id, val));
    } else if (!strcmp(name, "__onPasteFiles")) {
        bind_indexed(ctx, &rt->input_events[NshPasteFiles - NshFileEnter], id, val);
    } else if (!strcmp(name, "onPaste")) {
        rt->cbs.listen(rt->userdata, id, 14, bind_indexed(ctx, &rt->input_events[NshPaste - NshFileEnter], id, val));
    } else if (!strcmp(name, "pasteBehavior")) {
        const char *behavior = JS_IsString(val) ? JS_ToCString(ctx, val) : NULL;
        rt->cbs.listen(rt->userdata, id, 15, behavior && !strcmp(behavior, "report"));
        if (behavior) JS_FreeCString(ctx, behavior);
    } else if (!strcmp(name, "pasteMaxSize")) {
        double n = -1;
        if (JS_IsNumber(val) && JS_ToFloat64(ctx, &n, val)) return;
        char json[64];
        int len = snprintf(json,sizeof(json),"{\"pasteMaxSize\":%.0f}", n >= 0 && n <= 9007199254740991.0 ? floor(n) : -1);
        nsh_editor_update(rt->userdata, id, false, json, len);
    } else if (!strcmp(name,"onKeyPress") || !strcmp(name,"onCaretMove")) {
        bool caret=name[2]=='C';
        rt->cbs.listen(rt->userdata,id,caret ? 44 : 43,
            bind_indexed(ctx,&rt->input_events[(caret ? NshCaretMove : NshKeyPress)-NshFileEnter],id,val));
    } else if (!strcmp(name, "onCompositionChange")) {
        rt->cbs.listen(rt->userdata, id, 12, bind_indexed(ctx, &rt->input_events[NshComposition - NshFileEnter], id, val));
    } else if (!strcmp(name, "readonly")) {
        rt->cbs.listen(rt->userdata, id, 13, JS_ToBool(ctx, val) > 0);
    } else if (!strcmp(name, "onFileDragEnter") || !strcmp(name, "onFileDragLeave") || !strcmp(name, "onFileDrop")) {
        int event = !strcmp(name, "onFileDrop") ? NshFileDrop :
                    !strcmp(name, "onFileDragEnter") ? NshFileEnter : NshFileLeave;
        bool enabled = bind_indexed(ctx, &rt->input_events[event - NshFileEnter], id, val);
        if (event == NshFileDrop) rt->cbs.listen(rt->userdata, id, 11, enabled);
    } else if (strcmp(name, "onSubmit") == 0 && JS_IsFunction(ctx, val)) {
        register_handler(rt, id, 3, val);
        rt->cbs.listen(rt->userdata, id, 3, 1);
    } else if (!strcmp(name, "onPressDown") || !strcmp(name, "onPressUp")) {
        int event = name[7] == 'D' ? NshPressDown : NshPressUp;
        bool enabled = bind_indexed(ctx, &rt->input_events[event - NshFileEnter], id, val);
        rt->cbs.listen(rt->userdata, id, event == NshPressDown ? 27 : 28, enabled);
    } else if (!strcmp(name,"onFocusIn") || !strcmp(name,"onFocusOut")) {
        bool enter = name[7]=='I';
        bool enabled = bind_indexed(ctx,&rt->input_events[(enter ? NshFocusIn : NshFocusOut)-NshFileEnter],id,val);
        rt->cbs.listen(rt->userdata,id,enter ? 46 : 47,enabled);
    } else if (strcmp(name, "onFocus") == 0 && JS_IsFunction(ctx, val)) {
        register_handler(rt, id, 4, val);
        rt->cbs.listen(rt->userdata, id, 29, 1);
    } else if (strcmp(name, "onBlur") == 0 && JS_IsFunction(ctx, val)) {
        register_handler(rt, id, 5, val);
        rt->cbs.listen(rt->userdata, id, 30, 1);
    } else if (strcmp(name, "maxLength") == 0) {
        uint32_t ml = 0;
        if (JS_ToUint32(ctx, &ml, val) == 0) {
            rt->cbs.set_input_max_length(rt->userdata, id, ml);
        }
    } else if (strcmp(name, "value") == 0) {
        size_t len = 0;
        const char* s = JS_ToCStringLen(ctx, &len, val);
        if (s) {
            rt->cbs.set_input_value(rt->userdata, id, s, len);
            JS_FreeCString(ctx, s);
        }
    } else if (strcmp(name, "placeholder") == 0) {
        size_t len = 0;
        JSValue path = JS_IsObject(val) ? JS_GetPropertyStr(ctx,val,"url") : JS_DupValue(ctx,val);
        const char* s = JS_IsString(path) ? JS_ToCStringLen(ctx, &len, path) : NULL;
        rt->cbs.set_input_placeholder(rt->userdata, id, s ? s : "", s ? len : 0);
        if (s) JS_FreeCString(ctx, s);
        JS_FreeValue(ctx,path);
    } else if (!strcmp(name, "blurRadius") || !strcmp(name,"fadeDuration")) {
        double value = 0;
        bool present = JS_IsNumber(val) && JS_ToFloat64(ctx,&value,val) == 0;
        rt->cbs.image_effect(rt->userdata,id,name[0] == 'f',present,(float)value);
    } else if (strcmp(name, "src") == 0) {
        size_t len = 0;
        float width = 0, height = 0;
        JSValue url = JS_UNDEFINED;
        if (JS_IsObject(val)) {
            url = JS_GetPropertyStr(ctx, val, "url");
            JSValue size = JS_GetPropertyStr(ctx, val, "size");
            if (JS_IsObject(size)) {
                read_f32_prop(ctx, size, "width", &width);
                read_f32_prop(ctx, size, "height", &height);
            }
            JS_FreeValue(ctx, size);
            val = url;
        }
        const char* s = JS_IsString(val) ? JS_ToCStringLen(ctx, &len, val) : NULL;
        rt->cbs.set_image(rt->userdata, id, s ? s : "", s ? len : 0, 255, width, height);
        if (s) JS_FreeCString(ctx, s);
        JS_FreeValue(ctx, url);
    } else if (strcmp(name, "fit") == 0) {
        uint8_t fit = 0;
        const char* s = JS_ToCString(ctx, val);
        if (s) {
            if (strcmp(s, "cover") == 0) fit = 1;
            else if (strcmp(s, "fill") == 0) fit = 2;
            JS_FreeCString(ctx, s);
        }
        rt->cbs.set_image(rt->userdata, id, NULL, 0, fit, 0, 0);
    } else if (!strncmp(name, "onTouch", 7) || !strncmp(name,"onMouse",7) ||
               !strncmp(name,"onResponder",11) || !strncmp(name,"onStartShould",13) ||
               !strncmp(name,"onMoveShould",12) || !strcmp(name,"onWheel") || !strcmp(name,"onContextMenu")) {
        bind_touch(rt, id, name, val);
    } else if (!strcmp(name,"onProgress")) {
        bind_indexed(ctx, &rt->image_handlers[4], id, val);
    } else if (!strcmp(name,"onLoadStart") || !strcmp(name,"onLoad") || !strcmp(name,"onError") || !strcmp(name,"onLoadEnd")) {
        int slot = !strcmp(name,"onLoadStart") ? 0 : !strcmp(name,"onLoad") ? 1 : !strcmp(name,"onError") ? 2 : 3;
        if (bind_indexed(ctx, &rt->image_handlers[slot], id, val))
            rt->cbs.listen(rt->userdata, id, 10, 1);
    } else if (!strcmp(name,"adjustsFontSizeToFit") || !strcmp(name,"minimumFontScale") ||
               !strcmp(name,"allowFontScaling") || !strcmp(name,"maxFontSizeMultiplier")) {
        extern bool nsh_text_fit(void *,uint32_t,uint8_t,float);
        uint8_t field = !strcmp(name,"adjustsFontSizeToFit") ? 0 : !strcmp(name,"minimumFontScale") ? 1 :
                        !strcmp(name,"allowFontScaling") ? 2 : 3;
        double value = 0;
        if (field == 0) value = JS_ToBool(ctx,val)>0;
        else if (field == 2) value = !JS_IsNull(val) && !JS_IsUndefined(val) && !JS_ToBool(ctx,val);
        else if (JS_IsNumber(val) && JS_ToFloat64(ctx,&value,val)<0) return;
        if (!nsh_text_fit(rt->userdata,id,field,value)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"onTextLayout")) {
        rt->cbs.listen(rt->userdata,id,45,bind_indexed(ctx,&rt->input_events[NshTextLayout-NshFileEnter],id,val));
    } else if (!strcmp(name, "onLayout")) {
        rt->cbs.listen(rt->userdata, id, 6, bind_indexed(ctx, &rt->layout_handlers, id, val));
    } else if (strcmp(name, "onPress") == 0) {
        rt->cbs.listen(rt->userdata, id, 0, bind_indexed(ctx,&rt->input_events[NshPressActivate - NshFileEnter],id,val));
    } else if ((strcmp(name, "onChange") == 0 || strcmp(name, "onInputChange") == 0) && JS_IsFunction(ctx, val)) {
        register_handler(rt, id, 1, val);
        rt->cbs.listen(rt->userdata, id, 1, 1);
    } else if (!strcmp(name,"viewport")) {
        extern bool nsh_list_parent(void *,uint32_t,bool);
        const char *mode = JS_IsString(val) ? JS_ToCString(ctx,val) : NULL;
        if (!nsh_list_parent(rt->userdata,id,mode && !strcmp(mode,"parent"))) JS_ThrowOutOfMemory(ctx);
        if (mode) JS_FreeCString(ctx,mode);
    } else if (!strcmp(name,"stickyHeaderIndices")) {
        extern bool nsh_sticky_indices(void *,uint32_t,const uint32_t *,size_t);
        int64_t len = 0;
        if (JS_IsArray(val) && JS_GetLength(ctx,val,&len)<0) return;
        if (len < 0 || len > UINT32_MAX) { JS_ThrowRangeError(ctx,"invalid header indices"); return; }
        uint32_t *indices = len ? js_malloc(ctx,len*sizeof(uint32_t)) : NULL;
        if (len && !indices) return;
        size_t count = 0;
        for (uint32_t i=0;i<len;i++) {
            JSValue entry = JS_GetPropertyUint32(ctx,val,i);
            if (JS_IsException(entry)) { js_free(ctx,indices); return; }
            double n;
            if (JS_IsNumber(entry) && !JS_ToFloat64(ctx,&n,entry) && n >= 0 && n <= UINT32_MAX && n == floor(n))
                indices[count++] = (uint32_t)n;
            JS_FreeValue(ctx,entry);
        }
        if (!nsh_sticky_indices(rt->userdata,id,indices,count)) JS_ThrowOutOfMemory(ctx);
        js_free(ctx,indices);
    } else if (!strcmp(name,"stickyHeaderOffset")) {
        extern bool nsh_sticky_offset(void *,uint32_t,float,uint32_t);
        double value = 0;
        if (JS_IsNumber(val)) JS_ToFloat64(ctx,&value,val);
        uint32_t binding = animated_input(ctx,val);
        if (!JS_HasException(ctx) && !nsh_sticky_offset(rt->userdata,id,isfinite((float)value)?value:0,binding)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"inverted")) {
        extern void nsh_list_inverted(void*,uint32_t,bool);
        nsh_list_inverted(rt->userdata,id,JS_ToBool(ctx,val)>0);
    } else if (!strcmp(name,"numColumns")) {
        extern void nsh_list_columns(void*,uint32_t,uint32_t);
        double n = 1;
        if (JS_IsNumber(val)) JS_ToFloat64(ctx,&n,val);
        nsh_list_columns(rt->userdata,id,n >= 1 && n <= UINT32_MAX ? (uint32_t)n : 1);
    } else if (!strcmp(name,"snapToOffsets")) {
        int64_t len = 0;
        if (JS_IsArray(val) && JS_GetLength(ctx,val,&len) < 0) return;
        if (len < 0 || len > UINT32_MAX) { JS_ThrowRangeError(ctx,"invalid snap offsets"); return; }
        float *points = len ? js_malloc(ctx,len*sizeof(float)) : NULL;
        if (len && !points) return;
        size_t count = 0;
        for (uint32_t i=0;i<len;i++) {
            JSValue entry = JS_GetPropertyUint32(ctx,val,i);
            if (JS_IsException(entry)) { js_free(ctx,points); return; }
            double number;
            if (JS_IsNumber(entry) && !JS_ToFloat64(ctx,&number,entry) && isfinite((float)number))
                points[count++] = (float)number;
            JS_FreeValue(ctx,entry);
        }
        if (!nsh_snap_offsets(rt->userdata,id,points,count)) JS_ThrowOutOfMemory(ctx);
        js_free(ctx,points);
    } else if (!strcmp(name,"snapToAlignment") || !strcmp(name,"decelerationRate")) {
        const bool align = name[0]=='s';
        const char *word = JS_IsString(val) ? JS_ToCString(ctx,val) : NULL;
        double value = 0;
        if (word) {
            if (align) value = !strcmp(word,"center") ? 1 : !strcmp(word,"end") ? 2 : 0;
            else value = !strcmp(word,"fast") ? 0.99 : !strcmp(word,"normal") ? 0.998 : 0;
            JS_FreeCString(ctx,word);
        } else if (!align && JS_IsNumber(val)) JS_ToFloat64(ctx,&value,val);
        if (!nsh_scroll_config(rt->userdata,id,align ? ScAlignment : ScRate,value,0)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"pagingEnabled") || !strcmp(name,"smoothWheel") || !strcmp(name,"disableIntervalMomentum")) {
        uint8_t field = name[0]=='p' ? ScPaging : name[0]=='s' ? ScSmooth : ScSingle;
        if (!nsh_scroll_config(rt->userdata,id,field,JS_ToBool(ctx,val)>0,0)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"contentInset") || !strcmp(name,"scrollbarInset") || !strcmp(name,"contentOffset")) {
        uint8_t field = !strcmp(name,"contentOffset") ? ScInitial : name[0] == 's' ? ScBar : ScContent;
        float points[4] = {0};
        if (JS_IsObject(val)) {
            const char *keys[4] = {"top","right","bottom","left"};
            if (field == ScInitial) {
                shadow_number(ctx,val,"y",&points[0],true);
                shadow_number(ctx,val,"x",&points[3],true);
            } else for (int k=0;k<4;k++) shadow_number(ctx,val,keys[k],&points[k],true);
        }
        if (JS_HasException(ctx)) return;
        if (!nsh_scroll_vector(rt->userdata,id,field,points)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"scrollable") || !strcmp(name,"bounces") || !strcmp(name,"scrollsToTop")) {
        uint8_t field = !strcmp(name,"scrollable") ? ScScrollable : name[0] == 'b' ? ScBounces : ScTop;
        if (!nsh_scroll_config(rt->userdata,id,field,!JS_IsBool(val) || JS_ToBool(ctx,val),0)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"keyboardShouldPersistTaps") || !strcmp(name,"keyboardDismissMode")) {
        bool tap = name[8] == 'S';
        const char *word = JS_IsString(val) ? JS_ToCString(ctx,val) : NULL;
        int policy = tap && JS_IsBool(val) && JS_ToBool(ctx,val);
        if (word) {
            if (!strcmp(word,tap ? "always" : "on-drag")) policy = 1;
            if (!strcmp(word,tap ? "handled" : "interactive")) policy = 2;
            JS_FreeCString(ctx,word);
        }
        if (!nsh_scroll_config(rt->userdata,id,tap ? ScTaps : ScDismiss,policy,0)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"scrollEventThrottle") || !strcmp(name,"wheelLineHeight") || !strcmp(name,"snapToInterval")) {
        double ms = 0;
        if (JS_IsNumber(val)) JS_ToFloat64(ctx,&ms,val);
        if (!nsh_scroll_config(rt->userdata,id,name[0] == 'w' ? ScLine : name[1] == 'n' ? ScInterval : ScThrottle,ms,0)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"refreshing") || !strcmp(name,"refreshIndicator") ||
               !strcmp(name,"pullValue") || !strcmp(name,"scrollValue")) {
        uint8_t field = !strcmp(name,"refreshing") ? ScRefreshing : !strcmp(name,"refreshIndicator") ? ScIndicator : !strcmp(name,"pullValue") ? ScPullValue : ScScrollValue;
        float value = 0;
        uint32_t binding = 0;
        if (!field) value = JS_ToBool(ctx,val) > 0;
        else if (field == ScIndicator && JS_IsObject(val)) shadow_number(ctx,val,"height",&value,false);
        else if (field >= ScPullValue) binding = animated_input(ctx,val);
        if (JS_HasException(ctx)) return;
        if (!nsh_scroll_config(rt->userdata,id,field,value,binding)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"zoomable") || !strcmp(name,"bouncesZoom") || !strcmp(name,"centerContent")) {
        uint8_t field = name[0]=='z' ? 4 : name[0]=='b' ? 5 : 6;
        bool enabled = JS_IsBool(val) ? JS_ToBool(ctx,val) : field != 6;
        if (!nsh_scroll_zoom(rt->userdata,id,field,enabled,NAN,NAN,false)) JS_ThrowOutOfMemory(ctx);
    } else if (!strcmp(name,"minimumZoomScale") || !strcmp(name,"maximumZoomScale") || !strcmp(name,"zoomScale")) {
        double scale = 1;
        if (JS_IsNumber(val)) JS_ToFloat64(ctx,&scale,val);
        uint8_t field = name[0]=='z' ? 2 : name[1]=='i' ? 0 : 1;
        if (!nsh_scroll_zoom(rt->userdata,id,field,(float)scale,NAN,NAN,false)) JS_ThrowOutOfMemory(ctx);
    } else if (strcmp(name, "horizontal") == 0) {
        rt->cbs.listen(rt->userdata, id, 24, JS_ToBool(ctx, val) > 0);
    } else if (strcmp(name, "scrollbar") == 0) {
        rt->cbs.listen(rt->userdata, id, 25, JS_IsBool(val) && !JS_ToBool(ctx, val));
    } else if (strcmp(name, "__scrollObserver") == 0) {
        rt->cbs.listen(rt->userdata, id, 26, bind_indexed(ctx, &rt->scroll_observers, id, val));
    } else if (strcmp(name, "onScroll") == 0) {
        // Resolve the old two-number signature once, before capture_scope
        // wraps the function. Scrolling never scans other nodes' handlers.
        int32_t arity = 0;
        if (JS_IsFunction(ctx, val)) {
            JSValue length = JS_GetPropertyStr(ctx, val, "length");
            int failed = JS_IsException(length) || JS_ToInt32(ctx, &arity, length);
            JS_FreeValue(ctx, length);
            if (failed) { report_callback_error(ctx, "onScroll"); return; }
        }
        bool legacy = arity >= 2;
        remove_indexed(ctx, legacy ? rt->scroll_handlers : rt->legacy_scroll_handlers, id);
        JSValue *table = legacy ? &rt->legacy_scroll_handlers : &rt->scroll_handlers;
        rt->cbs.listen(rt->userdata, id, 2, bind_indexed(ctx, table, id, val));
    }
}

#include "qjs_measure.inc"

extern uint32_t nsh_menu_typeahead(void *, uint32_t, uint32_t, const char *, size_t, bool);
static JSValue js_menu_typeahead(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t group, current;
    if (argc < 4) return JS_ThrowTypeError(ctx, "expected a menu prefix");
    if (JS_ToUint32(ctx,&group,argv[0]) || JS_ToUint32(ctx,&current,argv[1])) return JS_EXCEPTION;
    size_t len;
    const char *text = JS_ToCStringLen(ctx,&len,argv[2]);
    if (!text) return JS_EXCEPTION;
    uint32_t target = nsh_menu_typeahead(get_rt(ctx)->userdata,group,current,text,len,JS_ToBool(ctx,argv[3]));
    JS_FreeCString(ctx,text);
    return JS_NewUint32(ctx,target);
}

extern uint32_t nsh_menu_move(void *, uint32_t, uint32_t, uint32_t, uint32_t);
static JSValue js_menu_move(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t args[4] = {0};
    for (int i=0; i<argc && i<4; ++i) if (JS_ToUint32(ctx,&args[i],argv[i])) return JS_EXCEPTION;
    return JS_NewUint32(ctx,nsh_menu_move(get_rt(ctx)->userdata,args[0],args[1],args[2],args[3]));
}

extern bool nsh_snap_margin(void *,float);
static JSValue js_snap_margin(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double points;
    if (!argc || !JS_IsNumber(argv[0]) || JS_ToFloat64(ctx,&points,argv[0]) ||
        !isfinite(points) || points<0)
        return JS_ThrowTypeError(ctx,"setSnapToWindowMargin: expected a number of points, 0 or more");
    if (!nsh_snap_margin(get_rt(ctx)->userdata, fmin(points,FLT_MAX)))
        return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

extern void nsh_popup(void *, uint32_t, uint32_t, uint32_t, uint8_t, uint8_t, float, float, bool, const float *);
extern uint8_t nsh_popup_info(void *, uint32_t, float *);
static JSValue js_popup(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id, trigger, anchor, side, align;
    double gap, margin;
    if (argc < 7) return JS_ThrowTypeError(ctx,"expected popup geometry");
    if (JS_ToUint32(ctx,&id,argv[0]) || JS_ToUint32(ctx,&trigger,argv[1]) ||
        JS_ToUint32(ctx,&anchor,argv[2]) || JS_ToUint32(ctx,&side,argv[3]) ||
        JS_ToUint32(ctx,&align,argv[4]) || JS_ToFloat64(ctx,&gap,argv[5]) ||
        JS_ToFloat64(ctx,&margin,argv[6])) return JS_EXCEPTION;
    if (JS_IsUndefined(argv[6]) || JS_IsNull(argv[6])) margin = -1;
    else margin = fmax(0,margin);
    float point[4] = {0}, *at = NULL;
    if (argc >= 10 && JS_IsNumber(argv[8]) && JS_IsNumber(argv[9])) {
        double x, y;
        if (JS_ToFloat64(ctx,&x,argv[8]) || JS_ToFloat64(ctx,&y,argv[9])) return JS_EXCEPTION;
        point[0] = x;
        point[1] = y;
        if (argc >= 12 && JS_IsNumber(argv[10]) && JS_IsNumber(argv[11])) {
            double w,h;
            if (JS_ToFloat64(ctx,&w,argv[10]) || JS_ToFloat64(ctx,&h,argv[11])) return JS_EXCEPTION;
            point[2] = w;
            point[3] = h;
        }
        if (isfinite(point[0]) && isfinite(point[1]) && isfinite(point[2]) && isfinite(point[3])) at = point;
    }
    nsh_popup(get_rt(ctx)->userdata,id,trigger,anchor,side,align,gap,margin,argc > 7 && JS_ToBool(ctx,argv[7]),at);
    return JS_UNDEFINED;
}

static JSValue js_popup_info(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    if (!argc || JS_ToUint32(ctx,&id,argv[0])) return JS_EXCEPTION;
    float size[2];
    uint8_t side = nsh_popup_info(get_rt(ctx)->userdata,id,size);
    if (side > 3) return JS_NULL;
    static const char *sides[] = {"top","bottom","left","right"};
    JSValue result = JS_NewObject(ctx);
    if (JS_IsException(result)) return result;
    if (JS_SetPropertyStr(ctx,result,"placement",JS_NewString(ctx,sides[side])) < 0 ||
        JS_SetPropertyStr(ctx,result,"available",js_pair(ctx,"width","height",size)) < 0) {
        JS_FreeValue(ctx,result);
        return JS_EXCEPTION;
    }
    return result;
}

// Refs expose stable node identity without passing platform pointers into JS.
// Cleanup runs before the VM is released. A reused signal belongs to the
// most recent mount, so an older node must not clear its replacement.
static JSValue clear_node_ref(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshSignalData* sig = JS_GetOpaque(data[0], get_rt(ctx)->signal_class_id);
    JSValue empty = sig->empty_undefined ? JS_UNDEFINED : JS_NULL;
    if (!JS_IsStrictEqual(ctx, sig->value, data[1])) return JS_UNDEFINED;
    return js_signal_set(ctx, data[0], 1, &empty);
}

// As in dom::apply_ref the callback receives a node once, untracked.
// Only a writable signal needs to retain its current node until disposal.
static JSValue js_publish_ref(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    if (argc < 2 || JS_IsNull(argv[0]) || JS_IsUndefined(argv[0])) return JS_UNDEFINED;
    NshQjsRuntime* rt = get_rt(ctx);
    bool signal = JS_GetOpaque(argv[0],rt->signal_class_id) != NULL;
    if (signal) {
        JSValue clear = JS_NewCFunctionData(ctx,clear_node_ref,0,0,2,argv);
        if (JS_IsException(clear)) return clear;
        JSValue registered = js_nsh_cleanup(ctx,JS_UNDEFINED,1,&clear);
        JS_FreeValue(ctx,clear);
        if (JS_IsException(registered)) return registered;
    } else if (!JS_IsFunction(ctx,argv[0])) return JS_ThrowTypeError(ctx,"ref expects a signal or callback");
    uint8_t previous = rt->cbs.set_tracking(rt->userdata,0);
    JSValue result = signal ? js_signal_set(ctx,argv[0],1,&argv[1]) : JS_Call(ctx,argv[0],JS_UNDEFINED,1,&argv[1]);
    rt->cbs.set_tracking(rt->userdata,previous);
    return result;
}

static JSValue js_input_ref(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id;
    if (JS_ToUint32(ctx,&id,data[0])) return JS_EXCEPTION;
    if (!magic) {
        nsh_request_focus(rt->userdata,id);
        return JS_UNDEFINED;
    }
    if (magic == 4) return nsh_request_blur(rt->userdata,id) ? JS_UNDEFINED : JS_ThrowOutOfMemory(ctx);
    if (magic == 2) {
        const char cmd[] = "{\"commitComposition\":true}";
        if (!nsh_editor_update(rt->userdata,id,false,cmd,sizeof(cmd)-1)) return JS_ThrowOutOfMemory(ctx);
        return JS_UNDEFINED;
    }
    if (magic == 3) {
        if (!argc || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx,"insertText(text)");
        JSValue spec = JS_NewObject(ctx);
        if (JS_IsException(spec)) return spec;
        if (JS_SetPropertyStr(ctx,spec,"insertText",JS_DupValue(ctx,argv[0])) < 0) {
            JS_FreeValue(ctx,spec);
            return JS_EXCEPTION;
        }
        JSValue json = JS_JSONStringify(ctx,spec,JS_UNDEFINED,JS_UNDEFINED);
        JS_FreeValue(ctx,spec);
        if (JS_IsException(json)) return json;
        size_t len;
        const char *s = JS_ToCStringLen(ctx,&len,json);
        JS_FreeValue(ctx,json);
        if (!s) return JS_EXCEPTION;
        bool ok = nsh_editor_update(rt->userdata,id,false,s,len);
        JS_FreeCString(ctx,s);
        return ok ? JS_UNDEFINED : JS_ThrowOutOfMemory(ctx);
    }
    int32_t a,b;
    if (!argc) return JS_ThrowTypeError(ctx,"setSelection(start, end?)");
    if (JS_ToInt32(ctx,&a,argv[0])) return JS_EXCEPTION;
    b = a;
    if (argc > 1 && !JS_IsUndefined(argv[1]) && JS_ToInt32(ctx,&b,argv[1])) return JS_EXCEPTION;
    char json[80];
    int n = snprintf(json,sizeof(json),"{\"inputSelection\":[%d,%d]}",a,b);
    if (!nsh_editor_update(rt->userdata,id,false,json,n)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

extern bool nsh_ref_command(void *, uint32_t, uint8_t);
static JSValue js_ref_command(JSContext *ctx, JSValue self, int argc, JSValue *argv, int magic, JSValue *data) {
    uint32_t id;
    if (JS_ToUint32(ctx,&id,data[0])) return JS_EXCEPTION;
    if (!nsh_ref_command(get_rt(ctx)->userdata,id,magic)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

static JSValue set_node_ref(JSContext* ctx, uint32_t id, JSValue target, bool list, bool scroll, bool input, JSValue command) {
    if (JS_IsUndefined(target) || JS_IsNull(target)) return JS_UNDEFINED;
    NshQjsRuntime* rt = get_rt(ctx);
    NshSignalData* signal = JS_GetOpaque(target, rt->signal_class_id);
    if (!signal && !JS_IsFunction(ctx, target)) return JS_ThrowTypeError(ctx, "ref expects a signal or callback");
    JSValue node = JS_NewObject(ctx);
    if (JS_IsException(node)) return node;
    if (JS_DefinePropertyValueStr(ctx, node, "id", JS_NewUint32(ctx, id), JS_PROP_ENUMERABLE) < 0) {
        JS_FreeValue(ctx, node);
        return JS_EXCEPTION;
    }
    JSValue key = JS_NewUint32(ctx, id);
    if (JS_DefinePropertyValueStr(ctx, node, "animateLayout", JS_DupValue(ctx, rt->animate_layout), 0) < 0) {
        JS_FreeValue(ctx, node);
        return JS_EXCEPTION;
    }
    if (JS_IsFunction(ctx, command) &&
        JS_DefinePropertyValueStr(ctx, node, "command", JS_DupValue(ctx, command), 0) < 0) {
        JS_FreeValue(ctx, node);
        return JS_EXCEPTION;
    }
    JSValue measure = JS_NewCFunctionData(ctx, js_measure, 0, 0, 1, &key);
    if (JS_IsException(measure) || JS_DefinePropertyValueStr(ctx, node, "measure", measure, 0) < 0) {
        JS_FreeValue(ctx, node);
        return JS_EXCEPTION;
    }
    {
        const char *methods[] = {"focus","setSelection","commitComposition","insertText","blur"};
        for (int i = 0; i < 5; ++i) {
            if (!input && i != 0 && i != 4) continue;
            JSValue fn = JS_NewCFunctionData(ctx, js_input_ref, i == 1 || i == 3, i, 1, &key);
            // Composite refs can forward focus to a different inner control.
            if (JS_IsException(fn) || JS_DefinePropertyValueStr(ctx, node, methods[i], fn, JS_PROP_WRITABLE) < 0) {
                JS_FreeValue(ctx, node);
                return JS_EXCEPTION;
            }
        }
    }
    if (scroll || list) {
        const char *methods[] = {"scrollTo", "scrollToIndex", "scrollToOffset", "scrollToEnd","zoomTo"};
        for (int i = 0; i < 5; ++i) {
            if (list ? i==4 : (i==1 || i==2)) continue;
            JSValue fn = JS_NewCFunctionData(ctx, js_scroll_to, 1, i, 1, &key);
            if (JS_IsException(fn) || JS_DefinePropertyValueStr(ctx, node, methods[i], fn, 0) < 0) {
                JS_FreeValue(ctx, node);
                return JS_EXCEPTION;
            }
        }
    }
    if (list) {
        JSValue position = JS_NewCFunctionData(ctx, js_measure, 0, 1, 1, &key);
        if (JS_IsException(position) || JS_DefinePropertyValueStr(ctx, node, "measureScrollPosition", position, 0) < 0) {
            JS_FreeValue(ctx, node);
            return JS_EXCEPTION;
        }
    }
    JSValue reveal = JS_NewCFunctionData(ctx,js_reveal,1,0,1,&key);
    if (JS_IsException(reveal) || JS_DefinePropertyValueStr(ctx,node,"reveal",reveal,0)<0) {
        JS_FreeValue(ctx,node);
        return JS_EXCEPTION;
    }
    const char *actions[] = { "selectAll","clearSelection" };
    for (int i=0;i<2;i++) {
        JSValue fn = JS_NewCFunctionData(ctx,js_ref_command,0,i+1,1,&key);
        if (JS_IsException(fn) || JS_DefinePropertyValueStr(ctx,node,actions[i],fn,0)<0) {
            JS_FreeValue(ctx,node);
            return JS_EXCEPTION;
        }
    }
    JSValue data[] = { target, node };
    JSValue result = js_publish_ref(ctx, JS_UNDEFINED, 2, data);
    JS_FreeValue(ctx, node);
    return result;
}

static JSValue js_rt_prop(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 3 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    const char* name = JS_ToCString(ctx, argv[1]);
    if (!name) return JS_EXCEPTION;
    if (!strcmp(name, "ref")) {
        JS_FreeCString(ctx, name);
        return set_node_ref(ctx, id, argv[2], argc > 3 && JS_IsBool(argv[3]) && JS_ToBool(ctx, argv[3]), argc > 3 && JS_IsString(argv[3]), argc > 3 && JS_IsNumber(argv[3]), argc > 3 ? argv[3] : JS_UNDEFINED);
    }
    apply_rt_prop(ctx, rt, id, name, argv[2]);
    JS_FreeCString(ctx, name);
    return JS_HasException(ctx) ? JS_EXCEPTION : JS_UNDEFINED;
}

// Arguments stay rooted by the active QuickJS call until probe_binding
// returns. Only a retained subscriber needs a JS function and scope handle.
typedef struct {
    JSContext* ctx;
    JSCFunctionData* call;
    int magic, count;
    JSValue* data;
} Binding;

void qjs_binding_run(void* ptr) {
    Binding* b = ptr;
    JSValue result = b->call(b->ctx, JS_UNDEFINED, 0, NULL, b->magic, b->data);
    // The first run inherits the active scope without allocating call_scoped.
    // Deliver failures to the same boundary as subsequent invocations.
    if (JS_IsException(result)) {
        JSValue scope = get_rt(b->ctx)->scope;
        if (!JS_IsNull(scope)) result = catch_boundary(b->ctx, scope);
    }
    if (JS_IsException(result)) report_callback_error(b->ctx, "effect");
    else JS_FreeValue(b->ctx, result);
}

int qjs_binding_save(void* ptr, uint32_t* handle) {
    Binding* b = ptr;
    JSValue cb = JS_NewCFunctionData(b->ctx, b->call, 0, b->magic, b->count, b->data);
    if (JS_IsException(cb)) return -1;
    JSValue res = save_effect(b->ctx, cb, handle);
    JS_FreeValue(b->ctx, cb);
    return JS_IsException(res) ? -1 : 0;
}

static JSValue probe_binding(JSContext* ctx, JSCFunctionData* call, int magic, int count, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    Binding b = { ctx, call, magic, count, data };
    if (rt->cbs.probe_binding(rt->userdata, &b))
        return JS_HasException(ctx) ? JS_EXCEPTION : JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

static JSValue js_rt_bind_prop_cb(JSContext* ctx, JSValue this_val, int argc, JSValue* argv, int magic, JSValue* func_data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    JS_ToUint32(ctx, &id, func_data[0]);
    const char* name = JS_ToCString(ctx, func_data[1]);
    if (!name) return JS_EXCEPTION;
    JSValue val = magic ? JS_GetPropertyStr(ctx, func_data[2], name)
                        : JS_Call(ctx, func_data[2], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(val)) {
        JS_FreeCString(ctx, name);
        return val;
    }
    apply_rt_prop(ctx, rt, id, magic == 2 ? "class" : magic == 3 ? "style" : name, val);
    JS_FreeValue(ctx, val);
    JS_FreeCString(ctx, name);
    return JS_HasException(ctx) ? JS_EXCEPTION : JS_UNDEFINED;
}

static JSValue js_rt_bind_prop(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    if (argc < 3 || !JS_IsFunction(ctx, argv[2])) return JS_ThrowTypeError(ctx, "bindProp(id, name, fn)");
    return probe_binding(ctx, js_rt_bind_prop_cb, 0, 3, argv);
}

// Copy descriptors, never values read through getters. The last occurrence
// wins even when an earlier source was frozen or had a throwing getter.
static void free_descriptor(JSContext* ctx, JSPropertyDescriptor* d) {
    JS_FreeValue(ctx, d->value);
    JS_FreeValue(ctx, d->getter);
    JS_FreeValue(ctx, d->setter);
}

static int copy_props(JSContext* ctx, JSValue source, JSValue rest, JSValue keys, JSValue picked) {
    if (!JS_IsObject(source)) return 0;
    JSPropertyEnum* names;
    uint32_t count;
    int flags = JS_GPN_STRING_MASK | JS_GPN_SYMBOL_MASK | JS_GPN_ENUM_ONLY;
    if (JS_GetOwnPropertyNames(ctx, &names, &count, source, flags) < 0) return -1;
    int result = 0;
    for (uint32_t i = 0; i < count; i++) {
        JSAtom key = names[i].atom;
        JSPropertyDescriptor d;
        int found = JS_GetOwnProperty(ctx, &d, source, key);
        if (found < 0) { result = -1; break; }
        if (!found) continue;
        JSValue target = !JS_IsUndefined(keys) && JS_HasProperty(ctx, keys, key) ? picked : rest;
        int attrs = JS_PROP_HAS_CONFIGURABLE | JS_PROP_CONFIGURABLE |
                    JS_PROP_HAS_ENUMERABLE | JS_PROP_ENUMERABLE | JS_PROP_THROW;
        attrs |= (d.flags & JS_PROP_GETSET) ? JS_PROP_HAS_GET | JS_PROP_HAS_SET
                                           : JS_PROP_HAS_VALUE | JS_PROP_HAS_WRITABLE | JS_PROP_WRITABLE;
        int defined = JS_DefineProperty(ctx, target, key, d.value, d.getter, d.setter, attrs);
        free_descriptor(ctx, &d);
        if (defined < 0) { result = -1; break; }
    }
    JS_FreePropertyEnum(ctx, names, count);
    return result;
}

static JSValue js_rt_merge(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    JSValue result = JS_NewObject(ctx);
    if (JS_IsException(result)) return result;
    for (int i = 0; i < argc; i++) {
        if (copy_props(ctx, argv[i], result, JS_UNDEFINED, JS_UNDEFINED) < 0) {
            JS_FreeValue(ctx, result);
            return JS_EXCEPTION;
        }
    }
    return result;
}

static JSValue js_nsh_split(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    if (argc < 2 || !JS_IsArray(argv[1])) return JS_ThrowTypeError(ctx, "split(props, keys)");
    int64_t n;
    if (JS_GetLength(ctx, argv[1], &n) < 0) return JS_EXCEPTION;
    if (n > 1000000) return JS_ThrowRangeError(ctx, "Too many split keys");
    // Null prototype gives constant-time membership even for inherited names.
    JSValue keys = JS_NewObjectProto(ctx, JS_NULL);
    if (JS_IsException(keys)) return keys;
    JSValue pair[] = { JS_UNDEFINED, JS_UNDEFINED };
    for (uint32_t i = 0; i < n; i++) {
        JSValue key = JS_GetPropertyUint32(ctx, argv[1], i);
        if (JS_IsException(key)) goto fail;
        JSAtom atom = JS_ValueToAtom(ctx, key);
        JS_FreeValue(ctx, key);
        if (atom == JS_ATOM_NULL) goto fail;
        int rc = JS_DefinePropertyValue(ctx, keys, atom, JS_TRUE, JS_PROP_C_W_E | JS_PROP_THROW);
        JS_FreeAtom(ctx, atom);
        if (rc < 0) goto fail;
    }
    for (int i = 0; i < 2; i++) {
        pair[i] = JS_NewObject(ctx);
        if (JS_IsException(pair[i])) goto fail;
    }
    if (copy_props(ctx, argv[0], pair[1], keys, pair[0]) < 0) goto fail;
    JS_FreeValue(ctx, keys);
    return JS_NewArrayFrom(ctx, 2, pair);
fail:
    JS_FreeValue(ctx, pair[0]);
    JS_FreeValue(ctx, pair[1]);
    JS_FreeValue(ctx, keys);
    return JS_EXCEPTION;
}

// A static field takes the ordinary one-shot path. A getter subscribes just
// its own binding. Never invoke a children getter to enumerate host props.
// Apps with plain Scroll nodes need not load the base component module.
// Once installed, the factory attaches in the current reactive owner.
static JSValue js_rt_scrollbars(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (argc && JS_IsFunction(ctx,argv[0])) {
        JS_FreeValue(ctx,rt->mount_scrollbars);
        rt->mount_scrollbars = JS_DupValue(ctx,argv[0]);
        return JS_UNDEFINED;
    }
    if (JS_IsUndefined(rt->mount_scrollbars)) return JS_UNDEFINED;
    return JS_Call(ctx,rt->mount_scrollbars,JS_UNDEFINED,argc,argv);
}

static JSValue js_rt_spread(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    bool scroll = argc > 2 && JS_IsString(argv[2]);
    JSValue content = scroll ? argv[0] : JS_UNDEFINED;
    if (argc < 2 || !JS_IsObject(argv[1])) return JS_DupValue(ctx, content);
    bool wrapped = false;
    JSPropertyEnum* names;
    uint32_t count;
    JSValue props = argv[1];
    if (JS_GetOwnPropertyNames(ctx, &names, &count, props, JS_GPN_STRING_MASK | JS_GPN_ENUM_ONLY) < 0)
        return JS_EXCEPTION;
    JSValue result = JS_UNDEFINED;
    for (uint32_t i = 0; i < count; i++) {
        JSAtom atom = names[i].atom;
        const char* name = JS_AtomToCString(ctx, atom);
        if (!name) { result = JS_EXCEPTION; break; }
        bool skip = !strcmp(name, "children") || (scroll && !strcmp(name,"scrollbar"));
        bool ref = !strcmp(name, "ref");
        int part = scroll && !strcmp(name, "contentClass") ? 2 :
                   scroll && !strcmp(name, "contentStyle") ? 3 : 0;
        JS_FreeCString(ctx, name);
        if (part && !wrapped) {
            NshQjsRuntime* rt = get_rt(ctx);
            uint32_t parent;
            if (JS_ToUint32(ctx, &parent, argv[0])) { result = JS_EXCEPTION; break; }
            uint32_t id = rt->cbs.create_node(rt->userdata, 0);
            rt->cbs.insert_node(rt->userdata, parent, id, 0, 0);
            content = JS_NewUint32(ctx, id);
            wrapped = true;
        }
        JSValue target = part ? content : argv[0];
        if (skip) continue;
        JSPropertyDescriptor d;
        int found = JS_GetOwnProperty(ctx, &d, props, atom);
        if (found < 0) { result = JS_EXCEPTION; break; }
        if (!found) continue;
        JSValue key = part && !(d.flags & JS_PROP_GETSET) ?
            JS_NewString(ctx, part == 2 ? "class" : "style") : JS_AtomToValue(ctx, atom);
        if (JS_IsException(key)) {
            result = JS_EXCEPTION;
        } else if ((d.flags & JS_PROP_GETSET) && !ref) {
            JSValue data[] = {target, key, props};
            result = probe_binding(ctx, js_rt_bind_prop_cb, part ? part : 1, 3, data);
        } else {
            if (d.flags & JS_PROP_GETSET) d.value = JS_GetProperty(ctx, props, atom);
            JSValue args[] = {target, key, d.value, argc > 2 ? argv[2] : JS_UNDEFINED};
            result = JS_IsException(d.value) ? JS_EXCEPTION : js_rt_prop(ctx, JS_UNDEFINED, 4, args);
        }
        JS_FreeValue(ctx, key);
        free_descriptor(ctx, &d);
        if (JS_IsException(result)) break;
        JS_FreeValue(ctx, result);
        result = JS_UNDEFINED;
    }
    JS_FreePropertyEnum(ctx, names, count);
    if (scroll && !JS_IsException(result)) {
        JS_FreeValue(ctx,result);
        result = js_rt_scrollbars(ctx,JS_UNDEFINED,2,argv);
    }
    if (JS_IsException(result)) return result;
    JS_FreeValue(ctx,result);
    return JS_DupValue(ctx, content);
}

static JSValue js_rt_bind_text_cb(JSContext* ctx, JSValue this_val, int argc, JSValue* argv, int magic, JSValue* func_data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    JS_ToUint32(ctx, &id, func_data[0]);
    JSValue val = JS_Call(ctx, func_data[1], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(val)) return val;
    if (JS_IsNull(val) || JS_IsUndefined(val)) {
        rt->cbs.set_text(rt->userdata, id, "", 0);
        return JS_UNDEFINED;
    }
    size_t len = 0;
    const char* s = JS_ToCStringLen(ctx, &len, val);
    JS_FreeValue(ctx, val);
    if (!s) return JS_EXCEPTION;
    rt->cbs.set_text(rt->userdata, id, s, len);
    JS_FreeCString(ctx, s);
    return JS_UNDEFINED;
}

static JSValue js_rt_bind_text(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    if (argc < 2 || !JS_IsFunction(ctx, argv[1])) return JS_ThrowTypeError(ctx, "bindText(id, fn)");
    return probe_binding(ctx, js_rt_bind_text_cb, 0, 2, argv);
}

static JSValue js_rt_cond_cb(JSContext* ctx, JSValue this_val, int argc, JSValue* argv, int magic, JSValue* func_data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t parent = 0, anchor = 0;
    JS_ToUint32(ctx, &parent, func_data[0]);
    JS_ToUint32(ctx, &anchor, func_data[1]);

    JSValue cond_val = JS_Call(ctx, func_data[2], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(cond_val)) return JS_EXCEPTION;
    int show = JS_ToBool(ctx, cond_val) > 0 ? 1 : 0;

    JSValue state_obj = func_data[5];
    int32_t last = -1;
    uint64_t branch_owner = 0;
    JSValue lv = JS_GetPropertyStr(ctx, state_obj, "last");
    JS_ToInt32(ctx, &last, lv);
    JS_FreeValue(ctx, lv);
    if (last == show) {
        // A truthy-to-truthy change keeps the branch owner and only updates
        // consumers of the child accessor.
        if (show) {
            JSValue access = JS_GetPropertyStr(ctx, state_obj, "access");
            if (!JS_IsUndefined(access)) js_signal_set(ctx, access, 1, &cond_val);
            JS_FreeValue(ctx, access);
        }
        JS_FreeValue(ctx, cond_val);
        return JS_UNDEFINED;
    }
    if (!show) JS_SetPropertyStr(ctx, state_obj, "access", JS_UNDEFINED);

    JSValue ov = JS_GetPropertyStr(ctx, state_obj, "owner");
    if (JS_IsBigInt(ov)) JS_ToBigUint64(ctx, &branch_owner, ov);
    JS_FreeValue(ctx, ov);
    if (branch_owner != 0) {
        rt->cbs.owner_dispose(rt->userdata, branch_owner);
    }

    JS_SetPropertyStr(ctx, state_obj, "last", JS_NewInt32(ctx, show));
    if (!anchor && !show) {
        JS_SetPropertyStr(ctx, state_obj, "owner", JS_NewUint32(ctx, 0));
        JS_FreeValue(ctx, cond_val);
        return JS_UNDEFINED;
    }
    uint64_t new_owner = rt->cbs.owner_create(rt->userdata);
    if (!new_owner) {
        JS_FreeValue(ctx, cond_val);
        return JS_ThrowOutOfMemory(ctx);
    }
    JS_SetPropertyStr(ctx, state_obj, "owner", JS_NewBigUint64(ctx, new_owner));

    uint64_t prev_owner = rt->cbs.owner_enter(rt->userdata, new_owner);
    JSValue branch_fn = show ? func_data[3] : func_data[4];
    if (JS_IsFunction(ctx, branch_fn)) {
        uint8_t tracking = rt->cbs.set_tracking(rt->userdata, 0);
        JSValue res = JS_Call(ctx, branch_fn, JS_UNDEFINED, 0, NULL);
        if (show && JS_IsFunction(ctx, res)) {
            JSValue child = res;
            JSValue access = js_nsh_signal(ctx, JS_UNDEFINED, 1, &cond_val);
            if (!JS_IsException(access)) {
                JS_SetPropertyStr(ctx, state_obj, "access", JS_DupValue(ctx, access));
                res = JS_Call(ctx, child, JS_UNDEFINED, 1, &access);
                JS_FreeValue(ctx, access);
            } else res = JS_EXCEPTION;
            JS_FreeValue(ctx, child);
        }
        rt->cbs.set_tracking(rt->userdata, tracking);
        if (JS_IsException(res)) {
            JS_FreeValue(ctx, cond_val);
            rt->cbs.owner_leave(rt->userdata, prev_owner);
            return res;
        }
        rt_insert_one(ctx, rt, parent, res, anchor, anchor != 0);
        JS_FreeValue(ctx, res);
    }
    JS_FreeValue(ctx, cond_val);
    rt->cbs.owner_leave(rt->userdata, prev_owner);
    return JS_UNDEFINED;
}

// A child expression may return a fresh subtree on every write. Its
// factory runs tracked, with nested components and bindings establishing
// their own tracking scopes. Reclaim the previous branch before rebuilding.
static JSValue js_rt_child_cb(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t parent = 0, anchor = 0;
    uint64_t owner = 0;
    JS_ToUint32(ctx, &parent, data[0]);
    JS_ToUint32(ctx, &anchor, data[1]);
    JSValue old = JS_GetPropertyStr(ctx, data[5], "owner");
    if (JS_IsBigInt(old)) JS_ToBigUint64(ctx, &owner, old);
    JS_FreeValue(ctx, old);
    if (owner) rt->cbs.owner_dispose(rt->userdata, owner);
    owner = rt->cbs.owner_create(rt->userdata);
    JS_SetPropertyStr(ctx, data[5], "owner", JS_NewBigUint64(ctx, owner));
    if (!owner) return JS_ThrowOutOfMemory(ctx);
    uint64_t prev = rt->cbs.owner_enter(rt->userdata, owner);
    JSValue child = JS_Call(ctx, data[2], JS_UNDEFINED, 0, NULL);
    if (!JS_IsException(child)) rt_insert_one(ctx, rt, parent, child, anchor, anchor != 0);
    rt->cbs.owner_leave(rt->userdata, prev);
    if (JS_IsException(child)) return child;
    JS_FreeValue(ctx, child);
    return JS_UNDEFINED;
}

// An empty region marks an insertion point. It is neither a visible
// element nor a sibling for structural selectors.
static uint32_t create_anchor(NshQjsRuntime *rt) {
    uint32_t id = rt->cbs.create_node(rt->userdata, 7);
    NshJsStyle st = { .has_display = 1, .display = 2 };
    rt->cbs.set_style(rt->userdata,id,&st);
    return id;
}

static JSValue js_rt_region(JSContext* ctx, int argc, JSValue* argv, int dynamic, uint32_t before) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t parent = 0;
    if (argc < 3 || JS_ToUint32(ctx, &parent, argv[0])) return JS_EXCEPTION;

    // Floating portals append on demand. No placeholder view, layout
    // node or child owner is needed for each dormant tooltip in a list.
    uint32_t anchor = 0;
    if (dynamic ? !JS_ToBool(ctx, argv[2]) : (argc < 5 || !JS_ToBool(ctx, argv[4]))) {
        anchor = create_anchor(rt);
        rt->cbs.insert_node(rt->userdata, parent, anchor, before, before != 0);
    }

    JSValue state_obj = JS_NewObject(ctx);
    JS_SetPropertyStr(ctx, state_obj, "last", JS_NewInt32(ctx, -1));
    JS_SetPropertyStr(ctx, state_obj, "owner", JS_NewUint32(ctx, 0));

    JSValue data[6] = {
        JS_NewUint32(ctx, parent),
        JS_NewUint32(ctx, anchor),
        argv[1],
        argv[2],
        (argc >= 4) ? argv[3] : JS_NULL,
        state_obj,
    };
    JSValue cb = JS_NewCFunctionData(ctx, dynamic ? js_rt_child_cb : js_rt_cond_cb, 0, 0, 6, data);
    JS_FreeValue(ctx, data[0]);
    JS_FreeValue(ctx, data[1]);
    JS_FreeValue(ctx, state_obj);

    JSValue res = js_nsh_effect(ctx, JS_UNDEFINED, 1, &cb);
    JS_FreeValue(ctx, cb);
    return res;
}

static JSValue js_rt_cond(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    return js_rt_region(ctx, argc, argv, 0, 0);
}

static JSValue js_rt_child(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    if (argc < 2 || !JS_IsFunction(ctx, argv[1])) return JS_ThrowTypeError(ctx, "child(parent, factory)");
    JSValue args[] = {argv[0], argv[1], argc >= 3 ? argv[2] : JS_FALSE};
    return js_rt_region(ctx, 3, args, 1, 0);
}

#include "qjs_boundary.inc"

static JSValue js_rt_component(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    if (argc < 1 || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "component(fn, props)");
    JSValue props = (argc >= 2) ? argv[1] : JS_UNDEFINED;
    // A component is constructed once. Its bindings establish their own
    // dependencies even when invoked inside a conditional or list effect.
    NshQjsRuntime* rt = get_rt(ctx);
    uint8_t prior = rt->cbs.set_tracking(rt->userdata, 0);
    rt->render_depth++;
    JSValue result = JS_Call(ctx, argv[0], JS_UNDEFINED, (argc >= 2) ? 1 : 0, &props);
    rt->render_depth--;
    rt->cbs.set_tracking(rt->userdata, prior);
    return result;
}

static uint32_t rt_first_node_id(JSContext* ctx, JSValue val) {
    if (JS_IsUndefined(val) || JS_IsNull(val) || JS_IsBool(val)) return 0;
    if (JS_IsArray(val)) {
        JSValue len_v = JS_GetPropertyStr(ctx, val, "length");
        uint32_t len = 0;
        JS_ToUint32(ctx, &len, len_v);
        JS_FreeValue(ctx, len_v);
        for (uint32_t i = 0; i < len; i++) {
            JSValue item = JS_GetPropertyUint32(ctx, val, i);
            uint32_t id = rt_first_node_id(ctx, item);
            JS_FreeValue(ctx, item);
            if (id > 0) return id;
        }
        return 0;
    }
    uint32_t id = 0;
    if (JS_ToUint32(ctx, &id, val) == 0 && id > 0) return id;
    return 0;
}

#include "qjs_each.inc"

// Value-position If and Each use the same tracked reads as compiled tags.
// Only the selected branch reads its children, under the new branch owner.
static JSValue control_prop(JSContext *ctx, JSValue self, int argc, JSValue *argv, int index, JSValue *data) {
    static const char *const names[] = {"when", "children", "else", "of"};
    return JS_GetPropertyStr(ctx, data[0], names[index]);
}

static JSValue control_component(JSContext *ctx, JSValue self, int argc, JSValue *argv, int each) {
    if (!argc || !JS_IsObject(argv[0])) return JS_ThrowTypeError(ctx, "expected component props");
    NshQjsRuntime *rt = get_rt(ctx);
    JSValue args[5] = { JS_UNDEFINED, JS_UNDEFINED, JS_UNDEFINED, JS_UNDEFINED, JS_TRUE };
    JSValue result = JS_EXCEPTION;
    for (int i = 1; i <= 3; ++i) {
        if (each && i > 1) args[i] = JS_GetPropertyStr(ctx, argv[0], i == 2 ? "key" : "children");
        else args[i] = JS_NewCFunctionData(ctx, control_prop, 0, each ? 3 : i-1, 1, argv);
        if (JS_IsException(args[i])) goto done;
    }
    args[0] = JS_NewUint32(ctx, rt->cbs.create_node(rt->userdata, 7));
    JSValue effect = each ? js_rt_each(ctx, self, 5, args) : js_rt_cond(ctx, self, 4, args);
    if (!JS_IsException(effect)) result = JS_DupValue(ctx, args[0]);
    JS_FreeValue(ctx, effect);
done:
    for (int i = 0; i <= 3; ++i) JS_FreeValue(ctx, args[i]);
    return result;
}

static const JSCFunctionListEntry control_globals[] = {
    JS_CFUNC_MAGIC_DEF("If", 1, control_component, 0),
    JS_CFUNC_MAGIC_DEF("Each", 1, control_component, 1),
};

static NshListState* find_list_state(NshQjsRuntime* rt, uint32_t list_id) {
    for (size_t i = 0; i < rt->lists_len; i++) {
        if (rt->lists[i].list_id == list_id) return &rt->lists[i];
    }
    return NULL;
}

static void free_list_state_fields(JSContext* ctx, NshListState* ls) {
    JS_FreeValue(ctx, ls->previous);
    JS_FreeValue(ctx, ls->key);
    for (int i = 0; i < 2; i++) JS_FreeValue(ctx, ls->load[i]);
    JS_FreeValue(ctx, ls->items_fn);
    JS_FreeValue(ctx, ls->render_fn);
    JS_FreeValue(ctx, ls->separator);
    JS_FreeValue(ctx, ls->viewable);
    for (size_t j = 0; j < ls->slots_len; j++) {
        if (ls->slots[j].created) {
            JS_FreeValue(ctx, ls->slots[j].index_sig_val);
            JS_FreeValue(ctx, ls->slots[j].item_memo);
        }
    }
    free(ls->slots);
    ls->slots = NULL;
    ls->slots_len = 0;
    ls->slots_cap = 0;
}

static int list_length(JSContext* ctx, JSValue source, uint32_t* total) {
    *total = 0;
    if (JS_IsUndefined(source) || JS_IsNull(source)) return 0;
    int64_t len;
    if (JS_GetLength(ctx, source, &len) < 0) return -1;
    if (len < 0 || len > UINT32_MAX) {
        JS_ThrowRangeError(ctx, "invalid List source length");
        return -1;
    }
    *total = (uint32_t)len;
    return 0;
}

// Never materialize an indexed source to discover a splice. Its tuple
// describes the changed interval in the two snapshots, including removals.
static int indexed_change(JSContext *ctx, JSValue previous, JSValue source,
                          uint32_t old_count, uint32_t count, bool configured,
                          uint32_t *at, uint32_t *removed) {
    JSValue diff = JS_GetPropertyStr(ctx, source, "spliceFrom");
    if (JS_IsException(diff)) return -1;
    if (JS_IsUndefined(diff)) return 0;
    if (!JS_IsFunction(ctx, diff)) {
        JS_FreeValue(ctx, diff);
        JS_ThrowTypeError(ctx, "List source spliceFrom must be a function");
        return -1;
    }
    if (!configured) { JS_FreeValue(ctx, diff); return 0; }
    JSValue tuple = JS_Call(ctx, diff, source, 1, &previous);
    JS_FreeValue(ctx, diff);
    if (JS_IsException(tuple)) return -1;
    if (JS_IsUndefined(tuple)) return 0;
    uint32_t parts[3];
    int64_t len = 0;
    bool valid = JS_IsArray(tuple) && JS_GetLength(ctx, tuple, &len) == 0 && len == 3;
    for (uint32_t i = 0; valid && i < 3; i++) {
        JSValue v = JS_GetPropertyUint32(ctx, tuple, i);
        double n;
        valid = JS_IsNumber(v) && !JS_ToFloat64(ctx, &n, v) && n >= 0 && n <= UINT32_MAX && n == floor(n);
        if (valid) parts[i] = (uint32_t)n;
        JS_FreeValue(ctx, v);
    }
    JS_FreeValue(ctx, tuple);
    if (!valid || parts[0] > old_count || parts[1] > old_count - parts[0] ||
        (uint64_t)old_count - parts[1] + parts[2] != count) {
        if (!JS_HasException(ctx)) JS_ThrowRangeError(ctx, "invalid List spliceFrom result");
        return -1;
    }
    *at = parts[0];
    *removed = parts[1];
    return 1;
}

static int same_list_key(JSContext *ctx, JSValue previous, JSValue source, JSValue key,
                         uint32_t old_index, uint32_t new_index) {
    JSValue a = JS_GetPropertyUint32(ctx, previous, old_index);
    JSValue b = JS_IsException(a) ? JS_EXCEPTION : JS_GetPropertyUint32(ctx, source, new_index);
    if (!JS_IsException(b) && JS_IsFunction(ctx, key) &&
        !(old_index == new_index && JS_IsStrictEqual(ctx, a, b))) {
        JSValue left[] = {a, JS_NewUint32(ctx, old_index)};
        JSValue right[] = {b, JS_NewUint32(ctx, new_index)};
        a = JS_Call(ctx, key, JS_UNDEFINED, 2, left);
        b = JS_IsException(a) ? JS_EXCEPTION : JS_Call(ctx, key, JS_UNDEFINED, 2, right);
        JS_FreeValue(ctx, left[0]);
        JS_FreeValue(ctx, right[0]);
    }
    int same = JS_IsException(a) || JS_IsException(b) ? -1 : JS_IsStrictEqual(ctx, a, b);
    JS_FreeValue(ctx, a);
    JS_FreeValue(ctx, b);
    return same;
}

// Same-length array updates stay on the reactive cell path. For structural
// edits, preserve both the common prefix and the common suffix, as nsh does.
static int list_change(JSContext *ctx, JSValue previous, JSValue source, JSValue key,
                       uint32_t old_count, uint32_t count, bool configured,
                       uint32_t *at, uint32_t *removed) {
    *at = 0;
    *removed = old_count;
    if (!JS_IsObject(source)) return 0;
    if (!JS_IsArray(source))
        return indexed_change(ctx, previous, source, old_count, count, configured, at, removed);
    if (!old_count || old_count == count || !JS_IsArray(previous)) return 0;
    uint32_t prefix = 0, suffix = 0, common = old_count < count ? old_count : count;
    while (prefix < common) {
        int same = same_list_key(ctx, previous, source, key, prefix, prefix);
        if (same < 0) return -1;
        if (!same) break;
        prefix++;
    }
    while (suffix < common - prefix) {
        int same = same_list_key(ctx, previous, source, key, old_count - suffix - 1, count - suffix - 1);
        if (same < 0) return -1;
        if (!same) break;
        suffix++;
    }
    *at = prefix;
    *removed = old_count - prefix - suffix;
    return 1;
}

extern bool nsh_observe_list(void*, uint32_t, float, float);
static JSValue js_observe_list(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t id;
    if (argc < 3 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    double item = 0, area = -1;
    if (JS_IsObject(argv[1]) &&
        (!scroll_number(ctx, argv[1], "itemVisibleThreshold", &item, false) ||
         !scroll_number(ctx, argv[1], "viewAreaCoverageThreshold", &area, false))) return JS_EXCEPTION;
    NshListState *ls = find_list_state(rt, id);
    if (!ls) return JS_UNDEFINED;
    JS_FreeValue(ctx, ls->viewable);
    ls->viewable = capture_scope(ctx, argv[2]);
    if (JS_IsException(ls->viewable)) return JS_EXCEPTION;
    if (!nsh_observe_list(rt->userdata, id, item, area)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

void qjs_rt_list_size(NshQjsRuntime *rt, uint32_t id, float w, float h) {
    JSContext *ctx = rt->ctx;
    JSValue table = rt->input_events[NshContentSize-NshFileEnter];
    if (JS_IsUndefined(table)) return;
    JSValue fn = JS_GetPropertyUint32(ctx, table, id);
    if (JS_IsUndefined(fn)) return;
    JSValue info = JS_NewObject(ctx);
    JSValue result = JS_EXCEPTION;
    if (!JS_IsException(fn) && !JS_IsException(info) &&
        JS_SetPropertyStr(ctx, info, "size", js_pair(ctx, "width", "height", (float[]){w,h})) >= 0)
        result = invoke_callback(ctx, fn, 1, &info);
    if (JS_IsException(result)) report_callback_error(ctx, "list content size");
    JS_FreeValue(ctx, result);
    JS_FreeValue(ctx, info);
    JS_FreeValue(ctx, fn);
}

void qjs_rt_list_edge(NshQjsRuntime* rt, uint32_t id, uint8_t flags, uint32_t start, uint32_t end) {
    if (flags & 8) {
        JSContext *ctx = rt->ctx;
        JSValue table = rt->input_events[NshPrefetch-NshFileEnter];
        if (JS_IsUndefined(table)) return;
        JSValue fn = JS_GetPropertyUint32(ctx,table,id);
        if (JS_IsUndefined(fn)) return;
        JSValue info = JS_NewObject(ctx);
        if (JS_IsException(info)) {
            JS_FreeValue(ctx,fn);
            report_callback_error(ctx,"list prefetch");
            return;
        }
        JS_SetPropertyStr(ctx,info,"first",JS_NewUint32(ctx,start));
        JS_SetPropertyStr(ctx,info,"last",JS_NewUint32(ctx,end-1));
        JSValue result = invoke_callback(ctx,fn,1,&info);
        if (JS_IsException(result)) report_callback_error(ctx,"list prefetch");
        JS_FreeValue(ctx,result);
        JS_FreeValue(ctx,info);
        JS_FreeValue(ctx,fn);
        return;
    }
    if (flags & 4) {
        NshListState *ls = find_list_state(rt, id);
        if (ls && JS_IsFunction(rt->ctx, ls->viewable)) {
            JSContext *ctx = rt->ctx;
            JSValue args[] = {JS_NewUint32(ctx,start), JS_NewUint32(ctx,end),
                              JS_DupValue(ctx,ls->items_fn), JS_DupValue(ctx,ls->key)};
            JSValue result = invoke_callback(ctx, ls->viewable, 4, args);
            if (JS_IsException(result)) report_callback_error(ctx, "viewability");
            JS_FreeValue(ctx,result);
            for (int i = 0; i < 4; ++i) JS_FreeValue(ctx,args[i]);
        }
    }
    for (int i = 0; i < 2; i++) {
        if (!(flags & (1 << i))) continue;
        NshListState* ls = find_list_state(rt, id);
        if (!ls || !JS_IsFunction(rt->ctx, ls->load[i])) continue;
        JSValue result = invoke_callback(rt->ctx, ls->load[i], 0, NULL);
        if (JS_IsException(result)) report_callback_error(rt->ctx, "list pagination");
        JS_FreeValue(rt->ctx, result);
    }
}

static JSValue js_rt_list_config_effect(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id, total;
    double height;
    int32_t overscan;
    JS_ToUint32(ctx, &id, data[0]);
    JS_ToFloat64(ctx, &height, data[2]);
    JS_ToInt32(ctx, &overscan, data[3]);
    JSValue source = JS_Call(ctx, data[1], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(source)) return JS_EXCEPTION;
    int status = list_length(ctx, source, &total);
    uint32_t at = 0, removed = 0;
    NshListState* ls = find_list_state(rt, id);
    if (!status && ls) {
        JSValue previous = JS_DupValue(ctx, ls->previous);
        JSValue key = JS_DupValue(ctx, ls->key);
        uint8_t tracking = rt->cbs.set_tracking(rt->userdata, 0);
        status = list_change(ctx, previous, source, key, ls->count, total, ls->configured, &at, &removed);
        rt->cbs.set_tracking(rt->userdata, tracking);
        JS_FreeValue(ctx, previous);
        JS_FreeValue(ctx, key);
        ls = find_list_state(rt, id);
    }
    if (status < 0 || !ls) {
        JS_FreeValue(ctx, source);
        return status < 0 ? JS_EXCEPTION : JS_UNDEFINED;
    }
    JS_FreeValue(ctx, ls->previous);
    ls->previous = source;
    if (!ls->configured || ls->count != total || (status > 0 && removed)) {
        ls->count = total;
        ls->configured = true;
        rt->cbs.set_list_config(rt->userdata, id, total, (float)height, (uint32_t)overscan, ls->fixed_height > 0 ? 2 : ls->variable,
                                 ls->initial_end, ls->initial_index, at, removed, ls->threshold[0], ls->threshold[1]);
        ls->initial_end = false;
        ls->initial_index = UINT32_MAX;
    }
    return JS_UNDEFINED;
}

// Like nsh's item_run, keep the previous value while a slot is parked
// beyond the new end. An indexed source only materializes requested rows.
static JSValue compute_list_item(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    JSValue index = JS_Call(ctx, data[1], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(index)) return JS_EXCEPTION;
    uint32_t i, count;
    JS_ToUint32(ctx, &i, index);
    JSValue source = JS_Call(ctx, data[0], JS_UNDEFINED, 0, NULL);
    JSValue result = JS_EXCEPTION;
    if (!JS_IsException(source) && list_length(ctx, source, &count) == 0) {
        if (i >= count) result = argc ? JS_DupValue(ctx, argv[0]) : JS_UNDEFINED;
        else if (JS_IsArray(source)) result = JS_GetPropertyUint32(ctx, source, i);
        else {
            JSValue at = JS_GetPropertyStr(ctx, source, "at");
            if (!JS_IsException(at)) result = JS_Call(ctx, at, source, 1, &index);
            JS_FreeValue(ctx, at);
        }
    }
    JS_FreeValue(ctx, index);
    JS_FreeValue(ctx, source);
    return result;
}

// Only rows that read item() subscribe. The memo is owned by the cell,
// even if a nested binding or a later event performs the first read.
static JSValue js_rt_list_item_getter(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id, slot_id;
    JS_ToUint32(ctx, &id, data[0]);
    JS_ToUint32(ctx, &slot_id, data[1]);
    NshListState* ls = find_list_state(rt, id);
    if (!ls || slot_id >= ls->slots_len) return JS_UNDEFINED;
    NshListSlot* slot = &ls->slots[slot_id];
    if (JS_IsUndefined(slot->item_memo)) {
        JSValue args[] = { ls->items_fn, slot->index_sig_val };
        JSValue fn = JS_NewCFunctionData(ctx, compute_list_item, 0, 0, 2, args);
        if (JS_IsException(fn)) return JS_EXCEPTION;
        uint64_t prev = rt->cbs.owner_enter(rt->userdata, slot->owner_id);
        JSValue memo = js_nsh_computed(ctx, JS_UNDEFINED, 1, &fn);
        rt->cbs.owner_leave(rt->userdata, prev);
        JS_FreeValue(ctx, fn);
        if (JS_IsException(memo)) return memo;
        ls = find_list_state(rt, id);
        if (!ls || slot_id >= ls->slots_len) {
            JS_FreeValue(ctx, memo);
            return JS_UNDEFINED;
        }
        slot = &ls->slots[slot_id];
        slot->item_memo = memo;
    }
    return JS_Call(ctx, slot->item_memo, JS_UNDEFINED, 0, NULL);
}

// Both conditions share the list's source memo. A parked cell never
// requests an item to decide whether its separator belongs at this index.
static JSValue list_slot_visible(JSContext* ctx, JSValue self, int argc, JSValue* argv, int magic, JSValue* data) {
    uint32_t count, index;
    JSValue source = JS_Call(ctx, data[0], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(source)) return JS_EXCEPTION;
    int status = list_length(ctx, source, &count);
    JS_FreeValue(ctx, source);
    if (status < 0) return JS_EXCEPTION;
    if (JS_IsUndefined(data[1])) return JS_NewBool(ctx, count == 0);
    JSValue value = JS_Call(ctx, data[1], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(value)) return JS_EXCEPTION;
    status = JS_ToUint32(ctx, &index, value);
    JS_FreeValue(ctx, value);
    if (status < 0) return JS_EXCEPTION;
    return JS_NewBool(ctx, count && index < count - 1);
}

static JSValue list_conditional(JSContext* ctx, uint32_t parent, JSValue source, JSValue index, JSValue factory) {
    JSValue data[] = { source, index };
    JSValue when = JS_NewCFunctionData(ctx, list_slot_visible, 0, 0, 2, data);
    if (JS_IsException(when)) return JS_EXCEPTION;
    JSValue args[] = { JS_NewUint32(ctx, parent), when, factory };
    JSValue res = js_rt_cond(ctx, JS_UNDEFINED, 3, args);
    JS_FreeValue(ctx, args[0]);
    JS_FreeValue(ctx, when);
    return res;
}

static JSValue js_rt_list_slot(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id, role;
    if (argc < 3 || JS_ToUint32(ctx, &id, argv[0]) || JS_ToUint32(ctx, &role, argv[1]) || role > 2)
        return JS_ThrowTypeError(ctx, "listSlot(list, role, factory)");
    NshListState* ls = find_list_state(rt, id);
    if (!ls) return JS_UNDEFINED;
    uint32_t wrapper = rt->cbs.create_node(rt->userdata, 0);
    rt->cbs.set_list_extra(rt->userdata, id, role, wrapper);
    rt->cbs.insert_node(rt->userdata, id, wrapper, 0, 0);
    if (role == 2) return list_conditional(ctx, wrapper, ls->items_fn, JS_UNDEFINED, argv[2]);
    JSValue el = JS_Call(ctx, argv[2], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(el)) return JS_EXCEPTION;
    rt_insert_one(ctx, rt, wrapper, el, 0, 0);
    JS_FreeValue(ctx, el);
    return JS_UNDEFINED;
}

static JSValue js_rt_list(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    (void)this_val;
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t list_id = 0;
    if (argc < 5 || JS_ToUint32(ctx, &list_id, argv[0])) return JS_EXCEPTION;

    double item_h = 48.0;
    int32_t overscan = -1; // UINT32_MAX selects a viewport on each side.
    JS_ToFloat64(ctx, &item_h, argv[2]);
    if (!isfinite(item_h) || item_h < 0.01 || item_h > 1e9) item_h = 48.0;
    if (!JS_IsUndefined(argv[3]) && !JS_IsNull(argv[3])) {
        JS_ToInt32(ctx, &overscan, argv[3]);
        if (overscan < 0) overscan = 0;
    }

    JSValue source = js_nsh_computed(ctx, JS_UNDEFINED, 1, &argv[1]);
    if (JS_IsException(source)) return source;
    if (rt->lists_len == rt->lists_cap) {
        size_t new_cap = rt->lists_cap ? rt->lists_cap * 2 : 4;
        NshListState* next = realloc(rt->lists, new_cap * sizeof(NshListState));
        if (!next) {
            JS_FreeValue(ctx, source);
            return JS_ThrowOutOfMemory(ctx);
        }
        rt->lists = next;
        rt->lists_cap = new_cap;
    }
    NshListState* ls = &rt->lists[rt->lists_len++];
    memset(ls, 0, sizeof(*ls));
    ls->list_id = list_id;
    ls->variable = argc > 5 && JS_ToBool(ctx, argv[5]);
    ls->viewable = JS_UNDEFINED;
    ls->separator = argc > 13 && JS_IsFunction(ctx, argv[13]) ? capture_scope(ctx, argv[13]) : JS_UNDEFINED;
    if (!JS_IsUndefined(ls->separator)) {
        if (!ls->variable) ls->fixed_height = (float)item_h;
    }
    ls->initial_end = argc > 6 && JS_ToBool(ctx, argv[6]);
    ls->initial_index = UINT32_MAX;
    if (argc > 7 && JS_IsNumber(argv[7])) {
        double index;
        if (!JS_ToFloat64(ctx, &index, argv[7]) && index >= 0 && index < UINT32_MAX)
            ls->initial_index = (uint32_t)index;
    }
    ls->previous = JS_UNDEFINED;
    ls->key = argc > 8 ? JS_DupValue(ctx, argv[8]) : JS_UNDEFINED;
    for (int i = 0; i < 2; i++) {
        int j = 9 + i * 2;
        bool enabled = argc > j && JS_IsFunction(ctx, argv[j]);
        ls->load[i] = enabled ? capture_scope(ctx, argv[j]) : JS_UNDEFINED;
        double n = 1;
        if (argc > j + 1 && JS_IsNumber(argv[j + 1])) JS_ToFloat64(ctx, &n, argv[j + 1]);
        ls->threshold[i] = enabled ? (isfinite(n) && n >= 0 ? (float)n : 1) : -1;
    }
    ls->items_fn = source;
    ls->render_fn = capture_scope(ctx, argv[4]);

    JSValue eff_data[4] = {
        JS_NewUint32(ctx, list_id),
        source,
        JS_NewFloat64(ctx, item_h),
        JS_NewInt32(ctx, overscan),
    };
    JSValue eff_cb = JS_NewCFunctionData(ctx, js_rt_list_config_effect, 0, 0, 4, eff_data);
    JS_FreeValue(ctx, eff_data[0]);
    JS_FreeValue(ctx, eff_data[2]);
    JS_FreeValue(ctx, eff_data[3]);

    JSValue res = js_nsh_effect(ctx, JS_UNDEFINED, 1, &eff_cb);
    JS_FreeValue(ctx, eff_cb);
    return res;
}

void qjs_rt_bind_list_cells(NshQjsRuntime* rt, const NshJsListBind* binds, size_t count) {
    if (!rt || !binds || count == 0) return;
    JSContext* ctx = rt->ctx;
    for (size_t i = 0; i < count; i++) {
        uint32_t list_id = binds[i].list_id;
        uint32_t slot_id = binds[i].slot_id;
        uint32_t index = binds[i].index;

        NshListState* ls = find_list_state(rt, list_id);
        if (!ls) continue;

        if (slot_id >= ls->slots_cap) {
            size_t new_cap = ls->slots_cap ? ls->slots_cap * 2 : 16;
            while (new_cap <= slot_id) new_cap *= 2;
            NshListSlot* next = realloc(ls->slots, new_cap * sizeof(NshListSlot));
            if (!next) {
                JS_ThrowOutOfMemory(ctx);
                report_callback_error(ctx, "list pool");
                break;
            }
            ls->slots = next;
            memset(ls->slots + ls->slots_cap, 0, (new_cap - ls->slots_cap) * sizeof(NshListSlot));
            ls->slots_cap = new_cap;
        }
        if (slot_id >= ls->slots_len) {
            ls->slots_len = (size_t)slot_id + 1;
        }
        NshListSlot* slot = &ls->slots[slot_id];
        if (!slot->created) {
            uint64_t owner_id = rt->cbs.owner_create(rt->userdata);
            if (!owner_id) continue;
            uint64_t prev_owner = rt->cbs.owner_enter(rt->userdata, owner_id);

            uint32_t cell_id = rt->cbs.create_node(rt->userdata, 0);
            rt->cbs.set_list_cell(rt->userdata, list_id, slot_id, cell_id);
            rt->cbs.insert_node(rt->userdata, list_id, cell_id, 0, 0);

            JSValue init_idx = JS_NewUint32(ctx, index);
            JSValue index_sig = js_nsh_signal(ctx, JS_UNDEFINED, 1, &init_idx);
            JS_FreeValue(ctx, init_idx);

            slot->created = 1;
            slot->owner_id = owner_id;
            slot->cell_node_id = cell_id;
            slot->index_sig_val = JS_DupValue(ctx, index_sig);
            slot->item_memo = JS_UNDEFINED;

            JSValue getter_data[] = { JS_NewUint32(ctx, list_id), JS_NewUint32(ctx, slot_id) };
            JSValue item_getter = JS_NewCFunctionData(ctx, js_rt_list_item_getter, 0, 0, 2, getter_data);
            JSValue render_args[2] = { item_getter, index_sig };
            uint32_t body = cell_id;
            if (ls->fixed_height > 0) {
                body = rt->cbs.create_node(rt->userdata, 0);
                NshJsStyle style = { .size_kind[1] = 2, .sizes[1] = ls->fixed_height };
                rt->cbs.set_style(rt->userdata, body, &style);
                rt->cbs.insert_node(rt->userdata, cell_id, body, 0, 0);
            }
            JSValue render = JS_DupValue(ctx, ls->render_fn);
            JSValue rendered = JS_Call(ctx, render, JS_UNDEFINED, 2, render_args);
            JS_FreeValue(ctx, render);
            if (JS_IsException(rendered)) {
                report_callback_error(ctx, "list cell");
            } else {
                rt_insert_one(ctx, rt, body, rendered, 0, 0);
                JS_FreeValue(ctx, rendered);
                // Rendering can register nested lists and relocate rt->lists.
                ls = find_list_state(rt, list_id);
                if (ls && !JS_IsUndefined(ls->separator)) {
                    JSValue res = list_conditional(ctx, cell_id, ls->items_fn, index_sig, ls->separator);
                    if (JS_IsException(res)) report_callback_error(ctx, "list separator");
                    JS_FreeValue(ctx, res);
                }
            }
            JS_FreeValue(ctx, item_getter);
            JS_FreeValue(ctx, index_sig);
            rt->cbs.owner_leave(rt->userdata, prev_owner);
        } else {
            NshSignalData* sdata = (NshSignalData*)JS_GetOpaque(slot->index_sig_val, rt->signal_class_id);
            if (sdata) {
                uint32_t cur_idx = 0;
                int has_cur = (JS_ToUint32(ctx, &cur_idx, sdata->value) == 0);
                if (!has_cur || cur_idx != index) {
                    JS_FreeValue(ctx, sdata->value);
                    sdata->value = JS_NewUint32(ctx, index);
                    rt->cbs.signal_notify(rt->userdata, sdata->sig_id);
                }
            }
        }
    }
    qjs_rt_drain_jobs(rt);
}

static JSValue js_nsh_mount(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (argc < 1 || !JS_IsFunction(ctx, argv[0])) return JS_ThrowTypeError(ctx, "mount(rootFn)");
    rt->render_depth++;
    JSValue root_el = JS_Call(ctx, argv[0], JS_UNDEFINED, 0, NULL);
    rt->render_depth--;
    if (JS_IsException(root_el)) return JS_EXCEPTION;
    rt_insert_one(ctx, rt, 1, root_el, 0, 0);
    JS_FreeValue(ctx, root_el);
    return JS_UNDEFINED;
}

static JSValue js_nsh_placeholder_tag(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    (void)this_val;
    (void)argc;
    (void)argv;
    return JS_ThrowTypeError(ctx, "JSX primitives (View/Text/Input/Scroll/Image/Overlay/If/Each/List) must be compiled from .tsx");
}

#include "qjs_window.inc"

static JSValue js_primary_size(JSContext*, JSValue, int, JSValue*);
static JSValue js_window_size(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (!JS_IsNull(rt->scope)) {
        JSValue size = JS_GetPropertyStr(ctx, rt->scope, "windowSize");
        if (JS_IsException(size)) return size;
        if (JS_IsFunction(ctx, size)) {
            JSValue result = JS_Call(ctx, size, JS_UNDEFINED, 0, NULL);
            JS_FreeValue(ctx, size);
            return result;
        }
        JS_FreeValue(ctx, size);
    }
    return js_primary_size(ctx,self,argc,argv);
}

static JSValue js_primary_size(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    float data[3];
    rt->cbs.viewport(rt->userdata, data);
    JSValue size = JS_NewObject(ctx);
    JS_SetPropertyStr(ctx, size, "width", JS_NewFloat64(ctx, data[0]));
    JS_SetPropertyStr(ctx, size, "height", JS_NewFloat64(ctx, data[1]));
    return size;
}

#include "qjs_device.inc"

// nsh/base can be loaded on its own. Keep the desktop scope reader
// optional, and invoke it under the rendering branch's window context.
static JSValue js_title_area(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (argc && JS_IsFunction(ctx,argv[0])) {
        JS_FreeValue(ctx,rt->title_area);
        rt->title_area = JS_DupValue(ctx,argv[0]);
        return JS_UNDEFINED;
    }
    if (JS_IsUndefined(rt->title_area)) return JS_UNDEFINED;
    return JS_Call(ctx,rt->title_area,JS_UNDEFINED,0,NULL);
}

extern bool nsh_title_bar(void *, uint32_t, float, float, float);
static JSValue js_title_row(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t id;
    double height,left,right;
    if (JS_ToUint32(ctx,&id,argv[0]) || JS_ToFloat64(ctx,&height,argv[1]) ||
        JS_ToFloat64(ctx,&left,argv[2]) || JS_ToFloat64(ctx,&right,argv[3])) return JS_EXCEPTION;
    if (!nsh_title_bar(get_rt(ctx)->userdata,id,height,left,right)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

static JSValue js_title_bar_inset(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    float data[3];
    rt->cbs.viewport(rt->userdata, data);
    return JS_NewFloat64(ctx, data[2]);
}

static JSValue js_configure_window(JSContext* ctx, JSValue self, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (argc != 8 || !JS_IsString(argv[7])) return JS_ThrowTypeError(ctx, "invalid window configuration");
    float dimensions[5];
    for (int i = 0; i < 5; ++i) {
        double x;
        if (JS_ToFloat64(ctx, &x, argv[1+i])) return JS_EXCEPTION;
        if (!isfinite(x) || x < 0 || x > 65535) return JS_ThrowRangeError(ctx, "invalid window dimension");
        dimensions[i] = (float)x;
    }
    size_t len = 0, id_len = 0;
    const char* title = JS_IsNull(argv[0]) ? NULL : JS_ToCStringLen(ctx, &len, argv[0]);
    if (!title && !JS_IsNull(argv[0])) return JS_EXCEPTION;
    const char* key = JS_ToCStringLen(ctx, &id_len, argv[7]);
    int rc = key ? rt->cbs.configure_window(rt->userdata, title, len, key, id_len, dimensions, JS_ToBool(ctx, argv[6])) : -1;
    if (key) JS_FreeCString(ctx, key);
    if (title) JS_FreeCString(ctx, title);
    if (rc < 0) return JS_ThrowOutOfMemory(ctx);
    return JS_NewBool(ctx, rc != 0);
}

#include "qjs_files.inc"
#include "qjs_codecs.inc"
#include "qjs_gpu.inc"
#include "qjs_fonts.inc"
#include "qjs_keymap.inc"
#include "qjs_environment.inc"
#include "qjs_animation.inc"
#include "qjs_desktop.inc"
#include "qjs_picker.inc"
#include "qjs_crypto.inc"

static JSValue js_system_info(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t which;
    if (!argc || JS_ToUint32(ctx, &which, argv[0])) return JS_NULL;
    const char *value = rt->cbs.system_info(rt->userdata, which);
    return value ? JS_NewString(ctx, value) : JS_NULL;
}

#include "qjs_process.inc"
#include "qjs_editor.inc"
#include "qjs_terminal.inc"
#include "qjs_markdown.inc"

static JSValue js_url_convert(JSContext *, JSValue, int, JSValue *);
static JSValue js_tcp(JSContext *, JSValue, int, JSValue *);
static JSValue js_socket_api(JSContext *, JSValue, int, JSValue *);
extern const char *nsh_extension_data(void *, const char *, size_t *);

static JSValue js_extension_records(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    size_t size;
    const char *json = nsh_extension_data(get_rt(ctx)->userdata, NULL, &size);
    return JS_ParseJSON(ctx, json, size, "extensions");
}

static const JSCFunctionListEntry nsh_rt_module_funcs[] = {
    JS_PROP_STRING_DEF("runtimeVersion", MINI_NSH_VERSION, 0),
    JS_CFUNC_DEF("i18nData", 0, js_i18n_data),
    JS_CFUNC_DEF("preferredLanguages", 0, js_languages),
    JS_CFUNC_DEF("showLocale", 1, js_show_locale),
    JS_CFUNC_DEF("extensionRecords", 0, js_extension_records),
    JS_CFUNC_DEF("inlineSpan", 1, js_inline_span),
    JS_CFUNC_DEF("parseMarkdown", 2, js_parse_markdown),
    JS_CFUNC_DEF("documentSize", 1, js_document_size),
    JS_CFUNC_DEF("terminal", 2, js_terminal),
    JS_CFUNC_DEF("diffMeasure", 2, js_diff_measure),
    JS_CFUNC_DEF("diffRanges", 3, js_diff_ranges),
    JS_CFUNC_DEF("editorWords", 1, js_editor_words),
    JS_CFUNC_DEF("editorSearch", 3, js_editor_search),
    JS_CFUNC_DEF("editorStyle", 1, js_editor_style),
    JS_CFUNC_DEF("editorUpdate", 2, js_editor_update),
    JS_CFUNC_DEF("richText", 3, js_rich_text),
    JS_CFUNC_DEF("compress", 4, js_compress),
    // NSHB v2/v3 archives built with the M4 crypto module import these directly.
    JS_CFUNC_DEF("sha256", 0, js_digest),
    JS_CFUNC_DEF("cryptoApi", 0, js_crypto_api),
    JS_CFUNC_DEF("randomUUID", 0, js_random_uuid),
    JS_CFUNC_DEF("urlConvert", 2, js_url_convert),
    JS_CFUNC_DEF("tcp", 3, js_tcp),
    JS_CFUNC_DEF("socketApi", 0, js_socket_api),
    JS_CFUNC_DEF("fileOp", 4, js_file_op),
    JS_CFUNC_DEF("systemInfo", 1, js_system_info),
    JS_CFUNC_DEF("publishMenu", 3, js_publish_menu),
    JS_CFUNC_DEF("menuStroke", 1, js_menu_stroke),
    JS_CFUNC_DEF("configureWindow", 8, js_configure_window),
    JS_CFUNC_DEF("renderingWindow", 0, js_rendering_window),
    JS_CFUNC_DEF("hasWindowOwner", 0, js_window_owned),
    JS_CFUNC_DEF("primarySize", 0, js_primary_size),
    JS_CFUNC_DEF("haptic", 1, js_haptic),
    JS_CFUNC_DEF("closePairedWindow", 0, js_close_paired_window),
    JS_CFUNC_DEF("applicationAllowed", 0, js_application_allowed),
    JS_CFUNC_DEF("windowAllowed", 3, js_window_allowed),
    JS_CFUNC_DEF("withPrimaryWindow", 1, js_primary_window),
    JS_CFUNC_DEF("mountWindow", 4, js_mount_window),
    JS_CFUNC_DEF("resizeWindow", 4, js_resize_window),
    JS_CFUNC_DEF("slider", 7, js_slider),
    JS_CFUNC_MAGIC_DEF("loginStatus", 0, desktop_call, LOGIN_STATUS),
    JS_CFUNC_MAGIC_DEF("setLoginItem", 1, desktop_call, LOGIN_SET),
    JS_CFUNC_MAGIC_DEF("requestSavePath", 1, desktop_call, PICK_SAVE_PATH),
    JS_CFUNC_MAGIC_DEF("registerShortcut", 2, desktop_call, REGISTER_SHORTCUT),
    JS_CFUNC_DEF("canSampleColor", 0, js_can_sample_color),
    JS_CFUNC_MAGIC_DEF("sampleColor", 0, desktop_call, SCREEN_COLOR),
    JS_CFUNC_MAGIC_DEF("showAlert", 1, desktop_call, SHOW_ALERT),
    JS_CFUNC_DEF("bindTypeahead", 1, js_bind_typeahead),
    JS_CFUNC_DEF("menuTypeahead", 4, js_menu_typeahead),
    JS_CFUNC_DEF("menuMove", 4, js_menu_move),
    JS_CFUNC_DEF("popup", 7, js_popup),
    JS_CFUNC_DEF("popupInfo", 1, js_popup_info),
    JS_CFUNC_DEF("splitter", 5, js_splitter),
    JS_CFUNC_DEF("settleMs", 3, js_settle_ms),
    JS_CFUNC_DEF("monthDates", 3, js_month_dates),
    JS_CFUNC_DEF("treeRows", 3, js_tree_rows),
    JS_CFUNC_DEF("timeEdit", 2, js_time_edit),
    JS_CFUNC_DEF("tableAxis", 2, js_table_axis),
    JS_CFUNC_DEF("tableWidth", 3, js_table_width),
    JS_CFUNC_DEF("navigationShader", 4, js_navigation_shader),
    JS_CFUNC_DEF("pageSlots", 4, js_page_slots),
    JS_CFUNC_DEF("layoutRtl", 1, js_layout_rtl),
    JS_CFUNC_DEF("plotFlows",3,js_plot_flows),
    JS_CFUNC_DEF("plotTiles",1,js_plot_tiles),
    JS_CFUNC_DEF("plotShades",2,js_plot_shades),
    JS_CFUNC_DEF("plotSector",2,js_plot_sector),
    JS_CFUNC_DEF("plotColor",1,js_canvas_color),
    JS_CFUNC_DEF("plotCanvas",1,js_plot_canvas),
    JS_CFUNC_DEF("emojiCount",0,js_emoji_count),
    JS_CFUNC_DEF("emojiFind",2,js_emoji_find),
    JS_CFUNC_DEF("emojiRecord",1,js_emoji_record),
    JS_CFUNC_DEF("emojiRank",3,js_emoji_rank),
    JS_CFUNC_DEF("emojiCollect",4,js_emoji_collect),
    JS_CFUNC_DEF("pickerColor", 4, js_picker_color),
    JS_CFUNC_DEF("carouselLayout", 3, js_carousel_layout),
    JS_CFUNC_DEF("toastLayout", 7, js_toast_layout),
    JS_CFUNC_DEF("numberDelta", 2, js_number_delta),
    JS_CFUNC_DEF("numberText", 4, js_number_text),
    JS_CFUNC_DEF("otpEdit", 4, js_otp_edit),
    JS_CFUNC_DEF("sheetSettle", 5, js_sheet_settle),
    JS_CFUNC_DEF("resizePanels", 3, js_resize_panels),
    JS_CFUNC_DEF("displaySnapshot", 0, js_display_snapshot),
    JS_CFUNC_DEF("insetsContext", 0, js_insets_context),
    JS_CFUNC_DEF("titleArea", 0, js_title_area),
    JS_CFUNC_DEF("titleRow", 4, js_title_row),
    JS_CFUNC_DEF("titleBarInset", 0, js_title_bar_inset),
    JS_CFUNC_DEF("template", 1, js_rt_template),
    JS_CFUNC_DEF("clone", 1, js_rt_clone),
    JS_CFUNC_DEF("element", 1, js_rt_element),
    JS_CFUNC_DEF("scrollbars", 2, js_rt_scrollbars),
    JS_CFUNC_DEF("insert", 3, js_rt_insert),
    JS_CFUNC_DEF("prop", 3, js_rt_prop),
    JS_CFUNC_DEF("font", 2, js_rt_font),
    JS_CFUNC_DEF("publishRef", 2, js_publish_ref),
    JS_CFUNC_DEF("cleanup", 1, js_nsh_cleanup),
    JS_CFUNC_DEF("flattenStyle", 1, js_flatten_style),
    JS_CFUNC_DEF("bindProp", 3, js_rt_bind_prop),
    JS_CFUNC_DEF("setText", 2, js_set_text),
    JS_CFUNC_DEF("bindText", 2, js_rt_bind_text),
    JS_CFUNC_DEF("child", 3, js_rt_child),
    JS_CFUNC_DEF("cond", 4, js_rt_cond),
    JS_CFUNC_DEF("each", 4, js_rt_each),
    JS_CFUNC_DEF("list", 5, js_rt_list),
    JS_CFUNC_DEF("observeList", 3, js_observe_list),
    JS_CFUNC_DEF("listSlot", 3, js_rt_list_slot),
    JS_CFUNC_DEF("merge", 2, js_rt_merge),
    JS_CFUNC_DEF("spread", 2, js_rt_spread),
    JS_CFUNC_DEF("component", 2, js_rt_component),
    JS_CFUNC_DEF("mount", 1, js_nsh_mount),
};

static int nsh_rt_module_init(JSContext* ctx, JSModuleDef* m) {
    return JS_SetModuleExportList(ctx, m, nsh_rt_module_funcs, sizeof(nsh_rt_module_funcs) / sizeof(nsh_rt_module_funcs[0]));
}

#include "qjs_host.inc"
#include "qjs_native.inc"
#include "qjs_storage.inc"
#include "qjs_audio.inc"
#include "qjs_http.inc"
#include "qjs_image.inc"

static const JSCFunctionListEntry nsh_module_funcs[] = {
#include "nsh_exports.inc"
};

static int nsh_module_init(JSContext* ctx, JSModuleDef* m) {
    if (init_image(ctx, m) < 0 || init_webview(ctx, m) < 0) return -1;
    if (init_audio(ctx, m) < 0) return -1;
    if (init_animation(ctx, m) < 0 || init_canvas(ctx, m) < 0) return -1;
    return JS_SetModuleExportList(ctx, m, nsh_module_funcs, sizeof(nsh_module_funcs) / sizeof(nsh_module_funcs[0]));
}

static char* project_normalize(JSContext* ctx, const char* base, const char* request, void* opaque) {
    if ((!strncmp(request, "nsh:ext/", 8) && get_rt(ctx)) || !strcmp(request, "nsh") || !strcmp(request, "nsh:rt") || native_lookup(request)) return js_strdup(ctx, request);
    NshModules* modules = opaque;
    const char* name = modules->resolve(modules->userdata, base, request);
    if (name) return js_strdup(ctx, name);
    JS_ThrowReferenceError(ctx, "Cannot resolve '%s' from '%s'", request, base);
    return NULL;
}

// Resolve against the runtime location. Archives contain only portable
// project-relative names, so moving an NSHB cannot leak a build path.
extern const char *nsh_module_root(void *,size_t *);

static char *url_path(char *dest, const char *src, size_t n) {
    static const char hex[] = "0123456789ABCDEF";
    for (size_t i = 0; i < n; ++i) {
        unsigned char c = src[i];
        if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
            c == '/' || c == '-' || c == '_' || c == '.' || c == '~') {
            *dest++ = c;
        } else {
            *dest++ = '%';
            *dest++ = hex[c >> 4];
            *dest++ = hex[c & 15];
        }
    }
    return dest;
}

static int module_meta(JSContext *ctx, JSModuleDef *m, const char *name) {
    size_t size = 0;
    const char *root = nsh_module_root(get_rt(ctx)->userdata,&size);
    if (root && root[0] != '/') root = NULL;
    if (root && name[0] == '/') size = 0;
    size_t n = strlen(name), capacity = 9 + 3 * (size + n);
    char local[512], *url = capacity <= sizeof(local) ? local : js_malloc(ctx,capacity);
    if (!url) return -1;
    memcpy(url,root ? "file://" : "asset:/",7);
    char *end = url + 7;
    if (root && size) {
        end = url_path(end,root,size);
        if (end[-1] != '/') *end++ = '/';
    }
    if (!root && name[0] == '/') { name++; n--; }
    end = url_path(end,name,n);
    JSValue value = JS_NewStringLen(ctx,url,end-url);
    if (url != local) js_free(ctx,url);
    if (JS_IsException(value)) return -1;
    JSValue meta = JS_GetImportMeta(ctx,m);
    if (JS_IsException(meta)) { JS_FreeValue(ctx,value); return -1; }
    int result = JS_SetPropertyStr(ctx,meta,"url",value);
    JS_FreeValue(ctx,meta);
    return result;
}

// QuickJS discovers static imports and re-exports recursively and caches by normalized name.
// Serialize every module separately because JS_WriteObject only writes one module.
static JSValue project_module(JSContext* ctx, NshModules* modules, const char* name) {
    size_t len = 0;
    NshModuleKind kind;
    const uint8_t* data = modules->load(modules->userdata, name, &len, &kind);
    if (!data) return JS_ThrowReferenceError(ctx, "Cannot load '%s'", name);
    if (kind == NSH_BYTECODE) {
        if (modules->save || modules->issue) return read_framework_module(ctx, data, len);
        return JS_ReadObject(ctx, data, len, JS_READ_OBJ_BYTECODE);
    }

    JSValue obj = JS_Eval(ctx, (const char*)data, len, name, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
    if (JS_IsException(obj) || !modules->save) return obj;
    size_t size;
    // QuickJS stores a source slice per function, including nested functions.
    // Keep positions for traces and preserve toString() on all user/package code.
    int flags = JS_WRITE_OBJ_BYTECODE;
    if (kind == NSH_EMBEDDED) flags |= JS_WRITE_OBJ_STRIP_SOURCE;
    uint8_t* bytes = JS_WriteObject(ctx, &size, obj, flags);
    if (!bytes) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    int rc = modules->save(modules->userdata, name, bytes, size);
    js_free(ctx, bytes);
    if (rc) {
        JS_FreeValue(ctx, obj);
        return JS_ThrowInternalError(ctx, "Cannot store '%s'", name);
    }
    return obj;
}

static JSModuleDef* nsh_module_loader(JSContext* ctx, const char* module_name, void* opaque) {
    if (strcmp(module_name, "nsh") == 0) {
        JSModuleDef* m = JS_NewCModule(ctx, "nsh", nsh_module_init);
        if (!m) return NULL;
        JS_AddModuleExport(ctx, m, "Image");
        JS_AddModuleExport(ctx, m, "WebView");
        for (size_t i=0; i<sizeof(canvas_exports)/sizeof(*canvas_exports); ++i)
            JS_AddModuleExport(ctx,m,canvas_exports[i]);
        JS_AddModuleExport(ctx, m, "Sound");
        JS_AddModuleExport(ctx, m, "AudioPlayer");
        for (size_t i = 0; i < sizeof(animation_exports)/sizeof(*animation_exports); i++)
            JS_AddModuleExport(ctx, m, animation_exports[i]);
        JS_AddModuleExportList(ctx, m, nsh_module_funcs, sizeof(nsh_module_funcs) / sizeof(nsh_module_funcs[0]));
        return m;
    }
    if (strcmp(module_name, "nsh:rt") == 0) {
        JSModuleDef* m = JS_NewCModule(ctx, "nsh:rt", nsh_rt_module_init);
        if (!m) return NULL;
        JS_AddModuleExportList(ctx, m, nsh_rt_module_funcs, sizeof(nsh_rt_module_funcs) / sizeof(nsh_rt_module_funcs[0]));
        return m;
    }
    const MiniPlugin *plugin = native_lookup(module_name);
    if (plugin) {
        JSModuleDef *m = JS_NewCModule(ctx, module_name, native_init);
        if (!m || native_link(ctx, m, plugin, JS_UNDEFINED) < 0) return NULL;
        return m;
    }
    const bool extension = !strncmp(module_name, "nsh:ext/", 8) && get_rt(ctx);
    if (opaque || extension) {
        JSValue obj;
        if (extension) {
            size_t size;
            const char *src = nsh_extension_data(get_rt(ctx)->userdata, module_name, &size);
            if (!src) {
                JS_ThrowReferenceError(ctx, "Unknown extension '%s'", module_name);
                return NULL;
            }
            obj = JS_Eval(ctx, src, size, module_name, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
        } else {
            obj = project_module(ctx, opaque, module_name);
        }
        if (JS_IsException(obj)) return NULL;
        if (JS_VALUE_GET_TAG(obj) != JS_TAG_MODULE) {
            JS_FreeValue(ctx,obj);
            JS_ThrowTypeError(ctx,"Expected an ES module");
            return NULL;
        }
        // The context retains a reference in its loaded module table.
        JSModuleDef* m = JS_VALUE_GET_PTR(obj);
        if (get_rt(ctx)) {
            if (!strcmp(module_name,"nsh/base")) get_rt(ctx)->base_module = m;
            else if (module_meta(ctx,m,module_name) < 0) m = NULL;
        }
        JS_FreeValue(ctx, obj);
        return m;
    }
    JS_ThrowReferenceError(ctx, "Unsupported module '%s' (mini-nsh-zig exposes 'nsh' and 'nsh:rt')", module_name);
    return NULL;
}

int mini_check_bindings(JSContext *ctx, NshModules *hooks);

int qjs_compile_project(NshModules* modules, const char* entry, char* err, size_t cap) {
    JSRuntime* vm = JS_NewRuntime();
    if (!vm) return -1;
    JS_SetMemoryLimit(vm, 32 * 1024 * 1024);
    JS_SetModuleLoaderFunc(vm, project_normalize, nsh_module_loader, modules);
    JSContext* ctx = JS_NewContext(vm);
    int rc = -1;
    if (ctx) {
        JSValue obj = project_module(ctx, modules, entry);
        if (JS_IsException(obj) || (modules->issue && mini_check_bindings(ctx, modules) < 0))
            write_err(ctx, err, cap);
        else rc = 0;
        JS_FreeValue(ctx, obj);
        JS_FreeContext(ctx);
    }
    JS_FreeRuntime(vm);
    return rc;
}

// Handlers can be attached later in this microtask turn. Keep the rejected
// promise alive until the job queue drains, and remove handled entries.
static void track_rejection(JSContext* ctx, JSValueConst promise, JSValueConst reason,
                            bool handled, void* opaque) {
    NshQjsRuntime* rt = opaque;
    if (!handled) {
        Rejection* item = malloc(sizeof(*item));
        if (!item) {
            rt->callback_failed = 1;
            return;
        }
        item->promise = JS_DupValue(ctx, promise);
        item->next = rt->rejections;
        rt->rejections = item;
        return;
    }
    for (Rejection** link = &rt->rejections; *link; link = &(*link)->next) {
        Rejection* item = *link;
        if (JS_IsStrictEqual(ctx, item->promise, promise)) {
            *link = item->next;
            JS_FreeValue(ctx, item->promise);
            free(item);
            break;
        }
    }
}

static void finish_rejections(NshQjsRuntime* rt, bool report) {
    while (rt->rejections) {
        Rejection* item = rt->rejections;
        rt->rejections = item->next;
        if (report) {
            JS_Throw(rt->ctx, JS_PromiseResult(rt->ctx, item->promise));
            report_callback_error(rt->ctx, "unhandled promise");
        }
        JS_FreeValue(rt->ctx, item->promise);
        free(item);
    }
}

NshQjsRuntime* qjs_rt_create(const NshJsHostCallbacks* cbs, void* userdata, size_t mem_limit_bytes) {
    NshQjsRuntime* rt = (NshQjsRuntime*)calloc(1, sizeof(NshQjsRuntime));
    if (!rt) return NULL;
    rt->scope = JS_NULL;
    rt->perf_snapshot = JS_UNDEFINED;
    rt->storage_api = JS_UNDEFINED;
    rt->channel = JS_UNDEFINED;
    rt->network = rt->locale_settings = rt->locale = rt->i18n = rt->intl = JS_UNDEFINED;
    rt->locale_tag[0] = 0;
    rt->resource = rt->images = rt->fonts = rt->log_formatter = JS_UNDEFINED;
    rt->audio_ready = JS_UNDEFINED;
    rt->http_api = rt->http_handler = rt->tcp_handler = JS_UNDEFINED;
    rt->process = rt->codecs = rt->crypto_api = JS_UNDEFINED;
    rt->picker = JS_UNDEFINED;
    for (int i = 0; i < 5; i++) rt->image_handlers[i] = JS_UNDEFINED;
    for (int i = 0; i < NshTouchHandlerCount; i++) rt->touch_handlers[i] = JS_UNDEFINED;
    for (int i = 0; i < NshInputEventCount; i++) rt->input_events[i] = JS_UNDEFINED;
    rt->host_fields = JS_UNDEFINED;
    rt->mount_scrollbars = JS_UNDEFINED;
    rt->insets_context = rt->insets[0] = rt->insets[1] = JS_UNDEFINED;
    rt->title_area = rt->notifications = rt->url_scheme = rt->shell_handler = rt->popup_handler = rt->menu_handler = rt->splitter_handlers = rt->scroll_handlers = rt->scroll_observers = rt->legacy_scroll_handlers = rt->animate_uniforms = rt->animate_layout = rt->animate_style = rt->animated_views = rt->animation_replies = rt->touch_dispatch = rt->pan_factory = rt->component_event_handlers = rt->ready_handlers = rt->layout_handlers = rt->keymap = rt->gpu = rt->canvas_protos = JS_UNDEFINED;
    rt->cbs = *cbs;
    rt->userdata = userdata;

    rt->js_rt = JS_NewRuntime();
    if (!rt->js_rt) { free(rt); return NULL; }
    rt->mem_limit_bytes = mem_limit_bytes;
    if (mem_limit_bytes > 0) {
        JS_SetMemoryLimit(rt->js_rt, mem_limit_bytes);
    }
    JS_SetModuleLoaderFunc(rt->js_rt, NULL, nsh_module_loader, NULL);

    JS_NewClassID(rt->js_rt, &rt->signal_class_id);
    JSClassDef sig_def = {
        .class_name = "NshSignal",
        .finalizer = signal_finalizer,
        .gc_mark = signal_mark,
        .call = signal_call,
    };
    JS_NewClass(rt->js_rt, rt->signal_class_id, &sig_def);

    JS_NewClassID(rt->js_rt, &rt->template_class_id);
    JSClassDef tpl_def = { .class_name = "NshTemplate", .finalizer = template_finalizer };
    if (JS_NewClass(rt->js_rt, rt->template_class_id, &tpl_def) < 0) {
        JS_FreeRuntime(rt->js_rt);
        free(rt);
        return NULL;
    }

    rt->ctx = JS_NewContext(rt->js_rt);
    if (!rt->ctx) { JS_FreeRuntime(rt->js_rt); free(rt); return NULL; }
    JS_SetContextOpaque(rt->ctx, rt);
    JSValue proto = JS_NewObject(rt->ctx);
    JS_SetPropertyFunctionList(rt->ctx, proto, signal_methods, sizeof(signal_methods) / sizeof(signal_methods[0]));
    JS_SetClassProto(rt->ctx, rt->signal_class_id, proto);
    JS_SetHostPromiseRejectionTracker(rt->js_rt, track_rejection, rt);

    JSValue global = JS_GetGlobalObject(rt->ctx);
    intl_install(rt->ctx, global);
    JS_SetPropertyFunctionList(rt->ctx, global, http_globals, sizeof(http_globals) / sizeof(http_globals[0]));
    JS_SetPropertyFunctionList(rt->ctx, global, process_globals, 1);
    JS_SetPropertyFunctionList(rt->ctx, global, crypto_globals, sizeof(crypto_globals) / sizeof(crypto_globals[0]));
    JS_SetPropertyFunctionList(rt->ctx, global, codec_globals, sizeof(codec_globals) / sizeof(codec_globals[0]));
    JS_SetPropertyFunctionList(rt->ctx, global, control_globals, sizeof(control_globals) / sizeof(control_globals[0]));
    JS_SetPropertyFunctionList(rt->ctx, global, task_functions, sizeof(task_functions) / sizeof(task_functions[0]));
    JSValue original = JS_GetPropertyStr(rt->ctx, global, "performance");
    JSValue perf = JS_NewObject(rt->ctx);
    JS_DefinePropertyValueStr(rt->ctx, perf, "timeOrigin", JS_GetPropertyStr(rt->ctx, original, "timeOrigin"), JS_PROP_ENUMERABLE);
    JS_FreeValue(rt->ctx, original);
    JS_SetPropertyStr(rt->ctx, perf, "now", JS_NewCFunction(rt->ctx, js_clock_now, "now", 0));
    JS_SetPropertyStr(rt->ctx, global, "performance", perf);
    JSValue console = JS_NewObject(rt->ctx);
    static const char *levels[] = {"log", "info", "debug", "warn", "error"};
    for (int i = 0; i < 5; ++i)
        JS_SetPropertyStr(rt->ctx, console, levels[i],
            JS_NewCFunctionMagic(rt->ctx, js_console_log, levels[i], 0, JS_CFUNC_generic_magic, i));
    JS_SetPropertyStr(rt->ctx, global, "console", console);
    JS_FreeValue(rt->ctx, global);

    return rt;
}

void qjs_rt_destroy(NshQjsRuntime* rt) {
    if (!rt) return;
#if TARGET_OS_OSX
    trace_http(rt);
    if (rt->http) nsh_http_destroy(rt->http);
    if (rt->audio) nsh_audio_destroy(rt->audio);
    rt->audio = NULL;
#endif
    for (size_t i = 0; i < rt->lists_len; i++) {
        free_list_state_fields(rt->ctx, &rt->lists[i]);
    }
    free(rt->lists);
    for (size_t i = 0; i < rt->effects_len; i++) {
        JS_FreeValue(rt->ctx, rt->effects[i]);
    }
    if (rt->trace_native)
        fprintf(stderr, "[trace] reactive effect_slots=%zu signal_capacity=%zu\n", rt->effects_len, rt->signal_capacity);
    free(rt->effects);
    for (size_t i = 0; i < rt->handlers_len; i++) {
        JS_FreeValue(rt->ctx, rt->handlers[i].fn);
    }
    free(rt->handlers);
    finish_measurements(rt, false);
    JS_FreeValue(rt->ctx, rt->storage_api);
    JS_FreeValue(rt->ctx, rt->channel);
    JS_FreeValue(rt->ctx, rt->perf_snapshot);
    JS_FreeValue(rt->ctx, rt->locale_settings);
    JS_FreeValue(rt->ctx, rt->network);
    JS_FreeValue(rt->ctx, rt->intl);
    JS_FreeValue(rt->ctx, rt->i18n);
    JS_FreeValue(rt->ctx, rt->locale);
    JS_FreeValue(rt->ctx, rt->audio_ready);
    JS_FreeValue(rt->ctx, rt->http_handler);
    JS_FreeValue(rt->ctx, rt->tcp_handler);
    JS_FreeValue(rt->ctx, rt->http_api);
    JS_FreeValue(rt->ctx, rt->process);
    JS_FreeValue(rt->ctx, rt->crypto_api);
    JS_FreeValue(rt->ctx, rt->codecs);
    JS_FreeValue(rt->ctx, rt->picker);
    for (int i = 0; i < NshTouchHandlerCount; i++) JS_FreeValue(rt->ctx, rt->touch_handlers[i]);
    for (int i = 0; i < NshInputEventCount; i++) JS_FreeValue(rt->ctx, rt->input_events[i]);
    JS_FreeValue(rt->ctx, rt->pan_factory);
    JS_FreeValue(rt->ctx, rt->touch_dispatch);
    JS_FreeValue(rt->ctx, rt->animate_layout);
    JS_FreeValue(rt->ctx, rt->animate_style);
    JS_FreeValue(rt->ctx, rt->animate_uniforms);
    JS_FreeValue(rt->ctx, rt->animated_views);
    JS_FreeValue(rt->ctx, rt->animation_replies);
    JS_FreeValue(rt->ctx, rt->insets_context);
    JS_FreeValue(rt->ctx, rt->insets[0]);
    JS_FreeValue(rt->ctx, rt->insets[1]);
    JS_FreeValue(rt->ctx, rt->notifications);
    JS_FreeValue(rt->ctx, rt->url_scheme);
    JS_FreeValue(rt->ctx, rt->shell_handler);
    JS_FreeValue(rt->ctx, rt->popup_handler);
    JS_FreeValue(rt->ctx, rt->menu_handler);
    JS_FreeValue(rt->ctx, rt->splitter_handlers);
    for (int i = 0; i < 5; i++) JS_FreeValue(rt->ctx, rt->image_handlers[i]);
    JS_FreeValue(rt->ctx, rt->host_fields);
    JS_FreeValue(rt->ctx, rt->component_event_handlers);
    JS_FreeValue(rt->ctx, rt->ready_handlers);
    JS_FreeValue(rt->ctx, rt->scroll_handlers);
    JS_FreeValue(rt->ctx, rt->mount_scrollbars);
    JS_FreeValue(rt->ctx, rt->scroll_observers);
    JS_FreeValue(rt->ctx, rt->legacy_scroll_handlers);
    JS_FreeValue(rt->ctx, rt->title_area);
    JS_FreeValue(rt->ctx, rt->layout_handlers);
    JS_FreeValue(rt->ctx, rt->gpu);
    JS_FreeValue(rt->ctx, rt->canvas_protos);
    JS_FreeValue(rt->ctx, rt->resource);
    JS_FreeValue(rt->ctx, rt->fonts);
    JS_FreeValue(rt->ctx, rt->images);
    JS_FreeValue(rt->ctx, rt->log_formatter);
    JS_FreeValue(rt->ctx, rt->keymap);
    for (MiniSet *set = rt->native_sets; set; set = set->next) {
        native_detach(set);
        JS_FreeValue(rt->ctx, set->values);
        for (size_t i = 0; i < set->plugin->count; i++) JS_FreeValue(rt->ctx, set->types[i].proto);
    }
    JS_SetHostPromiseRejectionTracker(rt->js_rt, NULL, NULL);
    finish_rejections(rt, false);
    JS_RunGC(rt->js_rt);
    JS_FreeContext(rt->ctx);
    JS_FreeRuntime(rt->js_rt);
    while (rt->native_sets) {
        MiniSet *next = rt->native_sets->next;
        if (rt->trace_native) {
            const MiniSet *set = rt->native_sets;
            for (size_t i = 0; i < set->plugin->count; ++i) {
                const MiniType *type = &set->types[i];
                if (type->created)
                    fprintf(stderr, "[trace] native_class=%s.%s created=%zu dropped=%zu peak=%zu\n",
                            set->plugin->specifier, type->desc->name, type->created, type->dropped, type->peak);
            }
        }
        if (rt->native_sets->context)
            rt->native_sets->plugin->close_context(rt->native_sets->context);
        free(rt->native_sets);
        rt->native_sets = next;
    }
    free(rt->signal_objects);
    free(rt);
}

static int finish_module(NshQjsRuntime* rt, JSValue res, char* err_buf, size_t err_buf_len) {
    if (JS_IsException(res)) {
        write_err(rt->ctx, err_buf, err_buf_len);
        return -1;
    }
    if (JS_IsPromise(res)) JS_PromiseMarkAsHandled(rt->ctx, res);
    qjs_rt_drain_jobs(rt);
    if (JS_PromiseState(rt->ctx, res) == JS_PROMISE_REJECTED) {
        JS_Throw(rt->ctx, JS_PromiseResult(rt->ctx, res));
        JS_FreeValue(rt->ctx, res);
        write_err(rt->ctx, err_buf, err_buf_len);
        return -1;
    }
    JS_FreeValue(rt->ctx, res);
    return 0;
}

static int eval_object(NshQjsRuntime*, JSValue, char*, size_t);

int qjs_rt_eval_module(
    NshQjsRuntime* rt,
    const char* filename,
    const char* code,
    size_t code_len,
    char* err_buf,
    size_t err_buf_len
) {
    char* nul_code = (char*)malloc(code_len + 1);
    if (!nul_code) return -1;
    if (code_len > 0 && code) memcpy(nul_code, code, code_len);
    nul_code[code_len] = '\0';
    JSValue val = JS_Eval(rt->ctx, nul_code, code_len, filename, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
    free(nul_code);
    return eval_object(rt, val, err_buf, err_buf_len);
}

static const uint8_t NSHB_MAGIC[4] = { 'N', 'S', 'H', 'B' };
static const uint32_t NSHB_VERSION = 1;

int qjs_rt_compile_module_bytecode(
    NshQjsRuntime* rt,
    const char* filename,
    const char* code,
    size_t code_len,
    uint8_t** out_buf,
    size_t* out_len,
    char* err_buf,
    size_t err_buf_len
) {
    char* nul_code = (char*)malloc(code_len + 1);
    if (!nul_code) return -1;
    if (code_len > 0 && code) memcpy(nul_code, code, code_len);
    nul_code[code_len] = '\0';
    JSValue val = JS_Eval(rt->ctx, nul_code, code_len, filename, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
    free(nul_code);
    if (JS_IsException(val)) {
        write_err(rt->ctx, err_buf, err_buf_len);
        return -1;
    }
    size_t bc_len = 0;
    uint8_t* bc_buf = JS_WriteObject(rt->ctx, &bc_len, val, JS_WRITE_OBJ_BYTECODE);
    JS_FreeValue(rt->ctx, val);
    if (!bc_buf) {
        write_err(rt->ctx, err_buf, err_buf_len);
        return -1;
    }

    uint8_t* pkg = (uint8_t*)malloc(8 + bc_len);
    if (!pkg) {
        js_free(rt->ctx, bc_buf);
        snprintf(err_buf, err_buf_len, "Out of memory");
        return -1;
    }
    memcpy(pkg, NSHB_MAGIC, 4);
    memcpy(pkg + 4, &NSHB_VERSION, 4);
    memcpy(pkg + 8, bc_buf, bc_len);
    js_free(rt->ctx, bc_buf);

    *out_buf = pkg;
    *out_len = 8 + bc_len;
    return 0;
}

void qjs_rt_free_bytecode(uint8_t* buf) {
    free(buf);
}

static int eval_object(NshQjsRuntime* rt, JSValue obj, char* err_buf, size_t err_buf_len) {
    if (JS_IsException(obj)) {
        write_err(rt->ctx, err_buf, err_buf_len);
        return -1;
    }
    if (JS_VALUE_GET_TAG(obj) == JS_TAG_MODULE) {
        JSModuleDef *m = JS_VALUE_GET_PTR(obj);
        JSAtom atom = JS_GetModuleName(rt->ctx,m);
        const char *name = JS_AtomToCString(rt->ctx,atom);
        int status = name ? module_meta(rt->ctx,m,name) : -1;
        JS_FreeCString(rt->ctx,name);
        JS_FreeAtom(rt->ctx,atom);
        if (status < 0 || JS_ResolveModule(rt->ctx, obj) < 0) {
            JS_FreeValue(rt->ctx, obj);
            write_err(rt->ctx, err_buf, err_buf_len);
            return -1;
        }
    }
    JSValue res = JS_EvalFunction(rt->ctx, obj);
    return finish_module(rt, res, err_buf, err_buf_len);
}

int qjs_rt_eval_project(NshQjsRuntime* rt, NshModules* modules, const char* entry, char* err, size_t cap) {
    JS_SetModuleLoaderFunc(rt->js_rt, project_normalize, nsh_module_loader, modules);
    JSValue obj = project_module(rt->ctx, modules, entry);
    int rc = eval_object(rt, obj, err, cap);
    JS_SetModuleLoaderFunc(rt->js_rt, NULL, nsh_module_loader, NULL);
    return rc;
}

int qjs_rt_eval_bytecode(
    NshQjsRuntime* rt,
    const uint8_t* bytes,
    size_t len,
    char* err_buf,
    size_t err_buf_len
) {
    if (!bytes || len <= 8 || memcmp(bytes, NSHB_MAGIC, 4) != 0) {
        snprintf(err_buf, err_buf_len, "Invalid NSHB bytecode header");
        return -1;
    }
    uint32_t ver = 0;
    memcpy(&ver, bytes + 4, 4);
    if (ver != NSHB_VERSION) {
        snprintf(err_buf, err_buf_len, "Unsupported NSHB bytecode version %u", ver);
        return -1;
    }

    JSValue obj = JS_ReadObject(rt->ctx, bytes + 8, len - 8, JS_READ_OBJ_BYTECODE);
    return eval_object(rt, obj, err_buf, err_buf_len);
}

void qjs_rt_invoke_effect(NshQjsRuntime* rt, uint32_t handle) {
    if (!rt || handle >= rt->effects_len || !JS_IsObject(rt->effects[handle])) return;
    JSValue res = invoke_callback(rt->ctx, rt->effects[handle], 0, NULL);
    if (JS_IsException(res)) {
        report_callback_error(rt->ctx, "effect");
    } else {
        JS_FreeValue(rt->ctx, res);
    }
}

void qjs_rt_release_effect(NshQjsRuntime* rt, uint32_t handle) {
    if (!rt || handle >= rt->effects_len) return;
    if (JS_IsObject(rt->effects[handle])) {
        JSValue fn = rt->effects[handle];
        rt->effects[handle] = JS_NewInt32(rt->ctx, (int32_t)rt->free_effect);
        rt->free_effect = handle + 1;
        JS_FreeValue(rt->ctx, fn);
    }
}

void qjs_rt_remove_handlers(NshQjsRuntime* rt, uint32_t node_id) {
    if (!rt) return;
    size_t i = 0;
    for (int i = 0; i < NshTouchHandlerCount; i++) {
        if (i >= NshResponderFirst && has_touch_handler(rt,i,node_id)) rt->responder_handlers--;
        remove_indexed(rt->ctx, rt->touch_handlers[i], node_id);
    }
    for (int i = 0; i < NshInputEventCount; i++) remove_indexed(rt->ctx, rt->input_events[i], node_id);
    remove_indexed(rt->ctx, rt->animated_views, node_id);
    remove_indexed(rt->ctx, rt->splitter_handlers, node_id);
    for (int i = 0; i < 5; i++) remove_indexed(rt->ctx, rt->image_handlers[i], node_id);
    remove_indexed(rt->ctx, rt->host_fields, node_id);
    remove_indexed(rt->ctx, rt->component_event_handlers, node_id);
    remove_indexed(rt->ctx, rt->ready_handlers, node_id);
    remove_indexed(rt->ctx, rt->scroll_handlers, node_id);
    remove_indexed(rt->ctx, rt->scroll_observers, node_id);
    remove_indexed(rt->ctx, rt->legacy_scroll_handlers, node_id);
    remove_indexed(rt->ctx, rt->layout_handlers, node_id);
    while (i < rt->handlers_len) {
        if (rt->handlers[i].node_id == node_id) {
            JS_FreeValue(rt->ctx, rt->handlers[i].fn);
            rt->handlers[i] = rt->handlers[--rt->handlers_len];
        } else {
            i++;
        }
    }
    size_t li = 0;
    while (li < rt->lists_len) {
        if (rt->lists[li].list_id == node_id) {
            // Detach before cleanup. Disposing a row may remove nested lists.
            NshListState removed = rt->lists[li];
            rt->lists[li] = rt->lists[--rt->lists_len];
            for (size_t j = 0; j < removed.slots_len; j++) {
                if (removed.slots[j].created) rt->cbs.owner_dispose(rt->userdata, removed.slots[j].owner_id);
            }
            free_list_state_fields(rt->ctx, &removed);
            return;
        } else {
            li++;
        }
    }
}

static JSValue press_point(JSContext *ctx, float x, float y) {
    JSValue point = JS_NewObject(ctx);
    JS_SetPropertyStr(ctx,point,"x",JS_NewFloat64(ctx,x));
    JS_SetPropertyStr(ctx,point,"y",JS_NewFloat64(ctx,y));
    return point;
}

static JSValue event_modifiers(JSContext *ctx, uint8_t bits) {
    JSValue mods = JS_NewObject(ctx);
    static const char *names[] = {"control","alt","shift","platform","altGraph"};
    for (unsigned i=0; i<5; ++i)
        JS_SetPropertyStr(ctx,mods,names[i],JS_NewBool(ctx,(bits>>i)&1));
    return mods;
}

void qjs_rt_gesture(NshQjsRuntime *rt,const NshGestureSample *e) {
    JSContext *ctx=rt->ctx;
    unsigned kind=NshPanStart+e->kind;
    JSValue table=rt->input_events[kind-NshFileEnter];
    if (JS_IsUndefined(table)) return;
    JSValue fn=JS_GetPropertyUint32(ctx,table,e->id);
    if (JS_IsUndefined(fn)) return;
    JSValue arg=JS_NewObject(ctx);
    if (kind==NshPinch) {
        const char *phases[]={"start","move","end"};
        JS_SetPropertyStr(ctx,arg,"delta",JS_NewFloat64(ctx,e->value[0]));
        JS_SetPropertyStr(ctx,arg,"phase",JS_NewString(ctx,phases[e->phase]));
        JS_SetPropertyStr(ctx,arg,"position",js_pair(ctx,"x","y",e->origin));
        JS_SetPropertyStr(ctx,arg,"pagePosition",js_pair(ctx,"x","y",e->delta));
        JS_SetPropertyStr(ctx,arg,"modifiers",event_modifiers(ctx,e->mods));
    } else if (kind<=NshPanEnd) {
        JS_SetPropertyStr(ctx,arg,"origin",js_pair(ctx,"x","y",e->origin));
        JS_SetPropertyStr(ctx,arg,"translation",js_pair(ctx,"x","y",e->delta));
        JS_SetPropertyStr(ctx,arg,"velocity",js_pair(ctx,"x","y",e->velocity));
        JS_SetPropertyStr(ctx,arg,"cancelled",JS_NewBool(ctx,e->cancelled));
        if (e->values) {
            JSValue value=JS_NewObject(ctx);
            if (e->values&1) JS_SetPropertyStr(ctx,value,"x",JS_NewFloat64(ctx,e->value[0]));
            if (e->values&2) JS_SetPropertyStr(ctx,value,"y",JS_NewFloat64(ctx,e->value[1]));
            JS_SetPropertyStr(ctx,arg,"value",value);
        }
    } else {
        JS_SetPropertyStr(ctx,arg,kind<=NshPinchEnd ? "scale" : "rotation",JS_NewFloat64(ctx,e->value[0]));
        JS_SetPropertyStr(ctx,arg,"velocity",JS_NewFloat64(ctx,e->velocity[0]));
    }
    JSValue result=invoke_callback(ctx,fn,1,&arg);
    JS_FreeValue(ctx,fn);
    JS_FreeValue(ctx,arg);
    if (JS_IsException(result)) report_callback_error(ctx,"gesture");
    else JS_FreeValue(ctx,result);
    qjs_rt_drain_jobs(rt);
}

void qjs_rt_dispatch_key(NshQjsRuntime *rt, uint32_t id, const NshKeyTransition *e) {
    JSContext *ctx = rt->ctx;
    JSValue table = rt->input_events[(e->up ? NshKeyUp : NshKeyDown) - NshFileEnter];
    if (JS_IsUndefined(table)) return;
    JSValue fn = JS_GetPropertyUint32(ctx,table,id);
    if (JS_IsUndefined(fn)) return;
    JSValue arg = JS_NewObject(ctx);
    JS_SetPropertyStr(ctx,arg,"key",JS_NewString(ctx,e->key[0] ? e->key : "Unidentified"));
    JS_SetPropertyStr(ctx,arg,"code",JS_NewString(ctx,e->code));
    JS_SetPropertyStr(ctx,arg,"modifiers",event_modifiers(ctx,e->modifiers));
    JS_SetPropertyStr(ctx,arg,"timestamp",JS_NewFloat64(ctx,e->timestamp));
    JS_SetPropertyStr(ctx,arg,"repeat",JS_NewBool(ctx,e->repeat && !e->up));
    JS_SetPropertyStr(ctx,arg,"defaultPrevented",JS_NewBool(ctx,e->prevented));
    JS_SetPropertyStr(ctx,arg,"cancelled",JS_NewBool(ctx,e->up && e->cancelled));
    JS_SetPropertyStr(ctx,arg,"isComposing",JS_NewBool(ctx,e->composing));
    JSValue result = invoke_callback(ctx,fn,1,&arg);
    JS_FreeValue(ctx,fn);
    JS_FreeValue(ctx,arg);
    if (JS_IsException(result)) report_callback_error(ctx,"key");
    else JS_FreeValue(ctx,result);
}

void qjs_rt_dispatch_press(NshQjsRuntime *rt, const NshPress *e) {
    if (!rt || e->kind > NshOutside) return;
    JSContext *ctx = rt->ctx;
    bool outside = e->kind == NshOutside;
    int event = outside ? NshPressOutside : NshPressActivate + e->kind;
    JSValue table = rt->input_events[event - NshFileEnter];
    if (JS_IsUndefined(table)) return;
    JSValue fn = JS_GetPropertyUint32(ctx,table,e->id);
    if (JS_IsUndefined(fn)) return;
    JSValue arg = JS_NewObject(ctx);
    if (!outside) JS_SetPropertyStr(ctx,arg,"position",press_point(ctx,e->x,e->y));
    JS_SetPropertyStr(ctx,arg,"pagePosition",press_point(ctx,e->page_x,e->page_y));
    if (!outside) {
        JS_SetPropertyStr(ctx,arg,"modifiers",event_modifiers(ctx,e->mods));
        JS_SetPropertyStr(ctx,arg,"clickCount",JS_NewUint32(ctx,e->clicks));
    }
    JSValue result = invoke_callback(ctx,fn,1,&arg);
    JS_FreeValue(ctx,fn);
    JS_FreeValue(ctx,arg);
    if (JS_IsException(result)) report_callback_error(ctx,outside ? "press outside" : "press");
    else JS_FreeValue(ctx,result);
    qjs_rt_drain_jobs(rt);
}

// Resolve only the two mounted ends. Keep the row data and extractor
// alive across JS calls, which can dispose a list or grow the slot pool.
static JSValue selection_item_key(NshQjsRuntime *rt, uint32_t list, uint32_t cell) {
    JSContext *ctx = rt->ctx;
    NshListState *ls = find_list_state(rt,list);
    if (!ls) return JS_UNDEFINED;
    for (size_t i=0; i<ls->slots_len; i++) {
        NshListSlot *slot = &ls->slots[i];
        if (!slot->created || slot->cell_node_id != cell) continue;
        JSValue index = js_signal_peek(ctx,slot->index_sig_val,0,NULL);
        uint32_t at;
        if (JS_ToUint32(ctx,&at,index) || at>=ls->count) { JS_FreeValue(ctx,index); return JS_UNDEFINED; }
        JSValue extractor = JS_DupValue(ctx,ls->key);
        JSValue data[] = { JS_NewUint32(ctx,list),JS_NewUint32(ctx,i) };
        JSValue item = js_rt_list_item_getter(ctx,JS_UNDEFINED,0,NULL,0,data);
        JSValue key = JS_UNDEFINED;
        if (JS_IsException(item)) key = JS_EXCEPTION;
        else if (JS_IsFunction(ctx,extractor)) {
            JSValue args[] = {item,index};
            key = JS_Call(ctx,extractor,JS_UNDEFINED,2,args);
        } else {
            if (JS_IsObject(item)) {
                key = JS_GetPropertyStr(ctx,item,"key");
                if (JS_IsUndefined(key) || JS_IsNull(key)) key = JS_GetPropertyStr(ctx,item,"id");
            }
            if (JS_IsUndefined(key) || JS_IsNull(key)) key = JS_DupValue(ctx,index);
        }
        JS_FreeValue(ctx,extractor);
        JS_FreeValue(ctx,index);
        JS_FreeValue(ctx,item);
        if (JS_IsException(key)) report_callback_error(ctx,"selection item key");
        if (JS_IsString(key)) return key;
        JSValue value = JS_IsNumber(key) ? JS_ToString(ctx,key) : JS_UNDEFINED;
        JS_FreeValue(ctx,key);
        return value;
    }
    return JS_UNDEFINED;
}

static void selection_endpoint(NshQjsRuntime *rt, JSValue event, const char *field) {
    JSContext *ctx = rt->ctx;
    JSValue tuple = JS_GetPropertyStr(ctx,event,field);
    if (!JS_IsArray(tuple)) { JS_FreeValue(ctx,tuple); return; }
    JSAtom atom = JS_NewAtom(ctx,field);
    JS_DeleteProperty(ctx,event,atom,0);
    JS_FreeAtom(ctx,atom);
    uint32_t ids[3] = {0};
    for (int i=0;i<3;i++) {
        JSValue part = JS_GetPropertyUint32(ctx,tuple,i);
        JS_ToUint32(ctx,&ids[i],part);
        JS_FreeValue(ctx,part);
    }
    JS_FreeValue(ctx,tuple);
    JSValue key = selection_item_key(rt,ids[0],ids[1]);
    if (JS_IsUndefined(key)) return;
    JSValue end = JS_NewObject(ctx);
    JS_SetPropertyStr(ctx,end,"key",key);
    JS_SetPropertyStr(ctx,end,"offset",JS_NewUint32(ctx,ids[2]));
    JS_SetPropertyStr(ctx,event,field+1,end);
}

static void dispatch_input_event(NshQjsRuntime *rt, uint32_t node_id, uint8_t kind,
                                 const char *text, size_t len, CFArrayRef packet) {
    JSContext *ctx = rt->ctx;
    JSValue table = rt->input_events[kind - NshFileEnter];
    if (JS_IsUndefined(table)) return;
    JSValue fn = JS_GetPropertyUint32(ctx, table, node_id);
    if (JS_IsUndefined(fn)) return;
    JSValue arg = JS_UNDEFINED;
    if (len) {
        char *z = js_strndup(ctx, text, len);
        arg = z ? JS_ParseJSON(ctx, z, len, "<input event>") : JS_EXCEPTION;
        js_free(ctx, z);
    }
    if (kind == NshSelectionChange && JS_IsObject(arg)) {
        selection_endpoint(rt,arg,"_anchor");
        selection_endpoint(rt,arg,"_focus");
    }
    if (packet && CFArrayGetCount(packet) > 2 && !JS_IsException(arg))
        arg = transfer_files(ctx,arg,packet,kind);
    if (kind == NshPasteFiles && packet && !JS_IsException(arg) && JS_IsFunction(ctx,fn)) {
        JSValue wrapped = JS_NewObject(ctx);
        if (JS_IsException(wrapped)) JS_FreeValue(ctx,arg);
        else if (JS_DefinePropertyValueStr(ctx,wrapped,"paste",arg,JS_PROP_C_W_E) < 0) {
            JS_FreeValue(ctx,wrapped);
            wrapped = JS_EXCEPTION;
        }
        arg = wrapped;
    }
    // A native paste or completed drop carries a separate path snapshot.
    // Resolve the listener and finish conversion before granting read access.
    if (packet && !JS_IsException(arg) && JS_IsFunction(ctx,fn)) {
        extern void nsh_grant_user_file(void *,const uint8_t *,size_t);
        CFArrayRef paths = CFArrayGetValueAtIndex(packet,1);
        for (CFIndex i=0; i<CFArrayGetCount(paths); ++i) {
            CFDataRef path = CFArrayGetValueAtIndex(paths,i);
            nsh_grant_user_file(rt->userdata,CFDataGetBytePtr(path),CFDataGetLength(path));
        }
    }
    JSValue result = JS_IsException(arg) || JS_IsException(fn) ? JS_EXCEPTION :
        invoke_callback(ctx, fn, len ? 1 : 0, &arg);
    JS_FreeValue(ctx, fn);
    JS_FreeValue(ctx, arg);
    if (JS_IsException(result)) report_callback_error(ctx, "input event");
    else JS_FreeValue(ctx, result);
    qjs_rt_drain_jobs(rt);
}

void qjs_rt_transfer(NshQjsRuntime *rt, uint32_t id, uint8_t kind, void *packet) {
    if (kind != NshPaste && kind != NshPasteFiles && kind != NshFileDrop) return;
    CFDataRef meta = CFArrayGetValueAtIndex(packet,0);
    dispatch_input_event(rt,id,kind,(const char *)CFDataGetBytePtr(meta),CFDataGetLength(meta),packet);
}

void qjs_rt_input_action(NshQjsRuntime* rt, uint32_t node_id, uint8_t kind, const char* text, size_t len) {
    if (!rt) return;
    if (kind >= NshFileEnter && kind < NshInputEventEnd) {
        dispatch_input_event(rt,node_id,kind,text,len,NULL);
        return;
    }
    for (size_t i = 0; i < rt->handlers_len; i++) {
        if (rt->handlers[i].node_id == node_id && rt->handlers[i].event_kind == kind) {
            bool has_text = kind == 1 || kind == 3 || kind == 9;
            JSValue arg = has_text ? JS_NewStringLen(rt->ctx, text ? text : "", len) :
                kind == 8 ? JS_NewBool(rt->ctx, len != 0) : JS_UNDEFINED;
            JSValue res = JS_IsException(arg) ? JS_EXCEPTION :
                invoke_callback(rt->ctx, rt->handlers[i].fn, has_text || kind == 8 ? 1 : 0, &arg);
            JS_FreeValue(rt->ctx, arg);
            if (JS_IsException(res)) {
                report_callback_error(rt->ctx, kind == 8 ? "menu hover" : "input");
            } else {
                JS_FreeValue(rt->ctx, res);
            }
            qjs_rt_drain_jobs(rt);
            return;
        }
    }
}

void qjs_rt_dispatch_input(NshQjsRuntime* rt, uint32_t node_id, const char* text, size_t len) {
    qjs_rt_input_action(rt, node_id, 1, text, len);
}

void qjs_rt_scroll_signal(NshQjsRuntime *rt, uint32_t id, uint8_t phase, float x, float y) {
    if (phase > NshRefresh-NshDragStart) return;
    JSContext *ctx = rt->ctx;
    JSValue table = rt->input_events[NshDragStart-NshFileEnter+phase];
    if (JS_IsUndefined(table)) return;
    JSValue fn = JS_GetPropertyUint32(ctx,table,id);
    if (JS_IsUndefined(fn)) return;
    JSValue value = JS_UNDEFINED;
    bool refresh = phase == NshRefresh-NshDragStart;
    if (!refresh) {
        value = JS_NewObject(ctx);
        if (!JS_IsException(value)) JS_SetPropertyStr(ctx,value,"offset",press_point(ctx,x,y));
    }
    JSValue result = JS_IsException(value) ? JS_EXCEPTION : invoke_callback(ctx,fn,!refresh,&value);
    JS_FreeValue(ctx,fn);
    JS_FreeValue(ctx,value);
    if (JS_IsException(result)) report_callback_error(ctx,"scroll phase");
    JS_FreeValue(ctx,result);
    qjs_rt_drain_jobs(rt);
}

void qjs_rt_dispatch_scroll(NshQjsRuntime* rt, uint32_t node_id, bool notify, bool observed, const float* metrics) {
    if (!rt) return;
    JSContext *ctx = rt->ctx;
    JSValue fn = JS_UNDEFINED;
    if (observed && !JS_IsUndefined(rt->scroll_observers)) {
        JSValue observer = JS_GetPropertyUint32(ctx, rt->scroll_observers, node_id);
        if (JS_IsFunction(ctx, observer)) {
            JSValue values[6];
            for (int i = 0; i < 6; ++i) values[i] = JS_NewFloat64(ctx, metrics[i]);
            JSValue result = invoke_callback(ctx, observer, 6, values);
            if (JS_IsException(result)) report_callback_error(ctx, "scroll observer");
            JS_FreeValue(ctx, result);
            qjs_rt_drain_jobs(rt);
        }
        JS_FreeValue(ctx, observer);
    }
    if (!notify) return;
    if (!JS_IsUndefined(rt->scroll_handlers)) fn = JS_GetPropertyUint32(ctx, rt->scroll_handlers, node_id);
    bool legacy = JS_IsUndefined(fn);
    if (legacy && !JS_IsUndefined(rt->legacy_scroll_handlers))
        fn = JS_GetPropertyUint32(ctx, rt->legacy_scroll_handlers, node_id);
    if (JS_IsUndefined(fn)) return;
    JSValue args[2] = {JS_UNDEFINED, JS_UNDEFINED};
    JSValue res = JS_EXCEPTION;
    if (JS_IsException(fn)) goto done;
    if (legacy) {
        args[0] = JS_NewFloat64(ctx, metrics[1]);
        args[1] = JS_NewFloat64(ctx, metrics[3]);
    } else {
        args[0] = JS_NewObject(ctx);
        if (JS_IsException(args[0]) ||
            JS_SetPropertyStr(ctx,args[0],"zoomScale",JS_NewFloat64(ctx,metrics[6])) < 0 ||
            JS_SetPropertyStr(ctx, args[0], "offset", js_pair(ctx, "x", "y", metrics)) < 0 ||
            JS_SetPropertyStr(ctx, args[0], "size", js_pair(ctx, "width", "height", metrics+2)) < 0 ||
            JS_SetPropertyStr(ctx, args[0], "contentSize", js_pair(ctx, "width", "height", metrics+4)) < 0) goto done;
    }
    res = invoke_callback(ctx, fn, legacy ? 2 : 1, args);
done:
    JS_FreeValue(ctx, fn);
    JS_FreeValue(ctx, args[0]);
    JS_FreeValue(ctx, args[1]);
    if (JS_IsException(res)) report_callback_error(ctx, "scroll");
    JS_FreeValue(ctx, res);
    qjs_rt_drain_jobs(rt);
}

void qjs_rt_drain_jobs(NshQjsRuntime* rt) {
    if (!rt || (!rt->rejections && !JS_IsJobPending(rt->js_rt))) return;
    JSContext* pctx = NULL;
    int status;
    do {
        status = JS_ExecutePendingJob(rt->js_rt, &pctx);
    } while (status > 0);
    if (status < 0 && pctx) report_callback_error(pctx, "job");
    finish_rejections(rt, true);
}
