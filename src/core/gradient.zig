const std = @import("std");
const color = @import("css_color.zig");
const ws = " \r\n\t\x0c";
const eq = std.mem.eql;

pub const Stop = extern struct {
    position: f32 = -1,
    degrees: f32 = 180,
    count: u32 = 0,
    rgba: [4]u8 = @splat(0),
    current: u8 = 0,
    corner_x: i8 = 0,
    corner_y: i8 = 0,
    kind: enum(u8) { linear, radial, conic } = .linear,
    center: [2]f32 = .{ 50, 50 },
    extent: enum(u8) { @"farthest-corner", @"closest-corner", @"farthest-side", @"closest-side" } = .@"farthest-corner",
    circle: bool = false,
    repeating: bool = false,
    explicit: bool = false,
};

// Split CSS functions without treating rgba's arguments as separate stops.
fn part(rest: *?[]const u8, word: bool) ?[]const u8 {
    const s = rest.* orelse return null;
    var depth: usize = 0;
    for (s, 0..) |c, i| {
        if (depth == 0 and (if (word) std.ascii.isWhitespace(c) else c == ',')) {
            rest.* = std.mem.trim(u8, s[i + 1 ..], ws);
            return std.mem.trim(u8, s[0..i], ws);
        }
        if (c == '(') depth += 1;
        if (c == ')') {
            if (depth == 0) return "";
            depth -= 1;
        }
    }
    rest.* = null;
    return if (depth != 0) "" else s;
}

fn number(s: []const u8) ?f32 {
    const n = std.fmt.parseFloat(f32, s) catch return null;
    return if (std.math.isFinite(n)) n else null;
}

fn direction(first: []const u8, out: *Stop) bool {
    inline for (.{ "deg", "turn", "grad", "rad" }, .{ 1, 360, 0.9, 180.0 / std.math.pi }) |suffix, scale| {
        if (std.mem.endsWith(u8, first, suffix)) {
            const n = number(first[0 .. first.len - suffix.len]) orelse return false;
            const deg = n * @as(f32, scale);
            if (!std.math.isFinite(deg)) return false;
            out.degrees = @mod(deg, 360);
            return true;
        }
    }
    if (!std.mem.startsWith(u8, first, "to ")) return false;
    var it = std.mem.tokenizeAny(u8, first[3..], ws);
    var x: i8 = 0;
    var y: i8 = 0;
    while (it.next()) |side| {
        if (x == 0 and eq(u8, side, "left")) x = -1 else if (x == 0 and eq(u8, side, "right")) x = 1 else if (y == 0 and eq(u8, side, "top")) y = -1 else if (y == 0 and eq(u8, side, "bottom")) y = 1 else return false;
    }
    if (x != 0 and y != 0) {
        out.corner_x = x;
        out.corner_y = y;
    } else if (x != 0) out.degrees = if (x > 0) 90 else 270 else if (y != 0) out.degrees = if (y > 0) 180 else 0 else return false;
    return true;
}

fn position(s: []const u8) ?f32 {
    if (eq(u8, s, "0")) return 0;
    if (!std.mem.endsWith(u8, s, "%")) return null;
    return std.math.clamp((number(s[0 .. s.len - 1]) orelse return null) / 100, 0, 1);
}

fn geometry(arg: []const u8, out: *Stop) bool {
    if (out.kind == .linear) return direction(arg, out);
    var h = out.*;
    var it = std.mem.tokenizeAny(u8, arg, ws);
    while (it.next()) |word| {
        if (eq(u8, word, "at")) {
            const p = @import("object_position.zig").Position.parse(arg[it.index..]) orelse return false;
            if (p.percent != 3 or p.from_end != 0) return false;
            h.center = p.xy;
            break;
        }
        if (h.kind == .conic) {
            if (!eq(u8, word, "from") or !direction(it.next() orelse return false, &h)) return false;
        } else if (eq(u8, word, "circle") or eq(u8, word, "ellipse")) {
            h.circle = word[0] == 'c';
        } else h.extent = std.meta.stringToEnum(@TypeOf(h.extent), word) orelse return false;
    }
    out.* = h;
    return true;
}

fn parseLayer(s: []const u8, out: []Stop) ?usize {
    const raw = std.mem.cutPrefix(u8, s, "repeating-") orelse s;
    const kind, const tail = std.mem.cut(u8, raw, "-gradient(") orelse return null;
    var header = Stop{ .repeating = raw.len != s.len };
    header.kind = std.meta.stringToEnum(@TypeOf(header.kind), kind) orelse return null;
    if (header.kind == .conic) header.degrees = 0;
    var args: ?[]const u8 = std.mem.trim(u8, std.mem.cutSuffix(u8, tail, ")") orelse return null, ws);
    var first = true;
    var n: usize = 0;
    while (part(&args, false)) |arg| {
        if (arg.len == 0 or n >= out.len) return null;
        const is_header = first and geometry(arg, &header);
        first = false;
        if (is_header) continue;
        var words: ?[]const u8 = arg;
        const name = part(&words, true) orelse return null;
        var stop = if (n == 0) header else Stop{};
        if (std.ascii.eqlIgnoreCase(name, "currentColor")) stop.current = 1 else std.mem.writeInt(u32, &stop.rgba, color.parse(name) orelse return null, .big);
        if (part(&words, true)) |p| stop.position = position(p) orelse return null;
        stop.explicit = stop.position >= 0;
        out[n] = stop;
        n += 1;
        if (part(&words, true)) |p| {
            if (n >= out.len or words != null) return null;
            stop.position = position(p) orelse return null;
            out[n] = stop;
            n += 1;
        }
    }
    if (n < 2 or n > std.math.maxInt(u32)) return null;
    out[0].count = @intCast(n);
    if (out[0].position < 0) out[0].position = 0;
    if (out[n - 1].position < 0) out[n - 1].position = 1;
    var prev: usize = 0;
    for (out[1..n], 1..) |*stop, i| {
        if (stop.position < 0) continue;
        const start = out[prev].position;
        stop.position = @max(start, stop.position);
        const step = (stop.position - start) / @as(f32, @floatFromInt(i - prev));
        for (out[prev + 1 .. i], 1..) |*inner, j| inner.position = start + step * @as(f32, @floatFromInt(j));
        prev = i;
    }
    return n;
}

