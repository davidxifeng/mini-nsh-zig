//! The display thread owns one track per moving scroll view. Snap intervals
//! are implicit, so a million-row list takes the same space as a single page.
const std = @import("std");
const Easing = @import("curve.zig").Easing;

// The first moving trackpad sample decides who owns the gesture, including
// momentum. An observing listener may change with the hit, a taker cannot.
pub const Latch = extern struct {
    last: f64 = 0,
    target: u32 = 0,
    state: enum(u8) { idle, undecided, gesture, observed, steps } = .idle,
    horizontal: bool = false,

    pub fn route(self: *Latch, input: @import("scroll.zig").Input, began: bool, now: f64, alive: bool, moved: bool, horizontal: bool, taker: u32) u32 {
        if (began) self.* = .{ .state = .undecided };
        switch (input) {
            .idle => self.* = .{},
            .notch, .line => {
                if (!moved) return 0;
                const held = self.state == .steps and now - self.last < 200 and (input == .notch or self.horizontal == horizontal);
                // A latched native scroll also prevents a new child taking over.
                const target = if (held and (self.target == 0 or alive)) self.target else taker;
                self.* = .{ .last = now, .target = target, .state = .steps, .horizontal = horizontal };
                return target;
            },
            .finish => {
                defer self.* = .{};
                if (alive and (self.state == .gesture or self.state == .steps)) return self.target;
            },
            .drag, .release, .coast => {
                if (self.state == .undecided and moved) {
                    self.target = taker;
                    self.state = if (taker == 0) .observed else .gesture;
                    return taker;
                }
                if (self.state == .gesture) {
                    if (alive) return self.target;
                    self.* = .{ .state = .observed };
                }
            },
        }
        return 0;
    }
};

pub const Snap = extern struct {
    interval: f32 = 0,
    rate: f32 = 0,
    alignment: enum(u8) { start, center, end } = .start,
    paging: bool = false,
    single: bool = false,
    smooth: bool = false,

    pub fn target(s: Snap, points: []const f32, offset: f32, velocity: f32, direction: f32, viewport: f32, maximum: f32) f32 {
        const limit = @max(0, maximum);
        const page = s.interval <= 0 and points.len == 0;
        const step = s.single or page;
        const rate = if (s.rate > 0 and s.rate < 1) s.rate else @as(f32, 0.99);
        const projected = if (step or velocity == 0) offset else offset - velocity / @log(rate);
        const speed = if (velocity != 0) velocity else direction;
        const forward = speed > 0.3;
        const backward = speed < -0.3;
        const tolerance: f32 = if (step) 0.5 else -0.5;
        if (s.interval <= 0 and points.len != 0) {
            var nearest: f32 = 0;
            var distance = std.math.inf(f32);
            for (points) |item| {
                const p = std.math.clamp(item, 0, limit);
                if (forward and (if (step) p > projected + 0.5 else p >= projected - 0.5)) return p;
                if (backward and (if (step) p < projected - 0.5 else p <= projected + 0.5)) nearest = p;
                if (!forward and !backward and @abs(p - projected) < distance) {
                    distance = @abs(p - projected);
                    nearest = p;
                }
            }
            return if (forward) limit else nearest;
        }
        if (page and !s.paging) return offset;
        const stride = if (page) @max(1, viewport) else s.interval;
        const shift: f32 = if (page) 0 else switch (s.alignment) {
            .start => 0,
            .center => (viewport - stride) / 2,
            .end => viewport - stride,
        };
        // Check a constant number of neighbours including clipped first and
        // last points. Ties go to the earlier item as in NSH's nearest().
        const query = projected + (if (forward) tolerance else if (backward) -tolerance else 0);
        const base = @max(0, @floor((query + shift) / stride));
        const last = @max(0, @ceil((limit + shift) / stride));
        var best: f32 = if (forward) limit else 0;
        var distance = std.math.inf(f32);
        for ([_]f32{ @max(0, base - 1), base, base + 1 }) |idx| {
            const p = std.math.clamp(@min(last, idx) * stride - shift, 0, limit);
            if (forward and (if (step) p <= query else p < query)) continue;
            if (backward and (if (step) p >= query else p > query)) continue;
            if (@abs(p - query) < distance) {
                distance = @abs(p - query);
                best = p;
            }
        }
        return best;
    }
};

