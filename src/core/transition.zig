// Native paint transitions use milliseconds on both the display link and the
// headless clock. One clock per NSH property group keeps a hover color change
// from restarting an in-flight opacity transition.
const std = @import("std");
const curve = @import("curve.zig");
const eq = std.mem.eql;
// Bit positions and order match nsh-core::effects::TransitionProps.
const colors = 1;
const opacity = 2;
const transform = 4;
const shadow = 8;
const shape = 16;
const clip = 32;
const mask_image = 64;
const filter = 128;
const all = 255;
pub const names = [_][]const u8{ "colors", "opacity", "transform", "shadow", "shape", "clip-path", "mask-image", "filter" };

fn properties(raw: []const u8) ?u8 {
    var bits: u8 = 0;
    var it = std.mem.splitScalar(u8, raw, ',');
    while (it.next()) |part| {
        const name = trim(part);
        const groups = .{
            .{ all, "all" },
            .{ 0, "none", "backdrop-filter", "display", "visibility", "content-visibility", "overlay", "pointer-events" },
            .{ colors, "color", "colors", "background-color", "backgroundColor", "border-color", "borderColor", "outline-color", "text-decoration-color", "fill", "stroke", "--tw-gradient-from", "--tw-gradient-via", "--tw-gradient-to" },
            .{ opacity, "opacity" },
            .{ transform, "transform", "translate", "scale", "rotate" },
            .{ shadow, "box-shadow", "boxShadow", "shadow" },
            .{ shape, "border-radius", "borderRadius", "border-width", "borderWidth" },
            .{ clip, "clip-path", "clipPath" },
            .{ mask_image, "mask-image", "maskImage", "-webkit-mask-image", "mask" },
            .{ filter, "filter" },
        };
        bits |= found: {
            @setEvalBranchQuota(5000);
            inline for (groups) |row| {
                inline for (1..row.len) |i| {
                    if (eq(u8, name, row[i])) break :found @as(u8, row[0]);
                }
            }
            return null;
        };
    }
    return bits;
}
fn unbracket(s: []const u8) ?[]const u8 {
    return if (s.len >= 2 and s[0] == '[' and s[s.len - 1] == ']') s[1 .. s.len - 1] else null;
}
const ease = [4]f32{ 0.25, 0.1, 0.25, 1 };

