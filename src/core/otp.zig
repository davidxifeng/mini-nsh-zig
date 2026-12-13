//! One native input edits a row of code cells. Keep the common prefix
//! verbatim, including characters supplied by a controlled value.
const std = @import("std");

fn normalize(value: u21, alpha: bool) ?u8 {
    const c = if (value >= 0xff01 and value <= 0xff5e) value - 0xfee0 else value;
    if (c > 127) return null;
    const ascii: u8 = @intCast(c);
    if (std.ascii.isDigit(ascii)) return ascii;
    return if (alpha and std.ascii.isAlphabetic(ascii)) std.ascii.toUpper(ascii) else null;
}

/// The caller supplies room for before and up to limit ASCII characters.
/// A complete paste replaces a partial code even when AppKit appended it.
pub fn edit(before: []const u8, after: []const u8, limit: usize, alpha: bool, out: []u8) ?[]const u8 {
    var common = std.mem.findDiff(u8, before, after) orelse @min(before.len, after.len);
    while (common > 0 and common < before.len and before[common] & 0xc0 == 0x80) common -= 1;
    const prefix = before[0..common];
    const count = std.unicode.utf8CountCodepoints(prefix) catch return null;
    const suffix = std.unicode.Utf8View.init(after[common..]) catch return null;
    var it = suffix.iterator();
    var used: usize = 0;
    while (used < limit) {
        const point = it.nextCodepoint() orelse break;
        const c = normalize(point, alpha) orelse continue;
        out[common + used] = c;
        used += 1;
    }
    if (limit != 0 and used == limit) return out[common..][0..used];
    @memcpy(out[0..common], prefix);
    return out[0 .. common + @min(used, limit -| count)];
}

test "OTP accepts full-width code points, preserves app text and replaces a partial code on paste" {
    var storage: [64]u8 = undefined;
    const expect = std.testing.expectEqualStrings;
    try expect("AB12", edit("A", "Aｂ-１２٣", 4, true, &storage).?);
    try expect("B12Z", edit("A", "Aｂ-１２٣Z", 4, true, &storage).?);
    try expect("1234", edit("7", "7１ 23-45", 4, false, &storage).?);
    try expect("😀2", edit("😀3", "😀２", 3, false, &storage).?);
    try expect("", edit("😀", "😁", 3, true, &storage).?);
    try expect("12", edit("123", "12", 3, false, &storage).?);
    try expect("x!", edit("x!", "x!2", 2, false, &storage).?);
    try expect("", edit("", "ABC", 0, true, &storage).?);
}
