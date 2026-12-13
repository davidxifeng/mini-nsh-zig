// Shared by the native timeline, layout transitions and public samplers.
// Times are in milliseconds. Spring/decay velocities are units per second.
const std = @import("std");
const pi = std.math.pi;
pub const max_samples = 3600;

pub const Easing = struct {
    kind: enum { linear, ease, easeIn, easeOut, easeInOut, bezier, steps, quad, cubic, poly, sin, circle, exp, elastic, back, bounce } = .easeInOut,
    mode: enum { in, out, inOut } = .in,
    param: f64 = 0,
    points: [4]f64 = .{ 0, 0, 1, 1 },
    position: enum { start, end, none, both } = .end,

    pub fn at(e: Easing, p: f64) f64 {
        return switch (e.kind) {
            .linear => p,
            .ease => bezier(.{ 0.25, 0.1, 0.25, 1 }, p),
            .easeIn => bezier(.{ 0.42, 0, 1, 1 }, p),
            .easeOut => bezier(.{ 0, 0, 0.58, 1 }, p),
            .easeInOut => bezier(.{ 0.42, 0, 0.58, 1 }, p),
            .bezier => bezier(e.points, p),
            .steps => blk: {
                const n = @max(@floor(e.param), if (e.position == .none) @as(f64, 2) else 1);
                const offset: f64 = if (e.position == .start or e.position == .both) 1 else 0;
                const count = switch (e.position) {
                    .both => n + 1,
                    .none => n - 1,
                    else => n,
                };
                break :blk std.math.clamp((@floor(n * p) + offset) / count, 0, 1);
            },
            else => switch (e.mode) {
                .in => e.base(p),
                .out => 1 - e.base(1 - p),
                .inOut => if (p < 0.5) e.base(2 * p) / 2 else 1 - e.base(2 - 2 * p) / 2,
            },
        };
    }

    fn base(e: Easing, t: f64) f64 {
        return switch (e.kind) {
            .quad => t * t,
            .cubic => t * t * t,
            .poly => std.math.pow(f64, t, e.param),
            .sin => 1 - @cos(pi * t / 2),
            .circle => 1 - @sqrt(@max(0, 1 - t * t)),
            .exp => @exp2(10 * (t - 1)),
            .elastic => blk: {
                const c = @cos(pi * t / 2);
                break :blk 1 - c * c * c * @cos(e.param * pi * t);
            },
            .back => t * t * ((1 + e.param) * t - e.param),
            .bounce => blk: {
                const x = t * 2.75;
                if (x < 1) return x * x;
                const d = if (x < 2) x - 1.5 else if (x < 2.5) x - 2.25 else x - 2.625;
                const y: f64 = if (x < 2) 0.75 else if (x < 2.5) 0.9375 else 0.984375;
                break :blk d * d + y;
            },
            else => unreachable,
        };
    }

    fn cubic(a: f64, b: f64, t: f64) f64 {
        const s = 1 - t;
        return t * (3 * s * (s * a + t * b) + t * t);
    }

    fn bezier(points: [4]f64, p: f64) f64 {
        if (p <= 0 or p >= 1) return p;
        const x1 = std.math.clamp(points[0], 0, 1);
        const x2 = std.math.clamp(points[2], 0, 1);
        var t = p;
        var lo: f64 = 0;
        var hi: f64 = 1;
        // Keep Newton inside a shrinking bracket for flat endpoint tangents.
        for (0..24) |_| {
            const dx = cubic(x1, x2, t) - p;
            if (@abs(dx) < 1e-8) break;
            if (dx > 0) hi = t else lo = t;
            const s = 1 - t;
            const slope = 3 * (s * s * x1 + 2 * s * t * (x2 - x1) + t * t * (1 - x2));
            const next = if (slope > 1e-8) t - dx / slope else lo;
            t = if (next <= lo or next >= hi) (lo + hi) / 2 else next;
        }
        return cubic(points[1], points[3], t);
    }
};

pub const State = struct { value: f64, velocity: f64 = 0, done: bool = false };

