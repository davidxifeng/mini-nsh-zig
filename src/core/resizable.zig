// A gesture snapshots visible panel sizes once. Every move is measured from
// that snapshot, including after the pointer has travelled past a limit.
const std = @import("std");

pub const Action = enum(u8) { increment, decrement, enter, leave };
pub const Event = struct { id: u32, action: Action };
pub const Handle = struct { id: u32, vertical: bool, min: f64, max: f64, value: f64 };

pub const Panel = extern struct {
    initial: f64,
    min: f64,
    max: f64,
    fixed: f64,
    size: f64 = 0,

    fn available(self: Panel, grow: bool) f64 {
        return @max(0, if (grow) self.max - self.initial else self.initial - self.min);
    }
};

// Take or give space to the nearest eligible panels. A fixed panel can
// participate only at its own boundary. No allocation on pointer movement.
pub fn resize(panels: []Panel, index: usize, delta: f64) void {
    for (panels) |*p| p.size = p.initial;
    if (index >= panels.len or index + 1 == panels.len or !std.math.isFinite(delta) or delta == 0) return;
    const expanding = delta > 0;
    var room: f64 = 0;
    for (panels[index + 1 ..], 0..) |p, offset| {
        if (offset == 0 or p.fixed == 0) room += p.available(!expanding);
    }
    var left = @min(room, @abs(delta));
    var changed: f64 = 0;
    var i = index;
    while (left > 0) {
        const p = &panels[i];
        if (i == index or p.fixed == 0) {
            const take = @min(left, p.available(expanding));
            p.size += if (expanding) take else -take;
            changed += take;
            left -= take;
        }
        if (expanding or i == 0) break;
        i -= 1;
    }
    for (panels[index + 1 ..], 0..) |*p, offset| {
        if (changed <= 0) break;
        if (offset != 0 and p.fixed != 0) continue;
        const take = @min(changed, p.available(!expanding));
        p.size += if (expanding) -take else take;
        changed -= take;
    }
}

test "panel resize redistributes in order and restores the press snapshot" {
    var panels = [_]Panel{
        .{ .initial = 180, .min = 80, .max = 320, .fixed = 0 },
        .{ .initial = 125, .min = 100, .max = 150, .fixed = 1 },
        .{ .initial = 140, .min = 90, .max = 160, .fixed = 0 },
        .{ .initial = 100, .min = 40, .max = 200, .fixed = 1 },
    };
    resize(&panels, 0, 200);
    for (panels, [_]f64{ 255, 100, 90, 100 }) |p, expected| try std.testing.expectEqual(expected, p.size);
    resize(&panels, 0, -120);
    for (panels, [_]f64{ 135, 150, 160, 100 }) |p, expected| try std.testing.expectEqual(expected, p.size);
    resize(&panels, 1, -50);
    for (panels, [_]f64{ 180, 105, 160, 100 }) |p, expected| try std.testing.expectEqual(expected, p.size);
    resize(&panels, 2, -80);
    for (panels, [_]f64{ 150, 125, 90, 180 }) |p, expected| try std.testing.expectEqual(expected, p.size);
    resize(&panels, 2, 0);
    for (panels) |p| try std.testing.expectEqual(p.initial, p.size);
}
