//! The visible stack is measured oldest first. Accumulate all distances
//! in one reverse pass instead of summing the newer heights for every row.
const std = @import("std");
pub const Item = extern struct {
    height: f64 = 0,
    offset: f64 = 0,
    scale: f64 = 1,
    opacity: f64 = 1,
};

pub fn layout(items: []Item, peek: f64, gap: f64, step: f64, visible: u32, expanded: bool, bottom: bool) f64 {
    if (items.len == 0) return 0;
    const front = items[items.len - 1].height;
    var height: f64 = 0;
    const layers = @max(1, visible);
    for (0..items.len) |rank| {
        const item = &items[items.len - 1 - rank];
        const distance = if (expanded) height + (if (rank == 0) 0 else gap) else peek * @as(f64, @floatFromInt(rank));
        item.offset = if (bottom) -distance else distance;
        item.scale = if (expanded) 1 else 1 - step * @as(f64, @floatFromInt(@min(rank, layers - 1)));
        item.opacity = if (expanded or rank < layers) 1 else 0;
        height = if (expanded) distance + item.height else @max(height, distance + @max(front, item.height));
    }
    return height;
}

test "toast overlap, tall middle layers and reverse prefix distances" {
    var row = [_]Item{ .{ .height = 10 }, .{ .height = 70 }, .{ .height = 30 } };
    try std.testing.expectEqual(@as(f64, 80), layout(&row, 10, 6, 0.1, 2, false, true));
    try std.testing.expectEqual(Item{ .height = 10, .offset = -20, .scale = 0.9, .opacity = 0 }, row[0]);
    try std.testing.expectEqual(@as(f64, 122), layout(&row, 10, 6, 0.1, 2, true, false));
    try std.testing.expectEqual(Item{ .height = 10, .offset = 112 }, row[0]);
    try std.testing.expectEqual(Item{ .height = 70, .offset = 36 }, row[1]);
    try std.testing.expectEqual(@as(f64, 0), layout(&.{}, 10, 6, 0.1, 2, true, false));
}
