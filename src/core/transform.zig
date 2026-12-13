//! CSS transforms are composed after layout in translate, rotate, scale,
//! transform order. The 16-step cap and angle units follow nsh-core.
//! Animated operands keep a slot in the same list as constant operands.
const std = @import("std");
const eq = std.mem.eql;

pub const Kind = enum(u8) {
    opacity,
    translateX,
    translateY,
    rotate,
    rotateX,
    rotateY,
    scale,
    scaleX,
    scaleY,
    perspective,
    skewX,
    skewY,
    fractionX,
    fractionY,
    pub fn angle(k: Kind) bool {
        return switch (k) {
            .rotate, .rotateX, .rotateY, .skewX, .skewY => true,
            else => false,
        };
    }
    pub fn parse(s: []const u8) ?Kind {
        if (eq(u8, s, "rotateZ")) return .rotate;
        const k = std.meta.stringToEnum(Kind, s) orelse return null;
        return switch (k) {
            .opacity, .fractionX, .fractionY => null,
            else => k,
        };
    }
};
pub const Group = enum(u8) {
    translate,
    rotate,
    scale,
    transform,
    pub fn bit(g: Group) u8 {
        return @as(u8, 1) << @intCast(@backingInt(g));
    }
};
const Step = extern struct {
    value: f32 = 0,
    kind: Kind = .opacity,
    group: Group = .translate,
    animated: bool = false,
    reserved: u8 = 0,
};
pub const Origin = extern struct {
    xyz: [3]f32 = .{ 50, 50, 0 },
    percent: u8 = 3,

    pub fn print(self: Origin, out: *std.Io.Writer) !void {
        for (self.xyz, 0..) |n, i| {
            if (i > 0) try out.writeByte(' ');
            try out.print("{d}", .{n});
            if (self.percent & (@as(u8, 1) << @intCast(i)) != 0) try out.writeByte('%');
        }
    }
    pub fn parse(input: []const u8) ?Origin {
        var it = std.mem.tokenizeAny(u8, input, " ,\t\n");
        const first = it.next() orelse return null;
        const second = it.next() orelse "center";
        const third = it.next() orelse "0";
        if (it.next() != null) return null;
        const flip = eq(u8, first, "top") or eq(u8, first, "bottom") or eq(u8, second, "left") or eq(u8, second, "right");
        var result = Origin{ .percent = 0 };
        for ([3][]const u8{ if (flip) second else first, if (flip) first else second, third }, 0..) |token, i| {
            const value = if (eq(u8, token, "center")) "50%" else if (eq(u8, token, "top") or eq(u8, token, "left")) "0%" else if (eq(u8, token, "bottom") or eq(u8, token, "right")) "100%" else token;
            const pct = std.mem.cutSuffix(u8, value, "%");
            if (pct != null) {
                if (i == 2) return null;
                result.percent |= @as(u8, 1) << @intCast(i);
            }
            result.xyz[i] = number(pct orelse std.mem.cutSuffix(u8, value, "px") orelse value) orelse return null;
        }
        return result;
    }
};

fn number(token: []const u8) ?f32 {
    const n = std.fmt.parseFloat(f32, token) catch return null;
    return if (std.math.isFinite(n)) n else null;
}

