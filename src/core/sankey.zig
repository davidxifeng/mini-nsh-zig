//! Flow layouts. Borrow the VM's input and output buffers only for this
//! pass. Adjacency lists and columns share contiguous index storage.
const std = @import("std");

pub const Row = [6]f64;
pub const Options = extern struct {
    width: f64,
    height: f64,
    bar: f64 = 24,
    gap: f64 = 8,
    align_mode: f64 = 0,
    iterations: f64 = 6,
    minimum: f64 = 1,
    sqrt: f64 = 0,
};
const Node = struct {
    depth: usize = 0,
    height: usize = 0,
    layer: usize = 0,
    remaining: usize = 0,
    edges: [2][]usize = .{ &.{}, &.{} },
    count: [2]usize = .{ 0, 0 },
    total: [2]f64 = .{ 0, 0 },
    raw: [2]f64 = .{ 0, 0 },
    top: f64 = 0,
    size: f64 = 0,
    fn value(n: Node) f64 {
        return @max(n.total[0], n.total[1]);
    }
    fn lower(n: Node) f64 {
        return n.top + n.size;
    }
};
const Link = struct {
    ends: [2]usize,
    value: f64,
    width: f64 = 0,
};
fn scalar(n: usize) f64 {
    return @floatFromInt(n);
}
fn index(v: f64, n: usize) !usize {
    if (!std.math.isFinite(v) or v < 0 or v >= scalar(n) or @trunc(v) != v) return error.InvalidEndpoint;
    return @intFromFloat(v);
}
const Graph = struct {
    nodes: []Node,
    links: []Link,

    // Kahn order is also the work queue. The reverse pass gets the
    // remaining longest path without rescanning the full graph per rank.
    fn rank(g: Graph, order: []usize) !usize {
        var end: usize = 0;
        for (g.nodes, 0..) |*n, i| {
            n.remaining = n.count[1];
            if (n.remaining == 0) {
                order[end] = i;
                end += 1;
            }
        }
        var last: usize = 0;
        var k: usize = 0;
        while (k < end) : (k += 1) {
            const n = g.nodes[order[k]];
            last = @max(last, n.depth);
            for (n.edges[0]) |e| {
                const j = g.links[e].ends[1];
                const target = &g.nodes[j];
                target.depth = @max(target.depth, n.depth + 1);
                target.remaining -= 1;
                if (target.remaining == 0) {
                    order[end] = j;
                    end += 1;
                }
            }
        }
        if (end != order.len) return error.Cycle;
        while (k > 0) {
            k -= 1;
            const n = &g.nodes[order[k]];
            for (n.edges[0]) |e| n.height = @max(n.height, 1 + g.nodes[g.links[e].ends[1]].height);
        }
        return last;
    }
    fn layer(g: Graph, n: Node, last: usize, mode: f64) usize {
        if (mode == 1) return n.depth;
        if (mode == 2) return last - n.height;
        if (mode == 3) {
            if (n.count[1] > 0 or n.count[0] == 0) return n.depth;
            var to = last;
            for (n.edges[0]) |e| to = @min(to, g.nodes[g.links[e].ends[1]].depth);
            return to - 1;
        }
        return if (n.count[0] == 0) last else n.depth;
    }
    fn less(g: Graph, i: usize, j: usize) bool {
        return g.nodes[i].top < g.nodes[j].top;
    }
    fn sortLinks(g: Graph, i: usize, comptime side: usize) void {
        const list = g.nodes[i].edges[side];
        if (list.len < 2) return;
        std.mem.sort(usize, list, g, struct {
            fn lt(ctx: Graph, a: usize, b: usize) bool {
                const x = ctx.nodes[ctx.links[a].ends[1 - side]].top;
                const y = ctx.nodes[ctx.links[b].ends[1 - side]].top;
                return if (x == y) a < b else x < y;
            }
        }.lt);
    }
    // Match the first ribbon between a pair of nodes in each stack,
    // including when multiple parallel links have the same endpoints.
    fn desired(g: Graph, i: usize, j: usize, comptime side: usize, gap: f64) f64 {
        const other = g.nodes[j];
        var top = other.top - scalar(other.edges[1 - side].len - 1) * gap / 2;
        for (other.edges[1 - side]) |e| {
            const link = g.links[e];
            if (link.ends[side] == i) break;
            top += link.width + gap;
        }
        for (g.nodes[i].edges[side]) |e| {
            const link = g.links[e];
            if (link.ends[1 - side] == j) break;
            top -= link.width;
        }
        return top;
    }
    fn push(g: Graph, col: []const usize, edge: f64, step: f64, gap: f64, comptime down: bool) void {
        var y = edge;
        for (0..col.len) |k| {
            const n = &g.nodes[col[if (down) k else col.len - 1 - k]];
            const d = (if (down) y - n.top else n.lower() - y) * step;
            if (d > 1e-6) n.top += if (down) d else -d;
            y = if (down) n.lower() + gap else n.top - gap;
        }
    }
    fn relax(g: Graph, col: []usize, comptime side: usize, alpha: f64, beta: f64, h: f64, gap: f64) void {
        if (col.len == 0) return;
        for (col) |i| {
            const n = &g.nodes[i];
            var y: f64 = 0;
            var weight: f64 = 0;
            for (n.edges[side]) |e| {
                const link = g.links[e];
                const j = link.ends[1 - side];
                const w = link.value * @abs(scalar(g.nodes[j].layer) - scalar(n.layer));
                y += g.desired(i, j, side, gap) * w;
                weight += w;
            }
            if (weight <= 0) continue;
            n.top += (y / weight - n.top) * alpha;
            inline for (0..2) |s| {
                for (n.edges[s]) |e| g.sortLinks(g.links[e].ends[1 - s], 1 - s);
            }
        }
        std.mem.sort(usize, col, g, less);
        const mid = col.len / 2;
        const pivot = g.nodes[col[mid]];
        g.push(col[0..mid], pivot.top - gap, beta, gap, false);
        g.push(col[mid + 1 ..], pivot.lower() + gap, beta, gap, true);
        g.push(col, h, beta, gap, false);
        g.push(col, 0, beta, gap, true);
    }
};

