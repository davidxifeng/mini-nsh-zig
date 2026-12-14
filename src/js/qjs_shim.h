#ifndef NSH_QJS_SHIM_H
#define NSH_QJS_SHIM_H

#include <stddef.h>
#include <stdbool.h>
#include "../core/paragraph.h"
#include "../core/text_run.h"
#include "../core/outline.h"
#include "../core/input.h"
#include "../core/shadow.h"
#include "../core/gradient.h"
#include "../core/filter.h"
#include "../core/borders.h"
#include "../core/object_position.h"
#include "../core/backdrop.h"
#include "../core/transition.h"
#include "../core/transform.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NshQjsRuntime NshQjsRuntime;

typedef struct {
    void *task;
    const char *path;
    size_t path_len;
    const uint8_t *data;
    size_t len;
    uint32_t op, flags;
} NshFileRequest;

typedef enum { NSH_SOURCE, NSH_EMBEDDED, NSH_BYTECODE } NshModuleKind;

// Host owns module paths, source buffers and serialized bytecode for the call.
// save selects compilation, issue selects import checking without serialization.
// Both null means loading an existing archive.
typedef struct {
    void* userdata;
    const char* (*resolve)(void*, const char* base, const char* request);
    const uint8_t* (*load)(void*, const char* name, size_t* len, NshModuleKind* kind);
    int (*save)(void*, const char* name, const uint8_t* bytes, size_t len);
    void (*issue)(void*, const char*, const char*, const char*, const char*);
} NshModules;

int qjs_compile_project(NshModules* modules, const char* entry, char* err, size_t cap);
int qjs_rt_eval_project(NshQjsRuntime* rt, NshModules* modules, const char* entry, char* err, size_t cap);

typedef struct NshJsStateStyle {
    uint8_t present;
    uint8_t has_color;
    float color_rgba[4];
    uint8_t has_bg;
    float bg_rgba[4];
    uint8_t has_border_color;
    float border_rgba[4];
    uint8_t has_border_width;
    float border_width;
    NshOutline outline;
    uint8_t has_corner_radius;
    float corner_radius;
    uint8_t has_opacity;
    float opacity;
    uint8_t has_transition_ms;
    uint16_t transition_ms;
} NshJsStateStyle;

typedef struct {uint32_t other;float weight, alpha;uint8_t space, arc, reverse, reserved;} NshCurrentColor;
typedef struct NshJsStyle {
    struct { uint8_t kinds[6]; float values[6]; NshBorderSides borders; } logical;
    void *grid;
    NshTransform transform;
    uint8_t justify_items, justify_self;
    uint8_t direction, has_logical;
    uint8_t has_display;
    uint8_t display;
    uint8_t has_flex_direction;
    uint8_t flex_direction;
    uint8_t has_justify_content;
    uint8_t justify_content;
    uint8_t has_align_items;
    uint8_t align_items;

    uint8_t patch; /* imperative setStyle only */
    uint8_t has_flex_grow;
    float flex_grow;
    uint8_t align_content;
    uint8_t has_flex_shrink;
    float flex_shrink;

    uint8_t pointer_events, cursor, visibility;
    uint8_t position;
    uint32_t sticky_binding[2];
    uint8_t basis_kind;
    float basis;
    uint8_t inset_kind[4];
    float inset[4];
    uint8_t size_kind[6]; /* 0 unset, 1 auto, 2 px, 3 percent */
    float sizes[6];
    uint32_t environment;
    uint8_t has_padding, percent_padding, box_sizing, has_ratio;
    float padding[4];
    float aspect_ratio;
    uint8_t align_self;
    uint8_t flex_wrap;
    uint8_t overflow, user_select, has_z_index;
    int32_t z_index;
    uint8_t margin_kind[4];
    float margin[4];

    uint8_t has_gap;
    float gap_w, gap_h;

    uint8_t has_bg;
    float bg_rgba[4];
    uint8_t has_hover_bg;
    float hover_bg_rgba[4];
    uint8_t has_active_bg;
    float active_bg_rgba[4];
    uint8_t has_border_color;
    float border_rgba[4];

    uint8_t has_border_width;
    float border_width;
    NshOutline outline;
    uint8_t has_corner_radius;
    float corner_radius;
    uint8_t has_opacity;
    float opacity;
    uint8_t has_transition_ms;
    uint16_t transition_ms;

    NshBackdrop backdrop;
    NshTransition transition;
    NshClipInset inset_clip;
    NshKeyframes animation;
    uint8_t has_tint;
    float tint_rgba[4];
    uint8_t edit_mask;
    float edit_colors[3][4];
    NshObjectPosition image_position;
    uint8_t object_fit; /* 0=unset, 1=contain, 2=cover, 3=fill, 4=center, 5=scale-down */
    uint8_t has_text_color;
    float text_rgba[4];
    uint8_t has_font_size;
    float font_size;
    uint8_t has_font_bold;
    uint8_t font_bold;
    uint8_t italic, text_transform;
    NshDecoration decoration;
    struct { uint8_t kind; float value; } vertical_align;
    uint16_t paragraph_mask;
    uint8_t tracking_em,indent_em;
    NshParagraph paragraph;

    NshJsStateStyle hover_style;
    NshJsStateStyle active_style;
    NshJsStateStyle focus_style;
    NshJsStateStyle disabled_style;
    NshFilter *filters;
    size_t filter_count,filter_total;
    uint8_t has_filters;
    NshGradientStop *gradients;
    size_t gradient_count, mask_count;
    uint8_t has_gradients;
    NshShadow *shadows;
    size_t shadow_count;
    uint8_t has_shadows, text_shadow_state;
    NshShadow text_shadow;
    NshCurrentColor current_bg, current_border;
    NshBorderSides sides;
} NshJsStyle;

