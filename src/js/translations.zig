//! Application-specific nsh/i18n types, derived from the same messages the VM sees.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Names = std.StringArrayHashMapUnmanaged(void);
const quoted = std.json.Stringify.valueAlloc;

fn less(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

fn sorted(a: Allocator, names: []const []const u8) ![]const []const u8 {
    const copy = try a.dupe([]const u8, names);
    std.mem.sort([]const u8, copy, {}, less);
    return copy;
}

fn collect(a: Allocator, names: *Names, text: []const u8) !void {
    var rest = text;
    while (std.mem.indexOf(u8, rest, "%{")) |start| {
        rest = rest[start + 2 ..];
        const end = std.mem.indexOfScalar(u8, rest, '}') orelse break;
        const name = rest[0..end];
        rest = rest[end + 1 ..];
        if (name.len == 0 or std.mem.eql(u8, name, "locale")) continue;
        for (name) |c| {
            if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') break;
        } else try names.put(a, name, {});
    }
}

pub fn declarations(a: Allocator, payload: ?[]const u8) ![]const u8 {
    const bytes = payload orelse return "export {};\n";
    const data = try std.json.parseFromSliceLeaky(struct { translations: std.json.Value }, a, bytes, .{ .ignore_unknown_fields = true });
    const locales = data.translations.object;
    var keys: std.StringArrayHashMapUnmanaged(Names) = .empty;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "import \"nsh/i18n\";\n\ndeclare module \"nsh/i18n\" {\n  interface TranslationLocales {\n");
    for (try sorted(a, locales.keys())) |tag| {
        try out.print(a, "    {s}: true;\n", .{try quoted(a, tag, .{})});
        var rows = locales.get(tag).?.object.iterator();
        while (rows.next()) |row| {
            const slot = try keys.getOrPut(a, row.key_ptr.*);
            if (!slot.found_existing) slot.value_ptr.* = .empty;
            try collect(a, slot.value_ptr, row.value_ptr.string);
        }
    }
    try out.appendSlice(a, "  }\n  interface Translations {\n");
    for (try sorted(a, keys.keys())) |key| {
        const names = keys.get(key).?.keys();
        try out.print(a, "    {s}: ", .{try quoted(a, key, .{})});
        if (names.len == 0) {
            try out.appendSlice(a, "Record<never, never>;\n");
            continue;
        }
        try out.appendSlice(a, "{ ");
        for (try sorted(a, names)) |name|
            try out.print(a, "{s}: string | number; ", .{try quoted(a, name, .{})});
        try out.appendSlice(a, "};\n");
    }
    try out.appendSlice(a, "  }\n}\n");
    return out.items;
}
