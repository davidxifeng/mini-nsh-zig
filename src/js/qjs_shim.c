#include "qjs_shim.h"
#include "quickjs.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    uint32_t node_id;
    uint8_t event_kind; /* 0 = press, 1 = input_change */
    JSValue fn;
} NshHandlerEntry;

struct NshQjsRuntime {
    JSRuntime* js_rt;
    JSContext* ctx;
    NshJsHostCallbacks cbs;
    void* userdata;

    JSClassID signal_class_id;

    JSValue* effects;
    size_t effects_len;
    size_t effects_cap;

    NshHandlerEntry* handlers;
    size_t handlers_len;
    size_t handlers_cap;
};

typedef struct {
    uint32_t sig_id;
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
    JS_FreeValue(ctx, exc);
}

static NshQjsRuntime* get_rt(JSContext* ctx) {
    return (NshQjsRuntime*)JS_GetContextOpaque(ctx);
}

/* ---- Signal Class (callable: s(), s.get(), s.peek(), s.set(v), s.update(fn)) ---- */

static void signal_finalizer(JSRuntime* rt, JSValue val) {
    NshSignalData* data = (NshSignalData*)JS_GetOpaque(val, JS_GetClassID(val));
    if (data) {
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
    data->value = JS_DupValue(ctx, argc > 0 ? argv[0] : JS_UNDEFINED);
    data->owner_rt = rt;
    JS_SetOpaque(obj, data);

    JS_SetPropertyStr(ctx, obj, "get", JS_NewCFunction(ctx, js_signal_get, "get", 0));
    JS_SetPropertyStr(ctx, obj, "peek", JS_NewCFunction(ctx, js_signal_peek, "peek", 0));
    JS_SetPropertyStr(ctx, obj, "set", JS_NewCFunction(ctx, js_signal_set, "set", 1));
    JS_SetPropertyStr(ctx, obj, "update", JS_NewCFunction(ctx, js_signal_update, "update", 1));
    return obj;
}

static JSValue js_nsh_effect(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    if (argc < 1 || !JS_IsFunction(ctx, argv[0])) {
        return JS_ThrowTypeError(ctx, "effect expects a function");
    }
    if (rt->effects_len == rt->effects_cap) {
        size_t new_cap = rt->effects_cap ? rt->effects_cap * 2 : 16;
        rt->effects = (JSValue*)realloc(rt->effects, new_cap * sizeof(JSValue));
        rt->effects_cap = new_cap;
    }
    uint32_t handle = (uint32_t)rt->effects_len;
    rt->effects[rt->effects_len++] = JS_DupValue(ctx, argv[0]);
    rt->cbs.effect_create(rt->userdata, handle);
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

/* ---- Style Parsing (Zero-JSON C decoding directly from JSObject) ---- */

static int hex_nibble(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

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
        int ok = 0;
        if (len == 7 && s[0] == '#') {
            int r1 = hex_nibble(s[1]), r2 = hex_nibble(s[2]);
            int g1 = hex_nibble(s[3]), g2 = hex_nibble(s[4]);
            int b1 = hex_nibble(s[5]), b2 = hex_nibble(s[6]);
            if (r1 >= 0 && r2 >= 0 && g1 >= 0 && g2 >= 0 && b1 >= 0 && b2 >= 0) {
                out_rgba[0] = (float)((r1 << 4) | r2) / 255.0f;
                out_rgba[1] = (float)((g1 << 4) | g2) / 255.0f;
                out_rgba[2] = (float)((b1 << 4) | b2) / 255.0f;
                out_rgba[3] = 1.0f;
                ok = 1;
            }
        } else if (len == 9 && s[0] == '#') {
            int r1 = hex_nibble(s[1]), r2 = hex_nibble(s[2]);
            int g1 = hex_nibble(s[3]), g2 = hex_nibble(s[4]);
            int b1 = hex_nibble(s[5]), b2 = hex_nibble(s[6]);
            int a1 = hex_nibble(s[7]), a2 = hex_nibble(s[8]);
            if (r1 >= 0 && r2 >= 0 && g1 >= 0 && g2 >= 0 && b1 >= 0 && b2 >= 0 && a1 >= 0 && a2 >= 0) {
                out_rgba[0] = (float)((r1 << 4) | r2) / 255.0f;
                out_rgba[1] = (float)((g1 << 4) | g2) / 255.0f;
                out_rgba[2] = (float)((b1 << 4) | b2) / 255.0f;
                out_rgba[3] = (float)((a1 << 4) | a2) / 255.0f;
                ok = 1;
            }
        }
        JS_FreeCString(ctx, s);
        return ok;
    }
    return 0;
}

static int read_f32_prop(JSContext* ctx, JSValue obj, const char* name, float* out) {
    JSValue v = JS_GetPropertyStr(ctx, obj, name);
    if (JS_IsUndefined(v) || JS_IsNull(v)) {
        JS_FreeValue(ctx, v);
        return 0;
    }
    double d = 0;
    int ok = (JS_ToFloat64(ctx, &d, v) == 0);
    JS_FreeValue(ctx, v);
    if (ok) *out = (float)d;
    return ok;
}

static int read_dim_prop(JSContext* ctx, JSValue obj, const char* name, uint8_t* kind, float* val) {
    JSValue v = JS_GetPropertyStr(ctx, obj, name);
    if (JS_IsUndefined(v) || JS_IsNull(v)) {
        JS_FreeValue(ctx, v);
        return 0;
    }
    if (JS_IsNumber(v)) {
        double d = 0;
        int ok = (JS_ToFloat64(ctx, &d, v) == 0);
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
                *kind = 2;
                *val = (float)atof(s) / 100.0f;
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

static void parse_state_style_obj(JSContext* ctx, JSValue obj, NshJsStateStyle* st) {
    memset(st, 0, sizeof(*st));
    if (!JS_IsObject(obj)) return;
    st->present = 1;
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
    if (read_f32_prop(ctx, obj, "borderWidth", &st->border_width)) st->has_border_width = 1;
    if (read_f32_prop(ctx, obj, "borderRadius", &st->corner_radius)) st->has_corner_radius = 1;
    if (read_f32_prop(ctx, obj, "opacity", &st->opacity)) st->has_opacity = 1;
}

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
                else if (strcmp(s, "block") == 0) st->display = 1;
                else st->display = 0;
                JS_FreeCString(ctx, s);
            }
        }
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "flexDirection");
        if (JS_IsString(v)) {
            const char* s = JS_ToCString(ctx, v);
            if (s) {
                st->has_flex_direction = 1;
                st->flex_direction = (strcmp(s, "row") == 0) ? 0 : 1;
                JS_FreeCString(ctx, s);
            }
        }
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "justifyContent");
        if (JS_IsString(v)) {
            const char* s = JS_ToCString(ctx, v);
            if (s) {
                st->has_justify_content = 1;
                if (strcmp(s, "flex-end") == 0) st->justify_content = 1;
                else if (strcmp(s, "center") == 0) st->justify_content = 2;
                else if (strcmp(s, "space-between") == 0) st->justify_content = 3;
                else if (strcmp(s, "space-around") == 0) st->justify_content = 4;
                else if (strcmp(s, "space-evenly") == 0) st->justify_content = 5;
                else st->justify_content = 0;
                JS_FreeCString(ctx, s);
            }
        }
        JS_FreeValue(ctx, v);
    }
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "alignItems");
        if (JS_IsString(v)) {
            const char* s = JS_ToCString(ctx, v);
            if (s) {
                st->has_align_items = 1;
                if (strcmp(s, "flex-start") == 0) st->align_items = 1;
                else if (strcmp(s, "flex-end") == 0) st->align_items = 2;
                else if (strcmp(s, "center") == 0) st->align_items = 3;
                else if (strcmp(s, "stretch") == 0) st->align_items = 4;
                else st->align_items = 0;
                JS_FreeCString(ctx, s);
            }
        }
        JS_FreeValue(ctx, v);
    }

    if (read_f32_prop(ctx, obj, "flexGrow", &st->flex_grow)) st->has_flex_grow = 1;
    if (read_f32_prop(ctx, obj, "flexShrink", &st->flex_shrink)) st->has_flex_shrink = 1;
    if (read_dim_prop(ctx, obj, "width", &st->width_kind, &st->width)) st->has_width = 1;
    if (read_dim_prop(ctx, obj, "height", &st->height_kind, &st->height)) st->has_height = 1;

    float pad_all = 0;
    if (read_f32_prop(ctx, obj, "padding", &pad_all)) {
        st->has_padding = 1;
        st->pad_t = st->pad_r = st->pad_b = st->pad_l = pad_all;
    }
    float pad_x = 0, pad_y = 0;
    if (read_f32_prop(ctx, obj, "paddingHorizontal", &pad_x)) {
        st->has_padding = 1;
        st->pad_l = st->pad_r = pad_x;
    }
    if (read_f32_prop(ctx, obj, "paddingVertical", &pad_y)) {
        st->has_padding = 1;
        st->pad_t = st->pad_b = pad_y;
    }
    if (read_f32_prop(ctx, obj, "paddingLeft", &st->pad_l)) st->has_padding = 1;
    if (read_f32_prop(ctx, obj, "paddingTop", &st->pad_t)) st->has_padding = 1;
    if (read_f32_prop(ctx, obj, "paddingRight", &st->pad_r)) st->has_padding = 1;
    if (read_f32_prop(ctx, obj, "paddingBottom", &st->pad_b)) st->has_padding = 1;

    float mar_all = 0;
    if (read_f32_prop(ctx, obj, "margin", &mar_all)) {
        st->has_margin = 1;
        st->mar_t = st->mar_r = st->mar_b = st->mar_l = mar_all;
    }
    if (read_f32_prop(ctx, obj, "marginLeft", &st->mar_l)) st->has_margin = 1;
    if (read_f32_prop(ctx, obj, "marginTop", &st->mar_t)) st->has_margin = 1;
    if (read_f32_prop(ctx, obj, "marginRight", &st->mar_r)) st->has_margin = 1;
    if (read_f32_prop(ctx, obj, "marginBottom", &st->mar_b)) st->has_margin = 1;

    float gap_all = 0;
    if (read_f32_prop(ctx, obj, "gap", &gap_all)) {
        st->has_gap = 1;
        st->gap_w = st->gap_h = gap_all;
    }
    if (read_f32_prop(ctx, obj, "columnGap", &st->gap_w)) st->has_gap = 1;
    if (read_f32_prop(ctx, obj, "rowGap", &st->gap_h)) st->has_gap = 1;

    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "backgroundColor");
        if (parse_color(ctx, v, st->bg_rgba)) st->has_bg = 1;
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
        if (parse_color(ctx, v, st->border_rgba)) st->has_border_color = 1;
        JS_FreeValue(ctx, v);
    }
    if (read_f32_prop(ctx, obj, "borderWidth", &st->border_width)) st->has_border_width = 1;
    if (read_f32_prop(ctx, obj, "borderRadius", &st->corner_radius)) st->has_corner_radius = 1;
    if (read_f32_prop(ctx, obj, "opacity", &st->opacity)) st->has_opacity = 1;

    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "color");
        if (parse_color(ctx, v, st->text_rgba)) st->has_text_color = 1;
        JS_FreeValue(ctx, v);
    }
    if (read_f32_prop(ctx, obj, "fontSize", &st->font_size)) st->has_font_size = 1;
    {
        JSValue v = JS_GetPropertyStr(ctx, obj, "fontWeight");
        if (JS_IsString(v)) {
            const char* s = JS_ToCString(ctx, v);
            if (s) {
                st->has_font_bold = 1;
                st->font_bold = (strcmp(s, "bold") == 0 || strcmp(s, "600") == 0 || strcmp(s, "700") == 0) ? 1 : 0;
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

static JSValue js_set_style(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0])) return JS_EXCEPTION;
    NshJsStyle st;
    parse_style_obj(ctx, argv[1], &st);
    rt->cbs.set_style(rt->userdata, id, &st);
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
            rt->handlers[i].fn = JS_DupValue(rt->ctx, fn);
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
        .fn = JS_DupValue(rt->ctx, fn),
    };
}