typedef struct {
    const char* ptr;
    size_t len;
} TemplateString;

typedef struct {
    uint32_t children;
    uint8_t text_node, disabled;
    uint32_t parent;
    TemplateString text, classes, test_id;
    NshJsStyle* style;
} TemplateNode;

void qjs_task_run(void* task, double frame_ms);
void qjs_task_release(void* task);

typedef struct NshJsHostCallbacks {
    uint32_t (*schedule)(void*, uint8_t, double, void*);
    void (*cancel)(void*, uint32_t, uint8_t);
    void (*viewport)(void*, float* values);
    int (*configure_window)(void*, const char*, size_t, const char*, size_t, const float*, uint8_t);
    const char *(*file_start)(void*, const NshFileRequest*);
    const char *(*system_info)(void*, uint32_t);
    const char *host_script;
    int (*host_send)(void*, int, const char*, size_t, const char*, size_t, double, void*);
    const char *storage_script;
    bool (*storage_watch)(void*, uint32_t);
    int (*storage)(void*, int, const char*, size_t, const char*, size_t, void*);
    double (*clock_ms)(void*);
    uint64_t (*native_start)(void*, void*);
    void (*native_wake)(void*, uint64_t);
    void* (*prepare_template)(void*, const TemplateNode*, uint32_t);
    void (*release_template)(void*);
    void (*request_layout)(void*);
    uint8_t (*scroll_position)(void*, uint32_t, uint32_t*, float*);
    uint8_t (*measure)(void*, uint32_t, float*);
    uint32_t (*create_template)(void*, void*);
    uint32_t (*create_node)(void* userdata, uint8_t tag);
    void (*insert_node)(void* userdata, uint32_t parent, uint32_t child, uint32_t before, uint8_t has_before);
    void (*remove_node)(void* userdata, uint32_t id);
    void (*delete_node)(void* userdata, uint32_t id);
    void (*set_test_id)(void* userdata, uint32_t id, const char* ptr, size_t len);
    void (*set_text)(void* userdata, uint32_t id, const char* ptr, size_t len);
    void (*image_effect)(void*, uint32_t, bool, bool, float);
    void (*set_image)(void* userdata, uint32_t id, const char* src_ptr, size_t src_len, uint8_t fit, float width, float height);
    void (*set_input_value)(void* userdata, uint32_t id, const char* ptr, size_t len);
    void (*set_input_placeholder)(void* userdata, uint32_t id, const char* ptr, size_t len);
    void (*set_style)(void* userdata, uint32_t id, const NshJsStyle* style);
    uint8_t (*token)(void*, const char*, size_t, const char**, size_t*, double*);
    bool (*scheme)(void*, int32_t);
    bool (*set_theme)(void*, const char*, size_t, char*, size_t);
    void (*set_class)(void* userdata, uint32_t id, const char* ptr, size_t len);
    void (*set_state_style)(void* userdata, uint32_t id, uint8_t state_slot, const NshJsStateStyle* state_style);
    void (*set_disabled)(void* userdata, uint32_t id, uint8_t disabled);
    void (*set_input_max_length)(void* userdata, uint32_t id, uint32_t max_length);
    void (*listen)(void* userdata, uint32_t id, uint8_t event_kind, uint8_t enabled);
    void (*set_list_config)(void* userdata, uint32_t list_id, uint32_t item_count, float item_height, uint32_t overscan, uint8_t height_mode, /* fixed=0, measured=1, fixed with separator=2 */ uint8_t initial_end, uint32_t initial_index, uint32_t at, uint32_t removed, float start_threshold, float end_threshold);
    void (*set_list_extra)(void* userdata, uint32_t list_id, uint8_t role, uint32_t node_id);
    void (*set_list_cell)(void* userdata, uint32_t list_id, uint32_t slot_id, uint32_t cell_node_id);

    uint64_t (*signal_create)(void* userdata);
    void (*signal_track)(void* userdata, uint64_t sig_id);
    void (*signal_notify)(void* userdata, uint64_t sig_id);
    int (*probe_binding)(void* userdata, void* binding);
    int (*effect_create)(void* userdata, uint32_t cb_handle, uint64_t output);
    uint8_t (*set_tracking)(void* userdata, uint8_t enabled);
    int (*on_cleanup)(void* userdata, void* callback);
    void (*batch_begin)(void* userdata);
    void (*batch_end)(void* userdata);

    uint64_t (*owner_create)(void* userdata);
    uint64_t (*owner_enter)(void* userdata, uint64_t oid);
    void (*owner_leave)(void* userdata, uint64_t prev_oid);
    void (*report_error)(void* userdata, const char* kind, const char* text);
    void (*owner_dispose)(void* userdata, uint64_t oid);
} NshJsHostCallbacks;

