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

pub fn parse(raw: []const u8) ?u32 {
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