pub fn parseClass(alloc: std.mem.Allocator, value: []const u8) ![]const Stop {
    var local: [256]u8 = undefined;
    const css = if (value.len <= local.len) local[0..value.len] else try alloc.alloc(u8, value.len);
    defer if (value.len > local.len) alloc.free(css);
    for (css, value) |*dest, src| dest.* = if (src == '_') ' ' else src;
    // A color with two positions contributes two stops.
    const buf = try alloc.alloc(Stop, 2 * (1 + std.mem.countScalar(u8, css, ',')));
    errdefer alloc.free(buf);
    const n = parse(css, buf) orelse 0;
    return try alloc.realloc(buf, n);
}

pub fn parse(text: []const u8, out: []Stop) ?usize {
    const s = std.mem.trim(u8, text, ws);
    if (eq(u8, s, "none") or s.len == 0) return 0;
    var layers: ?[]const u8 = s;
    var n: usize = 0;
    while (part(&layers, false)) |layer| n += parseLayer(layer, out[n..]) orelse return null;
    return n;
}

pub fn print(stops: []const Stop, current: u32, w: *std.Io.Writer) !void {
    var rest = stops;
    while (rest.len != 0) {
        const h = rest[0];
        if (h.count < 2 or h.count > rest.len) return error.InvalidStyleCheck;
        if (rest.len != stops.len) try w.writeAll(", ");
        if (h.repeating) try w.writeAll("repeating-");
        try w.print("{s}-gradient(", .{@tagName(h.kind)});
        switch (h.kind) {
            .linear => if (h.corner_x != 0) {
                try w.print("to {s} {s}", .{ if (h.corner_y > 0) "bottom" else "top", if (h.corner_x > 0) "right" else "left" });
            } else try w.print("{d}deg", .{h.degrees}),
            .radial => try w.print("{s} {s} at {d}% {d}%", .{ if (h.circle) "circle" else "ellipse", @tagName(h.extent), h.center[0], h.center[1] }),
            .conic => try w.print("from {d}deg at {d}% {d}%", .{ h.degrees, h.center[0], h.center[1] }),
        }
        for (rest[0..h.count]) |s| {
            const rgba = if (s.current != 0) current else std.mem.readInt(u32, &s.rgba, .big);
            try w.print(", #{x:0>8}", .{rgba});
            if (s.explicit) try w.print(" {d}%", .{s.position * 100});
        }
        try w.writeByte(')');
        rest = rest[h.count..];
    }
}

// Core Animation interpolates straight RGB. Match NSH by borrowing a
// nontransparent neighbor's hue so a fade to transparent does not darken.
pub fn resolve(stops: []Stop, current: [4]u8) void {
    var rest = stops;
    while (rest.len != 0) {
        const n = rest[0].count;
        if (n < 2 or n > rest.len) return;
        const layer = rest[0..n];
        var next: ?[4]u8 = null;
        var i: usize = n;
        while (i != 0) {
            i -= 1;
            const stop = &layer[i];
            if (stop.current != 0) stop.rgba = current;
            if (stop.rgba[3] != 0) next = stop.rgba else if (next) |c| @memcpy(stop.rgba[0..3], c[0..3]);
        }
        i = n;
        while (i > 0 and layer[i - 1].rgba[3] == 0) i -= 1;
        if (i > 0) for (layer[i..]) |*stop| {
            @memcpy(stop.rgba[0..3], layer[i - 1].rgba[0..3]);
        };
        rest = rest[n..];
    }
}

test "layered gradients keep CSS directions, distribute stops and borrow adjacent hues" {
    const expect = std.testing.expect;
    var out: [9]Stop = undefined;
    try expect(parse("linear-gradient(.25turn,transparent,rgba(0,255,0,.5),transparent), linear-gradient(to top left,currentColor 0 30%,blue 20%,red)", &out) == 7);
    resolve(out[0..7], .{ 255, 0, 0, 255 });
    try expect(out[0].degrees == 90 and out[0].count == 3 and out[1].position == 0.5);
    try expect(out[0].rgba[1] == 255 and out[0].rgba[3] == 0 and out[2].rgba[1] == 255);
    try expect(out[3].corner_x == -1 and out[3].corner_y == -1 and out[4].rgba[0] == 255);
    try expect(out[5].position == 0.3 and out[6].position == 1);
    try expect(parse("linear-gradient(blue, red), broken", &out) == null);
    try expect(parse("linear-gradient(red,blue,)", &out) == null);
    try expect(parse("linear-gradient(red, blue)", out[0..1]) == null);
    try expect(parse("none", &out) == 0);
}
