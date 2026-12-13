//! Mounted gesture rules match PanActivation and GestureValues in nsh-core.
//! A drag consults only the view chain at pointer-down, then the candidates.
const std = @import("std");
pub const Direction = enum(u8) { none, left, right, up, down };
pub const Edge = enum(u8) { none, left, right, top, bottom };
pub const Activation = extern struct {
    active_x: f32 = -1,
    active_y: f32 = -1,
    fail_x: f32 = -1,
    fail_y: f32 = -1,
    direction: Direction = .none,
    edge: Edge = .none,

    pub fn starts(self: Activation, x: f32, y: f32, w: f32, h: f32) bool {
        return switch (self.edge) {
            .none => true,
            .left => x <= 20,
            .right => x >= w - 20,
            .top => y <= 20,
            .bottom => y >= h - 20,
        };
    }
    fn past(threshold: f32, offset: f32) bool {
        return threshold >= 0 and @abs(offset) > threshold;
    }
    pub const Decision = enum(u8) { wait, accept, fail };
    pub fn decide(self: Activation, dx: f32, dy: f32) Decision {
        if (past(self.fail_x, dx) or past(self.fail_y, dy)) return .fail;
        const way: Direction = switch (self.edge) {
            .none => self.direction,
            .left => .right,
            .top => .down,
            .right => .left,
            .bottom => .up,
        };
        if (way != .none) {
            const horiz = way == .left or way == .right;
            const along = (if (horiz) dx else dy) * (if (way == .left or way == .up) @as(f32, -1) else 1);
            const across = @abs(if (horiz) dy else dx);
            const active = if (horiz) self.active_x else self.active_y;
            const fail = if (horiz) self.fail_y else self.fail_x;
            const limit = if (active < 0) 10 else active;
            if (along > limit and along >= across) return .accept;
            return if (-along > limit or (fail < 0 and across > limit and across > along)) .fail else .wait;
        }
        const ok = if (self.active_x >= 0 or self.active_y >= 0) past(self.active_x, dx) or past(self.active_y, dy) else dx * dx + dy * dy > 100;
        return if (ok) .accept else .wait;
    }
    // The first crossed threshold wins, even on diagonal coalesced events.
    pub fn move(self: Activation, x: f32, y: f32, dx: f32, dy: f32) Decision {
        const mx = dx - x;
        const my = dy - y;
        const count: u32 = @intFromFloat(std.math.clamp(@ceil(@sqrt(mx * mx + my * my)), 1, 4096));
        for (1..count + 1) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(count));
            const result = self.decide(x + t * mx, y + t * my);
            if (result != .wait) return result;
        }
        return .wait;
    }
};

pub const Event = enum(u8) {
    onPanStart,
    onPanEnd,
    onPinchStart,
    onPinchEnd,
    onRotationStart,
    onRotationEnd,
    onPinch,
    pub fn mask(self: Event) u8 {
        return @as(u8, 1) << @intCast(@backingInt(self));
    }
};
pub const Field = enum(u8) { panActivation, pan, pinch, rotation, listener };
pub const Update = struct { id: u32, field: Field, value: Config };
pub const Config = extern struct {
    activation: Activation = .{},
    x: u32 = 0,
    y: u32 = 0,
    scale: u32 = 0,
    angle: u32 = 0,
    listeners: u8 = 0,
    gated: bool = false,
    pub fn update(self: *Config, change: Update) bool {
        const old = self.*;
        const v = change.value;
        switch (change.field) {
            .panActivation => {
                self.activation = v.activation;
                self.gated = v.gated;
            },
            .pan => {
                self.x = v.x;
                self.y = v.y;
            },
            .pinch => self.scale = v.scale,
            .rotation => self.angle = v.angle,
            .listener => if (v.gated) {
                self.listeners |= v.listeners;
            } else {
                self.listeners &= ~v.listeners;
            },
        }
        return !std.meta.eql(old, self.*);
    }
};

test "pan offsets compete along the segment and edge gates override direction" {
    const horiz = Activation{ .active_x = 10, .fail_y = 10 };
    try std.testing.expectEqual(Activation.Decision.fail, horiz.decide(16, 12));
    try std.testing.expectEqual(Activation.Decision.accept, horiz.move(0, 0, 16, 12));
    try std.testing.expectEqual(Activation.Decision.fail, horiz.move(0, 0, 12, 16));
    const edge = Activation{ .edge = .left, .direction = .up };
    try std.testing.expect(!edge.starts(21, 0, 100, 100));
    try std.testing.expect(edge.starts(20, 50, 100, 100));
    try std.testing.expectEqual(Activation.Decision.fail, edge.decide(-11, 0));
    try std.testing.expectEqual(Activation.Decision.wait, edge.decide(10, 0));
    try std.testing.expectEqual(Activation.Decision.accept, edge.decide(11, 0));
}

// Copy a single sample by value. Only onPinch subscribes to continuous steps.
pub const Sample = extern struct {
    id: u32,
    kind: Event,
    mods: u8 = 0,
    phase: enum(u8) { start, move, end } = .start,
    cancelled: bool = false,
    values: u8 = 0,
    // Pan origin / pinch local coordinates.
    origin: [2]f32 = .{ 0, 0 },
    // Translation / pinch page coordinates.
    delta: [2]f32 = .{ 0, 0 },
    velocity: [2]f32 = .{ 0, 0 },
    value: [2]f64 = .{ 0, 0 },
};
