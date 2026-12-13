//! SVG path data for Path2D. Emit primitives directly into the consumer's
//! recording. No token list or intermediate path is allocated.
const std = @import("std");
const pi = std.math.pi;
const Point = struct {
    x: f64 = 0,
    y: f64 = 0,

    fn plus(a: Point, b: Point) Point {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }
    fn times(a: Point, k: f64) Point {
        return .{ .x = a.x * k, .y = a.y * k };
    }
};
pub const Kind = enum(u8) { move, line, quad, cubic, close };

const Reader = struct {
    src: []const u8,
    i: usize = 0,
    fn peek(r: *Reader) u8 {
        return if (r.i < r.src.len) r.src[r.i] else 0;
    }
    fn skip(r: *Reader) void {
        while (std.ascii.isWhitespace(r.peek())) r.i += 1;
    }
    fn separator(r: *Reader) void {
        r.skip();
        if (r.peek() == ',') r.i += 1;
        r.skip();
    }
    fn flag(r: *Reader) !bool {
        r.separator();
        const c = r.peek();
        if (c != '0' and c != '1') return error.InvalidPath;
        r.i += 1;
        return c == '1';
    }
    fn digits(r: *Reader) void {
        while (std.ascii.isDigit(r.peek())) r.i += 1;
    }
    fn number(r: *Reader) !f64 {
        r.separator();
        const start = r.i;
        if (r.peek() == '+' or r.peek() == '-') r.i += 1;
        r.digits();
        if (r.peek() == '.') {
            r.i += 1;
            r.digits();
        }
        if (r.peek() == 'e' or r.peek() == 'E') {
            r.i += 1;
            if (r.peek() == '+' or r.peek() == '-') r.i += 1;
            r.digits();
        }
        if (start == r.i) return error.InvalidPath;
        const n = std.fmt.parseFloat(f64, r.src[start..r.i]) catch return error.InvalidPath;
        if (!std.math.isFinite(n) or @abs(n) > std.math.floatMax(f32)) return error.InvalidPath;
        return n;
    }
    fn point(r: *Reader, origin: Point) !Point {
        const x = try r.number();
        return origin.plus(.{ .x = x, .y = try r.number() });
    }
};

pub fn parse(source: []const u8, sink: anytype) !void {
    var r = Reader{ .src = source };
    var command: u8 = 0;
    var current: Point = .{};
    var start: Point = .{};
    var previous: ?Kind = null;
    var control: Point = .{};
    while (true) {
        r.skip();
        if (r.i == source.len) return;
        if (std.ascii.isAlphabetic(r.peek())) {
            command = r.peek();
            r.i += 1;
        }
        const origin: Point = if (std.ascii.isLower(command)) current else .{};
        const upper = std.ascii.toUpper(command);
        if (previous == null and upper != 'M') return error.InvalidPath;
        const kind: Kind = switch (upper) {
            'Z' => blk: {
                try sink.emit(.close, &.{});
                current = start;
                command = 0;
                break :blk .close;
            },
            'M' => blk: {
                current = try r.point(origin);
                start = current;
                try sink.emit(.move, &.{ current.x, current.y });
                command = if (command == 'M') 'L' else 'l';
                break :blk .move;
            },
            'L', 'H', 'V' => blk: {
                if (upper == 'H') current.x = origin.x + try r.number() else if (upper == 'V') current.y = origin.y + try r.number() else current = try r.point(origin);
                try sink.emit(.line, &.{ current.x, current.y });
                break :blk .line;
            },
            'Q', 'T', 'C', 'S' => blk: {
                const curve: Kind = if (upper == 'Q' or upper == 'T') .quad else .cubic;
                const first = if (upper == 'C' or upper == 'Q')
                    try r.point(origin)
                else if (previous == curve)
                    current.times(2).plus(control.times(-1))
                else
                    current;
                control = if (curve == .quad) first else try r.point(origin);
                current = try r.point(origin);
                if (curve == .quad) try sink.emit(.quad, &.{ first.x, first.y, current.x, current.y }) else try sink.emit(.cubic, &.{ first.x, first.y, control.x, control.y, current.x, current.y });
                break :blk curve;
            },
            'A' => blk: {
                const rx = @abs(try r.number());
                const ry = @abs(try r.number());
                const rotation = @mod(try r.number(), 360) * (pi / 180.0);
                const large = try r.flag();
                const sweep = try r.flag();
                const end = try r.point(origin);
                try arc(sink, current, end, rx, ry, rotation, large, sweep);
                current = end;
                // An arc ends the reflected-control sequence.
                break :blk .line;
            },
            else => return error.InvalidPath,
        };
        previous = kind;
    }
}

