//! One state byte per scroll container. Trackpads supply real gesture and
//! momentum boundaries. A mouse wheel only supplies notches and an idle gap.
const std = @import("std");
const Phase = @import("ops.zig").ScrollPhase;
pub const Alignment = enum(u8) {
    start,
    center,
    end,
    nearest,

    pub fn aligned(self: Alignment, origin: f32, length: f32, viewport: f32, offset: f32) f32 {
        return switch (self) {
            .start => origin,
            .center => origin + (length - viewport) / 2,
            .end => origin + length - viewport,
            .nearest => blk: {
                const before = origin < offset;
                const after = origin + length > offset + viewport;
                // Fully visible, or covering both edges of the viewport.
                if (before == after) break :blk offset;
                break :blk if (before == (length <= viewport)) origin else origin + length - viewport;
            },
        };
    }
};

pub const Reveal = struct {
    id: u32,
    vertical: Alignment = .start,
    horizontal: Alignment = .nearest,
    animated: bool = true,
};

test "nearest reveal preserves a spanning view and moves the closer edge for an oversized target" {
    const align_nearest = Alignment.nearest;
    try std.testing.expectEqual(30, align_nearest.aligned(40, 20, 100, 30));
    try std.testing.expectEqual(30, align_nearest.aligned(10, 180, 100, 30));
    try std.testing.expectEqual(20, align_nearest.aligned(0, 120, 100, 30));
    try std.testing.expectEqual(60, align_nearest.aligned(60, 120, 100, 30));
    try std.testing.expectEqual(60, align_nearest.aligned(140, 20, 100, 30));
    try std.testing.expectEqual(10, align_nearest.aligned(10, 20, 100, 30));
}

pub const Input = enum(u8) { drag, release, coast, finish, notch, idle, line };
pub const Wheel = enum(u8) {
    still,
    dragging,
    released,
    coasting,
    rolling,

    /// Start events precede their first delta. End events follow the last
    /// reported offset. Catching a glide does not produce an intervening rest.
    pub fn transition(self: *Wheel, input: Input) u8 {
        const previous = self.*;
        switch (input) {
            .drag => {
                if (previous == .dragging) return 0;
                self.* = .dragging;
                return Phase.onScrollDragStart.mask() | previous.interrupt();
            },
            .release => {
                if (previous != .dragging) return 0;
                self.* = .released;
                return Phase.onScrollDragEnd.mask();
            },
            .coast => {
                if (previous == .coasting) return 0;
                self.* = .coasting;
                return Phase.onMomentumStart.mask() | previous.interrupt();
            },
            .notch, .line => {
                self.* = .rolling;
                return previous.interrupt();
            },
            .idle, .finish => {
                if (previous == .still or (input == .idle and (previous == .dragging or previous == .coasting))) return 0;
                self.* = .still;
                return previous.interrupt() | Phase.onScrollEnd.mask();
            },
        }
    }
    fn interrupt(self: Wheel) u8 {
        return switch (self) {
            .dragging => Phase.onScrollDragEnd.mask(),
            .coasting => Phase.onMomentumEnd.mask(),
            else => 0,
        };
    }
};

test "wheel idle ends notches, never a held drag, interruption ends momentum before the next drag" {
    var w: Wheel = .still;
    try std.testing.expectEqual(0, w.transition(.notch));
    try std.testing.expectEqual(Phase.onScrollEnd.mask(), w.transition(.idle));
    try std.testing.expectEqual(0, w.transition(.idle));
    try std.testing.expectEqual(Phase.onScrollDragStart.mask(), w.transition(.drag));
    try std.testing.expectEqual(0, w.transition(.idle));
    try std.testing.expectEqual(0, w.transition(.drag));
    try std.testing.expectEqual(Phase.onScrollDragEnd.mask(), w.transition(.release));
    try std.testing.expectEqual(Phase.onMomentumStart.mask(), w.transition(.coast));
    try std.testing.expectEqual(0, w.transition(.coast));
    try std.testing.expectEqual(Phase.onMomentumEnd.mask() | Phase.onScrollDragStart.mask(), w.transition(.drag));
    try std.testing.expectEqual(Phase.onScrollDragEnd.mask() | Phase.onScrollEnd.mask(), w.transition(.finish));
}

