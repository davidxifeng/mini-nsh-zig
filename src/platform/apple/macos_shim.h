#ifndef MACOS_SHIM_H
#define MACOS_SHIM_H

#include <stddef.h>
#include <stdbool.h>
#include "../../core/touch.h"
#include "../../core/input.h"
#include "../../core/outline.h"
#include "../../core/shadow.h"
#include "../../core/text_run.h"
#include "../../core/gradient.h"
#include "../../core/filter.h"
#include "../../core/borders.h"
#include "../../core/object_position.h"
#include "../../core/backdrop.h"
#include "../../core/transition.h"
#include "../../core/accessibility.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NshMacSurface NshMacSurface;

typedef void (*NshMacPressCb)(void* userdata, const NshPress *event);
typedef void (*NshMacHoverCb)(void* userdata, uint32_t node_id, uint8_t entered);
enum { NshBlurred, NshFocused, NshPointerFocused };
typedef void (*NshMacFocusCb)(void* userdata, uint32_t node_id, uint8_t focused);
typedef void (*NshMacInputCb)(void* userdata, uint32_t node_id, const char* text, size_t len, uint8_t kind);
typedef struct { float top,right,bottom,left; } NshInsets;
typedef struct { float interval, rate; uint8_t alignment; bool paging, single, smooth; } NshSnap;
typedef struct { double start; float from,to,duration,slope; uint8_t kind; } NshWheelTrack;
typedef struct {
    NshInsets inset, bar;
    NshSnap snap;
    float line;
    uint8_t taps,dismiss;
    bool disabled, rigid, scrollsToTop;
} NshScrollPolicy;
typedef struct { uint32_t owner, binding, horizontal, stacked; float base, start, end; } NshSticky;
void macos_sticky(NshMacSurface *,uint32_t,const NshSticky *);
void macos_update_pins(NshMacSurface *,bool);
void macos_scroll_policy(NshMacSurface *,uint32_t,const NshScrollPolicy *,const float *,size_t);
typedef struct { double last; uint32_t target; uint8_t state; bool horizontal; } NshWheelLatch;
uint32_t nsh_route_wheel(NshWheelLatch *, uint8_t, bool, double, bool, float, float, uint32_t, const NshGestures *, bool);
void nsh_wheel_glide(NshWheelTrack *,double,float,float);
float nsh_wheel_sample(NshWheelTrack *,double);
void nsh_wheel_snap(NshWheelTrack *,const NshSnap *,const float *,size_t,double,float,float,float,float,float);
typedef struct { float min, max, scale, x, y, padX, padY; NshInsets inset; bool pinch, bounce, center; } NshZoom;
typedef void (*NshMacScrollCb)(void* userdata, uint32_t node_id, float offset_y, float viewport_h,float x,float scale);
void nsh_zoom_gesture(NshZoom *,float,float,float,float,float,float,float);
void macos_view_set_zoom(NshMacSurface *,uint32_t,float,float,const NshZoom *);
bool macos_test_zoom(NshMacSurface *,uint32_t,uint8_t,float,float,float,NshZoom *);
void nsh_magnify(NshZoom *,float,float,float,float,float,float,float,float);
typedef void (*NshMacResizeCb)(void* userdata, float width, float height);
typedef void (*NshMacMainFn)(void* ctx);

NshMacSurface* macos_surface_create(
    const char* title,
    float width,
    float height,
    uint8_t offscreen,
    void *container,
    NshMacMainFn child_close,
    void* userdata,
    NshMacPressCb on_press,
    NshMacHoverCb on_hover,
    NshMacFocusCb on_focus,
    NshMacInputCb on_input,
    NshMacScrollCb on_scroll,
    NshMacResizeCb on_resize
);

typedef uint64_t (*NshMacKeyCb)(void*, uint32_t root, uint8_t key, uint8_t mods, uint8_t editing, uint8_t control, uint8_t covered, uint8_t repeat);
void macos_set_key_handler(NshMacSurface*, NshMacKeyCb);
void macos_capture_keys(NshMacSurface *,uint32_t,uint8_t,const uint16_t *,size_t);
void macos_key_listeners(NshMacSurface *,uint32_t,uint8_t);
uint64_t macos_test_key(NshMacSurface*, uint32_t root, uint8_t key, uint8_t mods, uint8_t editing, uint8_t control, uint8_t covered, uint8_t repeat, uint32_t focused, NshKeyTransition *out,uint32_t *typed);
typedef void (*NshMacDisplaysCb)(void* userdata, const char* data, size_t length, uint8_t initial);
void macos_observe_displays(NshMacSurface*, NshMacDisplaysCb);
typedef void (*NshMacPreferencesCb)(void* userdata, uint8_t dark, const char *locale, size_t len);
void macos_observe_preferences(NshMacSurface *surface, NshMacPreferencesCb handler);
typedef void (*NshMacAccessibilityCb)(void* userdata, uint8_t flags);
uint8_t macos_observe_accessibility(NshMacSurface* surface, NshMacAccessibilityCb handler);
void macos_surface_disconnect(NshMacSurface* surface);
void macos_surface_destroy(NshMacSurface* surface);

