//! Inspect the recorded operations, before replacing animated argument
//! slots with a particular frame's samples. No app callback is replayed.
const std = @import("std");
const eq = std.mem.eql;
const Op = extern struct {
    code: u32,
    slots: [6]u32,
    args: [6]f32,

    fn number(op: Op, w: *std.Io.Writer, i: usize) !void {
        if (op.slots[i] != 0) return w.writeAll("animated");
        const n = @round(@as(f64, op.args[i]) * 1000) / 1000;
        try w.print("{d}", .{if (n == 0) 0 else n});
    }
};

extern fn nsh_canvas_op_name(code: u32, arity: *u8) ?[*:0]const u8;

fn instruction(bytes: []const u8, index: usize) Op {
    return std.mem.bytesToValue(Op, bytes[index * @sizeOf(Op) ..][0..@sizeOf(Op)]);
}

fn arguments(bytes: []const u8, index: usize, name: []const u8, arity: u8, w: *std.Io.Writer) !void {
    const op = instruction(bytes, index);
    for (0..arity) |j| {
        if (j == 5 and eq(u8, name, "arc")) {
            if (op.args[j] != 0) try w.writeAll(" true");
        } else {
            try w.writeByte(' ');
            try op.number(w, j);
        }
    }
    if (eq(u8, name, "ellipse")) {
        if (index + 1 >= bytes.len / @sizeOf(Op)) return error.InvalidDrawing;
        const angles = instruction(bytes, index + 1);
        try arguments(bytes, index + 1, "angles", 2, w);
        if (angles.args[2] != 0) try w.writeAll(" true");
    }
    if (eq(u8, name, "roundRect")) {
        if (index + 1 >= bytes.len / @sizeOf(Op)) return error.InvalidDrawing;
        const radii = instruction(bytes, index + 1);
        for (0..4) |j| {
            try w.writeByte(' ');
            try radii.number(w, j);
        }
    }
}

pub fn contains(bytes: []const u8, expected: []const u8) !bool {
    if (bytes.len % @sizeOf(Op) != 0 or expected.len == 0) return error.InvalidDrawing;
    const prefix = std.mem.cutSuffix(u8, expected, "...");
    const key = std.mem.sliceTo(prefix orelse expected, ' ');
    var supported = false;
    var gradient: ?usize = null;
    var gradient_kind: u8 = 0;
    var path: ?usize = null;
    for (0..bytes.len / @sizeOf(Op)) |i| {
        const op = instruction(bytes, i);
        var arity: u8 = 0;
        const name = std.mem.span(nsh_canvas_op_name(op.code, &arity) orelse return error.InvalidDrawing);
        if (eq(u8, name, "pathStart")) {
            path = i + 1;
            continue;
        }
        if (eq(u8, name, "pathEnd")) {
            path = null;
            continue;
        }
        if (path != null and !eq(u8, name, "fill") and !eq(u8, name, "clip") and !eq(u8, name, "stroke")) continue;
        if (eq(u8, name, "linear") or eq(u8, name, "radial") or eq(u8, name, "conic")) {
            gradient = i;
            gradient_kind = name[0];
            continue;
        }
        const color = eq(u8, name, "fillColor") or eq(u8, name, "strokeColor");
        const paint = eq(u8, name, "gradient");
        const property = if (color) (if (name[0] == 'f') "fillStyle" else "strokeStyle") else if (paint) (if (op.args[0] != 0) "strokeStyle" else "fillStyle") else name;
        if (!eq(u8, key, property)) continue;
        supported = true;
        var buf: [4096]u8 = undefined;
        var w = std.Io.Writer.fixed(&buf);
        try w.writeAll(property);
        if (eq(u8, name, "font") or eq(u8, name, "fillText") or eq(u8, name, "strokeText")) {
            const label = !eq(u8, name, "font");
            try w.writeAll(if (label) " \"" else " ");
            var left = op.slots[5];
            var at = (i + 1) * @sizeOf(Op);
            while (left > 0) : (at += @sizeOf(Op)) {
                if (at + @sizeOf(Op) > bytes.len) return error.InvalidDrawing;
                const take = @min(left, @sizeOf(Op) - 4);
                for (bytes[at + 4 ..][0..take]) |ch| {
                    if (label and (ch == '"' or ch == '\\')) try w.writeByte('\\');
                    try w.writeByte(ch);
                }
                left -= take;
            }
            if (label) {
                try w.writeByte('"');
                try arguments(bytes, i, name, if (op.args[2] < 0) 2 else 3, &w);
            }
        } else if (eq(u8, name, "setLineDash")) {
            var j = i + 1;
            while (j < bytes.len / @sizeOf(Op)) : (j += 1) {
                const segment = instruction(bytes, j);
                var count: u8 = 0;
                const method = std.mem.span(nsh_canvas_op_name(segment.code, &count) orelse return error.InvalidDrawing);
                if (!eq(u8, method, "dash")) break;
                try w.writeByte(' ');
                try segment.number(&w, 0);
            }
        } else if (color) {
            try w.writeAll(" #");
            for (op.args[0..4]) |v| try w.print("{x:0>2}", .{@as(u8, @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255)))});
        } else if (paint) {
            const start = gradient orelse return error.InvalidDrawing;
            const g = instruction(bytes, start);
            try w.writeAll(switch (gradient_kind) {
                'c' => " createConicGradient(",
                'l' => " createLinearGradient(",
                else => " createRadialGradient(",
            });
            var params: u8 = 0;
            _ = nsh_canvas_op_name(g.code, &params);
            for (0..params) |j| {
                if (j > 0) try w.writeAll(", ");
                try g.number(&w, j);
            }
            try w.writeByte(')');
            for (start + 1..i) |j| {
                const stop = instruction(bytes, j);
                var count: u8 = 0;
                if (!eq(u8, std.mem.span(nsh_canvas_op_name(stop.code, &count) orelse return error.InvalidDrawing), "stop")) return error.InvalidDrawing;
                try w.writeAll(" addColorStop(");
                try stop.number(&w, 0);
                try w.writeAll(", #");
                for (stop.args[1..5]) |v| try w.print("{x:0>2}", .{@as(u8, @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255)))});
                try w.writeByte(')');
            }
        } else if (eq(u8, name, "fill") or eq(u8, name, "clip") or eq(u8, name, "stroke")) {
            if (path) |first| {
                try w.writeAll(" path(");
                for (first..i) |n| {
                    const cmd = instruction(bytes, n);
                    var count: u8 = 0;
                    const method = std.mem.span(nsh_canvas_op_name(cmd.code, &count) orelse return error.InvalidDrawing);
                    if (eq(u8, method, "radii")) continue;
                    if (n > first) try w.writeAll(", ");
                    try w.writeAll(method);
                    try arguments(bytes, n, method, count, &w);
                }
                try w.writeByte(')');
            }
            if (op.args[0] != 0) try w.writeAll(" evenodd");
        } else try arguments(bytes, i, name, arity, &w);
        if (if (prefix) |p| std.mem.startsWith(u8, w.buffered(), p) else eq(u8, w.buffered(), expected)) return true;
    }
    if (!supported) {
        if (eq(u8, key, "fillStyle") or eq(u8, key, "strokeStyle")) return false;
        var arity: u8 = 0;
        var code: u32 = 0;
        while (nsh_canvas_op_name(code, &arity)) |name| : (code += 1) {
            if (eq(u8, key, std.mem.span(name))) return false;
        }
        return error.InvalidDrawingCheck;
    }
    return false;
}
