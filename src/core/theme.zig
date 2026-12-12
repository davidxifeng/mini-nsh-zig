//! Resolve application tokens once when installing a theme. Reads from
//! bindings and the class parser share the same immutable palette.
const std = @import("std");
const Allocator = std.mem.Allocator;
const eq = std.mem.eql;
pub const Token = union(enum) { color: u32, number: f32, font: []const u8 };
pub const Scheme = enum { light, dark, system };

const defaults = std.StaticStringMap([2]u32).initComptime(.{
    .{ "background", .{ 0xffffffff, 0x0a0a0aff } },
    .{ "foreground", .{ 0x0a0a0aff, 0xfafafaff } },
    .{ "card", .{ 0xffffffff, 0x171717ff } },
    .{ "card-foreground", .{ 0x0a0a0aff, 0xfafafaff } },
    .{ "popover", .{ 0xffffffff, 0x171717ff } },
    .{ "popover-foreground", .{ 0x0a0a0aff, 0xfafafaff } },
    .{ "primary", .{ 0x171717ff, 0xe5e5e5ff } },
    .{ "primary-foreground", .{ 0xfafafaff, 0x171717ff } },
    .{ "secondary", .{ 0xf5f5f5ff, 0x262626ff } },
    .{ "secondary-foreground", .{ 0x171717ff, 0xfafafaff } },
    .{ "accent", .{ 0xf5f5f5ff, 0x262626ff } },
    .{ "accent-foreground", .{ 0x171717ff, 0xfafafaff } },
    .{ "muted", .{ 0xf5f5f5ff, 0x262626ff } },
    .{ "muted-foreground", .{ 0x737373ff, 0xa1a1a1ff } },
    .{ "destructive", .{ 0xe7000bff, 0xff6467ff } },
    .{ "border", .{ 0xe5e5e5ff, 0xffffff1a } },
    .{ "input", .{ 0xe5e5e5ff, 0xffffff26 } },
    .{ "ring", .{ 0xa1a1a1ff, 0x737373ff } },
});

fn fallback(name: []const u8, dark: bool) ?Token {
    if (defaults.get(name)) |pair| return .{ .color = pair[@intFromBool(dark)] };
    if (eq(u8, name, "radius")) return .{ .number = 10 };
    return null;
}

pub const Theme = struct {
    arena: ?std.heap.ArenaAllocator = null,
    palettes: [2]std.StringHashMapUnmanaged(Token) = .{ .empty, .empty },
    dark: bool = false,
    reduce_motion: bool = false,

    pub fn deinit(self: *Theme) void {
        if (self.arena) |*a| a.deinit();
        self.* = .{};
    }

    pub fn get(self: *const Theme, name: []const u8) ?Token {
        return self.palettes[@intFromBool(self.dark)].get(name) orelse fallback(name, self.dark);
    }

    pub fn install(self: *Theme, alloc: Allocator, json: ?[]const u8, bad: *[]const u8) !void {
        var next = Theme{ .dark = self.dark, .reduce_motion = self.reduce_motion };
        errdefer next.deinit();
        if (json) |bytes| {
            next.arena = .init(alloc);
            const a = next.arena.?.allocator();
            const Doc = struct { cssVars: struct {
                theme: ?std.json.Value = null,
                light: ?std.json.Value = null,
                dark: ?std.json.Value = null,
            } };
            const vars = (try std.json.parseFromSliceLeaky(Doc, a, bytes, .{ .ignore_unknown_fields = true, .allocate = .alloc_always })).cssVars;
            for (&next.palettes, 0..) |*palette, i| {
                var raw: std.StringHashMapUnmanaged([]const u8) = .empty;
                for ([_]?std.json.Value{ vars.theme, if (i == 0) vars.light else vars.dark }) |part| {
                    const obj = part orelse continue;
                    if (obj != .object) return error.InvalidPalette;
                    var it = obj.object.iterator();
                    while (it.next()) |kv| {
                        if (kv.value_ptr.* != .string) return error.InvalidToken;
                        try raw.put(a, kv.key_ptr.*, kv.value_ptr.string);
                    }
                }
                var keys = raw.keyIterator();
                while (keys.next()) |ptr| {
                    const name = ptr.*;
                    const token = resolve(raw, name, i == 1) orelse {
                        // Keep the diagnostic valid after the temporary arena is dropped.
                        bad.* = try alloc.dupe(u8, name);
                        return error.InvalidToken;
                    };
                    const other = next.palettes[0].get(name) orelse fallback(name, false);
                    if (other) |value| if (std.meta.activeTag(value) != std.meta.activeTag(token)) {
                        bad.* = try alloc.dupe(u8, name);
                        return error.InconsistentToken;
                    };
                    try palette.put(a, name, token);
                }
            }
        }
        self.deinit();
        self.* = next;
    }
};

fn resolve(raw: std.StringHashMapUnmanaged([]const u8), key: []const u8, dark: bool) ?Token {
    var name = key;
    for (0..64) |_| {
        const value = std.mem.trim(u8, raw.get(name) orelse return fallback(name, dark), " \t\n\r");
        if (std.mem.startsWith(u8, value, "var(--") and std.mem.endsWith(u8, value, ")")) {
            name = value[6 .. value.len - 1];
            continue;
        }
        if (std.mem.startsWith(u8, name, "font-") and !std.mem.startsWith(u8, name, "font-weight-")) {
            const first = value[0 .. std.mem.indexOfScalar(u8, value, ',') orelse value.len];
            return .{ .font = std.mem.trim(u8, first, " \t\"'") };
        }
        if (value.len == 0) return null;
        if (value[0] == '#') {
            var color: u32 = 0;
            const short = value.len == 4 or value.len == 5;
            if (!short and value.len != 7 and value.len != 9) return null;
            for (value[1..]) |c| {
                const n: u32 = std.fmt.charToDigit(c, 16) catch return null;
                color = if (short) (color << 8) | (n * 17) else (color << 4) | n;
            }
            return .{ .color = if (value.len == 4 or value.len == 7) (color << 8) | 255 else color };
        }
        if (eq(u8, value, "transparent")) return .{ .color = 0 };
        const rem = std.mem.endsWith(u8, value, "rem");
        const end = if (rem) value.len - 3 else if (std.mem.endsWith(u8, value, "px")) value.len - 2 else value.len;
        const points = (std.fmt.parseFloat(f32, value[0..end]) catch return null) * @as(f32, if (rem) 16 else 1);
        return if (std.math.isFinite(points)) .{ .number = points } else null;
    }
    return null;
}

test "themes resolve per scheme and failed replacements keep previous tokens" {
    const a = std.testing.allocator;
    var t = Theme{};
    defer t.deinit();
    var bad: []const u8 = "";
    defer a.free(bad);
    try t.install(a,
        \\{"cssVars":{"theme":{"radius":"0.75rem","link":"var(--brand)"},"light":{"brand":"#f80"},"dark":{"brand":"#abab22ee"}}}
    , &bad);
    try std.testing.expectEqual(@as(u32, 0xff8800ff), t.get("link").?.color);
    try std.testing.expectEqual(@as(f32, 12), t.get("radius").?.number);
    t.dark = true;
    try std.testing.expectError(error.InvalidToken, t.install(a,
        \\{"cssVars":{"theme":{"loop":"var(--loop)"}}}
    , &bad));
    try std.testing.expectEqualStrings("loop", bad);
    try std.testing.expectEqual(@as(u32, 0xabab22ee), t.get("link").?.color);
}