void macos_view_create(NshMacSurface* surface, uint32_t node_id, uint8_t tag);
void macos_hit_overflow(NshMacSurface *,uint32_t,float,float,float,float);
void macos_view_insert(NshMacSurface* surface, uint32_t parent_id, uint32_t child_id, uint32_t before_id, uint8_t has_before, uint32_t portal_root);
void macos_view_remove(NshMacSurface* surface, uint32_t node_id);
void macos_view_delete(NshMacSurface* surface, uint32_t node_id);
typedef struct { double min, max, step, start, end; uint32_t flags; } NshSliderSpec;
typedef struct { double position; uint8_t phase, key; } NshSliderInput;
typedef struct { double offset; uint8_t active, low, undecided, moved; } NshSliderDrag;
void macos_set_slider(NshMacSurface *, uint32_t id, const NshSliderSpec *);
uint8_t macos_test_slide(NshMacSurface *, uint32_t id, const NshSliderInput *, double *fractions);
void macos_view_set_frame(NshMacSurface* surface, uint32_t node_id, float x, float y, float w, float h, uint16_t transition_ms);
void macos_view_set_gradients(NshMacSurface *surface,uint32_t id,const NshGradientStop *stops,size_t count,size_t maskCount);
void macos_view_set_shadows(NshMacSurface *surface,uint32_t id,const NshShadow *layers,size_t count);
void macos_finish_transitions(NshMacSurface *surface);
bool macos_test_advance_visual(NshMacSurface *surface,uint64_t delta_ns);
void macos_view_set_visual(
    NshMacSurface* surface,
    uint32_t node_id,
    uint8_t has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
    uint8_t has_border, float bc_r, float bc_g, float bc_b, float bc_a,
    float border_width,
    float corner_radius,
    float opacity,
    uint8_t pointer_events, uint8_t cursor, bool hidden,
    uint8_t overflow,
    uint8_t user_select, bool selectable, bool selection_listener,
    const NshBorderSides *sides,
    const NshOutline *outline,
    const NshBackdrop *backdrop,
    float blur,const NshFilter *filters,size_t filterCount,
    const NshClipInset *inset,
    const NshTransition *transition,
    uint16_t transition_ms
);
float macos_surface_scale(NshMacSurface* surface);
void macos_view_set_image(NshMacSurface* surface, uint32_t node_id, const char* src, size_t len, uint8_t fit, const uint8_t* bytes, size_t count, uint64_t hash, const float* tint, double* pixels, const char *fallback, size_t fallbackLen, const uint8_t *preview, size_t previewLen, uint64_t previewHash, float blur, float fade);
void macos_view_set_text(
    NshMacSurface* surface,
    uint32_t node_id,
    void* ct_frame_retained,
    bool rich,
    const char *content,
    size_t len,
    float content_x,
    float content_y,
    float content_w,
    float content_h,
    const NshShadow *shadow,
    const NshDecoration *decoration
);
typedef struct {
    uint32_t previous, next, first, last;
    uint8_t axes, entry;
} NshChoiceLinks;
void macos_view_set_label(NshMacSurface*, uint32_t node_id, const char* label, size_t len);
uint8_t macos_test_label(NshMacSurface*, uint32_t node_id, const char* label, size_t len);
uint32_t macos_test_choice(NshMacSurface*, uint32_t node_id, uint8_t key);
bool macos_test_show_menu(NshMacSurface *s, uint32_t id);
void macos_accessibility_data(NshMacSurface*, uint32_t, bool, const uint8_t*, size_t);
size_t macos_test_accessibility_data(NshMacSurface*, uint32_t, bool, uint8_t*, size_t);
bool macos_test_accessibility_action(NshMacSurface*, uint32_t, const uint8_t*, size_t);
bool macos_test_accessibility(NshMacSurface*, uint32_t id, const uint8_t*, size_t len);
int16_t macos_test_window_parts(NshMacSurface*, uint32_t id);
int8_t macos_test_drag(NshMacSurface*, uint32_t root, float x, float y);
bool macos_test_file_drag(NshMacSurface *surface, uint32_t id, const uint8_t *json, size_t len);
bool macos_test_mouse(NshMacSurface *s, uint32_t id, NshTouchEvent event, bool pending);
uint8_t macos_test_touch(NshMacSurface *surface, uint32_t id, NshTouchEvent *event, uint32_t *outside);
// core/scroll.zig Settings and Pull.
typedef struct { uint32_t pullValue, scrollValue; float indicator; bool refreshing; } NshScrollConfig;
typedef struct { float force, visible; bool active; } NshPull;
void macos_view_set_events(
    NshMacSurface* surface,
    uint32_t node_id,
    uint8_t listen_press,
    uint8_t listen_touch,
    uint8_t listen_hint,
    uint8_t listen_context,
    uint8_t listen_mouse,
    uint8_t file_drop,
    uint16_t input_flags,
    uint8_t listen_input,
    uint8_t submit,
    uint8_t keep_focus,
    uint8_t auto_focus,
    uint8_t listen_scroll,
    uint8_t scroll_phases,
    const NshScrollConfig *config,
    uint8_t track_hover,
    uint8_t track_active,
    bool tap,
    float long_delay,
    uint8_t track_focus,
    uint8_t disabled,
    uint8_t choice,
    uint8_t window_parts,
    const NshAccessibility *access,
    const NshChoiceLinks *links
);
void macos_prepare_multiline(NshMacSurface *);
bool macos_discard_multiline(NshMacSurface *);
void macos_view_set_input_value(NshMacSurface* surface, uint32_t node_id, const char* text, size_t len);
void macos_view_set_input_placeholder(NshMacSurface* surface, uint32_t node_id, const char* text, size_t len);
typedef struct { uint8_t mask; uint32_t colors[3]; } NshEditColors;
bool macos_test_trackpad(NshMacSurface *,uint32_t,bool,uint8_t,float,float,float);
void macos_gestures(NshMacSurface *,uint32_t,const NshGestures *);
bool macos_test_gestures(NshMacSurface *,uint32_t,NshGestures *);
void macos_edit_colors(NshMacSurface *,uint32_t,const NshEditColors *);
int64_t macos_test_paste_limit(NshMacSurface *,uint32_t);
void macos_input_options(NshMacSurface *,uint32_t,uint8_t,uint32_t,uint32_t);
void macos_view_set_input_max_length(NshMacSurface* surface, uint32_t node_id, uint32_t max_length);
void macos_view_set_input_style(NshMacSurface* surface, uint32_t node_id, float r, float g, float b, float a, float font_size, bool bold, bool semibold, bool mono, uint32_t family, float top, float right, float bottom, float left);
void macos_choice_value(NshMacSurface* surface, uint32_t node_id, const char *text, size_t len);
void macos_request_focus(NshMacSurface* surface, uint32_t node_id, bool focused);
void macos_view_set_scroll_offset(NshMacSurface* surface, uint32_t node_id, float y);
void macos_view_set_scroll_content_size(NshMacSurface* surface, uint32_t node_id, float width, float height);
void macos_view_set_hidden(NshMacSurface* surface, uint32_t node_id, uint8_t hidden);