pub const Track = extern struct {
    start: f64 = 0,
    from: f32 = 0,
    to: f32 = 0,
    duration: f32 = 0,
    slope: f32 = 0,
    kind: enum(u8) { still, smooth, snapping } = .still,

    const frame = 1000.0 / 60.0;
    fn at(self: Track, now: f64) f32 {
        if (self.duration <= 0 or now >= self.start + self.duration) return self.to;
        const t = std.math.clamp((now - self.start) / self.duration, 0, 1);
        const curve = Easing{ .kind = .bezier, .points = .{ 0.42, self.slope, 0.58, 1 } };
        const k = if (self.kind == .smooth) curve.at(t) else 1 - (1 - t) * (1 - t) * (1 - t);
        return @floatCast(self.from + (self.to - self.from) * k);
    }

    pub fn sample(self: *Track, now: f64) f32 {
        const value = self.at(now);
        if (now >= self.start + self.duration) self.kind = .still;
        return value;
    }

    pub fn glide(self: *Track, now: f64, pos: f32, to: f32) void {
        const active = self.kind == .smooth and now < self.start + self.duration;
        if (active and to == self.to) return;
        const from = if (active) self.at(now) else pos;
        const delta = to - from;
        const speed = if (active) (self.at(now + 0.5) - self.at(now - 0.5)) else 0;
        var duration: f32 = std.math.clamp(14 - @abs(delta) / 60, 6, 12) * frame;
        if (@abs(delta) < 0.01) duration = 0 else if (speed * delta > 0) {
            duration = @min(duration, 2.5 * delta / speed);
        }
        const slope = if (duration == 0) 0 else std.math.clamp(speed * duration / delta, -1000, 1000) * 0.42;
        self.* = .{ .start = if (active) now else now - frame, .from = from, .to = to, .duration = duration, .slope = slope, .kind = .smooth };
    }

    pub fn snap(self: *Track, now: f64, pos: f32, to: f32, speed: f32) void {
        const delta = to - pos;
        const duration = if (@abs(delta) < 0.5) 0 else if (speed * delta > 0) std.math.clamp(3 * delta / speed, 180, 600) else @as(f32, 300);
        self.* = .{ .start = now, .from = pos, .to = to, .duration = duration, .kind = .snapping };
    }
};

test "snap limits, clipping, alignment, offset order, projection and one step" {
    const eq = std.testing.expectEqual;
    var s = Snap{ .paging = true };
    try eq(300, s.target(&.{}, 40, 2, 0, 300, 1700));
    try eq(0, s.target(&.{}, 140, 0, 0, 300, 1700));
    try eq(1500, s.target(&.{}, 1510, 0, 0, 300, 1700));
    try eq(1700, s.target(&.{}, 1610, 0, 0, 300, 1700));
    try eq(500, s.target(&.{ 0, 500, 900 }, 520, 0, 0, 300, 1700));
    try eq(900, s.target(&.{ 0, 500, 900 }, 520, 2, 0, 300, 1700));
    s.interval = 120;
    s.alignment = .center;
    try eq(150, s.target(&.{}, 170, 0, 0, 300, 1700));
    try eq(510, s.target(&.{}, 200, 2, 0, 300, 1700));
    s.single = true;
    try eq(270, s.target(&.{}, 200, 2, 0, 300, 1700));
    s.alignment = .end;
    try eq(180, s.target(&.{}, 270, -2, 0, 300, 1700));
}

test "new wheel notches retarget continuously and snap is cubic" {
    var track = Track{};
    track.glide(0, 0, 40);
    const first = track.sample(0);
    try std.testing.expect(first > 0 and first < 40);
    const middle = track.sample(50);
    track.glide(50, middle, 80);
    try std.testing.expectEqual(middle, track.sample(50));
    try std.testing.expectEqual(80, track.sample(300));
    track.snap(300, 80, 0, 0);
    try std.testing.expectEqual(10, track.sample(450));
    try std.testing.expectEqual(0, track.sample(600));
    try std.testing.expect(track.kind == .still);
}
