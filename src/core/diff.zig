const std = @import("std");

const Probe = struct {
    expected: []const u32,
    matches: bool = false,

    fn report(self: *Probe, data: [*]const u32, len: usize) callconv(.c) void {
        self.matches = std.mem.eql(u32, self.expected, data[0..len]);
    }

    extern fn nsh_diff_ranges([*]const u8, usize, [*]const u8, usize, u32, *Probe, *const fn (*Probe, [*]const u32, usize) callconv(.c) void) bool;

    fn check(before: []const u8, after: []const u8, mode: u32, expected: []const u32) !void {
        var probe = Probe{ .expected = expected };
        try std.testing.expect(nsh_diff_ranges(before.ptr, before.len, after.ptr, after.len, mode, &probe, report));
        try std.testing.expect(probe.matches);
    }
};

test "diff keeps line endings and distinguishes an empty file from whitespace" {
    try Probe.check("a\nb\nc\nd\n", "a\nB\nc\nD\n", 0, &.{ 1, 2, 1, 2, 3, 4, 3, 4 });
    try Probe.check("a\n", "a", 3, &.{ 1, 1, 1 });
    try Probe.check(" ", "", 3, &.{ 0, 1, 1 });
    try Probe.check("a\r\n", "a\n", 2, &.{ 1, 1, 1 });
    try Probe.check("a b\r\n", "ab\n", 3, &.{ 0, 0, 0 });
    try Probe.check("a\u{a0}b", "ab", 3, &.{ 1, 1, 1 });
}

test "inline Myers returns UTF16 grapheme ranges and suppresses mostly changed pairs" {
    try Probe.check("🍎 北海 道", "🍎 北山 道", 4, &.{ 0, 4, 5, 1, 4, 5 });
    try Probe.check("a e\u{301} cheese", "a e cheese", 6, &.{ 0, 2, 4, 1, 2, 3 });
    try Probe.check("a", "b", 6, &.{});
    try Probe.check("same aa bb ending", "same cc dd ending", 4, &.{ 0, 5, 10, 1, 5, 10 });
    try Probe.check("same aa bb ending", "same cc dd ending", 5, &.{ 0, 5, 7, 0, 8, 10, 1, 5, 7, 1, 8, 10 });
}
