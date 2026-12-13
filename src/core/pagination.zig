//! Compute only visible pages. Zero between adjacent numbers denotes the
//! excluded interval [left + 1, right). The total can be u32 max.
const std = @import("std");

pub fn fill(out: []u32, page: u32, total_pages: u32, visible_pages: u32) ?usize {
    const total = @max(total_pages, 1);
    const current = std.math.clamp(page, 1, total);
    const visible = @max(5, visible_pages);
    if (total == 1) return 0;
    if (total <= visible) {
        if (out.len < total) return null;
        for (out[0..total], 1..) |*value, i| value.* = @intCast(i);
        return total;
    }
    const side = (visible - 3) / 2;
    const first = if (current <= side + 1) 2 else @min(current - side, total - side - 1);
    const last = if (current >= total - side) total - 1 else @max(side + 2, current + side);
    const n: usize = 3 + @as(usize, last - first) + @intFromBool(first > 2) + @intFromBool(last < total - 1);
    if (out.len < n) return null;
    out[0] = 1;
    var i: usize = 1;
    if (first > 2) {
        out[i] = 0;
        i += 1;
    }
    for (first..last + 1) |value| {
        out[i] = @intCast(value);
        i += 1;
    }
    if (last < total - 1) {
        out[i] = 0;
        i += 1;
    }
    out[i] = total;
    return n;
}

test "pagination slots at boundaries, empty and even windows and maximum total" {
    var out: [9]u32 = undefined;
    const expect = std.testing.expectEqualSlices;
    try expect(u32, &.{}, out[0..fill(&out, 0, 0, 0).?]);
    try expect(u32, &.{ 1, 2, 3 }, out[0..fill(&out, 5, 3, 0).?]);
    try expect(u32, &.{ 1, 2, 3, 0, 10000 }, out[0..fill(&out, 1, 10000, 5).?]);
    try expect(u32, &.{ 1, 0, 3, 4, 5, 6, 7, 0, 20 }, out[0..fill(&out, 5, 20, 8).?]);
    const max = std.math.maxInt(u32);
    try expect(u32, &.{ 1, 0, max - 2, max - 1, max }, out[0..fill(&out, max, max, 5).?]);
    try std.testing.expect(fill(&out, max, max, max) == null);
}
