#ifndef TAFFY_FFI_H
#define TAFFY_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TaffyTreeHandle TaffyTreeHandle;
typedef uint64_t TaffyNodeId;

enum {
    TAFFY_DIM_AUTO = 0,
    TAFFY_DIM_LENGTH = 1,
    TAFFY_DIM_PERCENT = 2
};

enum {
    TAFFY_DISPLAY_FLEX = 0,
    TAFFY_DISPLAY_BLOCK = 1,
    TAFFY_DISPLAY_NONE = 2,
    TAFFY_DISPLAY_GRID = 3
};

enum {
    TAFFY_FLEX_ROW = 0,
    TAFFY_FLEX_COLUMN = 1,
    TAFFY_FLEX_ROW_REVERSE = 2,
    TAFFY_FLEX_COLUMN_REVERSE = 3
};

enum {
    TAFFY_JUSTIFY_FLEX_START = 0,
    TAFFY_JUSTIFY_FLEX_END = 1,
    TAFFY_JUSTIFY_CENTER = 2,
    TAFFY_JUSTIFY_SPACE_BETWEEN = 3,
    TAFFY_JUSTIFY_SPACE_AROUND = 4,
    TAFFY_JUSTIFY_SPACE_EVENLY = 5,
    TAFFY_JUSTIFY_NORMAL = 6,
    TAFFY_JUSTIFY_STRETCH = 7,
    TAFFY_JUSTIFY_START = 8,
    TAFFY_JUSTIFY_END = 9,
    TAFFY_JUSTIFY_UNSET = 10
};

enum {
    TAFFY_ALIGN_AUTO = 0,
    TAFFY_ALIGN_START = 1,
    TAFFY_ALIGN_END = 2,
    TAFFY_ALIGN_CENTER = 3,
    TAFFY_ALIGN_STRETCH = 4,
    TAFFY_ALIGN_BASELINE = 5,
    TAFFY_ALIGN_START_EDGE = 6,
    TAFFY_ALIGN_END_EDGE = 7,
    TAFFY_ALIGN_SELF_START = 8,
    TAFFY_ALIGN_SELF_END = 9,
    TAFFY_ALIGN_NORMAL = 10
};

enum {
    TAFFY_WRAP_NO_WRAP = 0,
    TAFFY_WRAP_WRAP = 1,
    TAFFY_WRAP_REVERSE = 2
};

enum {
    TAFFY_POS_RELATIVE = 0,
    TAFFY_POS_ABSOLUTE = 1,
    TAFFY_POS_STICKY = 2,
    TAFFY_POS_STATIC = 3,
    TAFFY_POS_FIXED = 4
};

enum {
    TAFFY_AVAIL_DEFINITE = 0,
    TAFFY_AVAIL_MIN_CONTENT = 1,
    TAFFY_AVAIL_MAX_CONTENT = 2
};

typedef struct TaffyDim {
    uint8_t kind;
    float value;
} TaffyDim;

typedef struct TaffyStyle {
    const struct GridLayout *grid;
    uint8_t justify_items;
    uint8_t justify_self;
    uint8_t rtl;
    uint8_t display;
    uint8_t flex_direction;
    uint8_t justify_content;
    uint8_t align_items;
    uint8_t align_self;
    uint8_t align_content;
    uint8_t flex_wrap;
    uint8_t position;
    uint8_t overflow_y; /* 0=Visible, 1=Hidden, 2=Scroll, 3=Clip both axes */
    float flex_grow;
    float flex_shrink;
    float aspect_ratio;
    uint8_t content_box;
    TaffyDim flex_basis;
    TaffyDim width;
    TaffyDim height;
    TaffyDim min_width;
    TaffyDim min_height;
    TaffyDim max_width;
    TaffyDim max_height;
    /* top, right, bottom, left */
    TaffyDim padding[4];
    TaffyDim margin[4];
    TaffyDim border[4];
    TaffyDim inset[4];
    TaffyDim gap_w;
    TaffyDim gap_h;
} TaffyStyle;

typedef struct TaffyLayout {
    float x;
    float y;
    float width;
    float height;
} TaffyLayout;

typedef struct TaffySize {
    float width;
    float height;
} TaffySize;

typedef TaffySize (*TaffyMeasureFn)(
    void* userdata,
    uint64_t node_ctx,
    float known_w,
    uint8_t has_known_w,
    float known_h,
    uint8_t has_known_h,
    float avail_w,
    uint8_t avail_w_kind,
    float avail_h,
    uint8_t avail_h_kind
);

TaffyTreeHandle* taffy_new(void);
void taffy_free(TaffyTreeHandle* tree);
TaffyNodeId taffy_new_leaf(TaffyTreeHandle* tree, const TaffyStyle* style, uint64_t node_ctx, uint8_t has_measure);
void taffy_set_style(TaffyTreeHandle* tree, TaffyNodeId node, const TaffyStyle* style);
void taffy_set_children(TaffyTreeHandle* tree, TaffyNodeId parent, const TaffyNodeId* children, size_t len);
void taffy_mark_dirty(TaffyTreeHandle* tree, TaffyNodeId node);
void taffy_remove(TaffyTreeHandle* tree, TaffyNodeId node);
void taffy_compute_layout(
    TaffyTreeHandle* tree,
    TaffyNodeId root,
    float avail_w,
    float avail_h,
    float pixel_ratio,
    TaffyMeasureFn measure_fn,
    void* userdata
);
void taffy_get_padding(const TaffyTreeHandle* tree, TaffyNodeId node, float out[4]);
TaffyLayout taffy_get_layout(const TaffyTreeHandle* tree, TaffyNodeId node);

#ifdef __cplusplus
}
#endif

#endif
