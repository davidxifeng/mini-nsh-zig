//! Shared plot geometry. A single pass emits a curve into the same sink as
//! SVG paths. Never allocate a JS object or cross the VM per segment.
const std = @import("std");
pub const sankey = @import("sankey.zig");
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

// Six arcs in clockwise traversal order. The first and last corners at
// each radius are tangent to the radial edges. A pad removes a constant
// width all the way from rim to hole, including on a narrow slice.
pub const Pose = extern struct { start: f64, end: f64, inner: f64, outer: f64 };
pub const Arc = [5]f32;
pub const Outline = [6]Arc;

fn arc(x: f64, y: f64, r: f64, a: f64, b: f64) Arc {
    return .{ @floatCast(x), @floatCast(y), @floatCast(r), @floatCast(a), @floatCast(b) };
}

pub fn sector(p: Pose, pad: f64, corner: f64, out: *Outline) u8 {
    const pi: f64 = std.math.pi;
    const a = @min(p.start, p.end) - pi * 0.5;
    const b = @max(p.start, p.end) - pi * 0.5;
    const span = b - a;
    const rim = p.outer;
    const hole = @max(p.inner, 0);
    const gap = rim * @sin(pad / 2);
    const half = @sin(span / 2);
    if (!(rim > 1e-6 and span > 1e-6) or (span < pi and rim * half <= gap)) return 0;
    const rc = if (span >= pi * 2 - 1e-6) 0 else @max(0, @min(corner, (rim - hole) / 2, (rim - gap) / 2));
    const r1 = if (span < pi) @min(rc, (rim * half - gap) / (1 + half)) else rc;
    const d1 = rim - r1;
    const off1 = @min(span / 2, std.math.asin(@min(1, (gap + r1) / d1)));
    const meet = if (span < pi and gap > 0) gap / half else gap;
    const r0 = if (hole <= @max(gap, meet)) 0 else if (span < pi) @min(rc, (hole * half - gap) / (1 - half)) else rc;
    const d0 = @max(hole, meet, gap) + r0;
    const off0 = if (d0 > 0) @min(span / 2, std.math.asin(@min(1, (gap + r0) / d0))) else 0;
    const u = a + off1;
    const v = @max(u, b - off1);
    const w = b - off0;
    const z = @min(w, a + off0);
    out.* = .{
        arc(@cos(u) * d1, @sin(u) * d1, r1, a - pi / 2, u),
        arc(0, 0, rim, u, v),
        arc(@cos(v) * d1, @sin(v) * d1, r1, v, b + pi / 2),
        arc(@cos(w) * d0, @sin(w) * d0, r0, b + pi / 2, w + pi),
        arc(0, 0, d0 - r0, w, z),
        arc(@cos(z) * d0, @sin(z) * d0, r0, z + pi, a + pi * 1.5),
    };
    return if (r1 > 0 or r0 > 0) 6 else 2;
}

// Values shared by adjacent frames are constant arguments. The caller
// binds only varying channels for the platform animator to interpolate.
pub fn sampleSector(params: *const [10]f64, out: []Outline) u8 {
    var count: u8 = 0;
    for (out, 0..) |*sample, i| {
        const t = if (out.len == 1) 1 else @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(out.len - 1));
        var values: [4]f64 = undefined;
        for (&values, 0..) |*v, k| v.* = params[k] + (params[k + 4] - params[k]) * t;
        const pose = Pose{ .start = values[0], .end = values[1], .inner = values[2], .outer = values[3] };
        const n = sector(pose, params[8], params[9], sample);
        if (n == 0) {
            const angle = (pose.start + pose.end - std.math.pi) / 2;
            const point = arc(@cos(angle) * pose.outer, @sin(angle) * pose.outer, 0, angle, angle);
            const edge_arc = arc(0, 0, pose.outer, angle, angle);
            sample.* = .{ point, edge_arc, point, point, edge_arc, point };
        }
        count = @max(count, n);
    }
    return count;
}

test "plot sector corners are tangent, gaps keep width and a sliver collapses" {
    var out: Outline = undefined;
    const pi: f64 = std.math.pi;
    var p = Pose{ .start = 0, .end = pi / 2, .inner = 42, .outer = 48 };
    try std.testing.expectEqual(6, sector(p, 0, 3, &out));
    try std.testing.expectApproxEqAbs(@as(f32, 3), out[0][0], 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, -44.89989), out[0][1], 0.0001);
    try std.testing.expectEqual(2, sector(p, 0.2, 0, &out));
    try std.testing.expectApproxEqAbs(out[1][2] * @cos(out[1][3]), out[4][2] * @cos(out[4][4]), 0.0001);
    p.end = 0.1;
    try std.testing.expectEqual(0, sector(p, 0.2, 2, &out));
}

