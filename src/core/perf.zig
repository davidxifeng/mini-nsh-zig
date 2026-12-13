//! Commands travel with the mount batch. Readings travel back via
//! the surface's event queue, so only the engine touches the signals.
const std = @import("std");
const Signal = @import("reactive.zig").Signal;

pub const Mode = enum(u8) { expanded = 1, collapsed, hidden };
pub const Request = struct {
    enabled: ?bool = null,
    mode: ?Mode = null,

    pub fn pending(self: Request) bool {
        return self.enabled != null or self.mode != null;
    }
};

pub const Reading = extern struct {
    memory: u64 = 0,
    fps: f64 = 0,
    refresh: f64 = 0,
    dropped: f64 = 0,
    revision: u32 = 0,
    valid: bool = false,
};

pub const State = struct {
    enabled: bool = false,
    reading: Reading = .{},
};

pub const Cost = struct {
    script: u64 = 0,
    core: u64 = 0,
    submitted: u64 = 0,
};

pub const Monitor = struct {
    current: State = .{},
    enabled: ?Signal(bool) = null,
    stats: ?Signal(Reading) = null,
    request: Request = .{},
    started: u64 = 0,

    pub fn update(self: *Monitor, state: State) void {
        const next_revision = self.current.reading.revision +% 1;
        self.current = state;
        self.current.reading.revision = next_revision;
        if (self.enabled) |sig| sig.set(state.enabled);
        if (self.stats) |sig| sig.set(self.current.reading);
    }

    pub fn begin(self: *Monitor) void {
        if (self.current.enabled) self.started = @import("trace.zig").now();
    }
};

pub fn launch(flag: bool, value: ?[]const u8) ?Mode {
    const s = value orelse "";
    if (!flag and (s.len == 0 or std.mem.eql(u8, s, "0") or std.mem.eql(u8, s, "false"))) return null;
    return std.meta.stringToEnum(Mode, s) orelse .expanded;
}

test "NSH_FPS controls measurement separately from visibility" {
    try std.testing.expect(launch(false, null) == null);
    try std.testing.expect(launch(false, "false") == null);
    try std.testing.expectEqual(Mode.expanded, launch(true, "0").?);
    try std.testing.expectEqual(Mode.expanded, launch(false, "1").?);
    try std.testing.expectEqual(Mode.hidden, launch(false, "hidden").?);
    try std.testing.expectEqual(Mode.collapsed, launch(true, "collapsed").?);
}

// UI-thread only. Keep the same history windows as nsh-engine::perf.
// Costs and timestamps are in milliseconds. Snapshot work happens on
// the reporting timer, never in the hot path of a display callback.
pub const Snapshot = extern struct {
    fps: f64 = 0,
    refresh: f64 = 0,
    dropped: f64 = 0,
    mean: f64 = 0,
    p95: f64 = 0,
    script: f64 = 0,
    core: f64 = 0,
    hop: f64 = 0,
    items: f64 = 0,
    commits: u32 = 0,
    count: u32 = 0,
    frames: [120]f32 = @splat(0),
};

