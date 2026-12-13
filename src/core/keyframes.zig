// Stock CSS animations. A class stores only its preset. An inline
// declaration patches individual fields, independent of key order.
const std = @import("std");
const transition = @import("transition.zig");
const curve = @import("curve.zig");

pub const Name = enum(u8) { none, spin, ping, pulse, bounce };
pub const infinite = std.math.maxInt(u32);

pub const Spec = extern struct {
    duration: f32 = 1000,
    delay: f32 = 0,
    easing: [4]f32 = .{ 0, 0, 1, 1 },
    iterations: u32 = infinite,
    rate: f32 = 0,
    name: Name = .none,
    fields: u8 = 0,

    pub fn parse(self: *Spec, field: u8, text: []const u8) void {
        const s = std.mem.trim(u8, text, " \t\r\n");
        switch (field) {
            0 => self.name = std.meta.stringToEnum(Name, s) orelse return,
            1 => self.duration = transition.millis(s) orelse return,
            2 => self.delay = transition.millis(s) orelse return,
            3 => self.easing = transition.timing(s) orelse return,
            4 => self.iterations = if (std.mem.eql(u8, s, "infinite")) infinite else std.fmt.parseInt(u32, s, 10) catch return,
            5 => {
                const hz = std.fmt.parseFloat(f32, s) catch return;
                self.rate = if (std.math.isFinite(hz) and hz > 0) hz else 0;
            },
            else => return,
        }
        self.fields |= @as(u8, 1) << @intCast(field);
    }

    pub fn resolve(preset: Name, decl: ?*const Spec) Spec {
        var s = Spec{ .name = preset };
        switch (preset) {
            .pulse => {
                s.duration = 2000;
                s.easing = .{ 0.4, 0, 0.6, 1 };
            },
            .ping => s.easing = .{ 0, 0, 0.2, 1 },
            .bounce => s.easing = .{ 0.8, 0, 1, 1 },
            else => {},
        }
        if (decl) |d| {
            if (d.fields & 1 != 0) s.name = d.name;
            if (d.fields & 2 != 0) s.duration = d.duration;
            if (d.fields & 4 != 0) s.delay = d.delay;
            if (d.fields & 8 != 0) s.easing = d.easing;
            if (d.fields & 16 != 0) s.iterations = d.iterations;
            if (d.fields & 32 != 0) s.rate = d.rate;
        }
        return s;
    }

    pub fn at(self: Spec, elapsed: f64) ?Extra {
        if (self.name == .none or self.duration <= 0 or self.iterations == 0) return null;
        const ms = elapsed - self.delay;
        if (ms < 0) return .{};
        if (self.iterations != infinite and ms >= self.duration * @as(f64, @floatFromInt(self.iterations))) return null;
        const f = @mod(ms, self.duration) / self.duration;
        return switch (self.name) {
            .none => null,
            .spin => .{ .rotate = 360 * ease(self.easing, f) },
            .ping => blk: {
                const q = if (f < 0.75) ease(self.easing, f / 0.75) else 1;
                break :blk .{ .scale = 1 + q, .opacity = 1 - q };
            },
            .pulse => .{ .opacity = 1 - 0.5 * (if (f < 0.5) ease(self.easing, f * 2) else 1 - ease(self.easing, f * 2 - 1)) },
            .bounce => .{ .shift = -0.25 * (if (f < 0.5) 1 - ease(.{ 0.8, 0, 1, 1 }, f * 2) else ease(.{ 0, 0, 0.2, 1 }, f * 2 - 1)) },
        };
    }
};

fn ease(points: [4]f32, t: f64) f32 {
    if (points[0] == points[1] and points[2] == points[3]) return @floatCast(t);
    const easing = curve.Easing{ .kind = .bezier, .points = .{ points[0], points[1], points[2], points[3] } };
    return @floatCast(easing.at(t));
}

pub const Extra = extern struct { opacity: f32 = 1, scale: f32 = 1, rotate: f32 = 0, shift: f32 = 0 };
pub const Run = struct { spec: Spec, start: u64 };

test "inline fields patch Tailwind, delay and finite completion leave the underlying view intact" {
    var raw = Spec{};
    raw.parse(2, "0.2s");
    raw.parse(4, "2");
    raw.parse(5, "24");
    const pulse = Spec.resolve(.pulse, &raw);
    try std.testing.expectEqual(24, pulse.rate);
    try std.testing.expectEqual(2000, pulse.duration);
    try std.testing.expectEqual(1, pulse.at(100).?.opacity);
    try std.testing.expectEqual(0.5, pulse.at(1200).?.opacity);
    try std.testing.expectEqual(0.5, pulse.at(3200).?.opacity);
    try std.testing.expect(pulse.at(4200) == null);
    try std.testing.expectEqual(-0.25, Spec.resolve(.bounce, null).at(0).?.shift);
    try std.testing.expectEqual(2, Spec.resolve(.ping, null).at(900).?.scale);
    try std.testing.expectEqual(180, Spec.resolve(.spin, null).at(500).?.rotate);
}
