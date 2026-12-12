// One timeline per surface. Commands are decoded once on the script thread.
// Playback reads only native state. The test runner supplies a virtual clock.
const std = @import("std");
const curve = @import("curve.zig");
const Allocator = std.mem.Allocator;
const State = curve.State;
const Value = struct {
    state: State,
    offset: f64 = 0,
    saved: State = .{ .value = 0 },
    snapshot: u32 = 0,
    fn read(self: Value) f64 {
        return self.state.value + self.offset;
    }
};

const Key = struct { offset: f64, value: f64, easing: ?curve.Easing = null };
const Plan = struct {
    kind: enum { drive, delay, sequence, parallel, loop, keys },
    node: u32 = 0,
    driver: curve.Driver = .{},
    delay: f64 = 0,
    children: []Plan = &.{},
    keys: []const Key = &.{},
    iterations: i32 = 1,
    reset: bool = true,
    direction: enum { normal, reverse, alternate, alternateReverse } = .normal,

    // Private cursors. Never retain a pointer into the value map between ticks.
    origin: ?State = null,
    elapsed: f64 = 0,
    cursor: usize = 0,
    finished: bool = false,

    fn contains(self: *const Plan, id: u32) bool {
        if (self.node == id) return true;
        for (self.children) |*child| if (child.contains(id)) return true;
        return false;
    }

    fn rewind(self: *Plan, runtime: *Timeline, restore: bool) void {
        if (restore) if (self.origin) |origin| {
            if (runtime.values.getPtr(self.node)) |v| v.state = origin;
        };
        var i = self.children.len;
        while (i > 0) {
            i -= 1;
            self.children[i].rewind(runtime, restore);
        }
        self.origin = null;
        self.elapsed = 0;
        self.finished = false;
        self.cursor = 0;
    }

    fn sampleKeys(self: *const Plan, ms: f64) State {
        if (self.keys.len == 0) return .{ .value = 0, .done = true };
        const duration = self.driver.duration;
        const done = duration <= 0 or (self.iterations >= 0 and ms >= duration * @as(f64, @floatFromInt(self.iterations)));
        const cycle = if (done) @as(f64, @floatFromInt(@max(0, self.iterations - 1))) else @floor(ms / duration);
        const backward = self.direction == .reverse or self.direction == .alternateReverse;
        const alternate = self.direction == .alternate or self.direction == .alternateReverse;
        var p = if (done) @as(f64, 1) else ms / duration - cycle;
        if (backward != (alternate and @mod(cycle, 2) == 1)) p = 1 - p;
        var a = self.keys[0];
        for (self.keys[1..]) |b| {
            if (b.offset > a.offset and p <= b.offset) {
                const f = (a.easing orelse self.driver.easing).at(std.math.clamp((p - a.offset) / (b.offset - a.offset), 0, 1));
                return .{ .value = a.value + f * (b.value - a.value), .done = done };
            }
            a = b;
        }
        return .{ .value = a.value, .done = done };
    }

    // Return unused time to the parent. Late frames can cross several
    // sequence or loop boundaries without slowing down the animation.
    fn advance(self: *Plan, runtime: *Timeline, delta: f64) ?f64 {
        if (self.finished) return delta;
        const before = self.elapsed;
        self.elapsed += delta;
        if (self.elapsed < self.delay) return null;
        const ms = self.elapsed - self.delay;
        var left = @min(ms, delta);
        switch (self.kind) {
            .delay => {},
            .drive, .keys => {
                const v = runtime.values.getPtr(self.node) orelse return left;
                if (self.origin == null) self.origin = v.state;
                const state = if (self.kind == .keys) self.sampleKeys(ms) else self.driver.at(self.origin.?, ms);
                v.state = state;
                if (!state.done) return null;
                v.state.velocity = 0;
                const span = if (self.kind == .keys) self.driver.duration * @as(f64, @floatFromInt(@max(0, self.iterations))) else if (self.driver.kind == .timing) self.driver.duration else ms;
                left = @max(0, ms - span);
            },
            .sequence => {
                while (self.cursor < self.children.len) : (self.cursor += 1) {
                    left = self.children[self.cursor].advance(runtime, left) orelse return null;
                }
            },
            .parallel => {
                var pending = false;
                const dt = left;
                for (self.children) |*child| {
                    if (child.advance(runtime, dt)) |unused| left = @min(left, unused) else pending = true;
                }
                if (pending) return null;
            },
            .loop => if (self.children.len != 0 and self.iterations != 0) {
                const child = &self.children[0];
                for (0..1024) |_| {
                    const rest = child.advance(runtime, left) orelse return null;
                    self.cursor += 1;
                    if (self.iterations > 0 and self.cursor >= self.iterations) {
                        left = rest;
                        break;
                    }
                    child.rewind(runtime, self.reset);
                    if (rest >= left and before == 0 and child.kind == .delay and child.delay == 0) break;
                    if (rest >= left) return null;
                    left = rest;
                } else return null;
            },
        }
        self.finished = true;
        return left;
    }
};

pub const Reply = struct { token: u32, value: f64, finished: bool };
pub const Command = struct {
    op: enum { create, set, offset, extract, flatten, drop, start, stop, cancel, read, restore },
    node: u32 = 0,
    value: f64 = 0,
    token: u32 = 0,
    plan: ?Plan = null,
};

