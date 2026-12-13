//! The editable color holds each space at full precision between events.
//! Reconstructing it from the returned eight-bit value loses gray hues,
//! the saturation of black and out-of-gamut OKLCH channel edits.
const std = @import("std");
const css = @import("css_color.zig");
const space = @import("color_space.zig");
const Triple = space.Triple;
const clamp = std.math.clamp;

pub const Model = extern struct {
    // The offsets in the contiguous JS Float64Array are the channel ids.
    rgb: Triple = @splat(0),
    alpha: f64 = 100,
    hsb: Triple = @splat(0),
    hsl: Triple = @splat(0),
    lch: Triple = @splat(0),

    pub fn pack(self: Model) u32 {
        var bytes: u32 = 0;
        for (self.rgb ++ .{self.alpha * 255 / 100}) |channel| {
            const v: f32 = @floatCast(clamp(channel, 0, 255));
            bytes = (bytes << 8) | @as(u32, @intFromFloat(@round(v)));
        }
        return bytes;
    }

    fn follow(self: *Model, rgb: Triple) void {
        const c = space.cylinders(rgb);
        const lch = space.polar(space.lab(rgb));
        for (rgb, 0..) |v, i| self.rgb[i] = v * 255;
        self.hsb[2] = c.hsb[2] * 100;
        if (self.hsb[2] >= 1e-6) {
            self.hsb[1] = c.hsb[1] * 100;
            if (self.hsb[1] >= 1e-6) self.hsb[0] = c.hsb[0];
        }
        self.hsl[2] = c.hsl[2] * 100;
        if (self.hsl[2] >= 1e-6 and self.hsl[2] <= 100 - 1e-6) {
            self.hsl[1] = c.hsl[1] * 100;
            if (self.hsl[1] >= 1e-6) self.hsl[0] = c.hsl[0];
        }
        self.lch[0] = lch[0] * 100;
        self.lch[1] = lch[1];
        if (lch[1] >= 2e-4) self.lch[2] = lch[2];
    }

    fn cylinder(self: *Model, triple: Triple, bright: bool) void {
        self.follow(space.fromCylinder(.{ triple[0], triple[1] / 100, triple[2] / 100 }, bright));
        if (bright) self.hsb = triple else self.hsl = triple;
    }

    pub fn edit(self: *Model, index: usize, value: f64) bool {
        if (index >= 13 or !std.math.isFinite(value)) return false;
        if (index <= 2) {
            var rgb = self.rgb;
            rgb[index] = clamp(value, 0, 255);
            self.follow(.{ rgb[0] / 255, rgb[1] / 255, rgb[2] / 255 });
        } else if (index == 3) {
            self.alpha = clamp(value, 0, 100);
        } else if (index < 10) {
            const bright = index < 7;
            const i = if (bright) index - 4 else index - 7;
            var tuple = if (bright) self.hsb else self.hsl;
            tuple[i] = clamp(value, 0, if (i == 0) @as(f64, 360) else 100);
            self.cylinder(tuple, bright);
        } else {
            var tuple = self.lch;
            tuple[index - 10] = clamp(value, 0, ([_]f64{ 100, 0.4, 360 })[index - 10]);
            self.follow(gamut(tuple));
            self.lch = tuple;
        }
        return true;
    }

    pub fn area(self: *Model, s: f64, b: f64) bool {
        if (!std.math.isFinite(s) or !std.math.isFinite(b)) return false;
        self.cylinder(.{ self.hsb[0], clamp(s, 0, 100), clamp(b, 0, 100) }, true);
        return true;
    }

    pub fn parse(self: *Model, raw: []const u8) bool {
        const text = std.mem.trim(u8, raw, " \r\n\t");
        var buf: [9]u8 = undefined;
        const rgba = css.parse(text) orelse blk: {
            if (text.len > 4 and std.ascii.eqlIgnoreCase(text[0..4], "hsb(") and text[text.len - 1] == ')') {
                var slash = std.mem.splitScalar(u8, text[4 .. text.len - 1], '/');
                var words = std.mem.tokenizeAny(u8, slash.first(), " ,\r\t\n");
                var tuple: Triple = undefined;
                for (&tuple) |*part| {
                    const token = words.next() orelse return false;
                    part.* = finite(std.mem.cutSuffix(u8, token, "%") orelse token) orelse return false;
                }
                if (words.next() != null) return false;
                var alpha: f64 = 100;
                if (slash.next()) |a| {
                    const t = std.mem.trim(u8, a, " \t\r\n");
                    alpha = if (std.mem.cutSuffix(u8, t, "%")) |pct| finite(pct) orelse return false else 100 * (finite(t) orelse return false);
                    if (slash.next() != null) return false;
                }
                self.alpha = clamp(alpha, 0, 100);
                self.cylinder(.{ @mod(tuple[0], 360), clamp(tuple[1], 0, 100), clamp(tuple[2], 0, 100) }, true);
                return true;
            }
            if (text.len > 8) return false;
            buf[0] = '#';
            @memcpy(buf[1..][0..text.len], text);
            break :blk css.parse(buf[0 .. text.len + 1]) orelse return false;
        };
        self.alpha = @as(f64, @floatFromInt(rgba & 255)) * 100 / 255;
        self.follow(space.unpack(rgba));
        return true;
    }
};

fn finite(token: []const u8) ?f64 {
    for (token) |ch| switch (ch) {
        '0'...'9', '+', '-', 'e', 'E', '.' => {},
        else => return null,
    };
    const value = std.fmt.parseFloat(f64, token) catch return null;
    return if (std.math.isFinite(value)) value else null;
}

fn inside(rgb: Triple) bool {
    for (rgb) |v| if (v < -1e-6 or v > 1 + 1e-6) return false;
    return true;
}

fn gamut(lch: Triple) Triple {
    const l, const a, const b = space.cartesian(.{ lch[0] / 100, lch[1], lch[2] });
    const full = space.fromLab(.{ l, a, b });
    if (inside(full)) return space.encoded(full);
    // Scale the two axes together so the search never changes the hue.
    var low: f64 = 0;
    var high: f64 = 1;
    for (0..20) |_| {
        const mid = (high + low) / 2;
        if (inside(space.fromLab(.{ l, a * mid, b * mid }))) low = mid else high = mid;
    }
    return space.encoded(space.fromLab(.{ l, a * low, b * low }));
}

test "picker retains powerless hues and exact edits outside the display gamut" {
    const expect = std.testing.expect;
    var m = Model{};
    try expect(m.parse("HSB(-120 90% 0% / 50%)"));
    try expect(m.edit(6, 100));
    try std.testing.expectEqual(@as(u32, 0x1a1aff80), m.pack());
    try expect(m.parse("#808080"));
    try expect(m.hsb[0] == 240 and m.hsb[1] == 0);
    try expect(m.parse("2563eb"));
    try std.testing.expectApproxEqAbs(@as(f64, 54.6), m.lch[0], 0.05);
    try expect(m.edit(11, 0.4));
    try expect(m.lch[1] == 0.4);
    try std.testing.expectApproxEqAbs(m.lch[0], space.lab(space.unpack(m.pack()))[0] * 100, 0.2);
    const before = m;
    for ([_][]const u8{ "hsb(inf 1 2)", "hsb(1 2 NaN)", "hsb(0 0 0/1/2)", "bad!" }) |s| try expect(!m.parse(s));
    try expect(std.meta.eql(before, m));
}
