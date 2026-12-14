mod frames;
mod grid;
mod text_case;
use std::ffi::c_void;
use taffy::{
    AlignItems, AlignSelf, AvailableSpace, Dimension, Display, FlexDirection, FlexWrap,
    JustifyContent, LayoutOutput, LengthPercentage, LengthPercentageAuto, NodeId, Overflow,
    Position, Rect, Size, Style, TaffyTree,
};

pub struct TaffyTreeHandle {
    tree: TaffyTree<frames::Context>,
    pass: u64,
    ratio: f32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct TaffyDim {
    pub kind: u8,
    pub value: f32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct TaffyStyle {
    pub grid: *const grid::Layout,
    pub justify_items: u8,
    pub justify_self: u8,
    pub rtl: u8,
    pub display: u8,
    pub flex_direction: u8,
    pub justify_content: u8,
    pub align_items: u8,
    pub align_self: u8,
    pub align_content: u8,
    pub flex_wrap: u8,
    pub position: u8,
    pub overflow_y: u8,
    pub flex_grow: f32,
    pub flex_shrink: f32,
    pub aspect_ratio: f32,
    pub content_box: u8,
    pub flex_basis: TaffyDim,
    pub width: TaffyDim,
    pub height: TaffyDim,
    pub min_width: TaffyDim,
    pub min_height: TaffyDim,
    pub max_width: TaffyDim,
    pub max_height: TaffyDim,
    pub padding: [TaffyDim; 4],
    pub margin: [TaffyDim; 4],
    pub border: [TaffyDim; 4],
    pub inset: [TaffyDim; 4],
    pub gap_w: TaffyDim,
    pub gap_h: TaffyDim,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct TaffyLayout {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct TaffySize {
    pub width: f32,
    pub height: f32,
}

pub type TaffyMeasureFn = Option<
    extern "C" fn(
        userdata: *mut c_void,
        node_ctx: u64,
        known_w: f32,
        has_known_w: u8,
        known_h: f32,
        has_known_h: u8,
        avail_w: f32,
        avail_w_kind: u8,
        avail_h: f32,
        avail_h_kind: u8,
    ) -> TaffySize,
>;

fn to_dim(d: TaffyDim) -> Dimension {
    match d.kind {
        1 => Dimension::length(d.value),
        2 => Dimension::percent(d.value),
        _ => Dimension::auto(),
    }
}

fn to_lp(d: TaffyDim) -> LengthPercentage {
    match d.kind {
        1 => LengthPercentage::length(d.value),
        2 => LengthPercentage::percent(d.value),
        _ => LengthPercentage::length(0.0),
    }
}

fn to_lpa(d: TaffyDim) -> LengthPercentageAuto {
    match d.kind {
        1 => LengthPercentageAuto::length(d.value),
        2 => LengthPercentageAuto::percent(d.value),
        _ => LengthPercentageAuto::auto(),
    }
}

fn to_rect_lp(arr: [TaffyDim; 4]) -> Rect<LengthPercentage> {
    Rect {
        top: to_lp(arr[0]),
        right: to_lp(arr[1]),
        bottom: to_lp(arr[2]),
        left: to_lp(arr[3]),
    }
}

fn to_rect_lpa(arr: [TaffyDim; 4]) -> Rect<LengthPercentageAuto> {
    Rect {
        top: to_lpa(arr[0]),
        right: to_lpa(arr[1]),
        bottom: to_lpa(arr[2]),
        left: to_lpa(arr[3]),
    }
}

fn to_style(s: &TaffyStyle) -> Style {
    let display = match s.display {
        1 => Display::Block,
        2 => Display::None,
        3 => Display::Grid,
        _ => Display::Flex,
    };
    let flex_direction = match s.flex_direction {
        1 => FlexDirection::Column,
        2 => FlexDirection::RowReverse,
        3 => FlexDirection::ColumnReverse,
        _ => FlexDirection::Row,
    };
    let justify_content = match s.justify_content {
        1 => JustifyContent::FLEX_END,
        2 => JustifyContent::CENTER,
        3 => JustifyContent::SPACE_BETWEEN,
        4 => JustifyContent::SPACE_AROUND,
        5 => JustifyContent::SPACE_EVENLY,
        6 | 10 => JustifyContent::NORMAL,
        7 => JustifyContent::STRETCH,
        8 => JustifyContent::START,
        9 => JustifyContent::END,
        _ => JustifyContent::FLEX_START,
    };
    let item_alignment = |value: u8| match value {
        1 => AlignItems::FLEX_START,
        2 => AlignItems::FLEX_END,
        3 => AlignItems::CENTER,
        4 => AlignItems::STRETCH,
        5 => AlignItems::BASELINE,
        6 => AlignItems::START,
        7 => AlignItems::END,
        8 => AlignItems::SELF_START,
        9 => AlignItems::SELF_END,
        _ => AlignItems::NORMAL,
    };
    let align_items = item_alignment(s.align_items);
    let self_alignment = |value: u8| match value {
        1 => Some(AlignSelf::FLEX_START),
        2 => Some(AlignSelf::FLEX_END),
        3 => Some(AlignSelf::CENTER),
        4 => Some(AlignSelf::STRETCH),
        5 => Some(AlignSelf::BASELINE),
        6 => Some(AlignSelf::START),
        7 => Some(AlignSelf::END),
        8 => Some(AlignSelf::SELF_START),
        9 => Some(AlignSelf::SELF_END),
        10 => Some(AlignSelf::NORMAL),
        _ => None,
    };
    let align_self = self_alignment(s.align_self);
    use taffy::AlignContent;
    let align_content = match s.align_content {
        0 | 1 if display == Display::Grid => AlignContent::NORMAL,
        3 => AlignContent::FLEX_END,
        4 => AlignContent::CENTER,
        5 => AlignContent::SPACE_BETWEEN,
        6 => AlignContent::SPACE_AROUND,
        7 => AlignContent::SPACE_EVENLY,
        8 => AlignContent::STRETCH,
        9 => AlignContent::START,
        10 => AlignContent::END,
        _ => AlignContent::FLEX_START,
    };
    let flex_wrap = match s.flex_wrap {
        1 => FlexWrap::Wrap,
        2 => FlexWrap::WrapReverse,
        _ => FlexWrap::NoWrap,
    };
    let position = match s.position {
        1 => Position::Absolute,
        2 => Position::Sticky,
        3 => Position::Static,
        4 => Position::Fixed,
        _ => Position::Relative,
    };

    let overflow_y = match s.overflow_y {
        1 => Overflow::Hidden,
        2 => Overflow::Scroll,
        3 => Overflow::Clip,
        _ => Overflow::Visible,
    };

    let mut result = Style {
        display,
        justify_items: item_alignment(s.justify_items),
        justify_self: self_alignment(s.justify_self),
        position,
        overflow: taffy::Point {
            x: if s.overflow_y == 3 { Overflow::Clip } else { Overflow::Visible },
            y: overflow_y,
        },
        direction: if s.rtl == 0 { taffy::Direction::Ltr } else { taffy::Direction::Rtl },
        flex_direction,
        justify_content,
        align_items,
        align_self,
        align_content,
        flex_wrap,
        flex_grow: s.flex_grow,
        flex_shrink: s.flex_shrink,
        aspect_ratio: (s.aspect_ratio > 0.0).then_some(s.aspect_ratio),
        box_sizing: if s.content_box != 0 { taffy::BoxSizing::ContentBox } else { taffy::BoxSizing::BorderBox },
        flex_basis: to_dim(s.flex_basis),
        size: Size {
            width: to_dim(s.width),
            height: to_dim(s.height),
        },
        min_size: Size {
            width: to_lpa(s.min_width),
            height: to_lpa(s.min_height),
        },
        max_size: Size {
            width: to_lpa(s.max_width),
            height: to_lpa(s.max_height),
        },
        padding: to_rect_lp(s.padding),
        margin: to_rect_lpa(s.margin),
        border: to_rect_lp(s.border),
        inset: to_rect_lpa(s.inset),
        gap: Size {
            width: to_lp(s.gap_w),
            height: to_lp(s.gap_h),
        },
        ..Default::default()
    };
    if let Some(grid) = unsafe { s.grid.as_ref() } {
        grid.apply(&mut result);
    }
    result
}

#[inline]
fn to_node_id(raw: u64) -> NodeId {
    NodeId::from(raw)
}

#[inline]
fn from_node_id(id: NodeId) -> u64 {
    u64::from(id)
}

#[unsafe(no_mangle)]
pub extern "C" fn taffy_new() -> *mut TaffyTreeHandle {
    let mut tree = TaffyTree::new();
    tree.disable_rounding();
    Box::into_raw(Box::new(TaffyTreeHandle { tree, pass: 1, ratio: 1.0 }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_free(tree: *mut TaffyTreeHandle) {
    if !tree.is_null() {
        unsafe { drop(Box::from_raw(tree)) };
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_new_leaf(
    tree: *mut TaffyTreeHandle,
    style: *const TaffyStyle,
    node_ctx: u64,
    has_measure: u8,
) -> u64 {
    let handle = unsafe { &mut *tree };
    let st = if style.is_null() {
        Style::default()
    } else {
        to_style(unsafe { &*style })
    };
    let ctx = if has_measure != 0 {
        Some(node_ctx)
    } else {
        None
    };
    let id = handle
        .tree
        .new_leaf_with_context(st, frames::Context::new(ctx))
        .expect("taffy_new_leaf");
    from_node_id(id)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_set_style(
    tree: *mut TaffyTreeHandle,
    node: u64,
    style: *const TaffyStyle,
) {
    let handle = unsafe { &mut *tree };
    let st = to_style(unsafe { &*style });
    let id = to_node_id(node);
    let _ = handle.tree.set_style(id, st);
    handle.invalidate_ancestors(id);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_set_children(
    tree: *mut TaffyTreeHandle,
    parent: u64,
    children: *const u64,
    len: usize,
) {
    let handle = unsafe { &mut *tree };
    let slice = if len == 0 || children.is_null() {
        &[]
    } else {
        unsafe { std::slice::from_raw_parts(children, len) }
    };
    let nodes: Vec<NodeId> = slice.iter().copied().map(to_node_id).collect();
    let id = to_node_id(parent);
    let _ = handle.tree.set_children(id, &nodes);
    handle.invalidate_ancestors(id);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_mark_dirty(tree: *mut TaffyTreeHandle, node: u64) {
    let handle = unsafe { &mut *tree };
    let id = to_node_id(node);
    let _ = handle.tree.mark_dirty(id);
    handle.invalidate_ancestors(id);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_remove(tree: *mut TaffyTreeHandle, node: u64) {
    let handle = unsafe { &mut *tree };
    let id = to_node_id(node);
    let parent = handle.tree.parent(id);
    let _ = handle.tree.remove(id);
    if let Some(parent) = parent {
        handle.invalidate_ancestors(parent);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_compute_layout(
    tree: *mut TaffyTreeHandle,
    root: u64,
    avail_w: f32,
    avail_h: f32,
    pixel_ratio: f32,
    measure_fn: TaffyMeasureFn,
    userdata: *mut c_void,
) {
    let handle = unsafe { &mut *tree };
    let avail = Size {
        // A separate inline layout root can request its intrinsic size
        // before shrink-to-fit. A zero-sized viewport is still definite.
        width: if avail_w.is_infinite() { AvailableSpace::MaxContent } else { AvailableSpace::Definite(avail_w) },
        height: if avail_h.is_infinite() { AvailableSpace::MaxContent } else { AvailableSpace::Definite(avail_h) },
    };
    let _ = handle.tree.compute_layout_with_measure(
        to_node_id(root),
        avail,
        |inputs, _node_id, node_context, style| {
            let Some(ctx) = node_context.and_then(|c| c.measure) else {
                if avail_h.is_infinite() {
                    // A shrink-wrapped box still has its own dimensions,
                    // padding and minimums when the parent is indefinite.
                    return taffy::compute_leaf_layout(inputs, style, |_, _| 0.0, |_, _| Size::ZERO);
                }
                use taffy::MaybeResolve;
                let w = inputs.known_dimensions.width.unwrap_or_else(|| {
                    match inputs.available_space.width {
                        AvailableSpace::Definite(aw) => style.size.width.maybe_resolve(aw, |_, _| 0.0).unwrap_or(0.0),
                        _ => 0.0,
                    }
                });
                let h = inputs.known_dimensions.height.unwrap_or_else(|| {
                    match inputs.available_space.height {
                        AvailableSpace::Definite(ah) => style.size.height.maybe_resolve(ah, |_, _| 0.0).unwrap_or(0.0),
                        _ => 0.0,
                    }
                });
                return LayoutOutput::from_outer_size(Size { width: w, height: h });
            };
            let Some(cb) = measure_fn else {
                return LayoutOutput::from_outer_size(Size::ZERO);
            };
            // Taffy 0.16 delegates the whole leaf calculation. Resolve the
            // border box here and let Zig measure just the content box.
            taffy::compute_leaf_layout(inputs, style, |_, _| 0.0, |known, available| {
                let (avail_w_val, avail_w_kind) = match available.width {
                    AvailableSpace::Definite(v) => (v.max(0.0), 0u8),
                    AvailableSpace::MinContent => (0.0, 1u8),
                    AvailableSpace::MaxContent => (0.0, 2u8),
                };
                let (avail_h_val, avail_h_kind) = match available.height {
                    AvailableSpace::Definite(v) => (v.max(0.0), 0u8),
                    AvailableSpace::MinContent => (0.0, 1u8),
                    AvailableSpace::MaxContent => (0.0, 2u8),
                };
                let out = cb(
                    userdata,
                    ctx,
                    known.width.unwrap_or(0.0),
                    u8::from(known.width.is_some()),
                    known.height.unwrap_or(0.0),
                    u8::from(known.height.is_some()),
                    avail_w_val,
                    avail_w_kind,
                    avail_h_val,
                    avail_h_kind,
                );
                Size {
                    width: out.width,
                    height: out.height,
                }
            })
        },
    );
    handle.snap(to_node_id(root), pixel_ratio);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_get_padding(
    tree: *const TaffyTreeHandle,
    node: u64,
    out: *mut [f32; 4],
) {
    let handle = unsafe { &*tree };
    unsafe { *out = handle.padding(to_node_id(node)) };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn taffy_get_layout(
    tree: *const TaffyTreeHandle,
    node: u64,
) -> TaffyLayout {
    let handle = unsafe { &*tree };
    handle.tree.get_node_context(to_node_id(node)).map(|c| c.frame.get()).unwrap_or_default()
}

#[cfg(target_os = "macos")]
mod markdown_bridge;

#[cfg(target_os = "macos")]
mod html_bridge;

#[cfg(target_os = "macos")]
mod editor_search;

#[cfg(target_os = "macos")]
mod diff_bridge;

#[cfg(target_os = "macos")]
mod syntax;

#[cfg(target_os = "macos")]
mod font_bridge;

#[cfg(target_os = "macos")]
mod i18n;

#[cfg(target_os = "macos")]
mod vt_bridge;

#[cfg(target_os = "macos")]
mod url_bridge;

#[cfg(target_os = "macos")]
mod compression;
