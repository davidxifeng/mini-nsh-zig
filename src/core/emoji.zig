//! emojibase-data and CLDR as shipped by nsh-base (see emoji/emoji.LICENSE.txt).
//! One immutable, lazily published native index. Each picker keeps its own
//! scratch ranks and results. A query does not allocate strings per entry.
const std = @import("std");
// Include the data notices in binaries that carry the catalogue.
const notice = @embedFile("emoji/emoji.LICENSE.txt");
const payload = notice ++ @embedFile("emoji/emoji.tsv");
const data = payload[notice.len..];
const limit = 4096;
const Entry = struct {
    begin: u32,
    end: u32,
    name: u32,
    version: u32,
    glyph: u8,
    group: u8,
    keywords: u16,

    fn text(e: Entry) []const u8 {
        return data[e.begin..][0..e.glyph];
    }

    fn rank(e: Entry, query: []const u8) u8 {
        const haystack = folded[e.name..e.end];
        var best: u8 = 3;
        var offset: usize = 0;
        while (std.mem.indexOfPos(u8, haystack, offset, query)) |at| {
            if (at == 0 or boundary(haystack[0..at])) {
                if (at < e.keywords) return 0;
                return 1;
            }
            best = 2;
            offset = at + query.len;
        }
        return best;
    }
};

fn boundary(prefix: []const u8) bool {
    const last = prefix[prefix.len - 1];
    if (last < 128) return !std.ascii.isAlphanumeric(last);
    // The non-ASCII punctuation in the embedded labels and keywords.
    for ([_][]const u8{ "×", "÷", "–", "’", "“", "”", "−", "♪", "✓", "〒" }) |sep|
        if (std.mem.endsWith(u8, prefix, sep)) return true;
    return false;
}

fn version(s: []const u8) ?u32 {
    var it = std.mem.splitScalar(u8, s, '.');
    const a = std.fmt.parseInt(u16, it.first(), 10) catch return null;
    const b = std.fmt.parseInt(u16, it.next() orelse "0", 10) catch return null;
    return @as(u32, a) << 16 | b;
}

// Ignore presentation selectors. A second lookup can also drop skin
// modifiers, including those on more than one person in a ZWJ sequence.
fn normalize(s: []const u8, out: *[64]u8, tones: bool) ?[]const u8 {
    var i: usize = 0;
    var n: usize = 0;
    while (i < s.len) {
        const rest = s[i..];
        if (rest.len >= 3 and rest[0] == 0xef and rest[1] == 0xb8 and (rest[2] == 0x8e or rest[2] == 0x8f)) {
            i += 3;
        } else if (tones and rest.len >= 4 and rest[0] == 0xf0 and rest[1] == 0x9f and rest[2] == 0x8f and rest[3] >= 0xbb and rest[3] <= 0xbf) {
            i += 4;
        } else {
            if (n == out.len) return null;
            out[n] = s[i];
            n += 1;
            i += 1;
        }
    }
    return out[0..n];
}

var entries: [limit]Entry = undefined;
var index: [limit * 2]u16 = @splat(0);
var folded: [data.len]u8 = undefined;
// The embedded catalogue is ordered by group. Browsing each group in
// app order should visit each of its entries just once.
var bounds: [11]usize = @splat(0);
var used: usize = 0;
var ready = std.atomic.Value(bool).init(false);
var lock: std.atomic.Mutex = .unlocked;

fn slot(key: []const u8) usize {
    var i: usize = @intCast(std.hash.Wyhash.hash(0, key) % index.len);
    var buf: [64]u8 = undefined;
    while (index[i] != 0) : (i = (i + 1) % index.len) {
        if (std.mem.eql(u8, key, normalize(entries[index[i] - 1].text(), &buf, false).?)) break;
    }
    return i;
}

fn load() void {
    _ = std.ascii.lowerString(&folded, data);
    // Åland is the only capital outside ASCII in this data release.
    for (folded[0 .. folded.len - 1], 0..) |ch, i| {
        if (ch == 0xc3 and folded[i + 1] == 0x85) folded[i + 1] = 0xa5;
    }
    var lines = std.mem.tokenizeScalar(u8, data, '\n');
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const glyph = fields.first();
        const group = std.fmt.parseInt(u8, fields.next().?, 10) catch unreachable;
        const v = version(fields.next().?).?;
        _ = fields.next().?;
        const label = fields.next().?;
        const begin = @intFromPtr(line.ptr) - @intFromPtr(data.ptr);
        entries[used] = .{
            .begin = @intCast(begin),
            .end = @intCast(begin + line.len),
            .name = @intCast(@intFromPtr(label.ptr) - @intFromPtr(data.ptr)),
            .keywords = @intCast(label.len),
            .glyph = @intCast(glyph.len),
            .group = if (group < 2) group + 1 else group,
            .version = v,
        };
        var buf: [64]u8 = undefined;
        index[slot(normalize(glyph, &buf, false).?)] = @intCast(used + 1);
        const g = entries[used].group;
        std.debug.assert(g < bounds.len - 1 and (used == 0 or entries[used - 1].group <= g));
        used += 1;
        bounds[g + 1] = used;
    }
}

