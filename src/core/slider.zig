//! Numeric model shared by the engine and the main-thread drag preview.
//! Positions are rail fractions measured from the minimum, including for
//! vertical sliders. There are no JS handles or heap allocations here.
const std = @import("std");
const code = @import("keymap.zig").named;

pub const range = 1;
pub const vertical = 2;
pub const logarithmic = 4;
pub const controlled = 8;
pub const Role = enum(u8) { none, fill, start, end };

pub fn precision(x: f64) f64 {
    var p: f64 = 1;
    while (p < 1e10) : (p *= 10) {
        const n = @abs(x) * p;
        if (@abs(n - @round(n)) <= 1e-9 * @max(1, n)) break;
    }
    return p;
}

pub const Spec = extern struct {
    min: f64 = 0,
    max: f64 = 100,
    step: f64 = 1,
    start: f64 = 0,
    end: f64 = 0,
    flags: u32 = 0,

    pub fn normalize(self: *Spec) void {
        if (!std.math.isFinite(self.min)) self.min = 0;
        if (!std.math.isFinite(self.max) or self.max < self.min) self.max = self.min;
        if (!std.math.isFinite(self.step) or self.step < 0) self.step = 0;
        if (self.min <= 0 or self.max <= self.min) self.flags &= ~@as(u32, logarithmic);
        self.start = if (self.flags & range != 0) self.hold(self.start) else self.min;
        self.end = self.hold(self.end);
        if (self.end < self.start) std.mem.swap(f64, &self.end, &self.start);
    }

    fn hold(self: Spec, x: f64) f64 {
        return if (std.math.isNan(x)) self.min else std.math.clamp(x, self.min, self.max);
    }

    pub fn fraction(self: Spec, x: f64) f64 {
        if (self.max <= self.min) return 0;
        const n = self.hold(x);
        return if (self.flags & logarithmic != 0)
            (@log(n) - @log(self.min)) / (@log(self.max) - @log(self.min))
        else
            (n - self.min) / (self.max - self.min);
    }

    fn at(self: Spec, f: f64) f64 {
        if (f <= 0) return self.min;
        if (f >= 1) return self.max;
        return self.snap(if (self.flags & logarithmic != 0)
            @exp(@log(self.min) + f * (@log(self.max) - @log(self.min)))
        else
            self.min + f * (self.max - self.min));
    }

    fn snap(self: Spec, raw: f64) f64 {
        const v = self.hold(raw);
        if (self.step == 0 or v == self.min or v == self.max) return v;
        const lo = self.min + @floor((v - self.min) / self.step) * self.step;
        const hi = @min(self.max, lo + self.step);
        const x = if (v - lo < hi - v) lo else hi;
        const p = @max(precision(self.step), precision(self.min), precision(self.max));
        return self.hold(@round(x * p) / p);
    }

    fn nudge(self: Spec, v: f64, key: u8) f64 {
        const dir: f64 = switch (key) {
            code("home") => return self.min,
            code("end") => return self.max,
            code("pageup"), code("up"), code("right") => 1,
            code("pagedown"), code("down"), code("left") => -1,
            else => return v,
        };
        if (key == code("pageup") or key == code("pagedown")) {
            const page = self.at(self.fraction(v) + dir * 0.1);
            if (page != self.snap(v)) return page;
        }
        if (self.step == 0) return self.hold(v + dir * (self.max - self.min) * 0.01);
        // A short final step ends exactly at max. The first step from
        // an app-supplied off-grid value lands on the grid in that direction.
        const index = (v - self.min) / self.step;
        const next = if (dir < 0) @ceil(index - 1e-9) - 1 else @floor(index + 1e-9) + 1;
        return self.snap(self.min + self.step * next);
    }

    fn set(self: *Spec, low: bool, value: f64) bool {
        const old = if (low) self.start else self.end;
        if (low) self.start = @min(self.end, value) else self.end = @max(self.start, value);
        return old != (if (low) self.start else self.end);
    }
};

pub const Phase = enum(u8) { track, start, end, move, release, key_start, key_end };
pub const Input = extern struct { position: f64 = 0, phase: Phase, key: u8 = 0 };
pub const Result = struct { changed: bool = false, ended: bool = false };

