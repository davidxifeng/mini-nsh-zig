//! One state byte per scroll container. Trackpads supply real gesture and
//! momentum boundaries. A mouse wheel only supplies notches and an idle gap.
const std = @import("std");
const Phase = @import("ops.zig").ScrollPhase;
pub const Input = enum(u8) { drag, release, coast, finish, notch, idle };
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
            .notch => {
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

pub const Field = enum(u8) { refreshing, indicator, pull_value, scroll_value };
pub const Update = struct {
    id: u32,
    field: Field,
    value: f32,
    binding: u32,
};

pub const Settings = extern struct {
    pull_value: u32 = 0,
    scroll_value: u32 = 0,
    indicator: f32 = 0,
    refreshing: bool = false,

    pub fn set(self: *Settings, update: Update) void {
        switch (update.field) {
            .pull_value => self.pull_value = update.binding,
            .scroll_value => self.scroll_value = update.binding,
            .indicator => self.indicator = if (std.math.isFinite(update.value)) @max(0, update.value) else 0,
            .refreshing => self.refreshing = update.value != 0,
        }
    }

    pub fn threshold(self: Settings) f32 {
        return if (self.indicator > 0) self.indicator else 64;
    }

    pub fn space(self: Settings) f32 {
        return if (self.indicator > 0) self.indicator else 56;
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