// Replace each normalized ramp coordinate with its exact 32-bit RGBA
// plus a bit for light text. Without a ramp the input is already RGBA.
pub fn shades(values: []f64, stops: []const u32) void {
    const color = @import("color_space.zig");
    const method = color.Method{ .space = .oklab };
    for (values) |*value| {
        if (!std.math.isFinite(value.*)) continue;
        const rgba: u32 = if (stops.len == 0)
            @intFromFloat(std.math.clamp(value.*, 0, 4294967295))
        else blk: {
            const at = std.math.clamp(value.*, 0, 1) * @as(f64, @floatFromInt(stops.len - 1));
            const first: usize = @intFromFloat(at);
            const t = at - @floor(at);
            if (t == 0 or first + 1 == stops.len) break :blk stops[first];
            break :blk method.mix(stops[first], stops[first + 1], 1 - t, 1);
        };
        const dark = color.lab(color.unpack(rgba))[0] < 0.65;
        value.* = @as(f64, @floatFromInt(rgba)) + @as(f64, if (dark) 4294967296.0 else 0.0);
    }
}

test "plot ramp keeps exact stops and uses OKLab lightness for contrasting labels" {
    var levels = [_]f64{ -1, 0.5, 1, 2, std.math.nan(f64) };
    shades(&levels, &.{ 0x000000ff, 0xffffffff });
    try std.testing.expectEqual(4294967296.0 + 0xff, levels[0]);
    try std.testing.expectEqual(4294967296.0 + 0x636363ff, levels[1]);
    try std.testing.expectEqual(4294967295.0, levels[2]);
    try std.testing.expectEqual(levels[2], levels[3]);
    try std.testing.expect(std.math.isNan(levels[4]));
}

// A sibling list and its result occupy the same ArrayBuffer. Normalize
// before summing so a valid list of finite weights cannot overflow.
pub const Tile = extern struct {
    weight: f64,
    box: [4]f64 = @splat(0),
};

pub fn squarify(params: Tile, tiles: []Tile) void {
    var unit: f64 = 0;
    for (tiles) |*t| {
        t.box = @splat(0);
        if (!std.math.isFinite(t.weight) or t.weight <= 0) return;
        unit = @max(unit, t.weight);
    }
    for (params.box) |v| if (!std.math.isFinite(v)) return;
    var lo = params.box[0..2].*;
    const hi = params.box[2..4].*;
    const ratio = @max(1, params.weight);
    var left: f64 = 0;
    for (tiles) |t| left += t.weight / unit;
    var at: usize = 0;
    while (at < tiles.len and left > 0) {
        const dim = [2]f64{ hi[0] - lo[0], hi[1] - lo[1] };
        if (dim[0] <= 0 or dim[1] <= 0) break;
        const long: usize = @intFromBool(dim[1] > dim[0]);
        const short = 1 - long;
        const k = dim[long] / dim[short] / (left * ratio);
        var best = std.math.inf(f64);
        var sum: f64 = 0;
        var biggest: f64 = 0;
        var smallest = std.math.inf(f64);
        var end = at;
        while (end < tiles.len) : (end += 1) {
            const w = tiles[end].weight / unit;
            biggest = @max(w, biggest);
            smallest = @min(w, smallest);
            const beta = (sum + w) * (sum + w) * k;
            const worst = @max(biggest / beta, beta / smallest);
            if (worst > best) break;
            sum += w;
            best = worst;
        }
        if (sum > 0) {
            const boundary = if (end == tiles.len) hi[long] else @min(hi[long], lo[long] + dim[long] * (sum / left));
            var pos = lo[short];
            for (tiles[at..end], at..) |*t, i| {
                const next = if (i + 1 == end) hi[short] else pos + dim[short] * (t.weight / unit / sum);
                t.box[long] = lo[long];
                t.box[long + 2] = boundary;
                t.box[short] = pos;
                t.box[short + 2] = next;
                pos = next;
            }
            lo[long] = boundary;
            left -= sum;
        }
        at = end;
    }
}

test "squarify balances strips by ratio, shares edges and scales extreme weights" {
    var a = [_]Tile{ .{ .weight = 80 }, .{ .weight = 20 } };
    squarify(.{ .weight = 4, .box = .{ -2, -2, 302, 102 } }, &a);
    try std.testing.expectApproxEqAbs(@as(f64, 241.2), a[0].box[2], 0.00001);
    try std.testing.expectEqual(a[0].box[2], a[1].box[0]);
    a[0].weight = 1.5e308;
    a[1].weight = 9e307;
    squarify(.{ .weight = 4, .box = .{ 0, 20, 239, 100 } }, &a);
    try std.testing.expectEqual([4]f64{ 0, 20, 239, 70 }, a[0].box);
    try std.testing.expectEqual([4]f64{ 0, 70, 239, 100 }, a[1].box);
}
