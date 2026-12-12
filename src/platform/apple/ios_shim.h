#ifndef IOS_SHIM_H
#define IOS_SHIM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NshIosSurface NshIosSurface;

typedef void (*NshIosPressCb)(void* userdata, uint32_t node_id);
typedef void (*NshIosActiveCb)(void* userdata, uint32_t node_id, uint8_t pressed);
typedef void (*NshIosFocusCb)(void* userdata, uint32_t node_id, uint8_t focused);
typedef void (*NshIosInputCb)(void* userdata, uint32_t node_id, const char* text, size_t len);
typedef void (*NshIosScrollCb)(void* userdata, uint32_t node_id, float offset_y, float viewport_h);
typedef void (*NshIosResizeCb)(void* userdata, float width, float height);
typedef void (*NshIosMainFn)(void* ctx);
typedef void (*NshIosReadyCb)(void* userdata, NshIosSurface* surface, float width, float height);

int ios_run_app(
    int argc,
    char** argv,
    void* userdata,
    NshIosReadyCb on_ready,
    NshIosPressCb on_press,
    NshIosActiveCb on_active,
    NshIosFocusCb on_focus,
    NshIosInputCb on_input,
    NshIosScrollCb on_scroll,
    NshIosResizeCb on_resize
);

void ios_view_create(NshIosSurface* surface, uint32_t node_id, uint8_t tag);
void ios_view_insert(NshIosSurface* surface, uint32_t parent_id, uint32_t child_id, uint32_t before_id, uint8_t has_before);
void ios_view_remove(NshIosSurface* surface, uint32_t node_id);
void ios_view_delete(NshIosSurface* surface, uint32_t node_id);
void ios_view_set_frame(NshIosSurface* surface, uint32_t node_id, float x, float y, float w, float h, uint16_t transition_ms);
void ios_view_set_visual(
    NshIosSurface* surface,
    uint32_t node_id,
    uint8_t has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
    uint8_t has_border, float bc_r, float bc_g, float bc_b, float bc_a,
    float border_width,
    float corner_radius,
    float opacity,
    uint16_t transition_ms
);
void ios_view_set_image(NshIosSurface* surface, uint32_t node_id, const char* src, size_t len, uint8_t fit);
void ios_view_set_text(
    NshIosSurface* surface,
    uint32_t node_id,
    void* ct_frame_retained,
    float content_x,
    float content_y,
    float content_w,
    float content_h
);
void ios_view_set_events(
    NshIosSurface* surface,
    uint32_t node_id,
    uint8_t listen_press,
    uint8_t listen_input,
    uint8_t listen_scroll,
    uint8_t track_active,
    uint8_t track_focus,
    uint8_t disabled
);
void ios_view_set_input_value(NshIosSurface* surface, uint32_t node_id, const char* text, size_t len);
void ios_view_set_input_placeholder(NshIosSurface* surface, uint32_t node_id, const char* text, size_t len);
void ios_view_set_input_max_length(NshIosSurface* surface, uint32_t node_id, uint32_t max_length);
void ios_view_set_input_style(NshIosSurface* surface, uint32_t node_id, float r, float g, float b, float a, float font_size);
void ios_view_set_scroll_offset(NshIosSurface* surface, uint32_t node_id, float y);
void ios_view_set_scroll_content_size(NshIosSurface* surface, uint32_t node_id, float width, float height);
void ios_view_set_hidden(NshIosSurface* surface, uint32_t node_id, uint8_t hidden);

void ios_request_frame(NshIosSurface* surface, NshIosMainFn callback);
void ios_dispatch_main(NshIosMainFn fn, void* ctx);

#ifdef __cplusplus
}
#endif

#endif
