//! Preserve CSS order across the native boundary. Only an isolated blur
//! participates in a filter transition (including none at either end).
const std = @import("std");
const shadow = @import("shadow.zig");
const ws = &std.ascii.whitespace;
pub const Kind = enum(u8) { blur, brightness, contrast, grayscale, @"hue-rotate", invert, opacity, saturate, sepia, @"drop-shadow" };
pub const Filter = extern struct {
    value: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    rgba: u32 = 0,
    kind: Kind = .blur,
    current: bool = false,
    reserved: u16 = 0,

    pub fn write(f: Filter, current: u32, out: *std.Io.Writer) !void {
        try out.print("{s}(", .{@tagName(f.kind)});
        if (f.kind == .@"drop-shadow") {
            try out.print("{d} {d} {d} #{x:0>8}", .{ f.x, f.y, f.value, if (f.current) current else f.rgba });
        } else {
            try out.print("{d}", .{f.value});
            if (f.kind == .@"hue-rotate") try out.writeAll("deg");
        }
        try out.writeByte(')');
    }
};

fn number(s: []const u8) ?f32 {
    const v = std.fmt.parseFloat(f32, s) catch return null;
    return if (std.math.isFinite(v)) v else null;
}
fn angle(s: []const u8) ?f32 {
    if (s.len == 0 or std.mem.eql(u8, s, "0")) return 0;
    inline for (.{ "deg", "turn", "grad", "rad" }, .{ 1, 360, 0.9, 180.0 / std.math.pi }) |unit, k| {
        if (std.mem.cutSuffix(u8, s, unit)) |n| {
            const v = (number(n) orelse return null) * @as(f32, k);
            return if (std.math.isFinite(v)) v else null;
        }
    }
    return null;
}

fn single(name: []const u8, raw: []const u8) ?Filter {
    const kind = std.meta.stringToEnum(Kind, name) orelse return null;
    const arg = std.mem.trim(u8, raw, ws);
    var f = Filter{ .kind = kind };
    switch (kind) {
        .@"drop-shadow" => {
            var layer: [1]shadow.Layer = undefined;
            if (shadow.parse(arg, &layer) != 1 or layer[0].inset != 0 or layer[0].spread != 0) return null;
            f.x = layer[0].x;
            f.y = layer[0].y;
            f.value = layer[0].blur;
            f.rgba = std.mem.readInt(u32, &layer[0].rgba, .big);
            f.current = layer[0].current != 0;
        },
        .@"hue-rotate" => f.value = angle(arg) orelse return null,
        else => {
            const value: f32 = if (kind == .blur) (if (arg.len == 0) 0 else shadow.length(arg) orelse return null) else if (arg.len == 0) 1 else if (std.mem.cutSuffix(u8, arg, "%")) |s| (number(s) orelse return null) / 100 else number(arg) orelse return null;
            if (value < 0) return null;
            f.value = switch (kind) {
                .grayscale, .invert, .opacity, .sepia => @min(1, value),
                else => value,
            };
        },
    }
    return f;
}
pub fn parse(raw: []const u8, out: []Filter) ?usize {
    var text = std.mem.trim(u8, raw, ws);
    if (std.mem.eql(u8, text, "none")) return 0;
    var count: usize = 0;
    while (text.len != 0) {
        if (count >= out.len) return null;
        const key, const tail = std.mem.cut(u8, text, "(") orelse return null;
        var depth: usize = 1;
        for (tail, 0..) |ch, i| {
            if (ch == '(') depth += 1;
            if (ch == ')') depth -= 1;
            if (depth == 0) {
                out[count] = single(key, tail[0..i]) orelse return null;
                count += 1;
                text = std.mem.trimStart(u8, tail[i + 1 ..], ws);
                break;
            }
        } else return null;
    }
    return count;
}

pub fn dropShadows(p: shadow.Preset, current: u32, buf: *[2]Filter) []const Filter {
    const layers: []const struct { f32, f32, u8 } = switch (p.size) {
        .default => &.{ .{ 1, 2, 26 }, .{ 1, 1, 15 } },
        .xs => &.{.{ 1, 1, 13 }},
        .sm => &.{.{ 1, 2, 38 }},
        .md => &.{.{ 3, 3, 31 }},
        .lg => &.{.{ 4, 4, 38 }},
        .xl => &.{.{ 9, 7, 26 }},
        .@"2xl" => &.{.{ 25, 25, 38 }},
        else => &.{},
    };
    for (layers, 0..) |l, i| buf[i] = .{ .kind = .@"drop-shadow", .y = l[0], .value = l[1], .rgba = p.paint(l[2], current) };
    return buf[0..layers.len];
}

test "CSS filters preserve order and reject an invalid chain atomically" {
    var buf: [5]Filter = undefined;
    const expect = std.testing.expect;
    try expect(parse("blur(1rem) hue-rotate(-.25turn) grayscale(120%) drop-shadow(2px 4px rgb(255, 0, 0))", &buf) == 4);
    try expect(buf[0].value == 16 and buf[1].value == -90 and buf[2].value == 1);
    try expect(buf[3].rgba == 0xff0000ff and !buf[3].current);
    try expect(parse("drop-shadow(1px 2px 3px)", &buf) == 1 and buf[0].current);
    for ([_][]const u8{ "blur(2) foo(4)", "blur(-2px)", "blur(1e50px)", "drop-shadow(inset 1 2)", "brightness(NaN)", "sepia(-1)", "blur(2" }) |bad|
        try expect(parse(bad, &buf) == null);
}
