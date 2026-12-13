//! NSH overlay placement in viewport points. Position changes never
//! invalidate the popup's measured size or its anchor's flex layout.
const std = @import("std");
const mount = @import("mount.zig");
const Rect = mount.Rect;
const Size = mount.Size;

pub const Side = enum(u8) { top, bottom, left, right };
pub const Align = enum(u8) { start, center, end };
pub const Config = struct {
    id: u32,
    trigger: u32,
    anchor: u32,
    side: Side = .bottom,
    alignment: Align = .center,
    gap: f32 = 0,
    margin: f32 = 0,
    cover: bool = false,
    // Pointer-opened context menus stay at the original viewport point.
    point: ?[4]f32 = null,
};
pub const Placement = struct { x: f32, y: f32, side: Side, available: Size };
pub const State = struct {
    config: Config,
    default_margin: bool = false,
    position: ?Placement = null,
    hidden: bool = false,
    cover_center: ?f32 = null,
    menu_room: ?f32 = null,
};

pub fn place(config: Config, anchor: Rect, size: Size, viewport: Size, rtl: bool) Placement {
    const horizontal = config.side == .left or config.side == .right;
    const near = config.side == .left or config.side == .top;
    const edge = @max(0, config.margin);
    const a = if (horizontal) anchor.x else anchor.y;
    const b = a + if (horizontal) anchor.w else anchor.h;
    const main = if (horizontal) size.w else size.h;
    const cross = if (horizontal) size.h else size.w;
    const length = if (horizontal) viewport.w else viewport.h;
    const breadth = if (horizontal) viewport.h else viewport.w;
    const before = a - edge - config.gap;
    const after = length - edge - b - config.gap;
    const preferred = if (near) before else after;
    const alternative = if (near) after else before;
    const flip = preferred < main and alternative > preferred;
    const side: Side = if (flip) @fromBackingInt(@intCast(@backingInt(config.side) ^ 1)) else config.side;
    const offset = if (near != flip) a - config.gap - main else b + config.gap;
    const origin = if (horizontal) anchor.y else anchor.x;
    const space = (if (horizontal) anchor.h else anchor.w) - cross;
    const alignment = switch (config.alignment) {
        .center => space / 2,
        .start => if (rtl and !horizontal) space else 0,
        .end => if (rtl and !horizontal) 0 else space,
    };
    const u = @max(edge, @min(offset, length - edge - main));
    const v = @max(edge, @min(origin + alignment, breadth - edge - cross));
    const room = @max(0, if (flip) alternative else preferred);
    const span = @max(0, breadth - edge * 2);
    return .{
        .side = side,
        .x = if (horizontal) u else v,
        .y = if (horizontal) v else u,
        .available = if (horizontal) .{ .w = room, .h = span } else .{ .w = span, .h = room },
    };
}

test "anchor placement flips, aligns, clamps and reports room on the chosen side" {
    const viewport: Size = .{ .w = 390, .h = 844 };
    const anchor: Rect = .{ .x = 20, .y = 60, .w = 350, .h = 30 };
    var cfg: Config = .{ .id = 4, .trigger = 3, .anchor = 3, .side = .top, .alignment = .end, .gap = 6, .margin = 30 };
    const p = place(cfg, anchor, .{ .w = 80, .h = 50 }, viewport, false);
    try std.testing.expectEqualDeep(Placement{ .side = .bottom, .x = 280, .y = 96, .available = .{ .w = 330, .h = 718 } }, p);
    try std.testing.expectEqual(30, place(cfg, anchor, .{ .w = 80, .h = 50 }, viewport, true).x);
    cfg.side = .right;
    const big = place(cfg, .{ .x = 240, .y = 780, .w = 60, .h = 30 }, .{ .w = 440, .h = 200 }, viewport, false);
    try std.testing.expectEqualDeep(Placement{ .side = .left, .x = 30, .y = 610, .available = .{ .w = 204, .h = 784 } }, big);
}
