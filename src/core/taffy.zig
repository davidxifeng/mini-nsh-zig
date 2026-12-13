//! Zig wrapper over `vendor/taffy_ffi` (`taffy 0.16.1` C-ABI static library).

const ops = @import("ops.zig");
const mount = @import("mount.zig");

pub const TaffyTreeHandle = opaque {};
pub const TaffyNodeId = u64;

const TAFFY_DIM_AUTO: u8 = 0;
const TAFFY_DIM_LENGTH: u8 = 1;
const TAFFY_DIM_PERCENT: u8 = 2;

const TAFFY_DISPLAY_FLEX: u8 = 0;
const TAFFY_DISPLAY_BLOCK: u8 = 1;
const TAFFY_DISPLAY_NONE: u8 = 2;

const TAFFY_WRAP_NO_WRAP: u8 = 0;
const TAFFY_WRAP_WRAP: u8 = 1;
const TAFFY_WRAP_REVERSE: u8 = 2;

const TAFFY_POS_RELATIVE: u8 = 0;
const TAFFY_AVAIL_DEFINITE: u8 = 0;

pub const TaffyDim = extern struct {
    kind: u8,
    value: f32,
};

pub const TaffyStyle = extern struct {
    grid: ?*const @import("grid.zig").Layout,
    justify_items: u8,
    justify_self: u8,
    rtl: u8,
    display: u8,
    flex_direction: u8,
    justify_content: u8,
    align_items: u8,
    align_self: u8,
    align_content: u8,
    flex_wrap: u8,
    position: u8,
    overflow_y: u8,
    flex_grow: f32,
    flex_shrink: f32,
    aspect_ratio: f32,
    content_box: u8,
    flex_basis: TaffyDim,
    width: TaffyDim,
    height: TaffyDim,
    min_width: TaffyDim,
    min_height: TaffyDim,
    max_width: TaffyDim,
    max_height: TaffyDim,
    padding: [4]TaffyDim,
    margin: [4]TaffyDim,
    border: [4]TaffyDim,
    inset: [4]TaffyDim,
    gap_w: TaffyDim,
    gap_h: TaffyDim,
};

pub const TaffyLayout = extern struct {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
};

pub const TaffySize = extern struct {
    width: f32,
    height: f32,
};

pub const TaffyMeasureFn = *const fn (
    userdata: ?*anyopaque,
    node_ctx: u64,
    known_w: f32,
    has_known_w: u8,
    known_h: f32,
    has_known_h: u8,
    avail_w: f32,
    avail_w_kind: u8,
    avail_h: f32,
    avail_h_kind: u8,
) callconv(.c) TaffySize;

extern fn taffy_new() ?*TaffyTreeHandle;
extern fn taffy_free(tree: *TaffyTreeHandle) void;
extern fn taffy_new_leaf(tree: *TaffyTreeHandle, style: *const TaffyStyle, node_ctx: u64, has_measure: u8) TaffyNodeId;
extern fn taffy_set_style(tree: *TaffyTreeHandle, node: TaffyNodeId, style: *const TaffyStyle) void;
extern fn taffy_set_children(tree: *TaffyTreeHandle, parent: TaffyNodeId, children: [*]const TaffyNodeId, len: usize) void;
extern fn taffy_mark_dirty(tree: *TaffyTreeHandle, node: TaffyNodeId) void;
extern fn taffy_remove(tree: *TaffyTreeHandle, node: TaffyNodeId) void;
extern fn taffy_compute_layout(
    tree: *TaffyTreeHandle,
    root: TaffyNodeId,
    avail_w: f32,
    avail_h: f32,
    pixel_ratio: f32,
    measure_fn: ?TaffyMeasureFn,
    userdata: ?*anyopaque,
) void;
extern fn taffy_get_padding(tree: *const TaffyTreeHandle, node: TaffyNodeId, out: *[4]f32) void;
extern fn taffy_get_layout(tree: *const TaffyTreeHandle, node: TaffyNodeId) TaffyLayout;

pub const MeasureCallback = *const fn (
    ctx: *anyopaque,
    node_ctx: u64,
    known_w: ?f32,
    known_h: ?f32,
    avail_w: ?f32,
) mount.Size;

const MeasureTrampolineCtx = struct {
    ctx: *anyopaque,
    cb: MeasureCallback,
};

