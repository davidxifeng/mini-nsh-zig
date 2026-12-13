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

pub fn length(word: []const u8) ?f32 {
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

// Keep the Tailwind scale indices and paint overrides in the template.
// Only expand them for a changed mount, in CSS order (front to back).
pub const Size = enum(u8) { none, @"2xs", xs, sm, md, lg, xl, @"2xl", default };
pub const Tint = struct {
    rgba: u32 = 0,
    mode: enum(u8) { unset, fixed, current } = .unset,

    pub fn resolve(t: Tint, fallback: u32, current: u32) u32 {
        return switch (t.mode) {
            .unset => fallback,
            .fixed => t.rgba,
            .current => multiply(current, @truncate(t.rgba)),
        };
    }
    pub fn multiply(c: u32, alpha: u8) u32 {
        return (c & 0xffffff00) | ((c & 255) * alpha + 127) / 255;
    }
};
pub const Preset = struct {
    tint: Tint = .{},
    size: Size = .none,
    alpha: ?u8 = null,

    pub fn text(p: Preset, current: u32) ?Layer {
        const y: f32, const blur: f32, const a: u8 = switch (p.size) {
            .@"2xs" => .{ 1, 0, 38 },
            .xs => .{ 1, 1, 51 },
            .sm => .{ 2, 2, 19 },
            .md => .{ 2, 4, 26 },
            .lg => .{ 4, 8, 26 },
            else => return null,
        };
        var layer = Layer{ .y = y, .blur = blur, .current = 0 };
        std.mem.writeInt(u32, &layer.rgba, p.paint(a, current), .big);
        return layer;
    }

    pub fn paint(p: Preset, original: u32, current: u32) u32 {
        const c = p.tint.resolve(original, current);
        const a = p.alpha orelse return c;
        return if (p.tint.mode == .unset) (c & 0xffffff00) | a else Tint.multiply(c, a);
    }
};

pub const Classes = struct {
    shadow: Preset = .{},
    inner: Preset = .{},
    ring: ?f32 = null,
    offset: f32 = 0,
    inset: ?f32 = null,
    ring_color: Tint = .{},
    offset_color: Tint = .{},
    inset_color: Tint = .{},
    ring_inset: bool = false,

    pub fn active(c: *const Classes) bool {
        return c.ring != null or c.inset != null or c.shadow.size != .none or c.inner.size != .none;
    }
    const Entry = struct { f32, f32, f32, u8 };
    pub const Buffer = [6]Layer;
    fn push(buffer: *Buffer, n: *usize, inset: bool, y: f32, blur: f32, spread: f32, rgba: u32) void {
        buffer[n.*] = .{ .inset = @intFromBool(inset), .y = y, .blur = blur, .spread = spread, .current = 0 };
        std.mem.writeInt(u32, &buffer[n.*].rgba, rgba, .big);
        n.* += 1;
    }
    pub fn layers(c: *const Classes, current: u32, buffer: *Buffer) []const Layer {
        var n: usize = 0;
        const inner: ?Entry = switch (c.inner.size) {
            .@"2xs" => .{ 1, 0, 0, 13 },
            .xs => .{ 1, 1, 0, 13 },
            .sm => .{ 2, 4, 0, 13 },
            else => null,
        };
        if (inner) |l| push(buffer, &n, true, l[0], l[1], 0, c.inner.paint(l[3], current));
        if (c.inset) |w| push(buffer, &n, true, 0, 0, w, c.inset_color.resolve(current, current));
        if (c.ring) |w| {
            if (c.offset > 0) push(buffer, &n, c.ring_inset, 0, 0, c.offset, c.offset_color.resolve(0xffffffff, current));
            push(buffer, &n, c.ring_inset, 0, 0, c.offset + w, c.ring_color.resolve(current, current));
        }
        const entries: []const Entry = switch (c.shadow.size) {
            .none => &.{},
            .@"2xs" => &.{.{ 1, 0, 0, 13 }},
            .xs => &.{.{ 1, 2, 0, 13 }},
            .sm, .default => &.{ .{ 1, 3, 0, 26 }, .{ 1, 2, -1, 26 } },
            .md => &.{ .{ 4, 6, -1, 26 }, .{ 2, 4, -2, 26 } },
            .lg => &.{ .{ 10, 15, -3, 26 }, .{ 4, 6, -4, 26 } },
            .xl => &.{ .{ 20, 25, -5, 26 }, .{ 8, 10, -6, 26 } },
            .@"2xl" => &.{.{ 25, 50, -12, 64 }},
        };
        for (entries) |l| push(buffer, &n, false, l[0], l[1], l[2], c.shadow.paint(l[3], current));
        return buffer[0..n];
    }
};
