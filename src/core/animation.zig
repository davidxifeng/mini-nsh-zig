// One timeline per surface. Commands are decoded once on the script thread.
// Playback reads only native state. The test runner supplies a virtual clock.
const std = @import("std");
const layout_animation = @import("layout_animation.zig");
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
    stopTogether: bool = true,
    direction: enum { normal, reverse, alternate, alternateReverse } = .normal,

    // Private cursors. Never retain a pointer into the value map between ticks.
    origin: ?State = null,
    elapsed: f64 = 0,
    cursor: usize = 0,
    finished: bool = false,
    failed: bool = false,

    fn contains(self: *const Plan, id: u32) bool {
        if (self.node == id) return true;
        for (self.children) |*child| if (child.contains(id)) return true;
        return false;
    }

    const Interruption = enum { none, draining, cancelled };

    fn cancel(self: *Plan) Interruption {
        self.failed = true;
        self.finished = true;
        return .cancelled;
    }

    // A sequence requests the highest rate of all its steps for its
    // whole lifetime. A delay has no vote. Zero means full refresh.
    fn rate(self: *const Plan) ?f32 {
        switch (self.kind) {
            .delay => return null,
            .drive, .keys => {
                const hz = self.driver.frameRate;
                return if (hz > 0 and std.math.isFinite(hz)) hz else 0;
            },
            else => {
                var highest: ?f32 = null;
                for (self.children) |*child| {
                    const hz = child.rate() orelse continue;
                    if (hz == 0) return 0;
                    highest = @max(highest orelse 0, hz);
                }
                return highest;
            },
        }
    }

    fn finiteWork(self: *const Plan) bool {
        if (self.finished or self.iterations < 0) return false;
        if (self.children.len == 0) return true;
        for (self.children) |*child| if (child.finiteWork()) return true;
        return false;
    }

    fn remaining(self: *const Plan) bool {
        if (self.finished) return false;
        if (self.node != 0) return true;
        for (self.children) |*child| if (child.remaining()) return true;
        return false;
    }

    // An independent parallel branch can finish after a sibling is
    // interrupted. Its parent must wait, then skip subsequent steps.
    fn interrupt(self: *Plan, id: u32) Interruption {
        if (self.finished) return .none;
        switch (self.kind) {
            .drive, .keys => if (self.node == id) return self.cancel(),
            .delay => {},
            .parallel => {
                var touched = false;
                var pending = false;
                for (self.children) |*child| {
                    switch (child.interrupt(id)) {
                        .none => {},
                        .draining => touched = true,
                        .cancelled => {
                            if (self.stopTogether) return self.cancel();
                            touched = true;
                        },
                    }
                    pending = pending or !child.finished;
                }
                if (touched) {
                    self.failed = true;
                    return if (pending) .draining else self.cancel();
                }
            },
            .sequence, .loop => {
                const i = if (self.kind == .sequence) self.cursor else 0;
                if (i >= self.children.len) return .none;
                switch (self.children[i].interrupt(id)) {
                    .cancelled => return self.cancel(),
                    .draining => {
                        self.failed = true;
                        return .draining;
                    },
                    .none => {},
                }
                if (self.failed) return .none;
                if (self.kind == .loop) {
                    if ((self.iterations < 0 or self.cursor + 1 < self.iterations) and self.contains(id)) return self.cancel();
                } else {
                    for (self.children[i + 1 ..]) |*child| if (child.contains(id)) return self.cancel();
                    // A trailing delay still belongs to the just-finished driver.
                    if (!self.remaining() and self.contains(id)) return self.cancel();
                }
            },
        }
        return .none;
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
        self.failed = false;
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
                    if (self.children[self.cursor].failed) {
                        self.failed = true;
                        break;
                    }
                }
            },
            .parallel => {
                var pending = false;
                const dt = left;
                for (self.children) |*child| {
                    if (child.advance(runtime, dt)) |unused| {
                        left = @min(left, unused);
                        if (child.failed) {
                            self.failed = true;
                            if (self.stopTogether) {
                                pending = false;
                                break;
                            }
                        }
                    } else pending = true;
                }
                if (pending) return null;
            },
            .loop => if (self.children.len != 0 and self.iterations != 0) {
                const child = &self.children[0];
                for (0..1024) |_| {
                    const rest = child.advance(runtime, left) orelse return null;
                    if (child.failed) {
                        self.failed = true;
                        break;
                    }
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

// The expression tree is built once per binding. Its leaves look up native
// value IDs, so changes do not wake a JS effect or invalidate flex layout.
pub const Expr = struct {
    const Extrapolate = enum { extend, clamp, identity };
    kind: enum { leaf, add, sub, mul, div, mod, interpolate, diffClamp } = .leaf,
    node: u32 = 0,
    value: f64 = 0,
    inputs: []Expr = &.{},
    range: []const f64 = &.{},
    output: []const f64 = &.{},
    left: Extrapolate = .extend,
    right: Extrapolate = .extend,
    easing: curve.Easing = .{ .kind = .linear },
    snap: bool = false,
    previous: ?f64 = null,

    pub fn read(e: *Expr, t: *const Timeline) f64 {
        if (e.kind == .leaf) {
            if (e.node != 0) if (t.values.get(e.node)) |v| return v.read();
            return e.value;
        }
        if (e.inputs.len == 0) return 0;
        const x = e.inputs[0].read(t);
        if (e.kind == .interpolate) {
            if (e.range.len != e.output.len or e.range.len < 2) return x;
            const last = e.range.len - 1;
            if (x < e.range[0] and e.left != .extend) return if (e.left == .identity) x else e.output[0];
            if (x > e.range[last] and e.right != .extend) return if (e.right == .identity) x else e.output[last];
            var i: usize = 1;
            while (i < last and x > e.range[i]) i += 1;
            const gap = e.range[i] - e.range[i - 1];
            if (gap == 0) return e.output[i];
            const f = e.easing.at((x - e.range[i - 1]) / gap);
            return e.output[i - 1] + (e.output[i] - e.output[i - 1]) * f;
        }
        if (e.inputs.len < 2) return x;
        const y = e.inputs[1].read(t);
        return switch (e.kind) {
            .add => x + y,
            .sub => x - y,
            .mul => x * y,
            .div => if (y == 0) 0 else x / y,
            .mod => if (y == 0) 0 else @mod(x, @abs(y)),
            .diffClamp => blk: {
                if (e.inputs.len < 3) return 0;
                const high = @max(y, e.inputs[2].read(t));
                e.value = std.math.clamp(if (e.previous) |prev| e.value + (x - prev) else x, y, high);
                e.previous = x;
                break :blk e.value;
            },
            else => unreachable,
        };
    }
};

pub const Channel = struct {
    kind: @import("transform.zig").Kind,
    expr: Expr,
};

// Shared with the AppKit layer adapter.
pub const Sample = extern struct { value: f64, kind: u8 };
const Binding = struct {
    packet: std.json.Parsed(Command),
    samples: []Sample,
    dirty: bool = true,

    pub fn refresh(b: *Binding, t: *const Timeline) bool {
        var changed = b.dirty;
        for (b.packet.value.channels, b.samples) |*channel, *out| {
            const raw = channel.expr.read(t);
            const value = if (std.math.isFinite(raw)) raw else 0;
            if (b.dirty or out.value != value) changed = true;
            out.* = .{ .kind = @backingInt(channel.kind), .value = value };
        }
        b.dirty = false;
        return changed;
    }
};

const UniformBinding = struct {
    packet: std.json.Parsed(Command),
    samples: []f32,
    drawing: []const u8,
    dirty: bool = true,

    pub fn refresh(b: *UniformBinding, t: *const Timeline) bool {
        var changed = b.dirty;
        for (b.packet.value.inputs, b.samples) |*input, *out| {
            const raw: f32 = @floatCast(input.read(t));
            const value = if (std.math.isFinite(raw)) raw else 0;
            if (b.dirty or out.* != value) changed = true;
            out.* = value;
        }
        b.dirty = false;
        return changed;
    }
};

pub const Reply = struct { token: u32, value: f64, finished: bool };
pub const Command = struct {
    op: enum { create, set, offset, extract, flatten, drop, start, stop, cancel, read, restore, bind, uniforms, canvas, layout },
    layout: ?layout_animation.Config = null,
    inputs: []Expr = &.{},
    channels: []Channel = &.{},
    node: u32 = 0,
    value: f64 = 0,
    token: u32 = 0,
    plan: ?Plan = null,
};

pub const Packet = struct {
    data: ?std.json.Parsed(Command),
    drawing: []const u8 = &.{},

    // This layout run originates in the engine. Reuse normal packet
    // ownership without encoding or reparsing a JSON animation command.
    pub fn keyboard(alloc: Allocator, duration: f32) !Packet {
        const arena = try alloc.create(std.heap.ArenaAllocator);
        arena.* = .init(alloc);
        return .{ .data = .{ .arena = arena, .value = .{
            .op = .layout,
            .layout = .{ .update = .{ .driver = .{ .to = 1, .duration = duration, .easing = .{ .kind = .easeInOut } } } },
        } } };
    }

    pub fn parse(alloc: Allocator, json: []const u8) !Packet {
        return .{ .data = try std.json.parseFromSlice(Command, alloc, json, .{ .allocate = .alloc_always }) };
    }
    pub fn deinit(self: Packet) void {
        if (self.data) |d| d.deinit();
    }
};

pub const Timeline = struct {
    layouts: layout_animation.Player = .{},
    values: std.AutoHashMapUnmanaged(u32, Value) = .empty,
    canvases: std.array_hash_map.Auto(u32, UniformBinding) = .empty,
    uniforms: std.array_hash_map.Auto(u32, UniformBinding) = .empty,
    bindings: std.AutoHashMapUnmanaged(u32, Binding) = .empty,
    keyframes: std.array_hash_map.Auto(u32, @import("keyframes.zig").Run) = .empty,
    running: std.ArrayList(std.json.Parsed(Command)) = .empty,
    replies: std.ArrayList(Reply) = .empty,
    last: ?u64 = null,
    cached_rate: ?f32 = null,

    pub fn deinit(self: *Timeline, alloc: Allocator) void {
        for (self.running.items) |entry| entry.deinit();
        self.running.deinit(alloc);
        self.keyframes.deinit(alloc);
        var bindings = self.bindings.valueIterator();
        while (bindings.next()) |b| b.packet.deinit();
        self.bindings.deinit(alloc);
        for (self.uniforms.values()) |b| b.packet.deinit();
        self.uniforms.deinit(alloc);
        for (self.canvases.values()) |b| b.packet.deinit();
        self.canvases.deinit(alloc);
        self.replies.deinit(alloc);
        self.layouts.deinit(alloc);
        self.values.deinit(alloc);
        self.* = .{};
    }

    /// Direct UI-thread feeds never call JS or allocate a packet.
    pub fn drive(self: *Timeline, id: u32, value: f32) bool {
        const v = self.values.getPtr(id) orelse return false;
        if (v.state.value == value) return false;
        self.interrupt(id);
        v.state = .{ .value = value };
        return true;
    }

    pub fn valueOf(self: *const Timeline, id: u32) f32 {
        const value = self.values.get(id) orelse return 0;
        const n: f32 = @floatCast(value.read());
        return if (std.math.isFinite(n)) n else 0;
    }

    pub fn hasBindings(self: *const Timeline) bool {
        return self.keyframes.count() != 0 or self.bindings.count() != 0 or self.uniforms.count() != 0 or self.canvases.count() != 0;
    }

    pub fn setKeyframes(self: *Timeline, alloc: Allocator, id: u32, spec: @import("keyframes.zig").Spec, now: u64) !void {
        const slot = try self.keyframes.getOrPut(alloc, id);
        if (slot.found_existing and std.meta.eql(slot.value_ptr.spec, spec)) return;
        slot.value_ptr.* = .{ .spec = spec, .start = now };
        self.cached_rate = null;
    }

    pub fn remove(self: *Timeline, id: u32) void {
        if (self.keyframes.swapRemove(id)) self.cached_rate = null;
        if (self.canvases.fetchSwapRemove(id)) |b| b.value.packet.deinit();
        if (self.uniforms.fetchSwapRemove(id)) |b| b.value.packet.deinit();
        if (self.bindings.fetchRemove(id)) |b| b.value.packet.deinit();
    }

    // Infinite spinners run in the background. Only finite work can
    // postpone a headless assertion of a settled value.
    pub fn pending(self: *const Timeline) bool {
        if (self.layouts.playing) return true;
        for (self.running.items) |entry| if (entry.value.plan.?.finiteWork()) return true;
        return false;
    }

    pub fn sample(self: *Timeline, id: u32, field: []const u8) ?f64 {
        if (std.mem.startsWith(u8, field, "slot.")) {
            const binding = self.canvases.getPtr(id) orelse return null;
            const index = std.fmt.parseInt(usize, field[5..], 10) catch return null;
            const inputs = binding.packet.value.inputs;
            return if (index < inputs.len) inputs[index].read(self) else null;
        }
        const b = self.bindings.getPtr(id) orelse return null;
        const transform = std.mem.startsWith(u8, field, "transform.");
        var index = if (transform) std.fmt.parseInt(usize, field[10..], 10) catch return null else 0;
        for (b.packet.value.channels) |*c| {
            if (transform and c.kind != .opacity) {
                if (index == 0) return c.expr.read(self);
                index -= 1;
            } else if (std.mem.eql(u8, field, @tagName(c.kind))) return c.expr.read(self);
        }
        return null;
    }

    pub fn frameRate(self: *Timeline) f32 {
        if (self.layouts.playing) return 0;
        if (self.cached_rate) |hz| return hz;
        var highest: f32 = 0;
        for (self.running.items) |*entry| {
            const hz = entry.value.plan.?.rate() orelse 0;
            if (hz == 0) {
                highest = 0;
                break;
            }
            highest = @max(highest, hz);
        }
        if (highest != 0 or self.running.items.len == 0) {
            for (self.keyframes.values()) |run| {
                if (run.spec.rate == 0) {
                    highest = 0;
                    break;
                }
                highest = @max(highest, run.spec.rate);
            }
        }
        self.cached_rate = highest;
        return highest;
    }

    pub fn active(self: *const Timeline) bool {
        return self.keyframes.count() != 0 or self.running.items.len != 0 or self.layouts.playing;
    }

    fn finish(self: *Timeline, i: usize, finished: bool) void {
        self.cached_rate = null;
        const old = self.running.orderedRemove(i);
        self.replies.appendAssumeCapacity(.{ .token = old.value.token, .value = 0, .finished = finished });
        old.deinit();
    }

    fn interrupt(self: *Timeline, node: u32) void {
        for (self.running.items, 0..) |*entry, i| {
            if (entry.value.plan.?.interrupt(node) == .cancelled) return self.finish(i, false);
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
        self.layouts.tick(now);
        self.layouts.deliver(&self.replies);
        var i: usize = 0;
        while (i < self.running.items.len) {
            const plan = &self.running.items[i].value.plan.?;
            if (plan.advance(self, dt) != null) self.finish(i, !plan.failed) else i += 1;
        }
    }

    pub fn apply(self: *Timeline, alloc: Allocator, packets: []Packet, now: u64) !void {
        return self.applyMount(alloc, packets, now, &.{}, false);
    }

    pub fn applyMount(self: *Timeline, alloc: Allocator, packets: []Packet, now: u64, items: []const @import("mount.zig").MountItem, reduced: bool) !void {
        // Reserve for every possible completion before touching the graph.
        try self.replies.ensureUnusedCapacity(alloc, self.running.items.len + self.layouts.waiting.items.len + packets.len);
        self.tick(now);
        try self.layouts.mountChanges(alloc, packets, items, now, reduced);
        self.layouts.deliver(&self.replies);
        for (packets) |*packet| {
            const cmd = &packet.data.?.value;
            switch (cmd.op) {
                .layout => {},
                .uniforms, .canvas => {
                    if (cmd.op == .uniforms and cmd.inputs.len == 0) {
                        if (self.uniforms.fetchSwapRemove(cmd.node)) |b| b.value.packet.deinit();
                        continue;
                    }
                    const output = try packet.data.?.arena.allocator().alloc(f32, cmd.inputs.len);
                    const map = if (cmd.op == .canvas) &self.canvases else &self.uniforms;
                    const entry = try map.getOrPut(alloc, cmd.node);
                    if (entry.found_existing) entry.value_ptr.packet.deinit();
                    entry.value_ptr.* = .{ .packet = packet.data.?, .samples = output, .drawing = packet.drawing };
                    packet.data = null;
                },
                .bind => {
                    const output = try packet.data.?.arena.allocator().alloc(Sample, cmd.channels.len);
                    const entry = try self.bindings.getOrPut(alloc, cmd.node);
                    if (entry.found_existing) entry.value_ptr.packet.deinit();
                    entry.value_ptr.* = .{ .packet = packet.data.?, .samples = output };
                    packet.data = null;
                },
                .start => {
                    const plan = if (cmd.plan) |*p| p else return error.InvalidAnimation;
                    self.replace(plan, cmd.token);
                    if (plan.advance(self, 0) != null) {
                        self.replies.appendAssumeCapacity(.{ .token = cmd.token, .value = 0, .finished = true });
                    } else {
                        self.cached_rate = null;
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

test "frame rate follows composites, full-speed interruptions and completion" {
    const alloc = std.testing.allocator;
    var t = Timeline{};
    defer t.deinit(alloc);
    var packets = [_]Packet{
        try Packet.parse(alloc, "{\"op\":\"create\",\"node\":1}"),
        try Packet.parse(alloc, "{\"op\":\"create\",\"node\":2}"),
        try Packet.parse(alloc,
            \\{"op":"start","token":1,"plan":{"kind":"sequence","children":[{"kind":"delay","delay":30},{"kind":"drive","node":1,"driver":{"frameRate":20,"duration":100,"to":1}},{"kind":"drive","node":1,"driver":{"frameRate":30,"duration":100,"to":2}}]}}
        ),
        try Packet.parse(alloc,
            \\{"op":"start","token":2,"plan":{"kind":"drive","node":2,"driver":{"to":2,"duration":100,"frameRate":60}}}
        ),
        try Packet.parse(alloc,
            \\{"op":"start","token":3,"plan":{"kind":"drive","node":2,"driver":{"to":3,"duration":100}}}
        ),
    };
    defer for (&packets) |packet| packet.deinit();
    try t.apply(alloc, packets[0..3], 0);
    try std.testing.expectEqual(30, t.frameRate());
    try t.apply(alloc, packets[3..4], 0);
    try std.testing.expectEqual(60, t.frameRate());
    try t.apply(alloc, packets[4..], 0);
    try std.testing.expectEqual(0, t.frameRate());
    t.tick(100 * std.time.ns_per_ms);
    try std.testing.expectEqual(30, t.frameRate());
    t.tick(230 * std.time.ns_per_ms);
    try std.testing.expect(!t.active());
    try std.testing.expectEqual(0, t.frameRate());
    try std.testing.expectEqual(2, t.valueOf(1));
}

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
