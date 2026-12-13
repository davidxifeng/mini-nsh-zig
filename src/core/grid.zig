//! nsh-core/grid.rs syntax. Keep repeat groups compact and freeze the
//! parsed declaration before sharing it between templates and shadow nodes.
const std = @import("std");
const ws = " \t\r\n";
const eq = std.mem.eql;
const Allocator = std.mem.Allocator;
const Error = error{ InvalidGrid, OutOfMemory };
const invalid = error.InvalidGrid;
const max_tracks = 2048;

pub const String = extern struct {
    ptr: ?[*]const u8 = null,
    len: usize = 0,

    fn bytes(self: String) []const u8 {
        return if (self.ptr) |p| p[0..self.len] else "";
    }
    fn from(s: []const u8) String {
        return .{ .ptr = s.ptr, .len = s.len };
    }
};

const Unit = enum(u8) { auto, px, percent, min_content, max_content, fr, fit_px, fit_percent };
const Length = extern struct { unit: Unit = .auto, value: f32 = 0 };
const Token = extern struct {
    min: Length = .{},
    max: Length = .{},
    names: String = .{},
    // A repeat is followed by its children, including line name groups.
    children: u16 = 0,
    count: u16 = 0, // 0 = auto-fill, 0xffff = auto-fit
};
const Tracks = extern struct {
    ptr: ?[*]const Token = null,
    len: usize = 0,
};
const Placement = extern struct {
    name: String = .{},
    index: i16 = 0,
    span: u8 = 0,
};
pub const Layout = extern struct {
    tracks: [4]Tracks = @splat(.{}),
    lines: [4]Placement = @splat(.{}),
    flow: u8 = 0,
};

pub const Input = [11]String;
pub const Spec = struct {
    refs: usize = 1,
    arena: std.heap.ArenaAllocator,
    layout: Layout = .{},
    source: Input = @splat(.{}),

    pub fn init(alloc: Allocator, input: *const Input) !*Spec {
        const self = try alloc.create(Spec);
        self.* = .{ .arena = .init(alloc) };
        errdefer self.release();
        const a = self.arena.allocator();
        for (input, 0..) |value, i| {
            if (value.len == 0 or value.len > 16384) continue;
            const s = try a.dupe(u8, std.mem.trim(u8, value.bytes(), ws));
            self.source[i] = String.from(s);
            // Invalid declarations don't erase an independent axis.
            switch (i) {
                0...3 => self.layout.tracks[i] = tracks(a, s, i < 2) catch |err| switch (err) {
                    error.InvalidGrid => continue,
                    error.OutOfMemory => return err,
                },
                4 => self.layout.flow = flow(s) catch continue,
                5, 8 => {
                    const idx: usize = if (i == 5) 0 else 2;
                    const first, const last = line(s) catch continue;
                    self.layout.lines[idx] = first;
                    self.layout.lines[idx + 1] = last;
                },
                6, 7, 9, 10 => self.layout.lines[if (i < 8) i - 6 else i - 7] = placement(s) catch continue,
                else => unreachable,
            }
        }
        return self;
    }

    pub fn eql(a: ?*Spec, b: ?*Spec) bool {
        if (a == b) return true;
        if (a == null or b == null) return false;
        for (a.?.source, b.?.source) |x, y| if (!eq(u8, x.bytes(), y.bytes())) return false;
        return true;
    }

    pub fn retain(self: *Spec) void {
        self.refs += 1;
    }

    pub fn release(self: *Spec) void {
        self.refs -= 1;
        if (self.refs != 0) return;
        const a = self.arena.child_allocator;
        self.arena.deinit();
        a.destroy(self);
    }
};

fn flow(s: []const u8) Error!u8 {
    var it = std.mem.tokenizeAny(u8, s, ws);
    var bits: u8 = 0;
    while (it.next()) |word| {
        if (eq(u8, word, "column")) bits |= 1 else if (eq(u8, word, "dense")) bits |= 2 else if (!eq(u8, word, "row")) return invalid;
    }
    return bits;
}

