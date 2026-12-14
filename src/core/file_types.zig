//! Document declarations are independent of URL schemes and filesystem grants.
const std = @import("std");
const Str = []const u8;
const Allocator = std.mem.Allocator;
const Value = std.json.Value;

pub const Kind = struct {
    name: Str,
    extensions: []const Str,
    mime_types: []const Str,
    content_types: []const Str,
    editor: bool,
};

const Field = enum { extensions, mimeTypes, contentTypes };

fn valid(field: Field, s: Str) bool {
    if (s.len == 0) return false;
    if (field == .mimeTypes) {
        const slash = std.mem.indexOfScalar(u8, s, '/') orelse return false;
        return slash != 0 and slash + 1 < s.len and std.mem.indexOfAny(u8, s, " \t\n\r\x0b\x0c;") == null;
    }
    if (field == .extensions and s[0] == '.') return false;
    for (s) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-' and !(field == .extensions and c == '_')) return false;
    }
    return true;
}

fn list(a: Allocator, obj: Value, field: Field) !?[]const Str {
    const values = obj.object.get(@tagName(field)) orelse return &.{};
    if (values != .array) return null;
    var items: std.ArrayList(Str) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(a);
    for (values.array.items) |v| {
        if (v != .string or !valid(field, v.string)) return null;
        const key = try std.ascii.allocLowerString(a, v.string);
        if (!(try seen.getOrPut(a, key)).found_existing)
            try items.append(a, if (field == .extensions) key else v.string);
    }
    return items.items;
}

// Both the packager and the archive use the same checked set. As in NSH,
// ignore an invalid entry in its entirety, including any valid fields.
pub fn parse(arena: Allocator, input: Value) ![]const Kind {
    if (input != .array) return &.{};
    var result: std.ArrayList(Kind) = .empty;
    for (input.array.items) |obj| {
        if (obj != .object) continue;
        const name = obj.object.get("name") orelse continue;
        if (name != .string) continue;
        const title = std.mem.trim(u8, name.string, &std.ascii.whitespace);
        if (title.len == 0) continue;
        const role = obj.object.get("role") orelse Value{ .string = "viewer" };
        if (role != .string) continue;
        const editor = std.mem.eql(u8, role.string, "editor");
        if (!editor and !std.mem.eql(u8, role.string, "viewer")) continue;
        const extensions = try list(arena, obj, .extensions) orelse continue;
        const content = try list(arena, obj, .contentTypes) orelse continue;
        if (extensions.len + content.len == 0) continue;
        try result.append(arena, .{
            .name = title,
            .extensions = extensions,
            .content_types = content,
            .mime_types = try list(arena, obj, .mimeTypes) orelse continue,
            .editor = editor,
        });
    }
    return result.items;
}
