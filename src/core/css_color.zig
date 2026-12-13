//! Parse directly from a borrowed UTF-8 slice. Like NSH, quantize once
//! to RRGGBBAA so theme tokens, inline styles and drawing agree.
const std = @import("std");
const ws = " \t\n\r\x0c";

const spaces = @import("color_space.zig");
// CSS named colors in RRGGBBAA, checked against nsh-core/src/css_named.rs.
const named = std.StaticStringMap(u32).initComptime(.{
    .{ "aliceblue", 0xf0f8ffff },
    .{ "antiquewhite", 0xfaebd7ff },
    .{ "aqua", 0x00ffffff },
    .{ "aquamarine", 0x7fffd4ff },
    .{ "azure", 0xf0ffffff },
    .{ "beige", 0xf5f5dcff },
    .{ "bisque", 0xffe4c4ff },
    .{ "black", 0x000000ff },
    .{ "blanchedalmond", 0xffebcdff },
    .{ "blue", 0x0000ffff },
    .{ "blueviolet", 0x8a2be2ff },
    .{ "brown", 0xa52a2aff },
    .{ "burlywood", 0xdeb887ff },
    .{ "cadetblue", 0x5f9ea0ff },
    .{ "chartreuse", 0x7fff00ff },
    .{ "chocolate", 0xd2691eff },
    .{ "coral", 0xff7f50ff },
    .{ "cornflowerblue", 0x6495edff },
    .{ "cornsilk", 0xfff8dcff },
    .{ "crimson", 0xdc143cff },
    .{ "cyan", 0x00ffffff },
    .{ "darkblue", 0x00008bff },
    .{ "darkcyan", 0x008b8bff },
    .{ "darkgoldenrod", 0xb8860bff },
    .{ "darkgray", 0xa9a9a9ff },
    .{ "darkgreen", 0x006400ff },
    .{ "darkgrey", 0xa9a9a9ff },
    .{ "darkkhaki", 0xbdb76bff },
    .{ "darkmagenta", 0x8b008bff },
    .{ "darkolivegreen", 0x556b2fff },
    .{ "darkorange", 0xff8c00ff },
    .{ "darkorchid", 0x9932ccff },
    .{ "darkred", 0x8b0000ff },
    .{ "darksalmon", 0xe9967aff },
    .{ "darkseagreen", 0x8fbc8fff },
    .{ "darkslateblue", 0x483d8bff },
    .{ "darkslategray", 0x2f4f4fff },
    .{ "darkslategrey", 0x2f4f4fff },
    .{ "darkturquoise", 0x00ced1ff },
    .{ "darkviolet", 0x9400d3ff },
    .{ "deeppink", 0xff1493ff },
    .{ "deepskyblue", 0x00bfffff },
    .{ "dimgray", 0x696969ff },
    .{ "dimgrey", 0x696969ff },
    .{ "dodgerblue", 0x1e90ffff },
    .{ "firebrick", 0xb22222ff },
    .{ "floralwhite", 0xfffaf0ff },
    .{ "forestgreen", 0x228b22ff },
    .{ "fuchsia", 0xff00ffff },
    .{ "gainsboro", 0xdcdcdcff },
    .{ "ghostwhite", 0xf8f8ffff },
    .{ "gold", 0xffd700ff },
    .{ "goldenrod", 0xdaa520ff },
    .{ "gray", 0x808080ff },
    .{ "green", 0x008000ff },
    .{ "greenyellow", 0xadff2fff },
    .{ "grey", 0x808080ff },
    .{ "honeydew", 0xf0fff0ff },
    .{ "hotpink", 0xff69b4ff },
    .{ "indianred", 0xcd5c5cff },
    .{ "indigo", 0x4b0082ff },
    .{ "ivory", 0xfffff0ff },
    .{ "khaki", 0xf0e68cff },
    .{ "lavender", 0xe6e6faff },
    .{ "lavenderblush", 0xfff0f5ff },
    .{ "lawngreen", 0x7cfc00ff },
    .{ "lemonchiffon", 0xfffacdff },
    .{ "lightblue", 0xadd8e6ff },
    .{ "lightcoral", 0xf08080ff },
    .{ "lightcyan", 0xe0ffffff },
    .{ "lightgoldenrodyellow", 0xfafad2ff },
    .{ "lightgray", 0xd3d3d3ff },
    .{ "lightgreen", 0x90ee90ff },
    .{ "lightgrey", 0xd3d3d3ff },
    .{ "lightpink", 0xffb6c1ff },
    .{ "lightsalmon", 0xffa07aff },
    .{ "lightseagreen", 0x20b2aaff },
    .{ "lightskyblue", 0x87cefaff },
    .{ "lightslategray", 0x778899ff },
    .{ "lightslategrey", 0x778899ff },
    .{ "lightsteelblue", 0xb0c4deff },
    .{ "lightyellow", 0xffffe0ff },
    .{ "lime", 0x00ff00ff },
    .{ "limegreen", 0x32cd32ff },
    .{ "linen", 0xfaf0e6ff },
    .{ "magenta", 0xff00ffff },
    .{ "maroon", 0x800000ff },
    .{ "mediumaquamarine", 0x66cdaaff },
    .{ "mediumblue", 0x0000cdff },
    .{ "mediumorchid", 0xba55d3ff },
    .{ "mediumpurple", 0x9370dbff },
    .{ "mediumseagreen", 0x3cb371ff },
    .{ "mediumslateblue", 0x7b68eeff },
    .{ "mediumspringgreen", 0x00fa9aff },
    .{ "mediumturquoise", 0x48d1ccff },
    .{ "mediumvioletred", 0xc71585ff },
    .{ "midnightblue", 0x191970ff },
    .{ "mintcream", 0xf5fffaff },
    .{ "mistyrose", 0xffe4e1ff },
    .{ "moccasin", 0xffe4b5ff },
    .{ "navajowhite", 0xffdeadff },
    .{ "navy", 0x000080ff },
    .{ "oldlace", 0xfdf5e6ff },
    .{ "olive", 0x808000ff },
    .{ "olivedrab", 0x6b8e23ff },
    .{ "orange", 0xffa500ff },
    .{ "orangered", 0xff4500ff },
    .{ "orchid", 0xda70d6ff },
    .{ "palegoldenrod", 0xeee8aaff },
    .{ "palegreen", 0x98fb98ff },
    .{ "paleturquoise", 0xafeeeeff },
    .{ "palevioletred", 0xdb7093ff },
    .{ "papayawhip", 0xffefd5ff },
    .{ "peachpuff", 0xffdab9ff },
    .{ "peru", 0xcd853fff },
    .{ "pink", 0xffc0cbff },
    .{ "plum", 0xdda0ddff },
    .{ "powderblue", 0xb0e0e6ff },
    .{ "purple", 0x800080ff },
    .{ "rebeccapurple", 0x663399ff },
    .{ "red", 0xff0000ff },
    .{ "rosybrown", 0xbc8f8fff },
    .{ "royalblue", 0x4169e1ff },
    .{ "saddlebrown", 0x8b4513ff },
    .{ "salmon", 0xfa8072ff },
    .{ "sandybrown", 0xf4a460ff },
    .{ "seagreen", 0x2e8b57ff },
    .{ "seashell", 0xfff5eeff },
    .{ "sienna", 0xa0522dff },
    .{ "silver", 0xc0c0c0ff },
    .{ "skyblue", 0x87ceebff },
    .{ "slateblue", 0x6a5acdff },
    .{ "slategray", 0x708090ff },
    .{ "slategrey", 0x708090ff },
    .{ "snow", 0xfffafaff },
    .{ "springgreen", 0x00ff7fff },
    .{ "steelblue", 0x4682b4ff },
    .{ "tan", 0xd2b48cff },
    .{ "teal", 0x008080ff },
    .{ "thistle", 0xd8bfd8ff },
    .{ "tomato", 0xff6347ff },
    .{ "transparent", 0x00000000 },
    .{ "turquoise", 0x40e0d0ff },
    .{ "violet", 0xee82eeff },
    .{ "wheat", 0xf5deb3ff },
    .{ "white", 0xffffffff },
    .{ "whitesmoke", 0xf5f5f5ff },
    .{ "yellow", 0xffff00ff },
    .{ "yellowgreen", 0x9acd32ff },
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
    method: spaces.Method = .{},

    pub fn resolve(c: Current, foreground: u32) u32 {
        if (c.method.space != .srgb) return c.method.mix(foreground, c.other, c.weight, c.alpha);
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
        const pair = mixPair(s, 0) orelse return null;
        if (pair.a.color == null and pair.b.color == null) return .{ .weight = 1, .alpha = pair.alpha };
        if (pair.a.color != null and pair.b.color != null) return null;
        var method = pair.method;
        method.reverse = pair.b.color == null;
        return .{ .method = method, .weight = if (pair.a.color == null) pair.weight else 1 - pair.weight, .other = pair.a.color orelse pair.b.color.?, .alpha = pair.alpha };
    }
};
const Part = struct { color: ?u32, share: ?f32 };
fn part(input: []const u8, level: u8) ?Part {
    var s = std.mem.trim(u8, input, ws);
    var share: ?f32 = null;
    if (std.mem.cutSuffix(u8, s, "%")) |prefix| {
        const i = std.mem.lastIndexOfAny(u8, prefix, ws) orelse return null;
        const pct = number(prefix[i + 1 ..]) orelse return null;
        if (pct < 0 or pct > 100) return null;
        share = pct / 100;
        s = std.mem.trim(u8, s[0..i], ws);
    }
    return .{ .share = share, .color = if (std.ascii.eqlIgnoreCase(s, "currentColor")) null else parseLevel(s, level) orelse return null };
}
fn mixPair(input: []const u8, level: u8) ?struct { method: spaces.Method, a: Part, b: Part, weight: f32, alpha: f32 } {
    const raw = std.mem.cutPrefix(u8, input, "color-mix(") orelse return null;
    const args = std.mem.cutSuffix(u8, raw, ")") orelse return null;
    const space, const colors = std.mem.cut(u8, args, ",") orelse return null;
    const method = spaces.Method.parse(std.mem.trim(u8, space, ws)) orelse return null;
    var depth: usize = 0;
    for (colors, 0..) |ch, i| switch (ch) {
        '(' => depth += 1,
        ')' => if (depth == 0) return null else {
            depth -= 1;
        },
        ',' => if (depth == 0) {
            const a = part(colors[0..i], level + 1) orelse return null;
            const b = part(colors[i + 1 ..], level + 1) orelse return null;
            const x = a.share orelse (1 - (b.share orelse 0.5));
            const y = b.share orelse (1 - x);
            if (x + y == 0) return null;
            return .{ .method = method, .a = a, .b = b, .weight = x / (x + y), .alpha = @min(1, x + y) };
        },
        else => {},
    };
    return null;
}

pub fn parse(raw: []const u8) ?u32 {
    return parseLevel(raw, 0);
}

fn parseLevel(raw: []const u8, level: u8) ?u32 {
    if (level > 32) return null;
    const s = std.mem.trim(u8, raw, ws);
    if (std.mem.startsWith(u8, s, "color-mix(")) {
        const p = mixPair(s, level) orelse return null;
        return (Current{ .method = p.method, .other = p.b.color orelse return null, .weight = p.weight, .alpha = p.alpha }).resolve(p.a.color orelse return null);
    }
    return simple(s);
}

fn labChannel(s: []const u8, scale: f64) ?f64 {
    if (std.mem.cutSuffix(u8, s, "%")) |v| return @as(f64, number(v) orelse return null) * scale / 100;
    return number(s) orelse return null;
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
        var buf: [24]u8 = undefined;
        if (s.len > buf.len) return null;
        return named.get(std.ascii.lowerString(&buf, s));
    };
    if (s[s.len - 1] != ')') return null;
    const name = s[0..open];
    const hsl = std.ascii.eqlIgnoreCase(name, "hsl") or std.ascii.eqlIgnoreCase(name, "hsla");
    const polar = std.ascii.eqlIgnoreCase(name, "oklch");
    const lab = polar or std.ascii.eqlIgnoreCase(name, "oklab");
    if (!hsl and !lab and !std.ascii.eqlIgnoreCase(name, "rgb") and !std.ascii.eqlIgnoreCase(name, "rgba")) return null;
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
    if (lab) {
        const l = labChannel(parts[0], 1) orelse return null;
        const a = labChannel(parts[1], 0.4) orelse return null;
        const b: f64 = if (polar) (if (std.ascii.eqlIgnoreCase(parts[2], "none")) 0 else @as(f64, hue(parts[2]) orelse return null) * 30) else labChannel(parts[2], 0.4) orelse return null;
        const value: spaces.Triple = .{ l, a, b };
        return spaces.pack(spaces.encoded(spaces.fromLab(if (polar) spaces.cartesian(value) else value)), channels[3]);
    }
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

test "OKLab and OKLCH, angular hue and premultiplied CSS interpolation" {
    const cases = .{
        .{ "oklch(62.3% 0.214 259.815)", 0x2b7fffff },
        .{ "oklab(1 0 0)", 0xffffffff },
        .{ "oklch(0.7 0.1 30 / 0.5)", 0xd5867980 },
        .{ "oklch(0.7 25% 30deg / 50%)", 0xd5867980 },
        .{ "LightGoldenRodYellow", 0xfafad2ff },
        .{ "color-mix(in xyz-d65, red, blue)", 0xbc00bcff },
        .{ "color-mix(in oklab, white, black)", 0x636363ff },
        .{ "color-mix(in oklch, transparent, #3b82f6 40%)", 0x3b82f666 },
        .{ "color-mix(in hsl longer hue, red, blue)", 0x00ff00ff },
        .{ "color-mix(in srgb, color-mix(in srgb, red, blue), black)", 0x400040ff },
    };
    inline for (cases) |pair| try std.testing.expectEqual(@as(?u32, pair[1]), parse(pair[0]));
    const mix = Current.parseDynamic("color-mix(in hsl increasing hue, red, currentColor)").?;
    try std.testing.expectEqual(@as(u32, 0x00ff00ff), mix.resolve(0x0000ffff));
    try std.testing.expectEqual(parse("oklch(0.7 0.1 0)"), parse("oklch(0.7 0.1 none)"));
    for ([_][]const u8{ "oklch(0.7 0.1 45%)", "color-mix(in xyz shorter hue, red, blue)", "oklab(30% NaN 0)" }) |s| try std.testing.expect(parse(s) == null);
}
