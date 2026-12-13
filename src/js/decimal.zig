//! Round the magnitude of the shortest decimal representation, including
//! scaled percentages, without a second binary floating point conversion.
const std = @import("std");

pub fn round(out: []u8, digits: []const u8, point: i32, min: i32, max: i32) ?[]const u8 {
    if (digits.len == 0 or point < -10000 or point > 10000 or
        min < 0 or max < min or max > 10000) return null;
    const whole: usize = @intCast(@max(point, 1));
    const size = whole + @as(usize, @intCast(max)) + 2;
    if (out.len < size) return null;
    const keep = point + max;
    const offset: usize = @intCast(@max(1 - point, 0));
    const count = @min(digits.len, @as(usize, @intCast(@max(0, keep))));
    @memset(out[0..size], '0');
    if (count != 0) @memcpy(out[offset + 1 ..][0..count], digits[0..count]);
    if (keep >= 0 and count < digits.len and digits[count] >= '5') {
        var i = size - 2;
        while (i > 0 and out[i] == '9') : (i -= 1) out[i] = '0';
        out[i] += 1;
    }
    var end = size - 1;
    while (end > whole + 1 + @as(usize, @intCast(min)) and out[end - 1] == '0') end -= 1;
    if (end > whole + 1) {
        @memmove(out[whole + 2 .. end + 1], out[whole + 1 .. end]);
        out[whole + 1] = '.';
        end += 1;
    }
    return out[@intFromBool(out[0] == '0')..end];
}

test "decimal carry, leading zero and scaled magnitude" {
    var out: [48]u8 = undefined;
    try std.testing.expectEqualStrings("1.01", round(&out, "1005", 1, 0, 2).?);
    try std.testing.expectEqualStrings("1000.00", round(&out, "999995", 3, 2, 2).?);
    try std.testing.expectEqualStrings("0.1", round(&out, "999", -1, 0, 2).?);
    try std.testing.expectEqualStrings("0.00", round(&out, "5", -3, 2, 2).?);
    try std.testing.expectEqualStrings("12000", round(&out, "12", 5, 0, 0).?);
    try std.testing.expect(round(&out, "12", 9999, 0, 0) == null);
}
