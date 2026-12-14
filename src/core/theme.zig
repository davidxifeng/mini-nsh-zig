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

/// Immutable utility configuration belongs to the archive. A token or
/// appearance change can replace both cssVars palettes without reparsing it.
pub const Utilities = struct {
    spacing: f32 = 4,
    rem: f32 = 16,
    colors: std.StringHashMapUnmanaged(u32) = .empty,
    container: std.StringHashMapUnmanaged(f32) = .empty,
    breakpoints: std.StringHashMapUnmanaged(f32) = .empty,
    radius: std.StringHashMapUnmanaged(f32) = .empty,
    tracking: std.StringHashMapUnmanaged(f32) = .empty,
    fontSize: std.StringHashMapUnmanaged([2]f32) = .empty,
    fontFamily: std.StringHashMapUnmanaged([]const u8) = .empty,

    fn number(value: std.json.Value) ?f32 {
        const n: f32 = switch (value) {
            .integer => |v| @floatFromInt(v),
            .float => |v| @floatCast(v),
            else => return null,
        };
        return if (std.math.isFinite(n)) n else null;
    }

    fn addColor(self: *Utilities, a: Allocator, key: []const u8, value: std.json.Value) !void {
        if (value == .string) {
            if (@import("css_color.zig").parse(value.string)) |rgba| {
                try self.colors.put(a, key, rgba);
                return;
            }
        }
        std.log.warn("tailwind.colors.{s} must be a CSS color", .{key});
    }

    pub fn init(a: Allocator, bytes: []const u8) !Utilities {
        var out = Utilities{};
        const value = try std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{});
        if (value != .object) {
            std.log.warn("tailwind must be an object", .{});
            return out;
        }
        var fields = value.object.iterator();
        next: while (fields.next()) |field| {
            const key = field.key_ptr.*;
            const v = field.value_ptr.*;
            inline for (.{ "spacing", "rem" }) |k| {
                if (eq(u8, key, k)) {
                    if (number(v)) |n| @field(out, k) = n else std.log.warn("tailwind.{s} must be a number", .{k});
                    continue :next;
                }
            }
            if (v == .object) {
                inline for (.{ "colors", "radius", "container", "breakpoints", "tracking", "fontSize", "fontFamily" }) |k| {
                    if (eq(u8, key, k)) {
                        var entries = v.object.iterator();
                        while (entries.next()) |entry| {
                            const name = entry.key_ptr.*;
                            const item = entry.value_ptr.*;
                            if (comptime eq(u8, k, "colors")) {
                                if (item == .object) {
                                    var shades = item.object.iterator();
                                    while (shades.next()) |pair| {
                                        const shade = pair.key_ptr.*;
                                        const full = if (eq(u8, shade, "DEFAULT")) name else try std.fmt.allocPrint(a, "{s}-{s}", .{ name, shade });
                                        try out.addColor(a, full, pair.value_ptr.*);
                                    }
                                } else try out.addColor(a, name, item);
                                continue;
                            } else if (comptime eq(u8, k, "fontSize")) {
                                if (number(item)) |size| {
                                    try out.fontSize.put(a, name, .{ size, 0 });
                                    continue;
                                }
                                if (item == .array and item.array.items.len == 2) {
                                    const pair = item.array.items;
                                    if (number(pair[0])) |size| if (number(pair[1])) |height| {
                                        if (std.math.isFinite(size * height)) {
                                            try out.fontSize.put(a, name, .{ size, size * height });
                                            continue;
                                        }
                                    };
                                }
                            } else if (comptime eq(u8, k, "fontFamily")) {
                                if (item == .string) {
                                    try out.fontFamily.put(a, name, item.string);
                                    continue;
                                }
                            } else if (number(item)) |n| {
                                try @field(out, k).put(a, name, n);
                                continue;
                            }
                            std.log.warn("invalid tailwind.{s}.{s}", .{ k, name });
                        }
                        continue :next;
                    }
                }
            }
            std.log.warn("unsupported tailwind setting {s}", .{key});
        }
        return out;
    }
};

// Keep CSS dimensions with the resolved value in the per-appearance cache.
// token() and generated declarations continue to expose a single number type.
const Resolved = struct {
    value: Token,
    unitless: bool = false,

    fn builtin(name: []const u8, dark: bool) ?Resolved {
        return .{ .value = fallback(name, dark) orelse return null };
    }
};

