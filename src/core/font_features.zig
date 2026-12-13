//! NSH's portable OpenType subset. Canonical lists are immutable so that
//! mount batches, template instances and detached layouts share a small ID.
const std = @import("std");
const ws = " \n\t\r\x0c";
const names = [_][]const u8{ "small-caps", "oldstyle-nums", "lining-nums", "tabular-nums", "proportional-nums" };
const tags = [_]*const [4]u8{ "smcp", "onum", "lnum", "tnum", "pnum" };
const maximum = 1024;
const Tag = extern struct { tag: [4]u8, value: u32 };
pub const Entry = Tag;
const limit = (maximum + 2) / 10;

pub fn variant(input: []const u8) ?u8 {
    var parts = std.mem.tokenizeAny(u8, input, ws);
    var bits: u8 = 0;
    while (parts.next()) |word| {
        if (std.mem.eql(u8, word, "normal")) continue;
        for (names, 0..) |key, i| {
            if (std.mem.eql(u8, word, key)) {
                bits |= @as(u8, 1) << @intCast(i);
                break;
            }
        } else return null;
    }
    return bits;
}

pub fn utility(token: []const u8, dest: *u8) bool {
    if (std.mem.eql(u8, token, "normal-nums")) {
        dest.* &= 1;
        return true;
    }
    for (names, 0..) |name, i| {
        if (!std.mem.eql(u8, token, name)) continue;
        const clears = [_]u8{ 0, 4, 2, 16, 8 };
        dest.* = (dest.* & ~clears[i]) | (@as(u8, 1) << @intCast(i));
        return true;
    }
    return false;
}

pub fn printVariant(mask: u8, writer: *std.Io.Writer) !void {
    var first = true;
    for (names, 0..) |name, i| {
        if (mask & (@as(u8, 1) << @intCast(i)) == 0) continue;
        if (!first) try writer.writeAll(", ");
        try writer.writeAll(name);
        first = false;
    }
}

const Set = struct {
    entries: [limit]Tag = undefined,
    len: u8 = 0,
    fn insert(self: *Set, tag: [4]u8, value: u32) bool {
        var at: usize = 0;
        while (at < self.len) : (at += 1) {
            switch (std.mem.order(u8, &self.entries[at].tag, &tag)) {
                .eq => {
                    self.entries[at].value = value;
                    return true;
                },
                .gt => break,
                .lt => {},
            }
        }
        if (self.len == limit) return false;
        std.mem.copyBackwards(Tag, self.entries[at + 1 .. self.len + 1], self.entries[at..self.len]);
        self.entries[at] = .{ .tag = tag, .value = value };
        self.len += 1;
        return true;
    }
    fn items(self: *const Set) []const Tag {
        return self.entries[0..self.len];
    }
};

// CSS escapes consume up to six hex digits and optional whitespace.
fn readTag(rest: *[]const u8) ?[4]u8 {
    const s = rest.*;
    if (s.len < 6 or (s[0] != '"' and s[0] != '\'')) return null;
    var at: usize = 1;
    var tag: [4]u8 = undefined;
    for (&tag) |*letter| {
        if (at >= s.len) return null;
        var c = s[at];
        at += 1;
        if (c == '\\') {
            if (at >= s.len) return null;
            const begin = at;
            while (at < s.len and at - begin < 6 and std.ascii.isHex(s[at])) at += 1;
            if (begin == at) {
                c = s[at];
                at += 1;
            } else {
                c = std.fmt.parseInt(u8, s[begin..at], 16) catch return null;
                if (at < s.len and std.mem.indexOfScalar(u8, ws, s[at]) != null) {
                    if (std.mem.startsWith(u8, s[at..], "\r\n")) at += 1;
                    at += 1;
                }
            }
        }
        if (!std.ascii.isAlphanumeric(c) and c != '_') return null;
        letter.* = c;
    }
    if (at == s.len or s[at] != s[0]) return null;
    rest.* = s[at + 1 ..];
    return tag;
}

pub fn printSettings(key: u16, writer: *std.Io.Writer) !void {
    for (entries(key), 0..) |entry, i| {
        if (i != 0) try writer.writeAll(", ");
        try writer.print("\"{s}\" {d}", .{ &entry.tag, entry.value });
    }
}

