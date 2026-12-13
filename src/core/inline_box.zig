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
