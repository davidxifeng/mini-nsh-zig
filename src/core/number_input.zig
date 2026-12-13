//! Decimal editing retains incomplete signs and trailing zeroes. No heap
//! allocation on either the validation or the formatting path.
const std = @import("std");
const precision = @import("slider.zig").precision;

pub fn normalize(out: []u8, input: []const u8) ?[]const u8 {
    var it = (std.unicode.Utf8View.init(input) catch return null).iterator();
    var dot = false;
    var n: usize = 0;
    while (it.nextCodepoint()) |cp| : (n += 1) {
        out[n] = switch (cp) {
            '0'...'9' => @intCast(cp),
            '０'...'９' => @intCast(cp - '０' + '0'),
            '-', '−', '－' => if (n == 0) '-' else return null,
            '+', '＋' => if (n == 0) '+' else return null,
            '.', ',', '．', '，', '。' => blk: {
                if (dot) return null;
                dot = true;
                break :blk '.';
            },
            else => return null,
        };
    }
    return out[0..n];
}

pub fn delta(step: f64, count: f64) f64 {
    const scale = precision(step);
    return @round(step * scale * count) / scale;
}

fn places(text: []const u8) usize {
    const dot = std.mem.findScalar(u8, text, '.') orelse return 0;
    return text.len - dot - 1;
}

fn decimals(n: f64) usize {
    var scratch: [std.fmt.float.bufferSize(.decimal, f64)]u8 = undefined;
    return places(std.fmt.float.render(&scratch, n, .{ .mode = .decimal }) catch unreachable);
}

/// A step retains the precision of the typed text, step, and any bound
/// actually reached by clamping. External values use shortest form.
pub fn format(out: []u8, value: f64, typed: []const u8, step: f64, clamped: bool) ?[]const u8 {
    if (!std.math.isFinite(value)) return null;
    const digits = if (step != 0) @max(places(typed), decimals(step), if (clamped) decimals(value) else 0) else null;
    const result = std.fmt.float.render(out, value, .{ .mode = .decimal, .precision = digits }) catch return null;
    if (result[0] == '-' and std.mem.trim(u8, result[1..], "0.").len == 0) return result[1..];
    return result;
}

test "decimal edits are atomic and steps preserve precision without float noise" {
    var scratch: [704]u8 = undefined;
    for ([_][]const u8{ "−２，５", "＋。", "－", "１．", "", ",9" }, [_][]const u8{ "-2.5", "+.", "-", "1.", "", ".9" }) |src, dst| {
        try std.testing.expectEqualStrings(dst, normalize(&scratch, src).?);
    }
    for ([_][]const u8{ "1.2,3", "1,2,3", "4-", "2e2", " 3", "1_0" }) |src| try std.testing.expect(normalize(&scratch, src) == null);
    try std.testing.expectEqualStrings("0.30", format(&scratch, @as(f64, 0.1) + 0.2, "0.10", 0.2, false).?);
    try std.testing.expectEqualStrings("10.125", format(&scratch, 10.125, "9.5", 1, true).?);
    try std.testing.expectEqualStrings("0.0", format(&scratch, -1e-16, "0.1", 0.1, false).?);
    try std.testing.expectEqualStrings("0.00000001", format(&scratch, 1e-8, "", 0, false).?);
    try std.testing.expectEqual(@as(f64, 3), delta(0.3, 10));
}
