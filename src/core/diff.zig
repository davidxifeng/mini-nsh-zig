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

// Sparse geometry for a whole document. Plain rows cost no output space.
// A triple (row, UTF-16 index, width) indicates a break (zero width) or tab.
const Cluster = extern struct { units: u32, columns: u32, flags: u32 };
extern fn nsh_diff_clusters([*]const u8, usize, [*]Cluster) usize;

const Wrap = struct {
    out: *std.ArrayList(u32),
    alloc: std.mem.Allocator,
    row: u32,
    limit: u32,
    at: u32 = 0,
    col: u32 = 0,
    start: u32 = 0,
    edge: u32 = 0,
    edge_col: u32 = 0,
    leading: bool = true,

    fn push(self: *Wrap, c: Cluster) !void {
        const blank = c.flags & 1 != 0;
        const tab = c.flags & 2 != 0;
        const width = if (tab) 4 - self.col % 4 else c.columns;
        if (tab) try self.out.appendSlice(self.alloc, &.{ self.row, self.at, width });
        if (!self.leading and c.flags & 4 != 0) {
            self.edge = self.at;
            self.edge_col = self.col;
        }
        if (!blank and self.limit != 0) {
            while (self.col > self.start and self.col - self.start + width > self.limit) {
                const soft = self.edge_col > self.start;
                try self.out.appendSlice(self.alloc, &.{ self.row, if (soft) self.edge else self.at, 0 });
                self.start = if (soft) self.edge_col else self.col;
            }
        }
        self.at += c.units;
        self.col += width;
        if (!blank) self.leading = false;
    }
};

fn measure(alloc: std.mem.Allocator, text: []const u8, columns: u32, out: *std.ArrayList(u32)) !void {
    try out.append(alloc, 0);
    var scratch: std.ArrayList(Cluster) = .empty;
    defer scratch.deinit(alloc);
    var lines = std.mem.splitScalar(u8, text, '\n');
    var row: u32 = 0;
    while (lines.next()) |line| : (row += 1) {
        var wrap = Wrap{ .alloc = alloc, .out = out, .row = row, .limit = columns };
        const ascii = for (line) |c| {
            if (!std.ascii.isAscii(c)) break false;
        } else true;
        if (ascii) {
            if ((columns == 0 or line.len <= columns) and std.mem.indexOfScalar(u8, line, '\t') == null) {
                out.items[0] = @max(out.items[0], @as(u32, @intCast(line.len)));
                continue;
            }
            var after_space: u32 = 0;
            for (line) |c| {
                const blank = std.ascii.isWhitespace(c);
                const flags = after_space | @as(u32, @intFromBool(blank)) | if (c == '\t') @as(u32, 2) else 0;
                try wrap.push(.{ .units = 1, .columns = 1, .flags = flags });
                after_space = if (blank) 4 else 0;
            }
        } else {
            try scratch.resize(alloc, line.len);
            const count = nsh_diff_clusters(line.ptr, line.len, scratch.items.ptr);
            if (count == 0) return error.InvalidDiffText;
            for (scratch.items[0..count]) |cluster| try wrap.push(cluster);
        }
        out.items[0] = @max(out.items[0], wrap.col);
    }
}

export fn nsh_diff_measure(bytes: [*]const u8, len: usize, columns: u32, target: *anyopaque, report: *const fn (*anyopaque, [*]const u32, usize) callconv(.c) void) bool {
    if (len > std.math.maxInt(u32) / 4) return false;
    const alloc = std.heap.c_allocator;
    var out: std.ArrayList(u32) = .empty;
    defer out.deinit(alloc);
    measure(alloc, bytes[0..len], columns, &out) catch return false;
    report(target, out.items.ptr, out.items.len);
    return true;
}

fn expectWrap(text: []const u8, columns: u32, expected: []const u32) !void {
    const alloc = std.testing.allocator;
    var out: std.ArrayList(u32) = .empty;
    defer out.deinit(alloc);
    try measure(alloc, text, columns, &out);
    try std.testing.expectEqualSlices(u32, expected, out.items);
}

test "diff wraps after blanks and keeps indentation and tab stops" {
    try expectWrap("0000\nfn f() -> T", 8, &.{ 11, 1, 7, 0 });
    try expectWrap("\tabcde", 6, &.{ 9, 0, 0, 4, 0, 3, 0 });
    try expectWrap("aa      b", 3, &.{ 9, 0, 8, 0 });
    try expectWrap("    abc", 5, &.{ 7, 0, 5, 0 });
}
test "diff wrap indices are UTF16 and never bisect a grapheme" {
    try expectWrap("🍎e\u{301}ab", 3, &.{ 5, 0, 2, 0 });
    try expectWrap("e\u{301}ab", 1, &.{ 3, 0, 2, 0, 0, 3, 0 });
    try expectWrap("中文，字。", 5, &.{ 10, 0, 1, 0, 0, 3, 0 });
    try expectWrap("拡張\tabc", 0, &.{ 11, 0, 2, 4 });
}