pub const Theme = struct {
    utilities: *const Utilities = &.{},
    arena: ?std.heap.ArenaAllocator = null,
    palettes: [2]std.StringHashMapUnmanaged(Resolved) = .{ .empty, .empty },
    dark: bool = false,
    reduce_motion: bool = false,

    pub fn deinit(self: *Theme) void {
        if (self.arena) |*a| a.deinit();
        self.* = .{};
    }

    pub fn get(self: *const Theme, name: []const u8) ?Token {
        return (self.lookup(name, self.dark) orelse return null).value;
    }

    fn lookup(self: *const Theme, name: []const u8, dark: bool) ?Resolved {
        return self.palettes[@intFromBool(dark)].get(name) orelse Resolved.builtin(name, dark);
    }

    pub fn lineHeight(self: *const Theme, step: []const u8, size: f32) ?f32 {
        if (self.palettes[@intFromBool(self.dark)].count() == 0) return null;
        var buf: [256]u8 = undefined;
        const name = std.fmt.bufPrint(&buf, "{s}--line-height", .{step}) catch return null;
        const entry = self.lookup(name, self.dark) orelse return null;
        if (entry.value != .number or entry.value.number < 0) return null;
        const height = if (entry.unitless) entry.value.number * size else entry.value.number;
        return if (std.math.isFinite(height)) height else null;
    }

    /// Match token()'s JS representation, including a missing scheme.
    /// All temporary allocations belong to the CLI's generation arena.
    pub fn declarations(self: *const Theme, arena: Allocator) ![]const u8 {
        var names: std.StringHashMapUnmanaged(void) = .empty;
        for (defaults.keys()) |name| try names.put(arena, name, {});
        try names.put(arena, "radius", {});
        for (&self.palettes) |*palette| {
            var it = palette.keyIterator();
            while (it.next()) |name| try names.put(arena, name.*, {});
        }
        const sorted = try arena.alloc([]const u8, names.count());
        var it = names.keyIterator();
        for (sorted) |*slot| slot.* = it.next().?.*;
        std.mem.sort([]const u8, sorted, {}, struct {
            fn less(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.less);
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(arena, "import \"nsh\";\n\ndeclare module \"nsh\" {\n  interface Tokens {\n");
        for (sorted) |name| {
            const light = self.lookup(name, false);
            const dark = self.lookup(name, true);
            const kind: []const u8 = switch ((light orelse dark.?).value) {
                .color, .font => "string",
                .number => "number",
            };
            try out.print(arena, "    {f}: {s}{s};\n", .{
                std.json.fmt(name, .{}), kind, if (light == null or dark == null) " | undefined" else "",
            });
        }
        try out.appendSlice(arena, "  }\n}\n");
        return out.items;
    }

    pub fn install(self: *Theme, alloc: Allocator, json: ?[]const u8, bad: *[]const u8) !void {
        var next = Theme{ .utilities = self.utilities, .dark = self.dark, .reduce_motion = self.reduce_motion };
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
                try palette.ensureTotalCapacity(a, raw.count());
                var source = Source{ .raw = &raw, .cache = palette, .dark = i == 1 };
                var keys = raw.keyIterator();
                while (keys.next()) |ptr| {
                    const name = ptr.*;
                    const token = source.resolve(name) orelse {
                        // Keep the diagnostic valid after the temporary arena is dropped.
                        bad.* = try alloc.dupe(u8, name);
                        return error.InvalidToken;
                    };
                    const other = next.lookup(name, false);
                    if (other) |value| if (std.meta.activeTag(value.value) != std.meta.activeTag(token.value)) {
                        bad.* = try alloc.dupe(u8, name);
                        return error.InconsistentToken;
                    };
                }
            }
        }
        self.deinit();
        self.* = next;
    }
};

// A palette is compiled once per appearance, including forward
// references. Resolve each token at most once, never expand strings.
const Source = struct {
    raw: *const std.StringHashMapUnmanaged([]const u8),
    cache: *std.StringHashMapUnmanaged(Resolved),
    dark: bool,
    depth: usize = 0,

    fn resolve(self: *Source, name: []const u8) ?Resolved {
        if (self.cache.get(name)) |found| return found;
        const entry = self.raw.getEntry(name) orelse return Resolved.builtin(name, self.dark);
        if (self.depth >= 64) return null;
        self.depth += 1;
        defer self.depth -= 1;
        const token = self.evaluate(name, std.mem.trim(u8, entry.value_ptr.*, " \t\n\r")) orelse return null;
        self.cache.putAssumeCapacity(entry.key_ptr.*, token);
        return token;
    }

    fn evaluate(self: *Source, name: []const u8, value: []const u8) ?Resolved {
        if (value.len == 0) return null;
        if (std.mem.startsWith(u8, value, "var(--") and std.mem.endsWith(u8, value, ")"))
            return self.resolve(value[6 .. value.len - 1]);
        if (std.mem.startsWith(u8, name, "font-") and !std.mem.startsWith(u8, name, "font-weight-")) {
            const first = value[0 .. std.mem.indexOfScalar(u8, value, ',') orelse value.len];
            return .{ .value = .{ .font = std.mem.trim(u8, first, " \t\"'") } };
        }
        if (@import("css_color.zig").parse(value)) |color| return .{ .value = .{ .color = color } };
        const q = expression(value, .{ .source = self }) orelse return null;
        return .{ .value = .{ .number = q.n }, .unitless = !q.length };
    }
};