NshQjsRuntime* qjs_rt_create(const NshJsHostCallbacks* cbs, void* userdata, size_t mem_limit_bytes);
int qjs_rt_take_callback_failure(NshQjsRuntime* rt);
void qjs_rt_trace_native(NshQjsRuntime* rt);
void qjs_rt_destroy(NshQjsRuntime* rt);

int qjs_rt_eval_module(
    NshQjsRuntime* rt,
    const char* filename,
    const char* code,
    size_t code_len,
    char* err_buf,
    size_t err_buf_len
);

int qjs_rt_compile_module_bytecode(
    NshQjsRuntime* rt,
    const char* filename,
    const char* code,
    size_t code_len,
    uint8_t** out_buf,
    size_t* out_len,
    char* err_buf,
    size_t err_buf_len
);
void qjs_rt_free_bytecode(uint8_t* buf);
int qjs_rt_eval_bytecode(
    NshQjsRuntime* rt,
    const uint8_t* bytes,
    size_t len,
    char* err_buf,
    size_t err_buf_len
);

typedef struct NshJsListBind {
    uint32_t list_id;
    uint32_t slot_id;
    uint32_t index;
} NshJsListBind;

void qjs_binding_run(void* ptr);
int qjs_binding_save(void* ptr, uint32_t* handle);
void qjs_rt_invoke_effect(NshQjsRuntime* rt, uint32_t handle);
void qjs_run_cleanup(void* callback);
void qjs_rt_release_effect(NshQjsRuntime* rt, uint32_t handle);
void qjs_rt_remove_handlers(NshQjsRuntime* rt, uint32_t node_id);
void qjs_rt_dispatch_press(NshQjsRuntime* rt, const NshPress *event);
void qjs_rt_transfer(NshQjsRuntime* rt, uint32_t id, uint8_t kind, void* packet);
void qjs_rt_input_action(NshQjsRuntime* rt, uint32_t node_id, uint8_t kind, const char* text, size_t len);
void qjs_rt_dispatch_input(NshQjsRuntime* rt, uint32_t node_id, const char* text, size_t len);
void qjs_rt_list_size(NshQjsRuntime* rt, uint32_t id, float w, float h);
void qjs_rt_list_edge(NshQjsRuntime* rt, uint32_t id, uint8_t flags, uint32_t start, uint32_t end);
void qjs_rt_dispatch_scroll(NshQjsRuntime* rt, uint32_t node_id, bool notify, bool observed, const float* metrics);
void qjs_rt_bind_list_cells(NshQjsRuntime* rt, const NshJsListBind* binds, size_t count);
typedef struct { uint32_t id; float frame[4]; } NshLayoutEvent;
typedef struct { uint32_t id; size_t start,len; const uint16_t *text; size_t units; } NshTextLayoutEvent;
void qjs_rt_after_layout(NshQjsRuntime* rt, const NshLayoutEvent* events, size_t count,
    const NshTextLayoutEvent *texts,size_t text_count,const NshTextLine *lines);
void qjs_rt_drain_jobs(NshQjsRuntime* rt);

#ifdef __cplusplus
}
#endif

#endif
