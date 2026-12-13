// Shared viewport math for the engine and the AppKit gesture fast path.
// Offsets and the viewport use screen points. Children stay unscaled in Taffy.
const std = @import("std");

pub const Point = struct { x: f32, y: f32 };
pub const Target = struct { scale: f32, x: ?f32 = null, y: ?f32 = null };
pub const Command = struct {
    id: u32,
    field: enum { minimum, maximum, scale, to, pinch, bounce, center },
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
    pad_x: f32 = 0,
    pad_y: f32 = 0,
    inset: @import("scroll.zig").Insets = .{},
    pinch: bool = true,
    bounce: bool = true,
    center: bool = false,

    pub fn clamp(s: *View, b: Box) void {
        const centered = s.center and s.max > s.min;
        s.pad_x = if (centered) @max(0, (b.w - s.inset.left - s.inset.right - b.cw * s.scale) * 0.5) else 0;
        s.pad_y = if (centered) @max(0, (b.h - s.inset.top - s.inset.bottom - b.ch * s.scale) * 0.5) else 0;
        s.x = std.math.clamp(s.x, -s.inset.left, @max(-s.inset.left, b.cw * s.scale - b.w + s.inset.right));
        s.y = std.math.clamp(s.y, -s.inset.top, s.inset.end(b.ch * s.scale, b.h));
    }
    pub fn limit(s: View, k: f32) f32 {
        return if (s.max > s.min) std.math.clamp(k, s.min, s.max) else 1;
    }
    pub fn content(s: View, at: Point) Point {
        return .{ .x = (at.x + s.x - s.pad_x) / s.scale, .y = (at.y + s.y - s.pad_y) / s.scale };
    }
    pub fn focus(s: *View, b: Box, k: f32, c: Point, at: Point) void {
        s.place(b, s.limit(k), c, at);
    }
    fn place(s: *View, b: Box, k: f32, c: Point, at: Point) void {
        s.scale = k;
        s.x = c.x * s.scale - at.x;
        s.y = c.y * s.scale - at.y;
        s.clamp(b);
    }
    // Trackpad pinches can stretch past a limit. A wheel step or an
    // imperative command always clamps, even on a bouncing view.
    pub fn magnify(s: *View, b: Box, raw: f32, at: Point, rubber: bool) void {
        if (!s.pinch or s.max <= s.min or raw <= 0 or !std.math.isFinite(raw)) return;
        const bound = s.limit(raw);
        const k = if (rubber and s.bounce and raw != bound) bound * std.math.pow(f32, raw / bound, 0.3) else bound;
        if (k != s.scale and std.math.isFinite(k) and k > 0) s.place(b, k, s.content(at), at);
    }

    pub fn recover(s: *View, b: Box, from: f32, at: Point, elapsed: f32) void {
        const target = s.limit(from);
        const left = 1 - std.math.clamp(elapsed / 300, 0, 1);
        s.place(b, target + (from - target) * left * left * left, s.content(at), at);
    }

    pub fn gesture(s: *View, b: Box, factor: f32, at: Point) void {
        if (factor == 0) {
            s.x += at.x;
            s.y += at.y;
            s.clamp(b);
        } else s.magnify(b, s.scale * factor, at, false);
    }
};

pub const Controller = struct {
    view: View = .{},
    requested: f32 = 1,
    pending: ?Target = null,
    pending_x: ?f32 = null,
    dirty: bool = true,
    initialized: bool = false,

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
            .pinch => self.view.pinch = cmd.target.scale != 0,
            .bounce => self.view.bounce = cmd.target.scale != 0,
            .center => self.view.center = cmd.target.scale != 0,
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