void macos_trace_begin(NshMacSurface* surface, uint64_t id);
void macos_trace_end(NshMacSurface* surface);
void macos_request_frame(NshMacSurface* surface, NshMacMainFn callback);
void macos_stop_dev(void);
void macos_embed_stop(NshMacSurface *surface, NshMacMainFn stop, void *context);
void macos_dispatch_main(NshMacSurface* surface, NshMacMainFn fn);
void macos_show_error(NshMacSurface* surface, const char* title, const uint8_t* text, size_t len);
uint8_t macos_finish_test(NshMacSurface* surface, const char* screenshot_path);
float macos_titlebar_inset(NshMacSurface* surface);
uint8_t macos_title_matches(NshMacSurface* surface, const char* title, size_t len);
void macos_child_visibility(NshMacSurface*, uint8_t visible, const char* title, uint64_t project);
void macos_show_initial_window(NshMacSurface* surface);
void macos_configure_window(NshMacSurface* surface, const char* title, size_t len,
    float w, float h, float minW, float minH, float barHeight, uint8_t activate,
    uint64_t project, const char* restore, size_t restoreLen);
typedef struct {
    void *engine;
    uint64_t generation, id;
    uint32_t width, height;
} NshMacRequest;
void macos_drain_queue(void *queue);
typedef void (*NshMacAnswer)(const NshMacRequest *context, int32_t status, const uint8_t *data, size_t len);
void macos_desktop_command(void **test, void **queue, uint8_t op, const uint8_t *data, size_t len,
                           const uint8_t *html, size_t hlen, const NshMacRequest *context, NshMacAnswer answer);
void macos_private_clipboard_release(void *item);
void macos_run_loop(NshMacSurface* surface, NshMacMainFn before_termination, void* ctx);

#ifdef __cplusplus
}
#endif

#endif