pub const Spec = extern struct {
    steps: [16]Step = @splat(.{}),
    origin: Origin = .{},
    len: u8 = 0,
    mask: u8 = 0,
    back: u8 = 0,
    pub const origin_bit: u8 = 16;
    pub fn empty(t: *const Spec) bool {
        return t.len == 0 and t.mask == 0 and t.back == 0;
    }
    pub fn append(t: *Spec, group: Group, kind: Kind, value: f32, animated: bool) void {
        if (t.len == t.steps.len or !std.math.isFinite(value)) return;
        t.steps[t.len] = .{ .kind = kind, .value = value, .group = group, .animated = animated };
        t.len += 1;
        t.mask |= group.bit();
    }
    fn parseValue(t: *Spec, g: Group, k: Kind, v: []const u8, animated: bool) void {
        if (animated) return t.append(g, k, if (k == .scale or k == .scaleX or k == .scaleY) 1 else 0, true);
        if (k == .translateX or k == .translateY) {
            if (std.mem.cutSuffix(u8, v, "%")) |pct| return t.append(g, if (k == .translateX) .fractionX else .fractionY, number(pct) orelse return, false);
        }
        if (k.angle()) {
            for ([_][]const u8{ "deg", "grad", "rad", "turn" }, [_]f32{ 1, 0.9, 180.0 / std.math.pi, 360 }) |unit, mul| {
                if (std.mem.cutSuffix(u8, v, unit)) |s| return t.append(g, k, (number(s) orelse return) * mul, false);
            }
        }
        const scaling = k == .scale or k == .scaleX or k == .scaleY;
        const pct = if (scaling) std.mem.cutSuffix(u8, v, "%") else null;
        const n = number(pct orelse std.mem.cutSuffix(u8, v, "px") orelse v) orelse return;
        t.append(g, k, if (pct != null) n / 100 else n, false);
    }
    fn function(t: *Spec, g: Group, key: []const u8, v: []const u8, animated: bool) void {
        var it = std.mem.tokenizeAny(u8, v, " ,\t\n");
        const a = it.next() orelse if (animated) @as([]const u8, "") else return;
        const b = it.next();
        if (eq(u8, key, "translate") or eq(u8, key, "scale") or eq(u8, key, "skew")) {
            if (eq(u8, key, "scale") and b == null) return t.parseValue(g, .scale, a, animated);
            const x: Kind = if (eq(u8, key, "scale")) .scaleX else if (eq(u8, key, "skew")) .skewX else .translateX;
            t.parseValue(g, x, a, animated);
            if (b) |y| t.parseValue(g, switch (x) {
                .scaleX => .scaleY,
                .skewX => .skewY,
                else => .translateY,
            }, y, animated);
        } else if (eq(u8, key, "rotate") and b != null) {
            const kind: Kind = if (eq(u8, a, "x")) .rotateX else if (eq(u8, a, "y")) .rotateY else if (eq(u8, a, "z")) .rotate else return;
            t.parseValue(g, kind, b.?, false);
        } else t.parseValue(g, Kind.parse(key) orelse return, a, animated);
    }
    pub fn parse(t: *Spec, g: Group, key: []const u8, v: []const u8, animated: bool) void {
        if (eq(u8, key, "transformOrigin")) {
            t.origin = Origin.parse(v) orelse return;
            t.mask |= origin_bit;
        } else if (eq(u8, v, "none")) {
            t.mask |= g.bit();
        } else if (eq(u8, key, "transform")) {
            var rest = v;
            while (t.len < t.steps.len) {
                const name, const args = std.mem.cut(u8, rest, "(") orelse break;
                const values, const next = std.mem.cut(u8, args, ")") orelse break;
                t.function(.transform, std.mem.trim(u8, name, &std.ascii.whitespace), values, false);
                rest = next;
            }
        } else t.function(g, key, v, animated);
    }

    pub fn resolve(t: *Spec, w: f32, h: f32) void {
        for (t.steps[0..t.len]) |*s| switch (s.kind) {
            .fractionX, .fractionY => {
                const x = s.kind == .fractionX;
                s.value = (if (x) w else h) * (s.value / 100);
                s.kind = if (x) .translateX else .translateY;
            },
            else => {},
        };
    }

    pub fn print(t: *const Spec, out: *std.Io.Writer) !void {
        for (t.steps[0..t.len], 0..) |s, i| {
            if (i != 0) try out.writeByte(' ');
            try out.print("{s}({d}{s})", .{ @tagName(s.kind), s.value, if (s.kind.angle()) "deg" else "" });
        }
    }
};