pub const Drag = extern struct {
    offset: f64 = 0,
    active: bool = false,
    low: bool = false,
    undecided: bool = false,
    moved: bool = false,

    pub fn apply(self: *Drag, spec: *Spec, input: Input) Result {
        const pos = input.position;
        if (!std.math.isFinite(pos)) return .{};
        const pair = spec.flags & range != 0;
        switch (input.phase) {
            .key_start, .key_end => {
                const low = input.phase == .key_start and pair;
                const changed = spec.set(low, spec.nudge(if (low) spec.start else spec.end, input.key));
                return .{ .changed = changed, .ended = changed };
            },
            .track => {
                self.* = .{ .active = true, .low = pair and pos < (spec.fraction(spec.start) + spec.fraction(spec.end)) / 2 };
            },
            .start, .end => {
                const low = input.phase == .start and pair;
                self.* = .{ .active = true, .low = low, .undecided = pair and spec.start == spec.end, .offset = spec.fraction(if (low) spec.start else spec.end) - pos };
                return .{};
            },
            .move => if (!self.active) return .{},
            .release => {
                const ended = self.active and self.moved;
                self.* = .{};
                return .{ .ended = ended };
            },
        }
        const value = spec.at(pos + self.offset);
        if (self.undecided and value != spec.start) {
            self.low = value < spec.start;
            self.undecided = false;
        }
        self.moved = true;
        return .{ .changed = spec.set(self.low, value) };
    }
};

test "shifted fractional steps, off-grid maximum, free and logarithmic scales" {
    var s = Spec{ .min = 0.1, .max = 0.75, .step = 0.2 };
    s.normalize();
    try std.testing.expectEqual(0.3, s.snap(0.1 + 0.2));
    try std.testing.expectEqual(0.75, s.snap(0.74));
    try std.testing.expectEqual(0.7, s.nudge(0.75, code("left")));
    try std.testing.expectEqual(0.5, s.nudge(0.51, code("down")));
    s = .{ .min = 1, .max = 1000, .step = 0, .flags = logarithmic };
    s.normalize();
    try std.testing.expectApproxEqAbs(10.0, s.at(1.0 / 3.0), 1e-9);
    try std.testing.expectApproxEqAbs(0.6, s.fraction(s.nudge(s.at(0.5), code("pageup"))), 1e-9);
    s.min = 0;
    s.normalize();
    try std.testing.expectEqual(500.0, s.at(0.5));
}

test "coincident thumbs split with the pointer, keep their grab offset and never cross" {
    var spec = Spec{ .start = 50, .end = 50, .flags = range };
    var drag = Drag{};
    try std.testing.expect(!drag.apply(&spec, .{ .phase = .end, .position = 0.52 }).changed);
    try std.testing.expect(drag.apply(&spec, .{ .phase = .move, .position = 0.42 }).changed);
    try std.testing.expectEqual(40, spec.start);
    _ = drag.apply(&spec, .{ .phase = .move, .position = 0.87 });
    try std.testing.expectEqual(50, spec.start);
    try std.testing.expectEqual(50, spec.end);
    try std.testing.expect(drag.apply(&spec, .{ .phase = .release }).ended);
    try std.testing.expect(!drag.apply(&spec, .{ .phase = .release }).ended);
}

pub const Update = struct { id: u32, spec: Spec };
pub const Event = struct { id: u32, input: Input };
pub const State = struct {
    base: Spec,
    shown: Spec,
    drag: Drag = .{},
    dirty: bool = true,

    pub fn init(raw: Spec) State {
        var spec = raw;
        spec.normalize();
        return .{ .base = spec, .shown = spec };
    }

    pub fn configure(self: *State, raw: Spec) void {
        var spec = raw;
        if (spec.flags & controlled == 0) {
            spec.start = self.base.start;
            spec.end = self.base.end;
            spec.flags = (spec.flags & ~@as(u32, range)) | (self.base.flags & range);
        }
        spec.normalize();
        self.base = spec;
        if (self.drag.active and (self.shown.flags ^ spec.flags) & (range | vertical) == 0) {
            spec.start = self.shown.start;
            spec.end = self.shown.end;
            spec.normalize();
        } else self.drag = .{};
        if (!std.meta.eql(spec, self.shown)) self.dirty = true;
        self.shown = spec;
    }

    pub fn apply(self: *State, input: Input) ?struct { value: Spec, result: Result } {
        const result = self.drag.apply(&self.shown, input);
        const requested = self.shown;
        if (requested.flags & controlled == 0) self.base = requested;
        if (!self.drag.active) self.shown = self.base;
        if (result.changed or result.ended or input.phase == .release) self.dirty = true;
        if (!result.changed and !result.ended) return null;
        return .{ .value = requested, .result = result };
    }
};

test "controlled drags show pending values until release and uncontrolled values persist" {
    var s = State.init(.{ .end = 20, .flags = controlled });
    _ = s.apply(.{ .phase = .track, .position = 0.4 });
    s.configure(.{ .end = 30, .flags = controlled });
    try std.testing.expectEqual(40, s.shown.end);
    const reply = s.apply(.{ .phase = .release }).?;
    try std.testing.expectEqual(40, reply.value.end);
    try std.testing.expectEqual(30, s.shown.end);
    s = State.init(.{ .end = 20 });
    _ = s.apply(.{ .phase = .key_end, .key = code("up") });
    s.configure(.{ .end = 20, .max = 30 });
    try std.testing.expectEqual(21, s.shown.end);
}