pub const Driver = struct {
    frameRate: f32 = 0,
    kind: enum { timing, spring, decay } = .timing,
    to: f64 = 0,
    duration: f64 = 300,
    easing: Easing = .{},
    stiffness: f64 = 170,
    damping: f64 = 26,
    mass: f64 = 1,
    velocity: ?f64 = null,
    deceleration: f64 = 0.998,
    clamp: ?[2]f64 = null,
    bounce: f64 = 0,

    pub fn at(d: Driver, start: State, ms: f64) State {
        const v = d.velocity orelse start.velocity;
        const end = State{ .value = d.to, .done = true };
        switch (d.kind) {
            .timing => {
                if (ms >= d.duration or d.duration <= 0) return end;
                const t = @max(0, ms / d.duration);
                const value = start.value + (d.to - start.value) * d.easing.at(t);
                return if (std.math.isFinite(value)) .{ .value = value } else end;
            },
            .spring => {
                if (d.mass <= 0 or d.stiffness <= 0) return end;
                const t = ms / 1000;
                const a = @max(d.damping, 0) / (2 * d.mass);
                const w2 = d.stiffness / d.mass;
                const delta = w2 - a * a;
                const x = start.value - d.to;
                const u = v + a * x;
                var y: f64 = undefined;
                var speed: f64 = undefined;
                if (@abs(delta) < 1e-9 * w2) {
                    const e = @exp(-a * t);
                    y = (x + u * t) * e;
                    speed = u * e - a * y;
                } else if (delta > 0) {
                    const w = @sqrt(delta);
                    const c = @cos(w * t);
                    const s = @sin(w * t);
                    const e = @exp(-a * t);
                    y = e * (x * c + u / w * s);
                    speed = e * (u * c - w * x * s) - a * y;
                } else {
                    // Two decaying modes avoid overflow from cosh at high damping.
                    const fast = -a - @sqrt(-delta);
                    const slow = w2 / fast;
                    const b = (v - slow * x) / (fast - slow);
                    const first = (x - b) * @exp(slow * t);
                    const second = b * @exp(fast * t);
                    y = first + second;
                    speed = slow * first + fast * second;
                }
                if (!std.math.isFinite(y + speed) or (@abs(y) < 0.001 and @abs(speed) < 0.001)) return end;
                return .{ .value = d.to + y, .velocity = speed };
            },
            .decay => {
                const rate = 1000 * (1 - std.math.clamp(d.deceleration, 0, 0.999999));
                var pos = start.value;
                var speed = v;
                var time = ms / 1000;
                for (0..64) |_| {
                    const factor = @exp(-rate * time);
                    const next = pos + speed / rate * (1 - factor);
                    if (d.clamp) |bounds| {
                        const edge = if (speed < 0) bounds[0] else bounds[1];
                        if (next < bounds[0] or next > bounds[1]) {
                            if (d.bounce <= 0 or bounds[1] <= bounds[0] or speed == 0) return .{ .value = edge, .done = true };
                            const remain = std.math.clamp(1 - (edge - pos) * rate / speed, 1e-12, 1);
                            time = @max(0, time + @log(remain) / rate);
                            pos = edge;
                            speed *= -remain * @min(1, d.bounce);
                            continue;
                        }
                    }
                    return .{ .value = next, .velocity = speed * factor, .done = @abs(speed * factor) < 0.5 };
                }
                return .{ .value = pos, .done = true };
            },
        }
    }
};

pub fn sample(d: Driver, from: f64, rate: f64, values: []f64) usize {
    for (values, 0..) |*out, i| {
        const frame = d.at(.{ .value = from }, @as(f64, @floatFromInt(i)) * 1000 / std.math.clamp(rate, 1, 1000));
        out.* = frame.value;
        if (frame.done) return i + 1;
    }
    return values.len;
}

test "curves, spring regimes and bounded decay" {
    const expect = std.testing.expect;
    try expect((Easing{ .kind = .quad, .mode = .out }).at(0.5) == 0.75);
    try expect((Easing{ .kind = .steps, .param = 4, .position = .both }).at(0) == 0.2);
    try expect(@abs((Easing{ .kind = .ease }).at(0.5) - 0.802403) < 0.00001);
    var out: [max_samples]f64 = undefined;
    for ([_]f64{ 8, 20, 40, 200 }) |damping| {
        const count = sample(.{ .kind = .spring, .to = 1, .stiffness = 100, .damping = damping }, 0, 60, &out);
        try expect(count > 10 and count < out.len and out[count - 1] == 1);
        for (out[0..count]) |v| try expect(std.math.isFinite(v));
    }
    const decay = Driver{ .kind = .decay, .velocity = 1000, .clamp = .{ 0, 100 } };
    try expect(decay.at(.{ .value = 0 }, 200).value == 100);
    var bounce = decay;
    bounce.bounce = 0.7;
    const s = bounce.at(.{ .value = 0 }, 200);
    try expect(s.value < 100 and s.velocity < 0);
}
