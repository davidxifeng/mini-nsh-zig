//! Viewport math shared by position reveals, selection moves and search.
//! Negative values represent nsh's automatic defaults. All geometry is in points.
const std = @import("std");

export fn nsh_editor_past_end(rows: i64, viewport: f64, line: f64) f64 {
    return if (rows < 0) @max(0, viewport - line) else @as(f64, @floatFromInt(rows)) * line;
}

const Axis = extern struct {
    scroll: f64,
    viewport: f64,
    at: f64,
    size: f64,
};

export fn nsh_editor_reveal_y(y: Axis, line: f64, rows: i64, center: bool) f64 {
    if (center) return @max(0, y.at + (y.size - y.viewport) / 2);
    const margin = if (rows < 0)
        @min(line, y.viewport / 4)
    else
        @min(line * @as(f64, @floatFromInt(rows)), @max(0, (y.viewport - line) / 2));
    if (y.at - margin < y.scroll) return @max(0, y.at - margin);
    if (y.at + y.size + margin > y.scroll + y.viewport)
        return y.at + y.size + margin - y.viewport;
    return y.scroll;
}

export fn nsh_editor_reveal_x(x: Axis, line: f64) f64 {
    const space = line / 2;
    const push = @min(space * 4, x.viewport / 2);
    if (x.at - space < x.scroll) return @max(0, x.at - push);
    if (x.at + space > x.scroll + x.viewport) return x.at + push - x.viewport;
    return x.scroll;
}

test "past-end room and surrounding margins follow editor line height" {
    try std.testing.expectEqual(180, nsh_editor_past_end(-1, 200, 20));
    try std.testing.expectEqual(0, nsh_editor_past_end(-1, 1, 20));
    try std.testing.expectEqual(60, nsh_editor_past_end(3, 200, 20));
    try std.testing.expectEqual(0, nsh_editor_past_end(0, 200, 20));
    var y = Axis{ .scroll = 0, .viewport = 100, .at = 200, .size = 20 };
    try std.testing.expectEqual(140, nsh_editor_reveal_y(y, 20, -1, false));
    try std.testing.expectEqual(120, nsh_editor_reveal_y(y, 20, 0, false));
    try std.testing.expectEqual(160, nsh_editor_reveal_y(y, 20, 30, false));
    try std.testing.expectEqual(160, nsh_editor_reveal_y(y, 20, 0, true));
    y.scroll = 200;
    try std.testing.expectEqual(180, nsh_editor_reveal_y(y, 20, -1, false));
    y.viewport = 40;
    try std.testing.expectEqual(190, nsh_editor_reveal_y(y, 20, -1, false));
    try std.testing.expectEqual(180, nsh_editor_reveal_x(y, 20));
}