// SVG endpoint to center conversion. Split the unit circle into arcs of
// at most 90 degrees, then map each cubic back to the rotated ellipse.
fn arc(sink: anytype, a: Point, b: Point, rx: f64, ry: f64, phi: f64, large: bool, sweep: bool) !void {
    if (a.x == b.x and a.y == b.y) return;
    if (rx == 0 or ry == 0) return sink.emit(.line, &.{ b.x, b.y });
    const cos = @cos(phi);
    const sin = @sin(phi);
    const half = a.plus(b.times(-1)).times(0.5);
    const x = (cos * half.x + sin * half.y) / rx;
    const y = (-sin * half.x + cos * half.y) / ry;
    const d = x * x + y * y;
    if (!(d > 0) or !std.math.isFinite(d)) return error.InvalidPath;
    const scale = @sqrt(@max(1, d));
    const ux = x / scale;
    const uy = y / scale;
    const k = @sqrt(@max(0, (1 - d) / d)) * @as(f64, if (large == sweep) -1 else 1);
    if (!std.math.isFinite(k)) return error.InvalidPath;
    const cx = uy * k;
    const cy = -ux * k;
    const u = Point{ .x = rx * scale * cos, .y = rx * scale * sin };
    const v = Point{ .x = -ry * scale * sin, .y = ry * scale * cos };
    const center = a.plus(b).times(0.5).plus(u.times(cx)).plus(v.times(cy));
    var angle = std.math.atan2(uy - cy, ux - cx);
    var delta = std.math.atan2(-uy - cy, -ux - cx) - angle;
    if (sweep and delta < 0) delta += 2 * pi;
    if (!sweep and delta > 0) delta -= 2 * pi;
    const count = @max(1, @ceil(@abs(delta) / (pi / 2.0)));
    const step = delta / count;
    const tangent = 4.0 / 3.0 * @tan(step / 4);
    var p = a;
    for (0..@as(usize, @intFromFloat(count))) |i| {
        const c1 = p.plus(u.times(-@sin(angle) * tangent)).plus(v.times(@cos(angle) * tangent));
        angle += step;
        p = if (@as(f64, @floatFromInt(i + 1)) == count) b else center.plus(u.times(@cos(angle))).plus(v.times(@sin(angle)));
        const c2 = p.plus(u.times(@sin(angle) * tangent)).plus(v.times(-@cos(angle) * tangent));
        try sink.emit(.cubic, &.{ c1.x, c1.y, c2.x, c2.y, p.x, p.y });
    }
}

test "compact SVG numbers, reflected controls, elliptical arcs and close" {
    const Buffer = struct {
        records: [24]struct { kind: Kind, args: [6]f64 = @splat(0) } = undefined,
        n: usize = 0,
        pub fn emit(self: *@This(), kind: Kind, args: []const f64) !void {
            self.records[self.n] = .{ .kind = kind };
            @memcpy(self.records[self.n].args[0..args.len], args);
            self.n += 1;
        }
    };
    var out: Buffer = .{};
    try parse("M1e1-2 20.5.5 h3v1z m5,5q5 6 10 0t10 0a5 5 0 0110 0", &out);
    try std.testing.expectEqual(10, out.n);
    try std.testing.expectEqual(20.5, out.records[1].args[0]);
    try std.testing.expectEqualSlices(f64, &.{ 15, 3 }, out.records[5].args[0..2]);
    try std.testing.expectEqualSlices(f64, &.{ 30, -3, 35, 3 }, out.records[7].args[0..4]);
    try std.testing.expectEqual(.cubic, out.records[8].kind);
    try std.testing.expectEqualSlices(f64, &.{ 45, 3 }, out.records[9].args[4..]);
    try std.testing.expectError(error.InvalidPath, parse("M0 0Z1", &out));
    try std.testing.expectError(error.InvalidPath, parse("M1e999 0", &out));
}