const Scheduler = @import("tasks.zig").Scheduler;
const Allocator = std.mem.Allocator;
pub const Field = enum(u8) { refreshing, indicator, pull_value, scroll_value, throttle, scrollable, bounces, wheelLineHeight, keyboardShouldPersistTaps, keyboardDismissMode, contentInset, scrollbarInset, contentOffset, scrollsToTop, pagingEnabled, snapToInterval, snapToAlignment, decelerationRate, disableIntervalMomentum, smoothWheel, snapToOffsets };
pub const Update = struct {
    id: u32,
    field: Field,
    value: f32,
    binding: u32 = 0,
    vector: Insets = .{},
    offsets: []const f32 = &.{},
};

pub const Insets = extern struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    pub fn end(self: Insets, content: f32, viewport: f32) f32 {
        return @max(-self.top, content - viewport + self.bottom);
    }
};

pub const Policy = extern struct {
    inset: Insets = .{},
    bar: Insets = .{},
    snap: @import("wheel.zig").Snap = .{},
    line: f32 = 0,
    taps: enum(u8) { never, always, handled } = .never,
    dismiss: enum(u8) { none, @"on-drag", interactive } = .none,
    disabled: bool = false,
    rigid: bool = false,
    scrolls_to_top: bool = true,

    fn set(self: *Policy, cmd: Update) void {
        switch (cmd.field) {
            .pagingEnabled => self.snap.paging = cmd.value != 0,
            .snapToInterval => self.snap.interval = if (std.math.isFinite(cmd.value)) @max(0, cmd.value) else 0,
            .snapToAlignment => self.snap.alignment = @fromBackingInt(@as(u8, @intFromFloat(cmd.value))),
            .decelerationRate => self.snap.rate = if (std.math.isFinite(cmd.value)) cmd.value else 0,
            .disableIntervalMomentum => self.snap.single = cmd.value != 0,
            .smoothWheel => self.snap.smooth = cmd.value != 0,
            .scrollable => self.disabled = cmd.value == 0,
            .bounces => self.rigid = cmd.value == 0,
            .wheelLineHeight => self.line = if (std.math.isFinite(cmd.value)) @max(0, cmd.value) else 0,
            .keyboardShouldPersistTaps => self.taps = @fromBackingInt(@as(u8, @intFromFloat(cmd.value))),
            .keyboardDismissMode => self.dismiss = @fromBackingInt(@as(u8, @intFromFloat(cmd.value))),
            .scrollsToTop => self.scrolls_to_top = cmd.value != 0,
            .contentInset => self.inset = cmd.vector,
            .scrollbarInset => {
                inline for (@typeInfo(Insets).@"struct".field_names) |field| @field(self.bar, field) = @max(0, @field(cmd.vector, field));
            },
            else => unreachable,
        }
    }
};

pub const Settings = extern struct {
    pull_value: u32 = 0,
    scroll_value: u32 = 0,
    indicator: f32 = 0,
    refreshing: bool = false,

    pub fn threshold(self: Settings) f32 {
        return if (self.indicator > 0) self.indicator else 64;
    }

    pub fn space(self: Settings) f32 {
        return if (self.indicator > 0) self.indicator else 56;
    }
};

/// Allocated only for a configured scroll. Timer state is engine-only and
/// never crosses the mount queue.
pub const Config = struct {
    ui: Settings = .{},
    policy: Policy = .{},
    points: []const f32 = &.{},
    dirty: bool = false,
    initial: bool = false,
    throttle: ?*Throttle = null,

    pub fn set(self: *Config, alloc: Allocator, tasks: *Scheduler, update: Update) !void {
        switch (update.field) {
            .pull_value => self.ui.pull_value = update.binding,
            .scroll_value => self.ui.scroll_value = update.binding,
            .indicator => self.ui.indicator = if (std.math.isFinite(update.value)) @max(0, update.value) else 0,
            .refreshing => self.ui.refreshing = update.value != 0,
            .throttle => {
                const ms = update.value;
                if (!std.math.isFinite(ms) or ms <= 0) {
                    self.cancel(tasks);
                    if (self.throttle) |t| alloc.destroy(t);
                    self.throttle = null;
                    return;
                }
                if (self.throttle == null) {
                    const t = try alloc.create(Throttle);
                    t.* = .{ .id = update.id, .ms = ms };
                    self.throttle = t;
                }
                self.throttle.?.ms = ms;
            },
            .contentOffset => unreachable,
            .snapToOffsets => {
                const points = try alloc.dupe(f32, update.offsets);
                alloc.free(self.points);
                self.points = points;
                self.dirty = true;
            },
            else => {
                self.policy.set(update);
                self.dirty = true;
            },
        }
    }

    pub fn cancel(self: *Config, tasks: *Scheduler) void {
        if (self.throttle) |t| {
            if (t.timer != 0) tasks.cancelInternal(t.timer);
            t.timer = 0;
            t.last = null;
        }
    }
};

