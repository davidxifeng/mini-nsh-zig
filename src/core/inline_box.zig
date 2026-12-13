//! CSS inline baseline alignment. Offsets are positive upwards and compose
//! through nested spans. Text edges need the actual font at shaping time.
const std = @import("std");

pub const Align = extern struct {
    kind: enum(u8) { unset, baseline, top, bottom, middle, sub, super, points, percent } = .unset,
    value: f32 = 0,

    pub fn parse(s: []const u8, rem: f32) ?Align {
        const Tag = @FieldType(Align, "kind");
        const keywords = std.StaticStringMap(Tag).initComptime(.{
            .{ "baseline", .baseline }, .{ "text-top", .top }, .{ "text-bottom", .bottom },
            .{ "middle", .middle },     .{ "sub", .sub },      .{ "super", .super },
        });
        if (keywords.get(s)) |kind| return .{ .kind = kind };
        if (std.mem.cutSuffix(u8, s, "%")) |raw| {
            const v = std.fmt.parseFloat(f32, raw) catch return null;
            if (!std.math.isFinite(v)) return null;
            return .{ .kind = .percent, .value = v / 100 };
        }
        return .{ .kind = .points, .value = @import("css_space.zig").parseScaled(s, true, rem) orelse return null };
    }

    pub fn shift(self: Align, parent_size: f32, size: f32, line: f32) f32 {
        return switch (self.kind) {
            .sub => -(@floor(parent_size / 5) + 1),
            .super => @floor(parent_size / 3) + 1,
            .points => self.value,
            .percent => self.value * (if (line > 0) line else @max(1, size) * 1.2),
            else => 0,
        };
    }
};

test "inline shifts use parent font and the current line height" {
    const expect = std.testing.expect;
    try expect(Align.parse("sub", 16).?.shift(14, 10, 17) == -3);
    try expect(Align.parse("super", 16).?.shift(14, 10, 17) == 5);
    try expect(Align.parse("-25%", 16).?.shift(14, 10, 0) == -3);
    try expect(Align.parse("50%", 16).?.shift(14, 10, 18) == 9);
    try expect(Align.parse("0.5rem", 20).?.shift(14, 10, 18) == 10);
    try expect(Align.parse("inf%", 16) == null);
}

// Only the layout engine borrows this buffer, synchronously. The native
// drawing owns copied attachment metrics, never pointers back into the tree.
pub const Box = extern struct {
    id: u32,
    index: u32, // UTF-16 placeholder offset
    width: f32 = 0,
    height: f32 = 0,
    baseline: f32 = -1,
    shift: f32 = 0,
    edge: @FieldType(Align, "kind") = .unset,
    x: f32 = hidden,
    y: f32 = 0,

    pub const hidden = -100_000;
    pub fn ascent(self: Box, up: f32, down: f32, x_height: f32) f32 {
        const distance = switch (self.edge) {
            .top => up,
            .bottom => self.height - down,
            .middle => (self.height + x_height) * 0.5,
            else => if (self.baseline >= 0) @min(self.baseline, self.height) else self.height,
        };
        return distance + self.shift;
    }

    pub fn hash(self: *const Box, h: *std.hash.Wyhash) void {
        // Identity and final position have no effect on shaping.
        h.update(std.mem.asBytes(self)[@offsetOf(Box, "index") .. @offsetOf(Box, "edge") + 1]);
    }
};

pub const Pass = extern struct {
    ptr: [*]Box,
    len: usize,
    offset: f32 = 0,

    pub fn items(self: Pass) []Box {
        return self.ptr[0..self.len];
    }
};

const ops = @import("ops.zig");
const Size = @import("mount.zig").Size;