// A fixed upper bound like the native family table. Only pages reached by
// distinct settings are touched. The lock is never held while shaping text.
var pool: [4096]Set = undefined;
var index: [8192]u16 = @splat(0);
var used: u16 = 0;
var lock: std.atomic.Mutex = .unlocked;
fn entries(key: u16) []const Tag {
    return if (key == 0) &.{} else pool[key - 1].items();
}
pub fn noKern(key: u16) bool {
    for (entries(key)) |e| if (std.mem.eql(u8, &e.tag, "kern")) return e.value == 0;
    return false;
}
fn intern(set: *const Set) ?u16 {
    const key = std.mem.sliceAsBytes(set.items());
    var slot: usize = @intCast(std.hash.Wyhash.hash(0, key) % index.len);
    while (!lock.tryLock()) std.atomic.spinLoopHint();
    defer lock.unlock();
    while (index[slot] != 0) : (slot = (slot + 1) % index.len) {
        const id = index[slot];
        if (std.mem.eql(u8, key, std.mem.sliceAsBytes(entries(id)))) return id;
    }
    if (used == pool.len) return null;
    pool[used].len = set.len;
    @memcpy(pool[used].entries[0..set.len], set.items());
    used += 1;
    index[slot] = used;
    return used;
}

pub fn parse(input: []const u8) ?u16 {
    if (input.len > maximum) return null;
    var s = std.mem.trim(u8, input, ws);
    if (std.ascii.eqlIgnoreCase(s, "normal")) return 0;
    var set = Set{};
    while (true) {
        const tag = readTag(&s) orelse return null;
        const end = std.mem.indexOfScalar(u8, s, ',') orelse s.len;
        const arg = std.mem.trim(u8, s[0..end], ws);
        const value: u32 = if (arg.len == 0 or std.ascii.eqlIgnoreCase(arg, "on")) 1 else if (std.ascii.eqlIgnoreCase(arg, "off")) 0 else blk: {
            if (std.mem.indexOfScalar(u8, arg, '_') != null) return null;
            const n = std.fmt.parseInt(i32, arg, 10) catch return null;
            if (n < 0) return null;
            break :blk @intCast(n);
        };
        if (!set.insert(tag, value)) return null;
        if (end == s.len) break;
        s = std.mem.trimStart(u8, s[end + 1 ..], ws);
    }
    var len: usize = 0;
    for (set.items()) |e| len += 9 + std.fmt.count("{d}", .{e.value});
    if (len > maximum + 2) return null;
    return intern(&set);
}

pub fn classValue(raw: []const u8) ?u16 {
    if (raw.len > maximum) return null;
    var buf: [maximum]u8 = undefined;
    for (raw, 0..) |c, i| buf[i] = if (c == '_') ' ' else c;
    return parse(buf[0..raw.len]);
}

// The platform provides space for 102 settings and five variants.
pub fn effective(key: u16, mask: u8, out: [*]Tag) usize {
    const settings = entries(key);
    @memcpy(out[0..settings.len], settings);
    var n = settings.len;
    for (tags, 0..) |tag, i| {
        if (mask & (@as(u8, 1) << @intCast(i)) == 0) continue;
        for (settings) |s| {
            if (std.mem.eql(u8, &s.tag, tag)) break;
        } else {
            out[n] = .{ .tag = tag.*, .value = 1 };
            n += 1;
        }
    }
    return n;
}

test "feature settings sort, override variants and have bounded CSS input and output" {
    const expect = std.testing.expect;
    const key = parse("'tnum', 'ss01' 2, \"tnum\" OFF").?;
    try expect(key == parse("'ss01' 2, '\\74 num' 0").?);
    var out: [107]Tag = undefined;
    try expect(effective(key, variant("small-caps tabular-nums").?, &out) == 3 and out[1].value == 0 and std.mem.eql(u8, &out[2].tag, "smcp"));
    try expect(noKern(parse("'kern' off").?) and !noKern(parse("'kern' on").?));
    try expect(parse("normal") == 0 and variant("unknown") == null);
    for ([_][]const u8{ "'abc'", "ss01 2", "'ss_1' -1", "'ss01' 2147483648", "'ss01',", &@as([1025]u8, @splat(32)) }) |bad| try expect(parse(bad) == null);
    var buf: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    for (0..103) |i| try writer.print("{s}'a{d:0>3}'", .{ if (i > 0) @as([]const u8, ",") else "", i });
    try expect(parse(writer.buffered()) == null);
}
