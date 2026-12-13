//! Release a bottom sheet. Offsets run from the largest detent (0) to
//! the smallest. Only motion below the last one can dismiss the sheet.
const std = @import("std");

pub fn settle(offsets: []const f64, height: f64, at: f64, velocity: f64, can_close: bool) ?usize {
    if (offsets.len == 0) return null;
    const last = offsets.len - 1;
    const lowest = offsets[last];
    if (can_close and at > lowest and (at - lowest >= (height - lowest) * 0.3 or velocity >= 800)) return null;
    if (velocity >= 500) {
        for (offsets, 0..) |y, i| if (y > at) return i;
        return last;
    }
    if (velocity <= -500) {
        var i = last;
        while (i > 0 and offsets[i] >= at) i -= 1;
        return i;
    }
    var nearest: usize = 0;
    for (offsets[1..], 1..) |y, i| {
        if (@abs(y - at) < @abs(offsets[nearest] - at)) nearest = i;
    }
    return nearest;
}

test "sheet rests, flicks and dismissal below its smallest detent" {
    const levels = [_]f64{ 0, 120, 400 };
    try std.testing.expectEqual(0, settle(&levels, 600, 60, 499, true).?);
    try std.testing.expectEqual(1, settle(&levels, 600, 300, -500, false).?);
    try std.testing.expectEqual(2, settle(&levels, 600, 120, 500, true).?);
    try std.testing.expectEqual(2, settle(&levels, 600, 459, 0, true).?);
    try std.testing.expectEqual(null, settle(&levels, 600, 460, 0, true));
    try std.testing.expectEqual(null, settle(&levels, 600, 401, 800, true));
    try std.testing.expectEqual(2, settle(&levels, 600, 601, 800, false).?);
}
