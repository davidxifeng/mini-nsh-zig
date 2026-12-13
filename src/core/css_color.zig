//! Parse directly from a borrowed UTF-8 slice. Like NSH, quantize once
//! to RRGGBBAA so theme tokens, inline styles and drawing agree.
const std = @import("std");
const ws = " \t\n\r\x0c";

const named = std.StaticStringMap(u32).initComptime(.{
    .{ "transparent", 0 },            .{ "white", 0xffffffff },  .{ "black", 0x000000ff },
    .{ "red", 0xff0000ff },           .{ "green", 0x008000ff },  .{ "blue", 0x0000ffff },
    .{ "yellow", 0xffff00ff },        .{ "gray", 0x808080ff },   .{ "grey", 0x808080ff },
    .{ "magenta", 0xff00ffff },       .{ "cyan", 0x00ffffff },   .{ "lime", 0x00ff00ff },
    .{ "silver", 0xc0c0c0ff },        .{ "maroon", 0x800000ff }, .{ "purple", 0x800080ff },
    .{ "fuchsia", 0xff00ffff },       .{ "olive", 0x808000ff },  .{ "navy", 0x000080ff },
    .{ "teal", 0x008080ff },          .{ "aqua", 0x00ffffff },   .{ "orange", 0xffa500ff },
    .{ "rebeccapurple", 0x663399ff },
});

fn number(s: []const u8) ?f32 {
    for (s) |c| switch (c) {
        '0'...'9', '+', '-', '.', 'e', 'E' => {},
        else => return null,
    };
    const n = std.fmt.parseFloat(f32, s) catch return null;
    return if (std.math.isFinite(n)) n else null;
}

fn unit(s: []const u8, scale: f32) ?f32 {
    const percent = std.mem.endsWith(u8, s, "%");
    const n = number(s[0 .. s.len - @as(usize, @intFromBool(percent))]) orelse return null;
    return std.math.clamp(n / (if (percent) @as(f32, 100) else scale), 0, 1);
}

fn hue(s: []const u8) ?f32 {
    inline for (.{ "turn", "grad", "rad", "deg", "" }, .{ 1, 400, 2 * std.math.pi, 360, 360 }) |suffix, period| {
        if (std.mem.endsWith(u8, s, suffix)) {
            const n = number(s[0 .. s.len - suffix.len]) orelse return null;
            return @mod(n, @as(f32, period)) / @as(f32, period) * 12;
        }
    }
    return null;
}

// Keep the contribution of currentColor until the inherited color and
// interaction state are known. Interpolate premultiplied channels.
pub const Current = extern struct {
    other: u32 = 0,
    weight: f32 = -1,
    alpha: f32 = 1,

    pub fn resolve(c: Current, foreground: u32) u32 {
        const a = @as(f32, @floatFromInt(foreground & 255)) * c.weight;
        const b = @as(f32, @floatFromInt(c.other & 255)) * (1 - c.weight);
        if (a + b <= 0) return 0;
        var result: u32 = @intFromFloat(@round(std.math.clamp((a + b) * c.alpha, 0, 255)));
        inline for (.{ 8, 16, 24 }) |shift| {
            const x: f32 = @floatFromInt(foreground >> shift & 255);
            const y: f32 = @floatFromInt(c.other >> shift & 255);
            result |= @as(u32, @intFromFloat(@round((a * x + b * y) / (a + b)))) << shift;
        }
        return result;
    }

    pub fn parseDynamic(s: []const u8) ?Current {
        if (std.ascii.eqlIgnoreCase(s, "currentColor")) return .{ .weight = 1 };
        const pair = mixPair(s) orelse return null;
        if (pair.a.color == null and pair.b.color == null) return .{ .weight = 1, .alpha = pair.alpha };
        if (pair.a.color != null and pair.b.color != null) return null;
        return .{ .weight = if (pair.a.color == null) pair.weight else 1 - pair.weight, .other = pair.a.color orelse pair.b.color.?, .alpha = pair.alpha };
    }
};
const Part = struct { color: ?u32, share: ?f32 };
fn part(input: []const u8) ?Part {
    var s = std.mem.trim(u8, input, ws);
    var share: ?f32 = null;
    if (std.mem.cutSuffix(u8, s, "%")) |prefix| {
        const i = std.mem.lastIndexOfAny(u8, prefix, ws) orelse return null;
        const pct = number(prefix[i + 1 ..]) orelse return null;
        if (pct < 0 or pct > 100) return null;
        share = pct / 100;
        s = std.mem.trim(u8, s[0..i], ws);
    }
    return .{ .share = share, .color = if (std.ascii.eqlIgnoreCase(s, "currentColor")) null else simple(s) orelse return null };
}
fn mixPair(input: []const u8) ?struct { a: Part, b: Part, weight: f32, alpha: f32 } {
    const raw = std.mem.cutPrefix(u8, input, "color-mix(") orelse return null;
    const args = std.mem.cutSuffix(u8, raw, ")") orelse return null;
    const space, const colors = std.mem.cut(u8, args, ",") orelse return null;
    if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, space, ws), "in srgb")) return null;
    var depth: usize = 0;
    for (colors, 0..) |ch, i| switch (ch) {
        '(' => depth += 1,
        ')' => if (depth == 0) return null else {
            depth -= 1;
        },
        ',' => if (depth == 0) {
            const a = part(colors[0..i]) orelse return null;
            const b = part(colors[i + 1 ..]) orelse return null;
            const x = a.share orelse (1 - (b.share orelse 0.5));
            const y = b.share orelse (1 - x);
            if (x + y == 0) return null;
            return .{ .a = a, .b = b, .weight = x / (x + y), .alpha = @min(1, x + y) };
        },
        else => {},
    };
    return null;
}