pub const Packet = struct {
    data: ?std.json.Parsed(Command),

    pub fn parse(alloc: Allocator, json: []const u8) !Packet {
        return .{ .data = try std.json.parseFromSlice(Command, alloc, json, .{ .allocate = .alloc_always }) };
    }
    pub fn deinit(self: Packet) void {
        if (self.data) |d| d.deinit();
    }
};

pub const Timeline = struct {
    values: std.AutoHashMapUnmanaged(u32, Value) = .empty,
    running: std.ArrayList(std.json.Parsed(Command)) = .empty,
    replies: std.ArrayList(Reply) = .empty,
    last: ?u64 = null,

    pub fn deinit(self: *Timeline, alloc: Allocator) void {
        for (self.running.items) |entry| entry.deinit();
        self.running.deinit(alloc);
        self.replies.deinit(alloc);
        self.values.deinit(alloc);
        self.* = .{};
    }

    pub fn active(self: *const Timeline) bool {
        return self.running.items.len != 0;
    }

    fn finish(self: *Timeline, i: usize, finished: bool) void {
        const old = self.running.orderedRemove(i);
        self.replies.appendAssumeCapacity(.{ .token = old.value.token, .value = 0, .finished = finished });
        old.deinit();
    }

    fn interrupt(self: *Timeline, node: u32) void {
        for (self.running.items, 0..) |*entry, i| {
            if (entry.value.plan.?.contains(node)) return self.finish(i, false);
        }
    }

    fn replace(self: *Timeline, plan: *const Plan, token: u32) void {
        if (plan.node != 0) {
            self.interrupt(plan.node);
            if (self.values.getPtr(plan.node)) |v| {
                v.saved = v.state;
                v.snapshot = token;
            }
        }
        for (plan.children) |*child| self.replace(child, token);
    }

    pub fn tick(self: *Timeline, now: u64) void {
        const dt = @as(f64, @floatFromInt(now -| (self.last orelse now))) / std.time.ns_per_ms;
        self.last = now;
        var i: usize = 0;
        while (i < self.running.items.len) {
            if (self.running.items[i].value.plan.?.advance(self, dt) != null) self.finish(i, true) else i += 1;
        }
    }

    pub fn apply(self: *Timeline, alloc: Allocator, packets: []Packet, now: u64) !void {
        // Reserve for every possible completion before touching the graph.
        try self.replies.ensureUnusedCapacity(alloc, self.running.items.len + packets.len);
        self.tick(now);
        for (packets) |*packet| {
            const cmd = &packet.data.?.value;
            switch (cmd.op) {
                .start => {
                    const plan = if (cmd.plan) |*p| p else return error.InvalidAnimation;
                    self.replace(plan, cmd.token);
                    if (plan.advance(self, 0) != null) {
                        self.replies.appendAssumeCapacity(.{ .token = cmd.token, .value = 0, .finished = true });
                    } else {
                        try self.running.append(alloc, packet.data.?);
                        packet.data = null;
                    }
                },
                .restore => {
                    var values = self.values.valueIterator();
                    while (values.next()) |v| if (v.snapshot == cmd.token) {
                        v.state = v.saved;
                    };
                },
                .cancel => {
                    for (self.running.items, 0..) |entry, i| if (entry.value.token == cmd.token) {
                        self.finish(i, false);
                        break;
                    };
                },
                .create => try self.values.put(alloc, cmd.node, .{ .state = .{ .value = cmd.value } }),
                .drop => {
                    self.interrupt(cmd.node);
                    _ = self.values.remove(cmd.node);
                },
                else => {
                    if (cmd.op == .set or cmd.op == .stop) self.interrupt(cmd.node);
                    const value = self.values.getPtr(cmd.node);
                    if (value) |v| switch (cmd.op) {
                        .set => v.state = .{ .value = cmd.value },
                        .offset => v.offset = cmd.value,
                        .flatten => {
                            v.state.value += v.offset;
                            v.offset = 0;
                        },
                        .extract => {
                            v.offset += v.state.value;
                            v.state.value = 0;
                        },
                        else => {},
                    };
                    if (cmd.token != 0) self.replies.appendAssumeCapacity(.{ .token = cmd.token, .value = if (value) |v| v.read() else 0, .finished = true });
                },
            }
        }
    }
};

test "native sequence carries excess frame time and interruption preserves the current position" {
    const alloc = std.testing.allocator;
    var t = Timeline{};
    defer t.deinit(alloc);
    var packets = [_]Packet{
        try Packet.parse(alloc, "{\"op\":\"create\",\"node\":1}"),
        try Packet.parse(alloc,
            \\{"op":"start","token":5,"plan":{"kind":"sequence","children":[{"kind":"delay","delay":30},{"kind":"drive","node":1,"driver":{"duration":100,"to":10,"easing":{"kind":"linear"}}}]}}
        ),
        try Packet.parse(alloc, "{\"op\":\"read\",\"token\":6,\"node\":1}"),
        try Packet.parse(alloc, "{\"op\":\"stop\",\"token\":7,\"node\":1}"),
    };
    defer for (&packets) |p| p.deinit();
    try t.apply(alloc, packets[0..2], 0);
    try t.apply(alloc, packets[2..], 80 * std.time.ns_per_ms);
    try std.testing.expectEqual(3, t.replies.items.len);
    try std.testing.expectEqual(5, t.replies.items[0].value);
    try std.testing.expect(!t.replies.items[1].finished);
    try std.testing.expectEqual(5, t.replies.items[2].value);
    try std.testing.expect(!t.active());
}