fn validName(s: []const u8) bool {
    if (s.len == 0 or eq(u8, s, "auto") or eq(u8, s, "span") or std.ascii.isDigit(s[0])) return false;
    if (s[0] == '-' and (s.len == 1 or std.ascii.isDigit(s[1]))) return false;
    for (s) |c| if (c < 128 and !std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return false;
    return std.unicode.utf8ValidateSlice(s);
}

fn placement(raw: []const u8) Error!Placement {
    const s = std.mem.trim(u8, raw, ws);
    if (eq(u8, s, "auto")) return .{};
    var it = std.mem.tokenizeAny(u8, s, ws);
    var result = Placement{};
    while (it.next()) |word| {
        if (eq(u8, word, "span") and result.span == 0) {
            result.span = 1;
        } else if (std.fmt.parseInt(i16, word, 10)) |n| {
            if (n == 0 or @abs(n) > max_tracks or result.index != 0) return invalid;
            result.index = n;
        } else |_| {
            if (result.name.len != 0 or !validName(word)) return invalid;
            result.name = String.from(word);
        }
    }
    if (result.index == 0 and result.name.len == 0) return invalid;
    if (result.span != 0) {
        if (result.index < 0) return invalid;
        if (result.index == 0) result.index = 1;
    }
    return result;
}

fn line(s: []const u8) Error!struct { Placement, Placement } {
    if (std.mem.cut(u8, s, "/")) |parts| return .{ try placement(parts[0]), try placement(parts[1]) };
    const p = try placement(s);
    return .{ p, if (p.name.len != 0 and p.index == 0) p else .{} };
}

fn dim(raw: []const u8, flex: bool) Error!Length {
    const s = std.mem.trim(u8, raw, ws);
    if (eq(u8, s, "auto")) return .{};
    if (eq(u8, s, "min-content")) return .{ .unit = .min_content };
    if (eq(u8, s, "max-content")) return .{ .unit = .max_content };
    if (std.mem.cutSuffix(u8, s, "%")) |pct| return .{ .unit = .percent, .value = (try number(pct)) / 100 };
    if (flex) if (std.mem.cutSuffix(u8, s, "fr")) |fr| return .{ .unit = .fr, .value = try number(fr) };
    const px = @import("css_space.zig").parse(s, false) orelse return invalid;
    if (px < 0) return invalid;
    return .{ .unit = .px, .value = px };
}

fn number(s: []const u8) Error!f32 {
    return @import("css_flex.zig").factor(s) orelse invalid;
}

fn args(s: []const u8, prefix: []const u8) ?[]const u8 {
    return std.mem.cutSuffix(u8, std.mem.cutPrefix(u8, s, prefix) orelse return null, ")");
}

fn track(s: []const u8) Error!Token {
    if (args(s, "minmax(")) |pair| {
        const min, const max = std.mem.cut(u8, pair, ",") orelse return invalid;
        return .{ .min = try dim(min, false), .max = try dim(max, true) };
    }
    if (args(s, "fit-content(")) |body| {
        var max = try dim(body, false);
        max.unit = switch (max.unit) {
            .px => .fit_px,
            .percent => .fit_percent,
            else => return invalid,
        };
        return .{ .max = max };
    }
    const size = try dim(s, true);
    return .{ .min = if (size.unit == .fr) .{} else size, .max = size };
}

fn tracks(a: Allocator, s: []const u8, template: bool) Error!Tracks {
    if (template and eq(u8, s, "none")) return .{};
    var tokens: std.ArrayList(Token) = .empty;
    _ = try readTracks(a, &tokens, s, template, template);
    return .{ .ptr = tokens.items.ptr, .len = tokens.items.len };
}

fn readTracks(a: Allocator, out: *std.ArrayList(Token), s: []const u8, names: bool, repeats: bool) Error!usize {
    var start: usize = 0;
    var depth: usize = 0;
    var total: usize = 0;
    var auto = false;
    for (0..s.len + 1) |i| {
        const c = if (i == s.len) ' ' else s[i];
        switch (c) {
            '(', '[' => depth += 1,
            ')', ']' => if (depth == 0) return invalid else {
                depth -= 1;
            },
            ' ', '\t', '\n', '\r' => if (depth == 0) {
                const word = s[start..i];
                start = i + 1;
                if (word.len == 0) continue;
                if (names and word[0] == '[' and word[word.len - 1] == ']') {
                    const list = word[1 .. word.len - 1];
                    var it = std.mem.tokenizeAny(u8, list, ws);
                    while (it.next()) |name| if (!validName(name)) return invalid;
                    if (list.len > 0) try out.append(a, .{ .names = String.from(list) });
                } else if (args(word, "repeat(")) |body| {
                    if (!repeats) return invalid;
                    const raw, const group = std.mem.cut(u8, body, ",") orelse return invalid;
                    const count = std.mem.trim(u8, raw, ws);
                    const idx = out.items.len;
                    try out.append(a, .{});
                    const n = try readTracks(a, out, group, true, false);
                    const item = &out.items[idx];
                    item.children = @intCast(out.items.len - idx - 1);
                    if (eq(u8, count, "auto-fill") or eq(u8, count, "auto-fit")) {
                        if (auto) return invalid;
                        auto = true;
                        item.count = if (eq(u8, count, "auto-fit")) 65535 else 0;
                        total += n;
                    } else {
                        item.count = std.fmt.parseInt(u16, count, 10) catch return invalid;
                        if (item.count == 0 or item.count > max_tracks) return invalid;
                        total += n * item.count;
                    }
                } else {
                    try out.append(a, try track(word));
                    total += 1;
                }
                if (total > max_tracks) return invalid;
            },
            else => {},
        }
    }
    if (depth != 0 or total == 0) return invalid;
    return total;
}

test "grid lines, repeat groups and bounded invalid axes" {
    var input: Input = @splat(.{});
    input[0] = String.from("[left] repeat(2, [col] minmax(0, 1fr) fit-content(20%)) [right]");
    input[1] = String.from("repeat(2000, 1fr 1fr)");
    input[2] = String.from("1rem auto");
    input[3] = String.from("minmax(1fr, 5px)");
    input[4] = String.from("dense column");
    input[5] = String.from("left / span col 2");
    input[6] = String.from("-2");
    input[8] = String.from("middle");
    const spec = try Spec.init(std.testing.allocator, &input);
    defer spec.release();
    const v = spec.layout;
    try std.testing.expectEqual(6, v.tracks[0].len);
    try std.testing.expectEqual(3, v.tracks[0].ptr.?[1].children);
    try std.testing.expectEqual(0, v.tracks[1].len);
    try std.testing.expectEqual(16, v.tracks[2].ptr.?[0].min.value);
    try std.testing.expectEqual(0, v.tracks[3].len);
    try std.testing.expectEqual(3, v.flow);
    try std.testing.expectEqual(-2, v.lines[0].index);
    try std.testing.expectEqual(2, v.lines[1].index);
    try std.testing.expectEqual(1, v.lines[1].span);
    try std.testing.expectEqualStrings("middle", v.lines[3].name.bytes());
    for ([_][]const u8{ "span 0", "-1 span", "2 3", "auto x", "span", "99999" }) |bad|
        try std.testing.expectError(invalid, placement(bad));
}