pub const Sampler = struct {
    const Frame = struct { at: f64, cost: f64 };
    const Commit = struct { at: f64, script: f64, core: f64, hop: f64, items: usize };

    frames: [120]Frame = undefined,
    commits: [1024]Commit = undefined,
    frame_count: u64 = 0,
    commit_count: u64 = 0,
    warm_frames: usize = 4,
    warm_commits: usize = 4,
    refresh: f64 = 0,
    pending: f64 = 0,
    dirty: bool = false,

    pub fn work(self: *Sampler, cost: f64, changed: bool) void {
        self.pending += cost;
        self.dirty = self.dirty or changed;
    }

    pub fn commit(self: *Sampler, at: u64, cost: Cost, items: usize) void {
        if (self.warm_commits > 0) {
            self.warm_commits -= 1;
            return;
        }
        self.commits[self.commit_count % self.commits.len] = .{
            .at = ms(at),
            .script = ms(cost.script),
            .core = ms(cost.core),
            .hop = if (cost.submitted != 0) ms(at -| cost.submitted) else 0,
            .items = items,
        };
        self.commit_count += 1;
    }

    pub fn vsync(self: *Sampler, at: f64, rate: f64) void {
        if (std.math.isFinite(rate) and rate > 0) {
            self.refresh = if (@abs(rate - self.refresh) < self.refresh * 0.1) self.refresh * 0.9 + rate * 0.1 else rate;
        }
        defer self.pending = 0;
        if (!self.dirty) return;
        self.dirty = false;
        if (self.warm_frames > 0) {
            self.warm_frames -= 1;
            return;
        }
        self.frames[self.frame_count % self.frames.len] = .{ .at = at, .cost = self.pending };
        self.frame_count += 1;
    }

    pub fn snapshot(self: *const Sampler, at: f64, out: *Snapshot) void {
        out.* = .{ .refresh = self.refresh };
        const period = 1000 / (if (self.refresh > 0) self.refresh else 60);
        const total: usize = @min(self.frame_count, self.frames.len);
        var costs: [120]f32 = undefined;
        var first: f64 = 0;
        var last: f64 = 0;
        var recent: usize = 0;
        for (0..total) |i| {
            const frame = self.frames[(self.frame_count - total + i) % self.frames.len];
            out.frames[i] = @floatCast(frame.cost);
            costs[i] = out.frames[i];
            out.mean += frame.cost;
            if (frame.cost > period) out.dropped += 1;
            if (at - frame.at <= 1000) {
                if (recent == 0) first = frame.at;
                last = frame.at;
                recent += 1;
            }
        }
        if (last > first and recent >= 2) {
            const end = if (at - last > period * 2) at else last;
            out.fps = @as(f64, @floatFromInt(recent - 1)) / (end - first) * 1000;
        }
        if (total != 0) {
            const n: f64 = @floatFromInt(total);
            out.mean /= n;
            out.dropped /= n;
            out.count = @intCast(total);
            std.mem.sort(f32, costs[0..total], {}, std.sort.asc(f32));
            out.p95 = costs[(total * 95 - 1) / 100];
        }
        var n: f64 = 0;
        for (0..@min(self.commit_count, self.commits.len)) |i| {
            const c = self.commits[(self.commit_count - i - 1) % self.commits.len];
            if (at - c.at > 5000) break;
            if (at - c.at <= 1000) out.commits += 1;
            n += 1;
            out.script += c.script;
            out.core += c.core;
            out.hop += c.hop;
            out.items += @floatFromInt(c.items);
        }
        if (n != 0) {
            out.script /= n;
            out.core /= n;
            out.hop /= n;
            out.items /= n;
        }
    }
};

pub fn ms(ns: u64) f64 {
    return @as(f64, @floatFromInt(ns)) / std.time.ns_per_ms;
}

test "warmup, changed refreshes, independent commit history and idle decay" {
    const t = std.testing;
    const alloc = t.allocator;
    const s = try alloc.create(Sampler);
    defer alloc.destroy(s);
    s.* = .{};
    for (0..130) |i| {
        s.commit(i * 10_000_000, .{ .submitted = i * 10_000_000 -| 500_000, .script = 500_000, .core = 200_000 }, 7);
        s.work(1, true);
        s.work(if (i % 10 == 0) 10 else 2, false);
        s.vsync(@floatFromInt(i * 10), 100);
    }
    s.vsync(1300, 100);
    var snap: Snapshot = undefined;
    s.snapshot(1302, &snap);
    try t.expectEqual(120, snap.count);
    try t.expectEqual(100, snap.fps);
    try t.expectEqual(0.1, snap.dropped);
    try t.expectEqual(11, snap.p95);
    try t.expectEqual(99, snap.commits);
    try t.expectEqual(0.5, snap.hop);
    s.snapshot(1800, &snap);
    try t.expect(snap.fps > 45 and snap.fps < 51);
    s.snapshot(3000, &snap);
    try t.expectEqual(0, snap.fps);
    try t.expectEqual(0, snap.commits);
    try t.expectEqual(7, snap.items);
    s.snapshot(7000, &snap);
    try t.expectEqual(0, snap.items);
}