pub fn parse(raw: []const u8) ?u32 {
    const s = std.mem.trim(u8, raw, ws);
    if (std.mem.startsWith(u8, s, "color-mix(")) {
        const p = mixPair(s) orelse return null;
        return (Current{ .other = p.b.color orelse return null, .weight = p.weight, .alpha = p.alpha }).resolve(p.a.color orelse return null);
    }
    return simple(s);
}

fn simple(raw: []const u8) ?u32 {
    const s = std.mem.trim(u8, raw, ws);
    if (s.len == 0) return null;
    if (s[0] == '#') {
        const short = s.len == 4 or s.len == 5;
        if (!short and s.len != 7 and s.len != 9) return null;
        var color: u32 = 0;
        for (s[1..]) |c| {
            const n: u32 = std.fmt.charToDigit(c, 16) catch return null;
            color = if (short) (color << 8) | (n * 17) else (color << 4) | n;
        }
        return if (s.len == 4 or s.len == 7) (color << 8) | 255 else color;
    }
    const open = std.mem.indexOfScalar(u8, s, '(') orelse {
        var buf: [16]u8 = undefined;
        if (s.len > buf.len) return null;
        return named.get(std.ascii.lowerString(&buf, s));
    };
    if (s[s.len - 1] != ')') return null;
    const name = s[0..open];
    const hsl = std.ascii.eqlIgnoreCase(name, "hsl") or std.ascii.eqlIgnoreCase(name, "hsla");
    if (!hsl and !std.ascii.eqlIgnoreCase(name, "rgb") and !std.ascii.eqlIgnoreCase(name, "rgba")) return null;
    var slash = std.mem.splitScalar(u8, s[open + 1 .. s.len - 1], '/');
    const main = slash.first();
    const comma = std.mem.indexOfScalar(u8, main, ',') != null;
    var commas = std.mem.splitScalar(u8, main, ',');
    var words = std.mem.tokenizeAny(u8, main, ws);
    var parts: [4][]const u8 = undefined;
    var n: usize = 0;
    while (if (comma) commas.next() else words.next()) |field| {
        if (n == 4) return null;
        parts[n] = std.mem.trim(u8, field, ws);
        n += 1;
    }
    if (slash.next()) |a| {
        if (n != 3 or slash.next() != null) return null;
        parts[3] = std.mem.trim(u8, a, ws);
        n += 1;
    }
    if (n < 3) return null;
    var channels: [4]f32 = undefined;
    channels[3] = if (n == 4) unit(parts[3], 1) orelse return null else 1;
    if (hsl) {
        const h = hue(parts[0]) orelse return null;
        const sat = unit(parts[1], 100) orelse return null;
        const l = unit(parts[2], 100) orelse return null;
        const a = sat * @min(l, 1 - l);
        for ([_]f32{ 0, 8, 4 }, 0..) |shift, i| {
            const k = @mod(h + shift, 12);
            channels[i] = l - a * std.math.clamp(@min(k - 3, 9 - k), -1, 1);
        }
    } else {
        for (0..3) |i| channels[i] = unit(parts[i], 255) orelse return null;
    }
    var result: u32 = 0;
    for (channels) |v| result = (result << 8) | @as(u32, @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255)));
    return result;
}

test "CSS channels use NSH byte rounding and reject malformed literals" {
    for ([_][]const u8{ "#fff", "#f008", "#12345678", "rgb(255, 0, 10)", "RGBA(0,0,0,0.5)", "rgba(44,42,38,0.28)", "rgb(0 100% 300 / 20%)", "hsl(-120deg 100% 50%)", "hsla(0.5turn,100%,50%,25%)", "Gray" }, [_]u32{ 0xffffffff, 0xff000088, 0x12345678, 0xff000aff, 0x00000080, 0x2c2a2647, 0x00ffff33, 0x0000ffff, 0x00ffff40, 0x808080ff }) |s, v| {
        try std.testing.expectEqual(@as(?u32, v), parse(s));
    }
    for ([_][]const u8{ "#12", "nope", "rgb(0,,1)", "rgb(1,2,3,4,5)", "rgb(0 0 0 / 1 / 2)", "rgba(0,0,0,NaN)", "rgb(2 3 4px)", "hsl(1e400 1 1)" }) |s| try std.testing.expect(parse(s) == null);
}

test "sRGB color mixes preserve alpha and defer the current text color" {
    try std.testing.expectEqual(@as(?u32, 0x800080ff), parse("color-mix(in srgb, rgb(255,0,0), blue)"));
    try std.testing.expectEqual(@as(?u32, 0xff000040), parse("color-mix(in srgb, red 25%, transparent 25%)"));
    const mix = Current.parseDynamic("color-mix(in srgb, #0000ff 50%, currentColor)").?;
    try std.testing.expectEqual(@as(u32, 0x008080ff), mix.resolve(0x00ff00ff));
    try std.testing.expectEqual(@as(u32, 0x800080ff), mix.resolve(0xff0000ff));
    try std.testing.expect(parse("color-mix(in srgb, red 0%, blue 0%)") == null);
}