pub const Metrics = struct {
    font: f32,
    line: f32,
    baseline: f32,

    pub fn init(runs: []const ops.TextRun, size: f32, line_height: f32) Metrics {
        var font = @max(1, size);
        var line = if (line_height > 0) line_height else font * 1.2;
        for (runs) |run| {
            font = @max(font, run.size);
            line = @max(line, if (run.line_height > 0) run.line_height else run.size * 1.2);
        }
        const natural = (if (line_height > 0) @max(1, size) else font) * 1.2;
        return .{ .font = font, .line = line, .baseline = (natural + line) * 0.5 };
    }

    // ApproxTextEngine flows ordinary glyphs as a run, but wraps a
    // replacement character as one indivisible box. No index side tables.
    pub fn flow(self: Metrics, text: []const u8, p: ops.Paragraph, max_width: ?f32, place_height: ?f32) Size {
        const limit = if ((max_width orelse 0) > 0) max_width.? else std.math.inf(f32);
        const boxes = p.boxes.?.items();
        var next: usize = 0;
        var widest: f32 = 0;
        var row: f32 = 0;
        var index: usize = 0;
        const max_lines = if (p.lines > 0) @as(f32, @floatFromInt(p.lines)) else std.math.inf(f32);
        var paragraphs = std.mem.splitScalar(u8, text, '\n');
        while (paragraphs.next()) |line| {
            var x = p.indent;
            var chars: usize = 0;
            var at: usize = 0;
            while (true) {
                while (at < line.len and (next == boxes.len or boxes[next].index != index)) {
                    const len = std.unicode.utf8ByteSequenceLength(line[at]) catch 1;
                    index += if (len == 4) @as(usize, 2) else 1;
                    if (len != 3 or !std.mem.startsWith(u8, line[at..], "\u{2060}")) chars += 1;
                    at += len;
                }
                x += @as(f32, @floatFromInt(chars)) * self.font * 0.55;
                chars = 0;
                if (x > limit) {
                    const wraps = @ceil(x / limit) - 1;
                    row += wraps;
                    x -= limit * wraps;
                    widest = limit;
                }
                if (at >= line.len) break;
                const box = &boxes[next];
                if (x > 0 and x + box.width > limit) {
                    widest = limit;
                    row += 1;
                    x = 0;
                }
                if (place_height != null) {
                    box.x = if (row < max_lines) x else Box.hidden;
                    box.y = if (row < max_lines) self.line * row + @max(0, self.baseline - box.ascent(self.font * 1.2, 0, self.font * 0.5)) else 0;
                }
                x += @min(limit, box.width);
                next += 1;
                index += 1;
                at += "\u{fffc}".len;
            }
            widest = @max(widest, x);
            row += 1;
            index += 1;
        }
        const height = self.line * @min(max_lines, row);
        if (place_height) |h| {
            const room = @max(0, h - @round(height));
            p.boxes.?.offset = switch (p.vertical) {
                .top => 0,
                .center => room / 2,
                .bottom => room,
            };
        }
        return .{ .w = @ceil(widest), .h = height };
    }
};

test "attachment flow handles UTF16, hard breaks, atomic wraps and clipping" {
    var boxes = [_]Box{
        .{ .id = 12, .index = 3, .width = 6, .height = 12, .edge = .middle },
        .{ .id = 13, .index = 5, .width = 4, .height = 20, .baseline = 14, .shift = -1 },
    };
    var pass = Pass{ .ptr = &boxes, .len = boxes.len };
    var p = ops.Paragraph{ .boxes = &pass, .vertical = .center };
    const metrics = Metrics.init(&.{}, 14, 0);
    const text = "🍏\u{2060}\u{fffc}\n\u{fffc}";
    const size = metrics.flow(text, p, 15, null);
    const expect = std.testing.expect;
    try expect(boxes[0].x == Box.hidden and size.w == 14);
    const approx = std.testing.expectApproxEqAbs;
    _ = metrics.flow(text, p, 15, 60);
    try approx(@as(f32, 7.7), boxes[0].x, 0.001);
    try approx(@as(f32, 7.3), boxes[0].y, 0.001);
    try approx(@as(f32, 20.6), boxes[1].y, 0.001);
    try expect(pass.offset == 13);
    p.lines = 2;
    _ = metrics.flow(text, p, 12, 60);
    try expect(boxes[0].x == 0 and boxes[1].x == Box.hidden);
    try approx(@as(f32, 24.1), boxes[0].y, 0.001);
}
