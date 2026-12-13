//! A preorder index shared by Tree's virtual rows. Each word holds the
//! exclusive end of its subtree and a high bit for expanded folders.
//! Hidden descendants cost neither iteration nor temporary storage.
const std = @import("std");
pub const expanded: u32 = 1 << 31;
pub const invalid = std.math.maxInt(u32);

/// Measure with a null output, then fill an exact snapshot. The two header
/// words locate the one changed interval relative to the preceding snapshot.
pub fn project(ends: []const u32, previous: []const u32, output: ?[]u32) u32 {
    if (ends.len >= expanded) return invalid;
    var node: u32 = 0;
    var count: u32 = 0;
    while (node < ends.len) : (count += 1) {
        const word = ends[node];
        const end = word & ~expanded;
        if (end <= node or end > ends.len) return invalid;
        if (output) |out| {
            if (out.len <= count + 2) return invalid;
            out[count + 2] = node;
        }
        node = if (word & expanded == 0) end else node + 1;
    }
    if (output) |out| {
        if (out.len != count + 2) return invalid;
        const rows = out[2..];
        const common = @min(previous.len, rows.len);
        var first: u32 = 0;
        while (first < common and previous[first] == rows[first]) first += 1;
        var suffix: u32 = 0;
        while (suffix < common - first and previous[previous.len - 1 - suffix] == rows[rows.len - 1 - suffix]) suffix += 1;
        out[0] = first;
        out[1] = suffix;
    }
    return count;
}

test "tree projections skip closed subtrees and preserve rows on both sides" {
    const expect = std.testing.expectEqual;
    var ends = [_]u32{ 5, 2, expanded | 5, 4, 5, 6 };
    var open: [8]u32 = undefined;
    var closed: [4]u32 = undefined;
    try expect(2, project(&ends, &.{}, null));
    try expect(2, project(&ends, &.{}, &closed));
    try std.testing.expectEqualSlices(u32, &.{ 0, 5 }, closed[2..]);
    ends[0] |= expanded;
    try expect(6, project(&ends, closed[2..], &open));
    try std.testing.expectEqualSlices(u32, &.{ 1, 1, 0, 1, 2, 3, 4, 5 }, &open);
    ends[0] = 5;
    try expect(2, project(&ends, open[2..], &closed));
    try std.testing.expectEqualSlices(u32, &.{ 1, 1, 0, 5 }, &closed);
    try expect(invalid, project(&.{0}, &.{}, null));
    try expect(invalid, project(&.{2}, &.{}, null));
    try expect(invalid, project(&ends, &.{}, open[0..3]));
    try expect(0, project(&.{}, closed[2..], open[0..2]));
}