const Lookup = union(enum) {
    source: *Source,
    palette: *const Theme,
    fn read(self: Lookup, name: []const u8) ?Quantity {
        const token = (switch (self) {
            .source => |s| s.resolve(name),
            .palette => |p| p.lookup(name, p.dark),
        }) orelse return null;
        return if (token.value == .number) .{ .n = token.value.number, .length = !token.unitless } else null;
    }
};

pub fn classLength(palette: *const Theme, value: []const u8) ?f32 {
    const q = expression(value, .{ .palette = palette }) orelse return null;
    return if (q.length) q.n else null;
}

const Quantity = struct { n: f32, length: bool };
const Expression = struct {
    rest: []const u8,
    lookup: Lookup,
    fn take(self: *Expression, needle: []const u8) bool {
        self.rest = std.mem.cutPrefix(u8, self.rest, needle) orelse return false;
        return true;
    }
    fn space(self: *Expression) bool {
        const before = self.rest.len;
        self.rest = std.mem.trimStart(u8, self.rest, " \t\n\r_");
        return self.rest.len != before;
    }
    fn atom(self: *Expression) ?Quantity {
        _ = self.space();
        if (self.take("var(--")) {
            const key, const suffix = std.mem.cut(u8, self.rest, ")") orelse return null;
            self.rest = suffix;
            return self.lookup.read(key);
        }
        var end: usize = 0;
        if (self.rest.len > 0 and (self.rest[0] == '-' or self.rest[0] == '+')) end += 1;
        while (end < self.rest.len and (std.ascii.isDigit(self.rest[end]) or self.rest[end] == '.')) end += 1;
        const n = std.fmt.parseFloat(f32, self.rest[0..end]) catch return null;
        self.rest = self.rest[end..];
        if (self.take("rem")) return .{ .n = n * (if (self.lookup == .palette) self.lookup.palette.utilities.rem else 16), .length = true };
        return .{ .n = n, .length = self.take("px") };
    }
    fn term(self: *Expression) ?Quantity {
        var q = self.atom() orelse return null;
        var scaled = false;
        while (true) {
            const left = self.space();
            if (self.rest.len == 0 or self.rest[0] == ',' or self.rest[0] == ')') return q;
            const op = self.rest[0];
            self.rest = self.rest[1..];
            const right = self.space();
            const rhs = self.atom() orelse return null;
            switch (op) {
                '+', '-' => {
                    if (scaled or left != right or (self.lookup == .palette and (!q.length or !rhs.length))) return null;
                    q.length = q.length or rhs.length;
                    q.n += if (op == '+') rhs.n else -rhs.n;
                    _ = self.space();
                    return q;
                },
                '*' => {
                    if (self.lookup == .palette and q.length == rhs.length) return null;
                    q.n *= rhs.n;
                    q.length = q.length or rhs.length;
                },
                '/' => {
                    if (rhs.n == 0 or (self.lookup == .palette and (!q.length or rhs.length))) return null;
                    q.length = q.length != rhs.length;
                    q.n /= rhs.n;
                },
                else => return null,
            }
            if (!std.math.isFinite(q.n)) return null;
            scaled = true;
        }
    }
};

fn expression(value: []const u8, lookup: Lookup) ?Quantity {
    var parser = Expression{ .rest = value, .lookup = lookup };
    const clamp = parser.take("clamp(");
    const calc = !clamp and parser.take("calc(");
    var q = if (clamp or calc) parser.term() orelse return null else parser.atom() orelse return null;
    if (clamp) {
        if (!parser.take(",")) return null;
        const preferred = parser.term() orelse return null;
        if (!parser.take(",")) return null;
        const hi = parser.term() orelse return null;
        if (q.length != preferred.length or q.length != hi.length) return null;
        q.n = @max(q.n, @min(preferred.n, hi.n));
    }
    if ((clamp or calc) and !parser.take(")")) return null;
    if (parser.rest.len != 0 or !std.math.isFinite(q.n)) return null;
    return q;
}

test "derived numbers are resolved per appearance and class arithmetic is dimension checked" {
    var palette = Theme{};
    defer palette.deinit();
    var bad: []const u8 = "";
    try palette.install(std.testing.allocator,
        \\{"cssVars":{"theme":{"radius-sm":"calc(var(--radius) - 4px)","floor":"clamp(0px, var(--radius) - 16px, 4px)","radius":"0.625rem"},"dark":{"radius":"12px"}}}
    , &bad);
    try std.testing.expectEqual(6, palette.get("radius-sm").?.number);
    try std.testing.expectEqual(0, palette.get("floor").?.number);
    palette.dark = true;
    try std.testing.expectEqual(8, palette.get("radius-sm").?.number);
    try std.testing.expectEqual(9, classLength(&palette, "calc(var(--radius)*3/4)").?);
    for ([_][]const u8{ "calc(3px / 0)", "calc(1px*2px)", "calc(100% - 3px)", "calc(3px -1px)", "calc(2px+3)", "var(--missing)" }) |v|
        try std.testing.expectEqual(null, classLength(&palette, v));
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
