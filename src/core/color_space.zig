//! sRGB at unit scale. Hue is always in degrees. The CSS parser clips
//! channels, while a picker can reduce chroma at constant OKLCH lightness.
const std = @import("std");
pub const Triple = [3]f64;

pub fn unpack(rgba: u32) Triple {
    var rgb: Triple = undefined;
    inline for (.{ 24, 16, 8 }, 0..) |shift, i| rgb[i] = @as(f64, @floatFromInt((rgba >> shift) & 255)) / 255;
    return rgb;
}

pub fn pack(rgb: Triple, alpha: f64) u32 {
    var bytes: u32 = 0;
    for (rgb ++ .{alpha}) |v| bytes = (bytes << 8) | @as(u32, @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255)));
    return bytes;
}

pub fn linear(rgb: Triple) Triple {
    var out: Triple = undefined;
    for (rgb, 0..) |v, i| out[i] = if (v <= 0.04045) v / 12.92 else std.math.pow(f64, (v + 0.055) / 1.055, 2.4);
    return out;
}

pub fn encoded(rgb: Triple) Triple {
    var out: Triple = undefined;
    for (rgb, 0..) |raw, i| {
        const v = std.math.clamp(raw, 0, 1);
        out[i] = if (v <= 0.0031308) 12.92 * v else 1.055 * std.math.pow(f64, v, 1.0 / 2.4) - 0.055;
    }
    return out;
}

// Björn Ottosson's OKLab matrices (also used by nsh-core/color.rs).
pub fn lab(rgb: Triple) Triple {
    const r, const g, const b = linear(rgb);
    const l = std.math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = std.math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = std.math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return .{
        0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s,
    };
}

fn cube(x: f64) f64 {
    return x * x * x;
}

pub fn fromLab(value: Triple) Triple {
    const light, const a, const b = value;
    const l = cube(light + 0.3963377774 * a + 0.2158037573 * b);
    const m = cube(light - 0.1055613458 * a - 0.0638541728 * b);
    const s = cube(light - 0.0894841775 * a - 1.291485548 * b);
    return .{
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
    };
}

pub fn polar(value: Triple) Triple {
    const l, const a, const b = value;
    return .{ l, @sqrt(a * a + b * b), @mod(std.math.atan2(b, a) * (180.0 / std.math.pi), 360) };
}

pub fn cartesian(lch: Triple) Triple {
    const l, const c, const h = lch;
    const angle = h * (std.math.pi / 180.0);
    return .{ l, c * @cos(angle), c * @sin(angle) };
}

pub const Cylinders = struct { hsl: Triple, hsb: Triple };

pub fn cylinders(rgb: Triple) Cylinders {
    const r, const g, const b = rgb;
    const high = @max(r, g, b);
    const low = @min(r, g, b);
    const d = high - low;
    const light = (high + low) / 2;
    const sector = if (d == 0) 0 else if (r == high) @mod((g - b) / d, 6) else if (g == high) (b - r) / d + 2 else (r - g) / d + 4;
    return .{
        .hsl = .{ sector * 60, if (d == 0) 0 else d / (1 - @abs(2 * light - 1)), light },
        .hsb = .{ sector * 60, if (high == 0) 0 else d / high, high },
    };
}

pub fn fromCylinder(value: Triple, brightness: bool) Triple {
    const h, const s, const l = value;
    const d = s * (if (brightness) l else 2 * @min(l, 1 - l));
    const low = if (brightness) l - d else l - d / 2;
    var rgb: Triple = undefined;
    for ([_]f64{ 0, 4, 2 }, 0..) |shift, i| {
        const k = @mod(h / 60 + shift, 6);
        rgb[i] = std.math.clamp(low + d * std.math.clamp(@abs(k - 3) - 1, 0, 1), 0, 1);
    }
    return rgb;
}

pub const Method = extern struct {
    space: enum(u8) { srgb, linear, oklab, oklch, hsl } = .srgb,
    arc: enum(u8) { shorter, longer, increasing, decreasing } = .shorter,
    reverse: bool = false,
    reserved: u8 = 0,

    pub fn parse(raw: []const u8) ?Method {
        if (raw.len > 64) return null;
        var buf: [64]u8 = undefined;
        var tokens = std.mem.tokenizeAny(u8, std.ascii.lowerString(&buf, raw), " \n\t\r\x0c");
        if (!std.mem.eql(u8, tokens.next() orelse return null, "in")) return null;
        const name = tokens.next() orelse return null;
        var result = Method{};
        for ([_][]const u8{ "srgb-linear", "xyz", "xyz-d65", "xyz-d50" }) |alias| {
            if (std.mem.eql(u8, name, alias)) {
                result.space = .linear;
                break;
            }
        } else {
            if (std.mem.eql(u8, name, "linear")) return null;
            result.space = std.meta.stringToEnum(@TypeOf(result.space), name) orelse return null;
        }
        if (tokens.next()) |arc| {
            if (result.space != .hsl and result.space != .oklch) return null;
            result.arc = std.meta.stringToEnum(@TypeOf(result.arc), arc) orelse return null;
            if (!std.mem.eql(u8, tokens.next() orelse return null, "hue") or tokens.next() != null) return null;
        }
        return result;
    }

    fn coords(self: Method, rgb: Triple) Triple {
        return switch (self.space) {
            .srgb => rgb,
            .linear => linear(rgb),
            .oklab => lab(rgb),
            .oklch => polar(lab(rgb)),
            .hsl => cylinders(rgb).hsl,
        };
    }

    fn angle(self: Method, start: f64, end: f64, w: f64) f64 {
        const d = end - start;
        const turn: f64 = switch (self.arc) {
            .shorter => if (d > 180) -360 else if (d < -180) 360 else 0,
            .longer => if (d > 0 and d < 180) -360 else if (d > -180 and d <= 0) 360 else 0,
            .increasing => if (d < 0) 360 else 0,
            .decreasing => if (d > 0) -360 else 0,
        };
        return @mod(start + (d + turn) * (1 - w), 360);
    }

    pub fn mix(self: Method, first: u32, second: u32, weight: f64, opacity: f64) u32 {
        const a = if (self.reverse) second else first;
        const b = if (self.reverse) first else second;
        const w = if (self.reverse) 1 - weight else weight;
        const x = self.coords(unpack(a));
        const y = self.coords(unpack(b));
        const u = w * @as(f64, @floatFromInt(a & 255));
        const v = (1 - w) * @as(f64, @floatFromInt(b & 255));
        var out: Triple = undefined;
        for (&out, 0..) |*p, i| {
            if ((self.space == .oklch and i == 2) or (self.space == .hsl and i == 0)) {
                const xx = if (x[1] < 1e-4 and y[1] >= 1e-4) y[i] else x[i];
                const yy = if (y[1] < 1e-4 and x[1] >= 1e-4) x[i] else y[i];
                p.* = self.angle(xx, yy, w);
            } else p.* = if (u + v > 0) (x[i] * u + y[i] * v) / (u + v) else x[i] * w + y[i] * (1 - w);
        }
        const rgb = switch (self.space) {
            .srgb => out,
            .linear => encoded(out),
            .oklab => encoded(fromLab(out)),
            .oklch => encoded(fromLab(cartesian(out))),
            .hsl => fromCylinder(out, false),
        };
        return pack(rgb, (u + v) / 255 * opacity);
    }
};
