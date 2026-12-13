//! Shared plot geometry. A single pass emits a curve into the same sink as
//! SVG paths. Never allocate a JS object or cross the VM per segment.
const std = @import("std");
const Kind = @import("svg_path.zig").Kind;
pub const Curve = enum(u8) { natural, linear, step_after };
pub const Sample = extern struct {
    x: f32,
    high: f32,
    low: f32,

    fn y(s: Sample, bottom: bool) f64 {
        return if (bottom) s.low else s.high;
    }
    fn column(s: Sample, scale: f32) f32 {
        return @floor(s.x * scale);
    }
};

// All indices refer to the original samples, even after reduction. Only
// the short links within a condensed column lose their cubic tangents.
fn segment(sink: anytype, rows: []const Sample, i: usize, j: usize, bottom: bool, curve: Curve) !void {
    const a = rows[i];
    const b = rows[j];
    if (curve == .natural) {
        const p = rows[if (bottom) @min(i + 1, rows.len - 1) else i -| 1];
        const q = rows[if (bottom) j -| 1 else @min(j + 1, rows.len - 1)];
        return sink.emit(.cubic, &.{
            a.x + (@as(f64, b.x) - p.x) / 6, a.y(bottom) + (b.y(bottom) - p.y(bottom)) / 6,
            b.x - (@as(f64, q.x) - a.x) / 6, b.y(bottom) - (q.y(bottom) - a.y(bottom)) / 6,
            b.x,                             b.y(bottom),
        });
    }
    if (curve == .step_after) try sink.emit(.line, &.{ if (bottom) a.x else b.x, if (bottom) b.y(true) else a.y(false) });
    try sink.emit(.line, &.{ b.x, b.y(bottom) });
}

const Run = struct {
    indices: [6]usize = undefined,
    count: usize = 0,

    fn select(rows: []const Sample, first: usize, last: usize, cap: usize) Run {
        var out = Run{};
        if (last - first < cap) {
            out.count = last - first + 1;
            for (0..out.count) |i| out.indices[i] = first + i;
            return out;
        }
        var picks = [6]usize{ first, last, first, first, first, first };
        for (first + 1..last + 1) |i| {
            if (rows[i].high < rows[picks[2]].high) picks[2] = i;
            if (rows[i].high > rows[picks[3]].high) picks[3] = i;
            if (cap == 6) {
                if (rows[i].low < rows[picks[4]].low) picks[4] = i;
                if (rows[i].low > rows[picks[5]].low) picks[5] = i;
            }
        }
        std.mem.sort(usize, picks[0..cap], {}, std.sort.asc(usize));
        for (picks[0..cap]) |i| {
            if (out.count > 0 and out.indices[out.count - 1] == i) continue;
            out.indices[out.count] = i;
            out.count += 1;
        }
        return out;
    }
};

fn edge(sink: anytype, rows: []const Sample, curve: Curve, bottom: bool, scale: f32, cap: usize) !void {
    var prev: usize = if (bottom) rows.len - 1 else 0;
    try sink.emit(if (bottom) .line else .move, &.{ rows[prev].x, rows[prev].y(bottom) });
    // Traverse the same runs in reverse for an area's lower edge. A
    // six-index scratch buffer suffices even for a million-point chart.
    var offset: usize = 0;
    while (offset < rows.len) {
        var first = if (bottom) rows.len - 1 - offset else offset;
        var last = first;
        if (cap > 1) {
            const col = rows[first].column(scale);
            if (bottom) {
                while (first > 0 and rows[first - 1].column(scale) == col) first -= 1;
            } else {
                while (last + 1 < rows.len and rows[last + 1].column(scale) == col) last += 1;
            }
        }
        const run = Run.select(rows, first, last, cap);
        for (0..run.count) |k| {
            const next = run.indices[if (bottom) run.count - 1 - k else k];
            if (next != prev) try segment(sink, rows, prev, next, bottom, if (k != 0 and curve == .natural) .linear else curve);
            prev = next;
        }
        offset += last - first + 1;
    }
}

pub fn trace(sink: anytype, rows: []const Sample, curve: Curve, area: bool, scale: f32) !void {
    if (rows.len == 0) return;
    const start = rows[0];
    const end = rows[rows.len - 1];
    const limit: usize = if (area) 6 else 4;
    const span = @abs(end.column(scale) - start.column(scale)) + 1;
    var compress = scale > 0 and @as(f32, @floatFromInt(rows.len)) > span * @as(f32, @floatFromInt(limit));
    var prev = start.x;
    for (rows) |row| {
        if (!std.math.isFinite(row.x) or !std.math.isFinite(row.high) or (area and !std.math.isFinite(row.low))) return;
        if (if (start.x <= end.x) row.x < prev else row.x > prev) compress = false;
        prev = row.x;
    }
    const cap = if (compress) limit else 1;
    try edge(sink, rows, curve, false, scale, cap);
    if (area) {
        try edge(sink, rows, curve, true, scale, cap);
        try sink.emit(.close, &.{});
    }
}

const Recorder = struct {
    count: usize = 0,
    cubics: usize = 0,
    ys: [64]f64 = undefined,
    pub fn emit(r: *Recorder, kind: Kind, points: []const f64) !void {
        if (kind == .close) return;
        if (kind == .cubic) r.cubics += 1;
        r.ys[r.count] = points[points.len - 1];
        r.count += 1;
    }
};

test "plot keeps both edges' extrema, endpoints and original traversal on a dense band" {
    var rows: [16]Sample = undefined;
    for (&rows, 0..) |*r, i| r.* = .{ .x = @as(f32, @floatFromInt(i)) / 16, .high = 3, .low = 8 };
    rows[2].high = -1;
    rows[4].low = 11;
    rows[8].high = 6;
    rows[13].low = 7;
    var out = Recorder{};
    try trace(&out, &rows, .natural, true, 1);
    try std.testing.expectEqualSlices(f64, &.{ 3, -1, 3, 6, 3, 3, 8, 7, 8, 11, 8, 8 }, out.ys[0..out.count]);
    // An unsorted curve must preserve every segment, as must a sparse one.
    for ([_]f32{ 16, 1 }) |scale| {
        if (scale == 1) rows[5].x = 0;
        out = .{};
        try trace(&out, &rows, .natural, false, scale);
        try std.testing.expectEqual(15, out.cubics);
        try std.testing.expectEqual(16, out.count);
    }
}