pub fn count() usize {
    if (!ready.load(.acquire)) {
        while (!lock.tryLock()) std.atomic.spinLoopHint();
        defer lock.unlock();
        if (!ready.load(.monotonic)) {
            load();
            ready.store(true, .release);
        }
    }
    return used;
}

pub fn record(id: usize) ?[]const u8 {
    if (id >= count()) return null;
    const item = entries[id];
    return data[item.begin..item.end];
}

pub fn find(s: []const u8, max: u32) ?u16 {
    _ = count();
    var buf: [64]u8 = undefined;
    for ([_]bool{ false, true }) |strip| {
        const key = normalize(s, &buf, strip) orelse continue;
        const hit = index[slot(key)];
        if (hit != 0) return if (entries[hit - 1].version <= max) hit - 1 else null;
    }
    return null;
}

pub fn rank(query: []const u8, ranks: []u8, narrow: bool) void {
    if (ranks.len != count() or query.len == 0) return;
    for (entries[0..used], ranks) |e, *score| {
        if (!narrow or score.* < 3) score.* = e.rank(query);
    }
}

// Stable three-bucket ranking in catalogue order. A UInt16 encodes the
// group and the index, without materializing per-result emoji objects.
pub fn collect(ranks: ?[]const u8, mask: u32, max: u32, output: []u16) usize {
    if (output.len < count() or (ranks != null and ranks.?.len != used)) return 0;
    var sizes = [_]usize{ 0, 0, 0 };
    const group = @ctz(mask);
    const single = group < bounds.len - 1 and @popCount(mask) == 1 and ranks == null;
    const start = if (single) bounds[group] else 0;
    const rows = entries[start..if (single) bounds[group + 1] else used];
    if (ranks) |scores| {
        for (rows, scores) |e, r| {
            if (r < 3 and e.version <= max and mask & (@as(u32, 1) << @intCast(e.group)) != 0) sizes[r] += 1;
        }
    }
    var at = [_]usize{ 0, sizes[0], sizes[0] + sizes[1] };
    for (rows, start..) |e, i| {
        const r = if (ranks) |scores| scores[i] else 0;
        if (r >= 3 or e.version > max or mask & (@as(u32, 1) << @intCast(e.group)) == 0) continue;
        output[at[r]] = (@as(u16, e.group) << 12) | @as(u16, @intCast(i));
        at[r] += 1;
    }
    return if (ranks == null) at[0] else at[2];
}

test "catalogue version, presentation, tone, word rank and incremental search" {
    const all = std.math.maxInt(u32);
    try std.testing.expectEqual(@as(usize, 1922), count());
    try std.testing.expectEqual(find("👍", all).?, find("👍🏿", all).?);
    try std.testing.expectEqual(find("✌", all).?, find("✌️", all).?);
    try std.testing.expect(find("🙂‍↔️", 15 << 16) == null);
    try std.testing.expect(find("🙂‍↔️", 15 << 16 | 1) != null);
    var scores: [limit]u8 = undefined;
    var ids: [limit]u16 = undefined;
    const active = scores[0..count()];
    rank("face", active, false);
    try std.testing.expectEqual(@as(u8, 0), active[find("😀", all).?]);
    const n = collect(active, all, all, &ids);
    try std.testing.expect(n > 10);
    rank("face with tears", active, true);
    const narrow = collect(active, all, all, &ids);
    try std.testing.expect(narrow > 0 and narrow < n);
    try std.testing.expectEqual(find("😂", all).?, ids[0] & 4095);
    var check: [limit]u8 = undefined;
    rank("face with tears", check[0..count()], false);
    try std.testing.expectEqualSlices(u8, check[0..count()], active);
    const flags = collect(null, 1 << 9, all, &ids);
    try std.testing.expect(flags > 200);
    try std.testing.expect(std.mem.startsWith(u8, record(ids[0] & 4095).?, "🏁"));
}