pub const Spec = extern struct {
    duration: f32 = 0,
    delay: f32 = 0,
    params: [4]f32 = ease,
    mask: u8 = all,
    mode: enum(u8) { bezier, spring, legacy } = .bezier,
    specified: u8 = 0,

    pub fn parse(s: *Spec, field: u8, raw: []const u8) void {
        const value = trim(raw);
        if (s.specified == 0) s.* = .{};
        switch (field) {
            0 => s.duration = millis(value) orelse return,
            1 => s.delay = millis(value) orelse return,
            2 => s.mask = properties(value) orelse return,
            3 => {
                if (args(value, "spring(")) |p| {
                    if (p.count < 2 or p.count > 3) return;
                    for (p.data[0..p.count]) |v| if (v <= 0) return;
                    s.params = .{ p.data[0], p.data[1], if (p.count == 3) p.data[2] else 1, 0 };
                    s.mode = .spring;
                } else {
                    s.params = timing(value) orelse return;
                    s.mode = .bezier;
                }
            },
            else => return,
        }
        s.specified |= @as(u8, 1) << @intCast(field);
    }

    pub fn merge(s: *Spec, patch: Spec) void {
        if (patch.specified & 1 != 0) s.duration = patch.duration;
        if (patch.specified & 2 != 0) s.delay = patch.delay;
        if (patch.specified & 4 != 0) s.mask = patch.mask;
        if (patch.specified & 8 != 0) {
            s.params = patch.params;
            s.mode = patch.mode;
        }
        s.specified |= patch.specified;
    }

    pub fn utility(s: *Spec, tok: []const u8) void {
        if (eq(u8, tok, "transition") or std.mem.startsWith(u8, tok, "transition-")) {
            s.mask = if (tok.len == 10) colors | opacity | transform | shadow | filter else blk: {
                const suffix = tok[11..];
                if (unbracket(suffix)) |raw| break :blk properties(raw) orelse return;
                break :blk std.StaticStringMap(u8).initComptime(.{
                    .{ "all", all },       .{ "none", 0 },        .{ "opacity", opacity },
                    .{ "colors", colors }, .{ "shadow", shadow }, .{ "transform", transform },
                }).get(suffix) orelse return;
            };
            s.specified |= 4;
        } else if (std.mem.startsWith(u8, tok, "duration-") or std.mem.startsWith(u8, tok, "delay-")) {
            const delay = std.mem.startsWith(u8, tok, "delay-");
            const value = if (delay) tok[6..] else tok[9..];
            s.parse(@intFromBool(delay), unbracket(value) orelse value);
        } else if (std.mem.startsWith(u8, tok, "ease-")) {
            const value = tok[5..];
            if (std.mem.startsWith(u8, value, "spring-")) {
                var buf: [128]u8 = undefined;
                const data = unbracket(value[7..]) orelse return;
                s.parse(3, std.fmt.bufPrint(&buf, "spring({s})", .{data}) catch return);
            } else if (unbracket(value)) |raw| {
                s.parse(3, raw);
            } else {
                s.params = std.StaticStringMap([4]f32).initComptime(.{
                    .{ "linear", .{ 0, 0, 1, 1 } },     .{ "initial", ease },
                    .{ "in", .{ 0.4, 0, 1, 1 } },       .{ "out", .{ 0, 0, 0.2, 1 } },
                    .{ "in-out", .{ 0.4, 0, 0.2, 1 } },
                }).get(value) orelse return;
                s.mode = .bezier;
                s.specified |= 8;
            }
        }
    }

    pub fn finishUtilities(s: *Spec) void {
        if (s.specified == 0) return;
        if (s.mask == 0 or s.specified == 2) {
            s.* = .{};
            return;
        }
        if (s.specified & 5 == 4) s.duration = 150;
        if (s.specified & 8 == 0) s.params = .{ 0.4, 0, 0.2, 1 };
    }

    fn at(s: Spec, ms: f64) curve.State {
        if (ms <= 0) return .{ .value = 0 };
        const p = s.params;
        if (s.mode == .spring) {
            const driver = curve.Driver{ .kind = .spring, .to = 1, .stiffness = p[0], .damping = p[1], .mass = p[2] };
            return driver.at(.{ .value = 0 }, ms);
        }
        if (ms + 0.000001 >= s.duration) return .{ .value = 1, .done = true };
        const t = ms / s.duration;
        if (s.mode == .legacy) return .{ .value = 1 - (1 - t) * (1 - t) * (1 - t) };
        if (p[0] == p[1] and p[2] == p[3]) return .{ .value = t };
        const easing = curve.Easing{ .kind = .bezier, .points = .{ p[0], p[1], p[2], p[3] } };
        return .{ .value = easing.at(t) };
    }
};

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\n\r");
}
fn number(s: []const u8) ?f32 {
    const x = std.fmt.parseFloat(f32, trim(s)) catch return null;
    return if (std.math.isFinite(x)) x else null;
}
pub fn millis(s: []const u8) ?f32 {
    const units: usize = if (std.mem.endsWith(u8, s, "ms")) 2 else if (std.mem.endsWith(u8, s, "s")) 1 else 0;
    const n = number(s[0 .. s.len - units]) orelse return null;
    const ms = if (units == 1) n * 1000 else n;
    return if (std.math.isFinite(ms)) @max(0, ms) else null;
}
fn args(s: []const u8, prefix: []const u8) ?struct { data: [4]f32, count: usize } {
    if (!std.mem.startsWith(u8, s, prefix) or !std.mem.endsWith(u8, s, ")")) return null;
    var it = std.mem.splitScalar(u8, s[prefix.len .. s.len - 1], ',');
    var data: [4]f32 = @splat(0);
    var count: usize = 0;
    while (it.next()) |part| {
        if (count == 4) return null;
        data[count] = number(part) orelse return null;
        count += 1;
    }
    return .{ .data = data, .count = count };
}
pub fn timing(s: []const u8) ?[4]f32 {
    if (eq(u8, s, "linear")) return .{ 0, 0, 1, 1 };
    if (eq(u8, s, "ease")) return ease;
    if (eq(u8, s, "ease-in")) return .{ 0.42, 0, 1, 1 };
    if (eq(u8, s, "ease-out")) return .{ 0, 0, 0.58, 1 };
    if (eq(u8, s, "ease-in-out")) return .{ 0.42, 0, 0.58, 1 };
    const p = args(s, "cubic-bezier(") orelse return null;
    return if (p.count == 4) p.data else null;
}

