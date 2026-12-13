//! DataTable geometry, following nsh-base/data_table/{axis,columns}.
//! Keep logical coordinates at double precision. AppKit sees a bounded
//! document, and mounted rows use positions relative to the visible edge.
const std = @import("std");
pub const max_extent: f64 = 3_000_000;
pub const Axis = extern struct {
    // total content, available viewport and physical scroll offset
    total: f64,
    viewport: f64,
    scroll: f64,
    // A nonzero step selects fixed-height rows. Column starts include
    // the final sentinel, without the two fixed column regions.
    step: f64,
    extent: f64 = 0,
    ratio: f64 = 1,
    offset: f64 = 0,
    start: f64 = 0,
    end: f64 = 0,

    pub fn update(self: *Axis, starts: []const f64) void {
        const total = @max(0, self.total);
        const view = @max(0, self.viewport);
        self.extent = @min(max_extent, total);
        const room = @max(0, self.extent - view);
        self.ratio = if (total > max_extent) (total - view) / @max(1, room) else 1;
        self.scroll = @min(room, @max(0, self.scroll));
        self.offset = if (self.scroll == room) @max(0, total - view) else self.scroll * self.ratio;
        const limit = @min(total, self.offset + view);
        if (self.step > 0) {
            self.start = @floor(self.offset / self.step);
            self.end = @ceil(limit / self.step);
        } else {
            const n = starts.len -| 1;
            self.start = @floatFromInt(bound(starts[0..n], self.offset, true) -| 1);
            self.end = @floatFromInt(bound(starts[0..n], limit, false));
        }
        if (limit <= self.offset) self.end = self.start;
    }

    fn bound(offsets: []const f64, value: f64, comptime upper: bool) usize {
        var lo: usize = 0;
        var hi = offsets.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (offsets[mid] < value or (upper and offsets[mid] == value)) lo = mid + 1 else hi = mid;
        }
        return lo;
    }
};

test "ten million table rows still reach the exact last row in a short native scroll" {
    var y = Axis{ .total = 10_000_000 * 28, .viewport = 280, .scroll = max_extent, .step = 28 };
    y.update(&.{});
    try std.testing.expectEqual(max_extent, y.extent);
    try std.testing.expectEqual(9_999_990, y.start);
    try std.testing.expectEqual(10_000_000, y.end);
    y.scroll = 280 / y.ratio;
    y.update(&.{});
    try std.testing.expectApproxEqAbs(280, y.offset, 1e-8);
}

test "column window uses half open boundaries and includes partially visible columns" {
    const columns = [_]f64{ 0, 40, 120, 300, 400 };
    var x = Axis{ .total = 400, .viewport = 80, .scroll = 40, .step = 0 };
    x.update(&columns);
    try std.testing.expect(x.start == 1 and x.end == 2);
    x.scroll = 41;
    x.update(&columns);
    try std.testing.expect(x.start == 1 and x.end == 3);
    x.viewport = 0;
    x.update(&columns);
    try std.testing.expect(x.start == x.end);
}

test "fixed rows take no space when empty" {
    var y = Axis{ .total = 0, .viewport = 300, .scroll = 120, .step = 32 };
    y.update(&.{});
    try std.testing.expect(y.start == 0 and y.end == 0 and y.scroll == 0);
}
