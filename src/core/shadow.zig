// Borrow the declaration for the duration of the call. Color functions
// contain both commas and spaces, so split only outside parentheses.
const std = @import("std");
const color = @import("css_color.zig");
const whitespace = " \t\r\n\x0c";

pub const Layer = extern struct {
    x: f32 = 0,
    y: f32 = 0,
    blur: f32 = 0,
    spread: f32 = 0,
    rgba: [4]u8 = .{ 0, 0, 0, 255 },
    inset: u8 = 0,
    current: u8 = 1,
    reserved: u16 = 0,
};

fn length(word: []const u8) ?f32 {
    inline for (.{ "px", "pt", "rem", "" }, .{ 1, 4.0 / 3.0, 16, 1 }) |suffix, scale| {
        if (std.mem.endsWith(u8, word, suffix)) {
            const raw = word[0 .. word.len - suffix.len];
            for (raw) |c| switch (c) {
                '0'...'9', '+', '-', '.', 'e', 'E' => {},
                else => return null,
            };
            const n = (std.fmt.parseFloat(f32, raw) catch return null) * @as(f32, scale);
            return if (std.math.isFinite(n)) n else null;
        }
    }
    return null;
}

pub fn parse(text: []const u8, out: []Layer) ?usize {
    const s = std.mem.trim(u8, text, whitespace);
    if (s.len == 0 or std.mem.eql(u8, s, "none")) return 0;
    var i: usize = 0;
    var count: usize = 0;
    while (true) {
        if (count >= out.len) return null;
        var layer = Layer{};
        var lengths: [4]f32 = @splat(0);
        var n: usize = 0;
        var colored = false;
        while (i < s.len and s[i] != ',') {
            if (std.ascii.isWhitespace(s[i])) {
                i += 1;
                continue;
            }
            const start = i;
            var depth: usize = 0;
            while (i < s.len) : (i += 1) {
                const c = s[i];
                if (depth == 0 and (std.ascii.isWhitespace(c) or c == ',')) break;
                if (c == '(') depth += 1;
                if (c == ')') {
                    if (depth == 0) return null;
                    depth -= 1;
                }
            }
            if (depth != 0) return null;
            const word = s[start..i];
            if (std.mem.eql(u8, word, "inset")) {
                layer.inset = 1;
            } else if (length(word)) |v| {
                if (n == 4) return null;
                lengths[n] = v;
                n += 1;
            } else {
                if (colored) return null;
                colored = true;
                if (!std.ascii.eqlIgnoreCase(word, "currentColor")) {
                    const rgba = color.parse(word) orelse return null;
                    std.mem.writeInt(u32, &layer.rgba, rgba, .big);
                    layer.current = 0;
                }
            }
        }
        if (n < 2) return null;
        layer.x = lengths[0];
        layer.y = lengths[1];
        layer.blur = @max(0, lengths[2]);
        layer.spread = lengths[3];
        out[count] = layer;
        count += 1;
        if (i == s.len) return count;
        i += 1;
    }
}

test "layered CSS shadows keep functional colors intact and reject partial lists" {
    var layers: [4]Layer = undefined;
    const expect = std.testing.expect;
    try expect(parse("0 0 0 1px rgba(0,0,0,0.05), inset red -3pt 1rem 8px -2px, 1 2 currentColor", &layers) == 3);
    try expect(layers[0].rgba[3] == 13 and layers[0].spread == 1);
    try expect(layers[1].inset == 1 and layers[1].x == -4 and layers[1].y == 16 and layers[1].spread == -2);
    try expect(layers[2].current == 1);
    try expect(parse("none", &layers) == 0);
    try expect(parse("0 1 2,", &layers) == null);
    try expect(parse("1 2 rgb(1, 3, 4", &layers) == null);
    try expect(parse("1 2 3 4 5", &layers) == null);
    try expect(parse("0 0 1px, 0 0 2px", layers[0..1]) == null);
}