// Layout writes [x, y, width, height, raw throughput, label side] per node
// and [x, top, bottom] for both endpoints of each ribbon.
pub fn layout(alloc: std.mem.Allocator, opt: Options, rows: []Row, ribbons: []Row) !void {
    inline for (@typeInfo(Options).@"struct".field_names) |field| {
        const v = @field(opt, field);
        if (!std.math.isFinite(v) or v < 0 or v > std.math.floatMax(f32)) return error.InvalidOptions;
    }
    if (rows.len == 0) {
        if (ribbons.len > 0) return error.InvalidEndpoint;
        return;
    }
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();
    const nodes = try a.alloc(Node, rows.len);
    @memset(nodes, Node{});
    const links = try a.alloc(Link, ribbons.len);
    var unit: f64 = 0;
    for (links, ribbons) |*l, r| {
        const value = if (std.math.isFinite(r[2])) @max(0, r[2]) else 0;
        l.* = .{ .ends = .{ try index(r[0], rows.len), try index(r[1], rows.len) }, .value = if (opt.sqrt != 0) @sqrt(value) else value };
        unit = @max(unit, l.value);
        for (l.ends, 0..) |i, s| {
            nodes[i].count[s] += 1;
            nodes[i].raw[s] += value;
        }
    }
    var ids = try a.alloc(usize, 2 * links.len);
    for (nodes) |*n| {
        for (0..2) |s| {
            n.edges[s] = ids[0..n.count[s]];
            ids = ids[n.count[s]..];
            n.count[s] = 0;
        }
    }
    for (links, 0..) |*l, e| {
        if (unit > 0) l.value /= unit;
        for (l.ends, 0..) |i, s| {
            const n = &nodes[i];
            n.edges[s][n.count[s]] = e;
            n.count[s] += 1;
            n.total[s] += l.value;
        }
    }
    const g = Graph{ .nodes = nodes, .links = links };
    const order = try a.alloc(usize, rows.len);
    const last = try g.rank(order);
    const cols = try a.alloc([]usize, last + 1);
    const counts = try a.alloc(usize, last + 1);
    @memset(counts, 0);
    for (nodes) |*n| {
        n.layer = g.layer(n.*, last, opt.align_mode);
        counts[n.layer] += 1;
    }
    var start: usize = 0;
    var gap = opt.gap;
    for (cols, counts) |*col, len| {
        col.* = order[start..][0..len];
        start += len;
        if (len > 1) gap = @min(gap, opt.height / scalar(len - 1));
    }
    @memset(counts, 0);
    for (nodes, 0..) |n, i| {
        cols[n.layer][counts[n.layer]] = i;
        counts[n.layer] += 1;
    }
    var scale = std.math.inf(f64);
    for (cols) |col| {
        var sum: f64 = 0;
        for (col) |i| sum += nodes[i].value();
        if (sum > 0) scale = @min(scale, (opt.height - gap * scalar(col.len - 1)) / sum);
    }
    scale = if (std.math.isFinite(scale)) @max(scale, 0) else 0;
    for (cols) |col| {
        var y: f64 = 0;
        for (col) |i| {
            const n = &nodes[i];
            n.size = n.value() * scale;
            n.top = y;
            y += n.size + gap;
        }
        const free = (opt.height - y + gap) / scalar(col.len + 1);
        for (col, 1..) |i, k| nodes[i].top += free * scalar(k);
    }
    for (links) |*l| l.width = l.value * scale;
    for (0..rows.len) |i| {
        g.sortLinks(i, 0);
        g.sortLinks(i, 1);
    }
    const passes: usize = @intFromFloat(@min(256, opt.iterations));
    var alpha: f64 = 1;
    for (0..passes) |k| {
        const beta = @max(1 - alpha, scalar(k + 1) / scalar(passes));
        for (0..last) |j| g.relax(cols[last - 1 - j], 0, alpha, beta, opt.height, gap);
        for (cols[1..]) |col| g.relax(col, 1, alpha, beta, opt.height, gap);
        alpha *= 0.99;
    }
    var stagger = false;
    const step = if (last == 0) 0 else (opt.width - opt.bar) / scalar(last);
    for (cols, 0..) |col, j| {
        if (col.len == 0) continue;
        var lo = std.math.inf(f64);
        var hi = -std.math.inf(f64);
        for (col) |i| {
            lo = @min(lo, nodes[i].top);
            hi = @max(hi, nodes[i].lower());
        }
        var shift = if (hi > lo) (opt.height - lo - hi) / 2 else 0;
        const flat = j > 0 and col.len == 1 and cols[j - 1].len == 1 and @abs(nodes[col[0]].size - nodes[cols[j - 1][0]].size) < 0.001;
        stagger = flat and !stagger;
        if (stagger) shift += @min(nodes[col[0]].size * 0.15, @max(0, opt.height - nodes[col[0]].size) / 2);
        const x = step * scalar(j);
        for (col) |i| {
            const n = nodes[i];
            const top = n.top + shift;
            rows[i] = .{ x, top, opt.bar, @max(1, n.size), @max(n.raw[0], n.raw[1]), if (j == 0) 0 else if (j == last) 2 else 1 };
            for (0..2) |s| {
                var y = top;
                for (n.edges[s]) |e| {
                    const w = if (n.total[s] > 0) n.size * (links[e].value / n.total[s]) else 0;
                    const half = @max(opt.minimum, w) / 2;
                    const out = ribbons[e][s * 3 ..];
                    out[0] = if (s == 0) x + opt.bar else x;
                    out[1] = y + w / 2 - half;
                    out[2] = y + w / 2 + half;
                    y += w;
                }
            }
        }
    }
}
fn flowSample(s: f64, t: f64, v: f64) Row {
    return .{ s, t, v, 0, 0, 0 };
}

