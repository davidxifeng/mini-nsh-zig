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
    fn directionFromEdge(self: Activation) Direction {
        return switch (self.edge) {
            .none => self.direction,
            .left => .right,
            .top => .down,
            .right => .left,
            .bottom => .up,
        };
    }
    pub fn alongWheel(self: Activation, horizontal: bool) bool {
        const way = self.directionFromEdge();
        if (way != .none) return horizontal == (way == .left or way == .right);
        const x = self.active_x >= 0 or self.fail_y >= 0;
        const y = self.active_y >= 0 or self.fail_x >= 0;
        return x == y or horizontal == x;
    }
    pub fn decide(self: Activation, dx: f32, dy: f32) Decision {
        if (past(self.fail_x, dx) or past(self.fail_y, dy)) return .fail;
        const way = self.directionFromEdge();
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

// Same history and cutoff as nsh-core VelocityTracker. Include the release
// sample, which gives zero after holding the pointer still for 100ms.
const Position = struct { time: f64, x: f32, y: f32 };
const Velocity = struct {
    history: [16]Position = undefined,
    count: usize = 0,
    head: u4 = 0,

    fn add(v: *Velocity, at: Position) void {
        v.history[v.head] = at;
        v.head +%= 1;
        v.count = @min(v.count + 1, v.history.len);
    }
    fn read(v: *const Velocity) [2]f32 {
        if (v.count < 2) return .{ 0, 0 };
        const newest = v.history[v.head -% 1];
        var oldest = newest;
        for (1..v.count) |i| {
            const prev = v.history[v.head -% 1 -% @as(u4, @intCast(i))];
            if (newest.time - prev.time > 100) break;
            oldest = prev;
        }
        const dt = newest.time - oldest.time;
        if (dt < 1) return .{ 0, 0 };
        const k: f32 = @floatCast(1000 / dt);
        return .{ (newest.x - oldest.x) * k, (newest.y - oldest.y) * k };
    }
};

pub const Pan = struct {
    const Candidate = struct {
        id: u32,
        config: Config,
        decision: Activation.Decision = .wait,
    };
    candidates: std.ArrayList(Candidate) = .empty,
    active: ?Candidate = null,
    start: Position = undefined,
    last: Position = undefined,
    velocity: Velocity = .{},
    base: [2]f32 = .{ 0, 0 },

    pub fn begin(p: *Pan, time: f64, x: f32, y: f32) void {
        p.candidates.clearRetainingCapacity();
        p.active = null;
        p.start = .{ .time = time, .x = x, .y = y };
        p.last = p.start;
        p.velocity.count = 0;
        p.velocity.add(p.start);
    }
    pub fn add(p: *Pan, alloc: std.mem.Allocator, id: u32, cfg: Config, w: f32, h: f32) !void {
        if (!cfg.activation.starts(p.start.x, p.start.y, w, h)) return;
        try p.candidates.append(alloc, .{ .id = id, .config = cfg });
    }
    // Candidates are in hit order. A pending activation holds back its
    // ancestors. A plain one-axis binding lets perpendicular drags through.
    pub fn step(p: *Pan, time: f64, x: f32, y: f32, ended: bool) bool {
        if (p.last.x == x and p.last.y == y and !ended) return false;
        const prev = p.last;
        p.last = .{ .time = time, .x = x, .y = y };
        p.velocity.add(p.last);
        if (p.active != null or ended) return false;
        const dx = x - p.start.x;
        const dy = y - p.start.y;
        const slop = dx * dx + dy * dy <= 36;
        for (p.candidates.items) |*c| {
            const g = c.config;
            if (g.gated) {
                if (c.decision == .wait) c.decision = g.activation.move(prev.x - p.start.x, prev.y - p.start.y, dx, dy);
                switch (c.decision) {
                    .wait => return false,
                    .fail => continue,
                    .accept => {},
                }
            } else if ((g.x != 0 or g.y != 0) and (if (@abs(dx) > @abs(dy)) g.x == 0 else g.y == 0)) continue;
            if (slop) return false;
            p.active = c.*;
            p.candidates.clearRetainingCapacity();
            return true;
        }
        if (!slop) p.candidates.clearRetainingCapacity();
        return false;
    }
    pub fn sample(p: *const Pan, end: bool, cancelled: bool) Sample {
        const c = p.active.?;
        const dx = if (end) p.last.x - p.start.x else 0;
        const dy = if (end) p.last.y - p.start.y else 0;
        return .{ .id = c.id, .kind = if (end) .onPanEnd else .onPanStart, .origin = .{ p.start.x, p.start.y }, .delta = .{ dx, dy }, .velocity = p.velocity.read(), .cancelled = cancelled, .values = @as(u8, @intFromBool(c.config.x != 0)) | (@as(u8, @intFromBool(c.config.y != 0)) << 1), .value = .{ p.base[0] + dx, p.base[1] + dy } };
    }
};

test "native pan delays the ancestor until rejection, latches axes and stops after a pause" {
    var p = Pan{};
    const alloc = std.testing.allocator;
    defer p.candidates.deinit(alloc);
    p.begin(0, 10, 3);
    try p.add(alloc, 1, .{ .x = 3, .gated = true, .activation = .{ .direction = .right } }, 100, 100);
    try p.add(alloc, 2, .{ .y = 7 }, 100, 100);
    try std.testing.expect(!p.step(10, 10, 11, false));
    try std.testing.expect(p.step(20, 10, 23, false));
    p.base = .{ 0, 10 };
    var s = p.sample(false, false);
    try std.testing.expect(s.id == 2 and s.velocity[1] == 1000 and s.value[1] == 10 and s.delta[1] == 0);
    for (1..33) |i| _ = p.step(@floatFromInt(i + 20), @floatFromInt(i), 23, false);
    try std.testing.expectApproxEqAbs(@as(f32, 1000), p.sample(true, false).velocity[0], 0.001);
    _ = p.step(200, 32, 23, true);
    s = p.sample(true, true);
    try std.testing.expect(s.cancelled and s.velocity[0] == 0 and s.value[1] == 30 and s.values == 2);
}
