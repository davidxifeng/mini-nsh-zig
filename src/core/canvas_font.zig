//! CSS Canvas font shorthand. Keep the original UTF-8 family list with the
//! operation so CoreText can resolve it without a second CSS parse.
const std = @import("std");
const eq = std.mem.eql;

pub const Font = extern struct {
    size: f32,
    family_at: u32,
    weight: u16 = 400,
    italic: bool = false,

    pub fn parse(src: []const u8) ?Font {
        var font = Font{ .size = 0, .family_at = 0 };
        var words = std.mem.tokenizeAny(u8, src, &std.ascii.whitespace);
        while (words.next()) |word| {
            const size = std.mem.sliceTo(word, '/');
            inline for (.{ "px", "rem", "em", "pt" }, .{ 1.0, 16.0, 16.0, 4.0 / 3.0 }) |unit, factor| {
                if (std.mem.cutSuffix(u8, size, unit)) |n| {
                    const px = (std.fmt.parseFloat(f32, n) catch return null) * factor;
                    if (!std.math.isFinite(px) or px <= 0) return null;
                    const family = words.next() orelse return null;
                    font.size = px;
                    font.family_at = @intCast(@intFromPtr(family.ptr) - @intFromPtr(src.ptr));
                    return font;
                }
            }
            if (eq(u8, word, "italic") or eq(u8, word, "oblique")) {
                font.italic = true;
            } else if (eq(u8, word, "bold") or eq(u8, word, "bolder")) {
                font.weight = 700;
            } else if (eq(u8, word, "lighter")) {
                font.weight = 300;
            } else {
                const keywords = [_][]const u8{ "normal", "condensed", "expanded", "small-caps", "tabular-nums", "lining-nums", "oldstyle-nums", "proportional-nums" };
                for (keywords) |key| {
                    if (eq(u8, key, word)) break;
                } else {
                    font.weight = std.fmt.parseInt(u16, word, 10) catch return null;
                    if (font.weight == 0 or font.weight > 1000) return null;
                }
            }
        }
        return null;
    }
};

test "font shorthand keeps the family list and rejects invalid changes" {
    const family = "italic 600 12pt/1.4 \"SF Mono\", Menlo";
    const f = Font.parse(family).?;
    try std.testing.expectEqual(16, f.size);
    try std.testing.expect(f.italic and f.weight == 600);
    try std.testing.expectEqualStrings("\"SF Mono\", Menlo", family[f.family_at..]);
    try std.testing.expectEqual(24, Font.parse("1.5rem system-ui").?.size);
    for ([_][]const u8{ "0px Arial", "bold 12px", "em mono", "1001 10px Arial", "NaNpx serif" }) |invalid| {
        try std.testing.expect(Font.parse(invalid) == null);
    }
}
