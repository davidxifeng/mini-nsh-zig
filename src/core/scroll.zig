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
