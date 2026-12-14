// AppKit posts value copies. Only the engine resolves node IDs and JS listeners.
pub const Phase = enum(u8) { start, move, end, cancel, context, mouse_enter, mouse_move, mouse_leave, mouse_up, wheel };

// Shared with touch.h.
pub const Event = extern struct {
    timestamp: f64,
    target: u32,
    identifier: u32,
    page_x: f32,
    page_y: f32,
    local_x: f32,
    local_y: f32,
    delta_x: f32 = 0,
    delta_y: f32 = 0,
    lines: bool = false,
    phase: Phase,
    mods: u8,
    pressed_button: u8 = 0,
    button: u8 = 0,
    no_pointer: u8 = 0,
    finger: bool = false,
};

// The mouse supplies a single contact. Keep the last centroid for release,
// mirroring nsh-core's PanGesture. AppKit timestamps are milliseconds.
pub const Gesture = extern struct {
    last_ms: f64 = 0,
    x0: f32 = 0,
    y0: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    vx: f32 = 0,
    vy: f32 = 0,

    pub fn update(g: *Gesture, e: Event) void {
        if (e.phase == .start) {
            g.* = .{ .x0 = e.page_x, .y0 = e.page_y, .x = e.page_x, .y = e.page_y, .last_ms = e.timestamp };
        } else if (e.phase == .move and e.timestamp != g.last_ms) {
            const dt: f32 = @floatCast(@max(1, e.timestamp - g.last_ms) / 1000);
            g.vx = g.vx * 0.3 + (e.page_x - g.x) / dt * 0.7;
            g.vy = g.vy * 0.3 + (e.page_y - g.y) / dt * 0.7;
            g.x = e.page_x;
            g.y = e.page_y;
            g.last_ms = e.timestamp;
        }
    }
};

// Mirrors the extra listener slots following the capture handlers in qjs_touch.inc.
pub const Handler = enum(u8) {
    ask_start = @backingInt(Phase.wheel) + 5,
    ask_move,
    ask_start_capture,
    ask_move_capture,
    grant,
    reject,
    start,
    move,
    end,
    release,
    terminate,
    request,
};

pub const Responder = struct {
    owner: u32 = 0,
    gesture: Gesture = .{},

    fn take(self: *Responder, id: u32, sink: anytype) !void {
        if (self.owner != 0) {
            if (try sink.invoke(self.owner, .request, null) == false) {
                _ = try sink.invoke(id, .reject, null);
                return;
            }
            _ = try sink.invoke(self.owner, .terminate, null);
        }
        self.owner = id;
        _ = try sink.invoke(id, .grant, null);
    }

    fn negotiate(self: *Responder, starting: bool, path: []const u32, sink: anytype) !void {
        // A current responder only competes with its ancestors. The first
        // affirmative response wins, capture first, then bubble.
        var from: usize = 0;
        if (self.owner != 0) {
            while (from < path.len and path[from] != self.owner) from += 1;
            if (from == path.len) return;
            from += 1;
        }
        var i = path.len;
        while (i > from) {
            i -= 1;
            if (try sink.invoke(path[i], if (starting) .ask_start_capture else .ask_move_capture, &self.gesture) == true)
                return self.take(path[i], sink);
        }
        for (path[from..]) |id| {
            if (try sink.invoke(id, if (starting) .ask_start else .ask_move, &self.gesture) == true)
                return self.take(id, sink);
        }
    }

    pub fn dispatch(self: *Responder, e: Event, path: []const u32, sink: anytype) !void {
        errdefer self.owner = 0;
        if (e.phase == .start) self.owner = 0;
        self.gesture.update(e);
        if (e.phase == .start or e.phase == .move)
            try self.negotiate(e.phase == .start, path, sink);
        const id = self.owner;
        if (id == 0) return;
        _ = try sink.invoke(id, switch (e.phase) {
            .start => .start,
            .move => .move,
            .end => .end,
            .cancel => .terminate,
            else => unreachable,
        }, null);
        if (e.phase == .end or e.phase == .cancel) self.owner = 0;
        if (e.phase == .end) _ = try sink.invoke(id, .release, null);
    }
};

test "responder releases on failure and preserves velocity at identical timestamps" {
    const std = @import("std");
    const Sink = struct {
        pub fn invoke(_: @This(), id: u32, kind: Handler, _: ?*const Gesture) !?bool {
            if (kind == .ask_start) return id == 2;
            if (kind == .end) return error.Handler;
            return null;
        }
    };
    var state: Responder = .{};
    const path = &[_]u32{ 2, 1 };
    var e = std.mem.zeroes(Event);
    try state.dispatch(e, path, Sink{});
    try std.testing.expectEqual(2, state.owner);
    e.phase = .move;
    e.timestamp = 10;
    e.page_x = 5;
    try state.dispatch(e, path, Sink{});
    try state.dispatch(e, path, Sink{});
    try std.testing.expectApproxEqAbs(@as(f32, 350), state.gesture.vx, 0.01);
    e.phase = .end;
    try std.testing.expectError(error.Handler, state.dispatch(e, path, Sink{}));
    try std.testing.expectEqual(0, state.owner);
}