pub const Paint = extern struct {
    bg: [4]f32 = @splat(0),
    bc: [4]f32 = @splat(0),
    width: f32 = 0,
    radius: f32 = 0,
    opacity: f32 = 1,
    has_bg: u8 = 0,
    has_bc: u8 = 0,
    inset: @import("clip.zig").Inset = .{},
    blur: f32 = 0, // negative when a fixed filter list owns the layer

    fn same(a: Paint, b: Paint, comptime group: u8) bool {
        return switch (group) {
            colors => a.has_bg == b.has_bg and a.has_bc == b.has_bc and
                (a.has_bg == 0 or eq(f32, &a.bg, &b.bg)) and (a.has_bc == 0 or eq(f32, &a.bc, &b.bc)),
            shape => a.width == b.width and a.radius == b.radius,
            opacity => a.opacity == b.opacity,
            clip => std.meta.eql(a.inset, b.inset),
            filter => a.blur == b.blur,
            else => unreachable,
        };
    }
};

fn mix(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}
fn color(a: [4]f32, has_a: u8, b: [4]f32, has_b: u8, t: f32) [4]f32 {
    if (has_a | has_b == 0) return b;
    var result = if (has_a != 0) a else b;
    if (has_a & has_b != 0) {
        for (0..3) |i| result[i] = std.math.clamp(mix(a[i], b[i], t), 0, 1);
    }
    result[3] = std.math.clamp(mix(if (has_a == 0) 0 else a[3], if (has_b == 0) 0 else b[3], t), 0, 1);
    return result;
}

pub const Track = extern struct {
    starts: [5]f64 = @splat(0),
    from: Paint = .{},
    to: Paint = .{},
    spec: Spec = .{},
    active: u8 = 0,

    pub fn start(self: *Track, spec: Spec, current: Paint, target: Paint, now: f64) void {
        const keep = self.active != 0 and std.meta.eql(self.spec, spec);
        inline for (.{ colors, shape, opacity, clip, filter }, 0..) |bit, i| {
            if (!(keep and self.active & bit != 0 and self.to.same(target, bit))) {
                self.active &= ~@as(u8, bit);
                // An inset can only interpolate to another inset.
                if (spec.mask & bit != 0 and (bit != clip or (current.inset.enabled and target.inset.enabled)) and (bit != filter or (current.blur >= 0 and target.blur >= 0)) and !current.same(target, bit)) {
                    self.starts[i] = now + spec.delay;
                    self.active |= bit;
                    switch (bit) {
                        colors => {
                            self.from.bg = current.bg;
                            self.from.bc = current.bc;
                            self.from.has_bg = current.has_bg;
                            self.from.has_bc = current.has_bc;
                        },
                        shape => {
                            self.from.width = current.width;
                            self.from.radius = current.radius;
                        },
                        opacity => self.from.opacity = current.opacity,
                        clip => self.from.inset = current.inset,
                        filter => self.from.blur = current.blur,
                        else => unreachable,
                    }
                }
            }
        }
        self.to = target;
        self.spec = spec;
    }

    pub fn sample(self: *Track, now: f64) Paint {
        var out = self.to;
        const a = self.from;
        const b = self.to;
        var last: ?f64 = null;
        var state: curve.State = undefined;
        inline for (.{ colors, shape, opacity, clip, filter }, 0..) |bit, i| {
            if (self.active & bit != 0) {
                if (last != self.starts[i]) {
                    last = self.starts[i];
                    state = self.spec.at(now - self.starts[i]);
                }
                if (state.done) {
                    self.active &= ~@as(u8, bit);
                } else {
                    const t: f32 = @floatCast(state.value);
                    switch (bit) {
                        colors => {
                            out.has_bg |= a.has_bg;
                            out.has_bc |= a.has_bc;
                            out.bg = color(a.bg, a.has_bg, b.bg, b.has_bg, t);
                            out.bc = color(a.bc, a.has_bc, b.bc, b.has_bc, t);
                        },
                        shape => {
                            out.width = @max(0, mix(a.width, b.width, t));
                            out.radius = @max(0, mix(a.radius, b.radius, t));
                        },
                        filter => out.blur = @max(0, mix(a.blur, b.blur, t)),
                        clip => out.inset = @import("clip.zig").Inset.sample(a.inset, b.inset, t),
                        opacity => out.opacity = std.math.clamp(mix(a.opacity, b.opacity, t), 0, 1),
                        else => unreachable,
                    }
                }
            }
        }
        return out;
    }
};