static JSValue js_on_press(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    NshQjsRuntime* rt = get_rt(ctx);
    uint32_t id = 0;
    if (argc < 2 || JS_ToUint32(ctx, &id, argv[0]) || !JS_IsFunction(ctx, argv[1])) {
        return JS_ThrowTypeError(ctx, "onPress(nodeId, fn)");
    }
    register_handler(rt, id, 0, argv[1]);
    rt->cbs.listen(rt->userdata, id, 0, 1);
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

static JSValue js_console_log(JSContext* ctx, JSValue this_val, int argc, JSValue* argv) {
    for (int i = 0; i < argc; i++) {
        const char* s = JS_ToCString(ctx, argv[i]);
        if (s) {
            fprintf(stderr, "%s%s", i > 0 ? " " : "", s);
            JS_FreeCString(ctx, s);
        }
    }
    fprintf(stderr, "\n");
    return JS_UNDEFINED;
}

static const JSCFunctionListEntry nsh_module_funcs[] = {
    JS_CFUNC_DEF("signal", 1, js_nsh_signal),
    JS_CFUNC_DEF("effect", 1, js_nsh_effect),
    JS_CFUNC_DEF("batch", 1, js_nsh_batch),
    JS_CFUNC_DEF("createView", 0, js_create_view),
    JS_CFUNC_DEF("createText", 1, js_create_text),
    JS_CFUNC_DEF("createInput", 1, js_create_input),
    JS_CFUNC_DEF("insert", 3, js_insert),
    JS_CFUNC_DEF("remove", 1, js_remove),
    JS_CFUNC_DEF("deleteNode", 1, js_delete_node),
    JS_CFUNC_DEF("setText", 2, js_set_text),
    JS_CFUNC_DEF("setInputValue", 2, js_set_input_value),
    JS_CFUNC_DEF("setInputPlaceholder", 2, js_set_input_placeholder),
    JS_CFUNC_DEF("setInputMaxLength", 2, js_set_input_max_length),
    JS_CFUNC_DEF("setDisabled", 2, js_set_disabled),
    JS_CFUNC_DEF("setStyle", 2, js_set_style),
    JS_CFUNC_DEF("onPress", 2, js_on_press),
    JS_CFUNC_DEF("onInputChange", 2, js_on_input_change),
    JS_PROP_INT32_DEF("ROOT_ID", 1, JS_PROP_CONFIGURABLE),
};

static int nsh_module_init(JSContext* ctx, JSModuleDef* m) {
    return JS_SetModuleExportList(ctx, m, nsh_module_funcs, sizeof(nsh_module_funcs) / sizeof(nsh_module_funcs[0]));
}

static JSModuleDef* nsh_module_loader(JSContext* ctx, const char* module_name, void* opaque) {
    (void)opaque;
    if (strcmp(module_name, "nsh") == 0) {
        JSModuleDef* m = JS_NewCModule(ctx, "nsh", nsh_module_init);
        if (!m) return NULL;
        JS_AddModuleExportList(ctx, m, nsh_module_funcs, sizeof(nsh_module_funcs) / sizeof(nsh_module_funcs[0]));
        return m;
    }
    JS_ThrowReferenceError(ctx, "Unsupported module '%s' (mini-nsh-zig exposes 'nsh')", module_name);
    return NULL;
}

NshQjsRuntime* qjs_rt_create(const NshJsHostCallbacks* cbs, void* userdata, size_t mem_limit_bytes) {
    NshQjsRuntime* rt = (NshQjsRuntime*)calloc(1, sizeof(NshQjsRuntime));
    rt->cbs = *cbs;
    rt->userdata = userdata;

    rt->js_rt = JS_NewRuntime();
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

    rt->ctx = JS_NewContext(rt->js_rt);
    JS_SetContextOpaque(rt->ctx, rt);

    JSValue global = JS_GetGlobalObject(rt->ctx);
    JSValue console = JS_NewObject(rt->ctx);
    JS_SetPropertyStr(rt->ctx, console, "log", JS_NewCFunction(rt->ctx, js_console_log, "log", 1));
    JS_SetPropertyStr(rt->ctx, global, "console", console);
    JS_FreeValue(rt->ctx, global);

    return rt;
}

void qjs_rt_destroy(NshQjsRuntime* rt) {
    if (!rt) return;
    for (size_t i = 0; i < rt->effects_len; i++) {
        JS_FreeValue(rt->ctx, rt->effects[i]);
    }
    free(rt->effects);
    for (size_t i = 0; i < rt->handlers_len; i++) {
        JS_FreeValue(rt->ctx, rt->handlers[i].fn);
    }
    free(rt->handlers);
    JS_RunGC(rt->js_rt);
    JS_FreeContext(rt->ctx);
    JS_FreeRuntime(rt->js_rt);
    free(rt);
}

int qjs_rt_eval_module(
    NshQjsRuntime* rt,
    const char* filename,
    const char* code,
    size_t code_len,
    char* err_buf,
    size_t err_buf_len
) {
    JSValue val = JS_Eval(rt->ctx, code, code_len, filename, JS_EVAL_TYPE_MODULE);
    if (JS_IsException(val)) {
        write_err(rt->ctx, err_buf, err_buf_len);
        return -1;
    }
    JS_FreeValue(rt->ctx, val);
    qjs_rt_drain_jobs(rt);
    return 0;
}

void qjs_rt_invoke_effect(NshQjsRuntime* rt, uint32_t handle) {
    if (!rt || handle >= rt->effects_len) return;
    JSValue res = JS_Call(rt->ctx, rt->effects[handle], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(res)) {
        char buf[512];
        write_err(rt->ctx, buf, sizeof(buf));
        fprintf(stderr, "[QuickJS effect error] %s\n", buf);
    } else {
        JS_FreeValue(rt->ctx, res);
    }
}

void qjs_rt_dispatch_press(NshQjsRuntime* rt, uint32_t node_id) {
    if (!rt) return;
    for (size_t i = 0; i < rt->handlers_len; i++) {
        if (rt->handlers[i].node_id == node_id && rt->handlers[i].event_kind == 0) {
            JSValue res = JS_Call(rt->ctx, rt->handlers[i].fn, JS_UNDEFINED, 0, NULL);
            if (JS_IsException(res)) {
                char buf[512];
                write_err(rt->ctx, buf, sizeof(buf));
                fprintf(stderr, "[QuickJS press error] %s\n", buf);
            } else {
                JS_FreeValue(rt->ctx, res);
            }
            qjs_rt_drain_jobs(rt);
            return;
        }
    }
}

void qjs_rt_dispatch_input(NshQjsRuntime* rt, uint32_t node_id, const char* text, size_t len) {
    if (!rt) return;
    for (size_t i = 0; i < rt->handlers_len; i++) {
        if (rt->handlers[i].node_id == node_id && rt->handlers[i].event_kind == 1) {
            JSValue arg = JS_NewStringLen(rt->ctx, text ? text : "", len);
            JSValue res = JS_Call(rt->ctx, rt->handlers[i].fn, JS_UNDEFINED, 1, &arg);
            JS_FreeValue(rt->ctx, arg);
            if (JS_IsException(res)) {
                char buf[512];
                write_err(rt->ctx, buf, sizeof(buf));
                fprintf(stderr, "[QuickJS input error] %s\n", buf);
            } else {
                JS_FreeValue(rt->ctx, res);
            }
            qjs_rt_drain_jobs(rt);
            return;
        }
    }
}

void qjs_rt_drain_jobs(NshQjsRuntime* rt) {
    if (!rt) return;
    JSContext* pctx = NULL;
    while (JS_ExecutePendingJob(rt->js_rt, &pctx) > 0) {}
}