/// The first offset is immediate. While the deadline is pending, replace
/// the sample in place. The timer owns no JS references and cannot keep
/// a deleted view alive.
pub const Throttle = struct {
    id: u32,
    ms: f32,
    timer: u32 = 0,
    last: ?u64 = null,
    due: u64 = 0,
    metrics: [7]f32 = undefined,
    ptr: *anyopaque = undefined,
    send: *const fn (*anyopaque, u32, *const [7]f32) void = undefined,
    clock: *Scheduler = undefined,

    pub fn offer(self: *Throttle, alloc: Allocator, tasks: *Scheduler, sample: [7]f32, ptr: *anyopaque, send: *const fn (*anyopaque, u32, *const [7]f32) void) bool {
        const now = tasks.now();
        if (self.last) |last| {
            const ns = @as(f64, self.ms) * std.time.ns_per_ms;
            const due = if (ns >= 0x1p64) null else std.math.add(u64, last, @intFromFloat(ns)) catch null;
            if (self.timer != 0 and self.due != due) {
                tasks.cancelInternal(self.timer);
                self.timer = 0;
            }
            const at = due orelse return false;
            if (at > now) {
                self.metrics = sample;
                if (self.timer == 0) {
                    self.ptr = ptr;
                    self.send = send;
                    self.clock = tasks;
                    self.due = at;
                    self.timer = tasks.scheduleInternalAt(alloc, at, self, deliver) catch return true;
                }
                return false;
            }
        }
        if (self.timer != 0) tasks.cancelInternal(self.timer);
        self.timer = 0;
        self.last = now;
        return true;
    }

    fn deliver(ptr: *anyopaque, _: ?f64) void {
        const self: *Throttle = @ptrCast(@alignCast(ptr));
        self.timer = 0;
        self.last = self.clock.now();
        const sample = self.metrics;
        self.send(self.ptr, self.id, &sample);
    }
};

/// Physical finger distance is accumulated separately from displayed
/// distance. The inverse of this monotone curve is bounded even for a
/// giant delta, without integrating per event or depending on input rate.
pub const Pull = extern struct {
    force: f32 = 0,
    visible: f32 = 0,
    active: bool = false,

    fn travel(stretch: f32, threshold: f32) f32 {
        const p = stretch / threshold;
        return stretch * (2 + 3.6 * p * p * p * p);
    }

    fn distance(force: f32, threshold: f32) f32 {
        if (force <= 0) return 0;
        const full = travel(threshold, threshold);
        if (force >= full) return threshold + (force - full) / 20;
        var lo: f32 = 0;
        var hi = threshold;
        for (0..24) |_| {
            const mid = (lo + hi) * 0.5;
            if (travel(mid, threshold) < force) lo = mid else hi = mid;
        }
        return lo;
    }

    /// Returns any remaining positive scroll once a pull has been unwound.
    pub fn drag(self: *Pull, settings: Settings, y: f32) f32 {
        const next = self.force - y;
        self.force = @max(0, next);
        self.visible = distance(self.force, settings.threshold());
        return @max(0, -next);
    }

    pub fn release(self: *Pull, settings: Settings) bool {
        const refresh = !self.active and self.visible >= settings.threshold();
        self.active = self.active or refresh;
        self.force = 0;
        self.visible = if (self.active) settings.space() else 0;
        return refresh;
    }
};

test "pull uses the NSH soft threshold and reports only the first release" {
    var pull: Pull = .{};
    _ = pull.drag(.{}, -350);
    try std.testing.expect(!pull.release(.{}));
    try std.testing.expectEqual(0, pull.visible);
    _ = pull.drag(.{}, -360);
    try std.testing.expect(pull.release(.{}));
    try std.testing.expectEqual(56, pull.visible);
    try std.testing.expect(!pull.release(.{}));
    pull = .{};
    const settings = Settings{ .indicator = 50 };
    _ = pull.drag(settings, -140);
    try std.testing.expectEqual(10, pull.drag(settings, 150));
    _ = pull.drag(settings, -280);
    try std.testing.expect(pull.release(settings));
    try std.testing.expectEqual(50, pull.visible);
}