test "transition masks reject an invalid list and do not start unselected paint groups" {
    var spec = Spec{};
    spec.parse(2, "opacity, invalid");
    try std.testing.expectEqual(0, spec.specified);
    spec.parse(2, "transform, clipPath, mask, filter");
    try std.testing.expectEqual(0xe4, spec.mask);
    var track = Track{};
    track.start(spec, .{}, .{ .opacity = 0, .radius = 8 }, 100);
    try std.testing.expectEqual(0, track.active);
    spec.utility("transition-none");
    spec.utility("duration-300");
    spec.finishUtilities();
    try std.testing.expectEqual(0, spec.specified);
}
test "NSH visual transition groups keep independent starts across retargets" {
    var spec = Spec{};
    spec.parse(2, "background-color, opacity");
    spec.parse(1, "20ms");
    spec.parse(0, "0.2s");
    spec.parse(3, "linear");
    var track = Track{};
    var target = Paint{ .opacity = 0, .radius = 9 };
    track.start(spec, .{}, target, 0);
    try std.testing.expectEqual(9, track.sample(10).radius);
    try std.testing.expectEqual(1, track.sample(20).opacity);
    target.has_bg = 1;
    target.bg = .{ 1, 0, 0, 1 };
    track.start(spec, track.sample(70), target, 70);
    const halfway = track.sample(120);
    try std.testing.expectEqual(0.5, halfway.opacity);
    try std.testing.expectEqual(0.15, halfway.bg[3]);
    try std.testing.expectEqual(1, halfway.bg[0]);
    try std.testing.expectEqual(0, track.sample(220).opacity);
    try std.testing.expectEqual(colors, track.active);
    _ = track.sample(290);
    try std.testing.expectEqual(0, track.active);
}
test "NSH timing functions validate springs and preserve bezier overshoot" {
    var spec = Spec{};
    spec.parse(0, "100");
    spec.parse(3, "ease-out");
    try std.testing.expectApproxEqAbs(@as(f64, 0.68464), spec.at(50).value, 0.0001);
    spec.parse(3, "cubic-bezier(0, 2, 1, 2)");
    try std.testing.expect(spec.at(50).value > 1);
    spec.parse(3, "spring(10,-1)");
    try std.testing.expect(spec.mode == .bezier);
    spec.parse(3, "spring(100, 10)");
    try std.testing.expect(!spec.at(100).done and spec.at(300).value > 1 and spec.at(4000).done);
    spec.parse(1, "1e99s");
    try std.testing.expectEqual(0, spec.delay);
}
