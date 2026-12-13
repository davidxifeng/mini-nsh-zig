//! Keep the variable apart from its constant offset until we know the
//! nearest screen. Known zero insets still win over CSS fallbacks.
const std = @import("std");

const ws = " \t\r\n";
pub const Var = enum(u4) { none, top, right, bottom, left, keyboard };
const names = std.StaticStringMap(Var).initComptime(.{
    .{ "safe-area-inset-top", .top },        .{ "safe-area-inset-right", .right },
    .{ "safe-area-inset-bottom", .bottom },  .{ "safe-area-inset-left", .left },
    .{ "keyboard-inset-height", .keyboard },
});

// Eight nibbles in Style: padding TRBL, margin TRBL.
pub const Variables = packed struct(u32) {
    bits: u32 = 0,

    pub fn get(self: Variables, index: usize) Var {
        return @fromBackingInt(@as(u4, @truncate(self.bits >> @intCast(index * 4))));
    }

    pub fn set(self: *Variables, index: usize, variable: Var) void {
        const shift: u5 = @intCast(index * 4);
        self.bits = (self.bits & ~(@as(u32, 15) << shift)) | (@as(u32, @backingInt(variable)) << shift);
    }
};

fn length(text: []const u8, whitespace: []const u8, rem: f32) ?f32 {
    const s = std.mem.trim(u8, text, whitespace);
    const raw, const scale: f32 = if (std.mem.cutSuffix(u8, s, "px")) |n|
        .{ n, 1 }
    else if (std.mem.cutSuffix(u8, s, "pt")) |n|
        .{ n, 4.0 / 3.0 }
    else if (std.mem.cutSuffix(u8, s, "rem")) |n|
        .{ n, rem }
    else
        .{ s, 1 };
    if (raw.len == 0) return null;
    for (raw) |c| switch (c) {
        '0'...'9', '+', '-', '.', 'E', 'e' => {},
        else => return null,
    };
    const value = (std.fmt.parseFloat(f32, raw) catch return null) * scale;
    return if (std.math.isFinite(value)) value else null;
}

pub const Term = struct { value: f32, variable: Var = .none };
fn term(text: []const u8, whitespace: []const u8, rem: f32) ?Term {
    const s = std.mem.trim(u8, text, whitespace);
    const args = std.mem.cutPrefix(u8, s, "env(") orelse return .{ .value = length(s, whitespace, rem) orelse return null };
    const inner = std.mem.cutSuffix(u8, args, ")") orelse return null;
    const name, const fallback = std.mem.cut(u8, inner, ",") orelse .{ inner, "" };
    if (names.get(std.mem.trim(u8, name, whitespace))) |v| return .{ .value = 0, .variable = v };
    return .{ .value = length(fallback, whitespace, rem) orelse return null };
}

pub fn parse(text: []const u8, class: bool) ?f32 {
    return parseScaled(text, class, 16);
}

pub fn parseScaled(text: []const u8, class: bool, rem: f32) ?f32 {
    return (parseTerm(text, class, rem) orelse return null).value;
}

pub fn parseTerm(text: []const u8, class: bool, rem: f32) ?Term {
    // Underscores at term boundaries encode whitespace in a utility.
    const whitespace: []const u8 = if (class) ws ++ "_" else ws;
    const s = std.mem.trim(u8, text, whitespace);
    const rest = std.mem.cutPrefix(u8, s, "calc(") orelse return term(s, whitespace, rem);
    const inner = std.mem.cutSuffix(u8, rest, ")") orelse return null;
    if (std.mem.indexOf(u8, inner, "env(") == null) return null;
    var depth: usize = 0;
    var plus: ?usize = null;
    for (inner, 0..) |c, i| switch (c) {
        '(' => depth += 1,
        ')' => if (depth == 0) return null else {
            depth -= 1;
        },
        '+' => if (depth == 0) {
            if (plus != null or i == 0 or i + 1 == inner.len) return null;
            if (!class and (!std.ascii.isWhitespace(inner[i - 1]) or !std.ascii.isWhitespace(inner[i + 1]))) return null;
            plus = i;
        },
        else => {},
    };
    if (depth != 0) return null;
    const i = plus orelse return null;
    const a = term(inner[0..i], whitespace, rem) orelse return null;
    const b = term(inner[i + 1 ..], whitespace, rem) orelse return null;
    if (a.variable != .none and b.variable != .none) return null;
    const value = a.value + b.value;
    if (!std.math.isFinite(value)) return null;
    return .{ .value = value, .variable = if (a.variable != .none) a.variable else b.variable };
}

test "desktop CSS environment lengths, fallback units and arbitrary spacing" {
    const expect = std.testing.expectEqual;
    try expect(@as(?f32, 0), parse("env(safe-area-inset-top, 12px)", false));
    try expect(@as(?f32, 8), parse("calc(env(keyboard-inset-height) + .5rem)", false));
    try expect(@as(?f32, 12), parse("calc(4px + env(unknown, 6pt))", false));
    try expect(@as(?f32, 7), parse("calc(env(safe-area-inset-left)+7px)", true));
    try expect(@as(?f32, 3), parse("calc(3px_+_env(safe-area-inset-right))", true));
    for ([_][]const u8{ "NaN", "1e99", "bad", "env(bad)", "calc(env(safe-area-inset-left)*2)", "calc(env(safe-area-inset-left) + env(safe-area-inset-right))" }) |bad| {
        try std.testing.expect(parse(bad, false) == null);
    }
}