fn measureTrampoline(
    userdata: ?*anyopaque,
    node_ctx: u64,
    known_w: f32,
    has_known_w: u8,
    known_h: f32,
    has_known_h: u8,
    avail_w: f32,
    avail_w_kind: u8,
    avail_h: f32,
    avail_h_kind: u8,
) callconv(.c) TaffySize {
    _ = avail_h;
    _ = avail_h_kind;
    const tctx: *MeasureTrampolineCtx = @ptrCast(@alignCast(userdata.?));
    const kw: ?f32 = if (has_known_w != 0) known_w else null;
    const kh: ?f32 = if (has_known_h != 0) known_h else null;
    const aw: ?f32 = if (avail_w_kind == TAFFY_AVAIL_DEFINITE) avail_w else null;
    const sz = tctx.cb(tctx.ctx, node_ctx, kw, kh, aw);
    return .{ .width = sz.w, .height = sz.h };
}

pub const TaffyTree = struct {
    handle: *TaffyTreeHandle,
    pixel_ratio: f32 = 1,

    pub fn init() TaffyTree {
        return .{ .handle = taffy_new().? };
    }

    pub fn deinit(self: *TaffyTree) void {
        taffy_free(self.handle);
    }

    pub fn newLeaf(self: *TaffyTree, style: ops.Style, node_ctx: u64, has_measure: bool) TaffyNodeId {
        const ts = toTaffyStyle(style);
        return taffy_new_leaf(self.handle, &ts, node_ctx, @intFromBool(has_measure));
    }

    pub fn newLeafWithOverflowY(self: *TaffyTree, style: ops.Style, node_ctx: u64, has_measure: bool, overflow_y: u8) TaffyNodeId {
        var ts = toTaffyStyle(style);
        ts.overflow_y = overflow_y;
        return taffy_new_leaf(self.handle, &ts, node_ctx, @intFromBool(has_measure));
    }

    pub fn setStyleWithOverflowY(self: *TaffyTree, node: TaffyNodeId, style: ops.Style, overflow_y: u8) void {
        var ts = toTaffyStyle(style);
        ts.overflow_y = overflow_y;
        taffy_set_style(self.handle, node, &ts);
    }

    pub fn setStyle(self: *TaffyTree, node: TaffyNodeId, style: ops.Style) void {
        const ts = toTaffyStyle(style);
        taffy_set_style(self.handle, node, &ts);
    }

    pub fn setChildren(self: *TaffyTree, parent: TaffyNodeId, children: []const TaffyNodeId) void {
        taffy_set_children(self.handle, parent, children.ptr, children.len);
    }

    pub fn markDirty(self: *TaffyTree, node: TaffyNodeId) void {
        taffy_mark_dirty(self.handle, node);
    }

    pub fn remove(self: *TaffyTree, node: TaffyNodeId) void {
        taffy_remove(self.handle, node);
    }

    pub fn computeLayout(
        self: *TaffyTree,
        root: TaffyNodeId,
        avail_w: f32,
        avail_h: f32,
        ctx: *anyopaque,
        cb: MeasureCallback,
    ) void {
        var tctx = MeasureTrampolineCtx{ .ctx = ctx, .cb = cb };
        taffy_compute_layout(self.handle, root, avail_w, avail_h, self.pixel_ratio, measureTrampoline, &tctx);
    }

    pub fn getPadding(self: *const TaffyTree, node: TaffyNodeId) [4]f32 {
        var out: [4]f32 = @splat(0);
        taffy_get_padding(self.handle, node, &out);
        return out;
    }

    pub fn getLayout(self: *const TaffyTree, node: TaffyNodeId) mount.Rect {
        const l = taffy_get_layout(self.handle, node);
        return .{ .x = l.x, .y = l.y, .w = l.width, .h = l.height };
    }
};

fn toDim(d: ops.Dim) TaffyDim {
    return switch (d) {
        .auto => .{ .kind = TAFFY_DIM_AUTO, .value = 0 },
        .px => |v| .{ .kind = TAFFY_DIM_LENGTH, .value = v },
        .percent => |v| .{ .kind = TAFFY_DIM_PERCENT, .value = v },
    };
}

fn toEdges(e: ops.Edges) [4]TaffyDim {
    return .{
        .{ .kind = TAFFY_DIM_LENGTH, .value = e.top },
        .{ .kind = TAFFY_DIM_LENGTH, .value = e.right },
        .{ .kind = TAFFY_DIM_LENGTH, .value = e.bottom },
        .{ .kind = TAFFY_DIM_LENGTH, .value = e.left },
    };
}

