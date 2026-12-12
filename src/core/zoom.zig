// Shared viewport math for the engine and the AppKit gesture fast path.
// Offsets and the viewport use screen points. Children stay unscaled in Taffy.
const std = @import("std");

pub const Point = struct { x: f32, y: f32 };
pub const Target = struct { scale: f32, x: ?f32 = null, y: ?f32 = null };
pub const Command = struct {
    id: u32,
    field: enum { minimum, maximum, scale, to },
    target: Target,
    animated: bool = false,
};
pub const Box = struct {
    w: f32,
    h: f32,
    cw: f32,
    ch: f32,
    pub fn center(b: Box) Point {
        return .{ .x = b.w / 2, .y = b.h / 2 };
    }
};
pub const View = extern struct {
    min: f32 = 1,
    max: f32 = 1,
    scale: f32 = 1,
    x: f32 = 0,
    y: f32 = 0,

    pub fn clamp(s: *View, b: Box) void {
        s.x = std.math.clamp(s.x, 0, @max(0, b.cw * s.scale - b.w));
        s.y = std.math.clamp(s.y, 0, @max(0, b.ch * s.scale - b.h));
    }
    pub fn limit(s: View, k: f32) f32 {
        return if (s.max > s.min) std.math.clamp(k, s.min, s.max) else 1;
    }
    pub fn content(s: View, at: Point) Point {
        return .{ .x = (at.x + s.x) / s.scale, .y = (at.y + s.y) / s.scale };
    }
    pub fn focus(s: *View, b: Box, k: f32, c: Point, at: Point) void {
        s.scale = s.limit(k);
        s.x = c.x * s.scale - at.x;
        s.y = c.y * s.scale - at.y;
        s.clamp(b);
    }
    pub fn gesture(s: *View, b: Box, factor: f32, at: Point) void {
        if (factor == 0) {
            s.x += at.x;
            s.y += at.y;
            s.clamp(b);
        } else {
            const next = s.limit(s.scale * factor);
            if (next != s.scale) s.focus(b, next, s.content(at), at);
        }
    }
};

pub const Controller = struct {
    view: View = .{},
    requested: f32 = 1,
    pending: ?Target = null,
    pending_x: ?f32 = null,
    dirty: bool = true,

    pub fn configure(self: *Controller, cmd: Command) void {
        const value = if (std.math.isFinite(cmd.target.scale) and cmd.target.scale > 0) cmd.target.scale else 1;
        switch (cmd.field) {
            .minimum => self.view.min = value,
            .maximum => self.view.max = value,
            .scale => {
                if (value == self.requested) return;
                self.requested = value;
                self.pending = .{ .scale = value };
            },
            .to => self.pending = cmd.target,
        }
        self.dirty = true;
    }
};

test "zoom anchors stay on content, pan is bounded and unchanged props preserve gestures" {
    const box = Box{ .w = 200, .h = 100, .cw = 200, .ch = 150 };
    var controller = Controller{};
    controller.configure(.{ .id = 3, .field = .maximum, .target = .{ .scale = 4 } });
    const s = &controller.view;
    const at = Point{ .x = 75, .y = 30 };
    s.gesture(box, 2, at);
    try std.testing.expectEqual(at, s.content(at));
    s.gesture(box, 0, .{ .x = 200, .y = 300 });
    try std.testing.expect(s.x == 200 and s.y == 200);
    s.gesture(box, 3, at);
    try std.testing.expectEqual(4, s.scale);
    controller.configure(.{ .id = 3, .field = .scale, .target = .{ .scale = 1 } });
    try std.testing.expect(controller.pending == null);
    s.gesture(box, 0.01, at);
    try std.testing.expect(s.x == 0 and s.scale == 1);
}
