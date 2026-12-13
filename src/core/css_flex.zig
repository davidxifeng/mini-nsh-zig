//! CSS flex shorthand. At most three words, with basis before or after
//! the factors. Keep numeric TSX values on the direct native path.
const std = @import("std");
const ops = @import("ops.zig");
const eq = std.mem.eql;
const ws = " \t\r\n";

pub fn factor(s: []const u8) ?f32 {
    if (s.len == 0) return null;
    for (s) |c| switch (c) {
        '0'...'9', '+', '-', '.', 'e', 'E' => {},
        else => return null,
    };
    const n = std.fmt.parseFloat(f32, s) catch return null;
    return if (std.math.isFinite(n) and n >= 0) n else null;
}

fn dimension(s: []const u8) ?ops.Dim {
    if (eq(u8, s, "auto")) return .auto;
    if (std.mem.cutSuffix(u8, s, "%")) |pct| return .{ .percent = (factor(pct) orelse return null) / 100 };
    if (factor(s) != null) return null;
    const px = @import("css_space.zig").parse(s, false) orelse return null;
    return if (px >= 0) .{ .px = px } else null;
}

const Flex = struct {
    grow: f32 = 1,
    shrink: f32 = 1,
    basis: ops.Dim = .{ .px = 0 },
};
pub fn parse(s: []const u8) ?Flex {
    var words = std.mem.tokenizeAny(u8, s, ws);
    const a = words.next() orelse return null;
    const second = words.next();
    const third = words.next();
    if (words.next() != null) return null;
    if (second == null) {
        if (eq(u8, a, "none")) return .{ .grow = 0, .shrink = 0, .basis = .auto };
        if (eq(u8, a, "initial")) return .{ .grow = 0, .basis = .auto };
        if (factor(a)) |n| return .{ .grow = n };
        return .{ .basis = dimension(a) orelse return null };
    }
    const b = second.?;
    if (factor(a)) |g| {
        if (factor(b)) |sh| {
            if (third) |c| {
                if (factor(c)) |n| {
                    if (n != 0) return null;
                } else return .{ .grow = g, .shrink = sh, .basis = dimension(c) orelse return null };
            }
            return .{ .grow = g, .shrink = sh };
        }
        if (third != null) return null;
        return .{ .grow = g, .basis = dimension(b) orelse return null };
    }
    return .{ .grow = factor(b) orelse return null, .shrink = if (third) |c| factor(c) orelse return null else 1, .basis = dimension(a) orelse return null };
}

pub fn ratio(s: []const u8) ?f32 {
    const a, const b = std.mem.cut(u8, s, "/") orelse .{ s, "1" };
    const n = (factor(std.mem.trim(u8, a, ws)) orelse return null) / (factor(std.mem.trim(u8, b, ws)) orelse return null);
    return if (std.math.isFinite(n) and n > 0) n else null;
}

test "CSS flex factors, basis and ratio" {
    const expect = std.testing.expectEqual;
    try expect(0.5, parse("2 0 50%").?.basis.percent);
    try expect(30, parse("30px 2").?.basis.px);
    try expect(1, parse("0").?.shrink);
    try expect(0, parse("0 0 0").?.basis.px);
    try expect(0, parse("none").?.shrink);
    try expect(1.5, ratio("3 / 2").?);
    try expect(null, ratio("1/0"));
    for ([_][]const u8{ "1 -1", "1 2 3 4", "-1", "1 2 3", "1 20px 2", "0 -2px", "2px 2px" }) |bad| try expect(null, parse(bad));
}