fn toTaffyStyle(s: ops.Style) TaffyStyle {
    return .{
        .grid = if (s.grid) |spec| &spec.layout else null,
        .justify_items = @backingInt(s.justify_items),
        .justify_self = @backingInt(s.justify_self),
        .rtl = @intFromBool(s.rtl),
        .display = switch (s.display) {
            .flex => TAFFY_DISPLAY_FLEX,
            .block => TAFFY_DISPLAY_BLOCK,
            .none => TAFFY_DISPLAY_NONE,
            .grid => 3,
        },
        // Direction and alignment discriminants mirror taffy_ffi.h.
        .flex_direction = @backingInt(s.flex_direction),
        .justify_content = @backingInt(s.justify_content),
        .align_items = @backingInt(s.align_items),
        .align_self = @backingInt(s.align_self),
        .align_content = @backingInt(s.align_content),
        .flex_wrap = if (!s.flex_wrap) TAFFY_WRAP_NO_WRAP else if (s.wrap_reverse) TAFFY_WRAP_REVERSE else TAFFY_WRAP_WRAP,
        .position = if (s.position) |pos| @backingInt(pos) else TAFFY_POS_RELATIVE,
        .overflow_y = if (s.overflow == .hidden) 3 else 0,
        .flex_grow = s.flex_grow,
        .flex_shrink = s.flex_shrink,
        .aspect_ratio = s.aspect_ratio orelse 0,
        .content_box = @intFromBool(s.content_box orelse false),
        .flex_basis = toDim(s.flex_basis orelse .auto),
        .width = toDim(s.width),
        .height = toDim(s.height),
        .min_width = toDim(if (s.min_width == .auto and s.explicit_auto & 4 == 0) .{ .px = 0 } else s.min_width),
        .min_height = toDim(if (s.min_height == .auto and s.explicit_auto & 8 == 0) .{ .px = 0 } else s.min_height),
        .max_width = toDim(s.max_width),
        .max_height = toDim(s.max_height),
        .padding = blk: {
            var values = toEdges(s.padding);
            inline for (0..4) |i| if (s.percent_padding & (1 << i) != 0) {
                values[i].kind = TAFFY_DIM_PERCENT;
            };
            break :blk values;
        },
        .margin = blk: {
            var values = toEdges(s.margin);
            for (s.margin_kind, &values) |unit, *v| switch (unit) {
                .auto => v.* = toDim(.auto),
                .percent => v.kind = TAFFY_DIM_PERCENT,
                .px, .unset => {},
            };
            break :blk values;
        },
        .border = toEdges(s.borders()),
        .inset = .{
            toDim(s.inset[0] orelse .auto), toDim(s.inset[1] orelse .auto),
            toDim(s.inset[2] orelse .auto), toDim(s.inset[3] orelse .auto),
        },
        .gap_w = .{ .kind = TAFFY_DIM_LENGTH, .value = s.gap_w },
        .gap_h = .{ .kind = TAFFY_DIM_LENGTH, .value = s.gap_h },
    };
}

test "snap live boxes after dropping the last absolute child and changing scale" {
    const std = @import("std");
    const measure = struct {
        fn unused(_: *anyopaque, _: u64, _: ?f32, _: ?f32, _: ?f32) mount.Size {
            unreachable;
        }
    }.unused;
    var tree = TaffyTree.init();
    defer tree.deinit();
    const root = tree.newLeaf(.{ .width = .{ .px = 100 }, .height = .{ .px = 100 } }, 1, false);
    const holder = tree.newLeaf(.{ .position = .absolute, .width = .{ .px = 60 }, .height = .{ .px = 25 } }, 2, false);
    const thin = ops.Style{ .height = .{ .px = 0.25 }, .width = .{ .px = 16.5 }, .position = .absolute };
    const item = tree.newLeaf(thin, 3, false);
    tree.setChildren(root, &.{holder});
    tree.setChildren(holder, &.{item});
    tree.computeLayout(root, 100, 100, &tree, measure);
    try std.testing.expectEqual(@as(f32, 1), tree.getLayout(item).h);
    tree.remove(item);
    tree.setChildren(holder, &.{});
    tree.computeLayout(root, 100, 100, &tree, measure);
    const next = tree.newLeaf(thin, 4, false);
    tree.setChildren(holder, &.{next});
    tree.pixel_ratio = 2;
    tree.computeLayout(root, 100, 100, &tree, measure);
    try std.testing.expectEqual(@as(f32, 0.5), tree.getLayout(next).h);
    try std.testing.expectEqual(@as(f32, 16.5), tree.getLayout(next).w);
    var changed = thin;
    changed.width = .{ .px = 27 };
    tree.setStyle(next, changed);
    tree.computeLayout(root, 100, 100, &tree, measure);
    try std.testing.expectEqual(@as(f32, 27), tree.getLayout(next).w);
}
