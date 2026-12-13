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

pub fn contains(bytes: []const u8, expected: []const u8) !bool {
    if (bytes.len % @sizeOf(Op) != 0 or expected.len == 0) return error.InvalidDrawing;
    const prefix = std.mem.cutSuffix(u8, expected, "...");
    const key = std.mem.sliceTo(prefix orelse expected, ' ');
    var supported = false;
    var gradient: ?Op = null;
    var linear = false;
    for (0..bytes.len / @sizeOf(Op)) |i| {
        const op = std.mem.bytesToValue(Op, bytes[i * @sizeOf(Op) ..][0..@sizeOf(Op)]);
        var arity: u8 = 0;
        const name = std.mem.span(nsh_canvas_op_name(op.code, &arity) orelse return error.InvalidDrawing);
        if (eq(u8, name, "linear") or eq(u8, name, "radial")) {
            gradient = op;
            linear = name[0] == 'l';
            continue;
        }
        const color = eq(u8, name, "fillColor") or eq(u8, name, "strokeColor");
        const paint = eq(u8, name, "gradient");
        const property = if (color) (if (name[0] == 'f') "fillStyle" else "strokeStyle") else if (paint) (if (op.args[0] != 0) "strokeStyle" else "fillStyle") else name;
        if (!eq(u8, key, property)) continue;
        supported = true;
        var buf: [512]u8 = undefined;
        var w = std.Io.Writer.fixed(&buf);
        try w.writeAll(property);
        if (color) {
            try w.writeAll(" #");
            for (op.args[0..4]) |v| try w.print("{x:0>2}", .{@as(u8, @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255)))});
        } else if (paint) {
            const g = gradient orelse return error.InvalidDrawing;
            try w.writeAll(if (linear) " createLinearGradient(" else " createRadialGradient(");
            for (0..if (linear) @as(usize, 4) else 6) |j| {
                if (j > 0) try w.writeAll(", ");
                try g.number(&w, j);
            }
            try w.writeAll(")");
        } else if (eq(u8, name, "fill") or eq(u8, name, "clip")) {
            if (op.args[0] != 0) try w.writeAll(" evenodd");
        } else {
            for (0..arity) |j| {
                if (j == 5 and eq(u8, name, "arc")) {
                    if (op.args[j] != 0) try w.writeAll(" true");
                } else {
                    try w.writeByte(' ');
                    try op.number(&w, j);
                }
            }
        }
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