test "flow layout keeps raw totals under sqrt and reserves minimum ribbon width" {
    var nodes: [4]Row = undefined;
    var links = [_]Row{ flowSample(0, 1, 60), flowSample(0, 2, 40), flowSample(1, 3, 25) };
    try layout(std.testing.allocator, .{ .width = 200, .height = 100, .bar = 8, .gap = 10, .align_mode = 1, .iterations = 4, .sqrt = 1, .minimum = 36 }, &nodes, &links);
    try std.testing.expectEqual(@as(f64, 100), nodes[0][4]);
    try std.testing.expectApproxEqAbs(@as(f64, 59.546), nodes[2][1], 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 34.009), nodes[3][1], 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 68), links[2][5], 0.001);
}
test "flow layout refuses cycles and invalid endpoints, places unrelaxed columns" {
    var nodes: [5]Row = undefined;
    var links = [_]Row{ flowSample(0, 3, 10), flowSample(1, 3, 10), flowSample(2, 4, 10) };
    const opt = Options{ .width = 100, .height = 100, .iterations = 0 };
    try layout(std.testing.allocator, opt, &nodes, &links);
    try std.testing.expectApproxEqAbs(@as(f64, 69.333), nodes[4][1], 0.001);
    var cycle = [_]Row{ flowSample(0, 1, 10), flowSample(1, 0, 10) };
    try std.testing.expectError(error.Cycle, layout(std.testing.allocator, opt, &nodes, &cycle));
    cycle[0] = flowSample(0, 5, 1);
    try std.testing.expectError(error.InvalidEndpoint, layout(std.testing.allocator, opt, &nodes, &cycle));
    cycle[0] = flowSample(0, 1.5, 1);
    try std.testing.expectError(error.InvalidEndpoint, layout(std.testing.allocator, opt, &nodes, &cycle));
}