test "CSS transform list preserves order and resolves fractions after layout" {
    var t = Spec{};
    t.parse(.translate, "translate", "5px 50%", false);
    t.parse(.rotate, "rotate", "x 40deg", false);
    t.parse(.scale, "scale", "2,3", false);
    t.parse(.transform, "transform", "translateX(4px) rotate(.25turn) skew(2deg,-3deg)", false);
    t.parse(.transform, "transformOrigin", "bottom right", false);
    t.resolve(100, 40);
    var buf: [256]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);
    try t.print(&out);
    try std.testing.expectEqualStrings("translateX(5) translateY(20) rotateX(40deg) scaleX(2) scaleY(3) translateX(4) rotate(90deg) skewX(2deg) skewY(-3deg)", out.buffered());
    try std.testing.expectEqual(@as(f32, 100), t.origin.xyz[1]);
    for (0..20) |_| t.parse(.transform, "rotateZ", "45deg", false);
    try std.testing.expectEqual(16, t.len);
}

// Utilities replace each CSS property independently. Unlike a transform
// list there is at most one value for each axis in a class declaration.
pub const Classes = struct {
    translation: [2]f32 = .{ 0, 0 },
    fraction: [2]bool = .{ false, false },
    scale: [2]f32 = .{ 1, 1 },
    rotate: f32 = 0,
    functions: [5]f32 = @splat(0),
    perspective: f32 = 0,
    origin: ?Origin = null,
    back: u8 = 0,
    used: bool = false,

    pub fn compose(c: *const Classes, decl: ?*const Spec) Spec {
        if (!c.used) return if (decl) |d| d.* else .{};
        var t = Spec{};
        if (c.origin) |origin| {
            t.origin = origin;
            t.mask |= Spec.origin_bit;
        }
        t.back = c.back;
        if (decl) |d| {
            if (d.mask & Spec.origin_bit != 0) {
                t.origin = d.origin;
                t.mask |= Spec.origin_bit;
            }
            if (d.back != 0) t.back = d.back;
        }
        for ([_]Group{ .translate, .rotate, .scale, .transform }) |group| {
            if (decl) |d| if (d.mask & group.bit() != 0) {
                for (d.steps[0..d.len]) |s| if (s.group == group) {
                    t.append(group, s.kind, s.value, s.animated);
                };
                continue;
            };
            switch (group) {
                .translate => {
                    const x, const y = c.translation;
                    if (x != 0) t.append(group, if (c.fraction[0]) .fractionX else .translateX, x, false);
                    if (y != 0) t.append(group, if (c.fraction[1]) .fractionY else .translateY, y, false);
                },
                .rotate => if (c.rotate != 0) {
                    t.append(group, .rotate, c.rotate, false);
                },
                .scale => {
                    const x, const y = c.scale;
                    if (x == y) {
                        if (x != 1) t.append(group, .scale, x, false);
                    } else {
                        if (x != 1) t.append(group, .scaleX, x, false);
                        if (y != 1) t.append(group, .scaleY, y, false);
                    }
                },
                .transform => for (c.functions, [_]Kind{ .rotateX, .rotateY, .rotate, .skewX, .skewY }) |value, kind| {
                    if (value != 0) t.append(group, kind, value, false);
                },
            }
        }
        return t;
    }
};

pub fn addPerspective(t: *Spec, distance: f32, parent: anytype, frame: anytype) void {
    if (distance <= 0) return;
    for (t.steps[0..t.len]) |s| {
        if (s.kind == .rotateX or s.kind == .rotateY) break;
    } else return;
    const o = if (t.mask & Spec.origin_bit != 0) t.origin else Origin{};
    const x = o.xyz[0] * (if (o.percent & 1 != 0) frame.w / 100 else 1);
    const y = o.xyz[1] * (if (o.percent & 2 != 0) frame.h / 100 else 1);
    const dx = frame.x + x - parent.w / 2;
    const dy = frame.y + y - parent.h / 2;
    const n = @min(t.len, 11);
    std.mem.copyBackwards(Step, t.steps[5..][0..n], t.steps[0..n]);
    t.len = 0;
    t.append(.transform, .translateX, -dx, false);
    t.append(.transform, .translateY, -dy, false);
    t.append(.transform, .perspective, distance, false);
    t.append(.transform, .translateX, dx, false);
    t.append(.transform, .translateY, dy, false);
    t.len += n;
}
