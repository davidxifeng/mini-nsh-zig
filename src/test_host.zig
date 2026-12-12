//! JSON-only subset of nsh/test host.handlers. Attached to a single test VM,
//! after the same name and manifest checks as an embedded host.
const std = @import("std");
const Value = std.json.Value;
const Bytes = []const u8;
const Message = struct { name: Bytes, data: Value };
const Host = @This();

arena: std.mem.Allocator,
answers: std.StringHashMapUnmanaged(Bytes) = .empty,
calls: std.ArrayList(Message) = .empty,
posts: std.ArrayList(Message) = .empty,

pub fn init(arena: std.mem.Allocator, raw: Bytes) !*Host {
    const parsed = try std.json.parseFromSliceLeaky(Value, arena, raw, .{});
    if (parsed != .object) return error.InvalidHostHandlers;
    const result = try arena.create(Host);
    result.* = .{ .arena = arena };
    var iter = parsed.object.iterator();
    while (iter.next()) |entry| {
        if (!@import("mini_nsh").core.host.validName(entry.key_ptr.*)) return error.InvalidHostHandlers;
        try result.answers.put(arena, entry.key_ptr.*, try std.json.Stringify.valueAlloc(arena, entry.value_ptr.*, .{}));
    }
    return result;
}

pub fn send(ptr: *anyopaque, _: std.mem.Allocator, post: bool, name: Bytes, json: Bytes) !Bytes {
    const self: *Host = @ptrCast(@alignCast(ptr));
    const messages = if (post) &self.posts else &self.calls;
    // The QuickJS strings expire when the native callback returns.
    try messages.append(self.arena, .{
        .name = try self.arena.dupe(u8, name),
        .data = try std.json.parseFromSliceLeaky(Value, self.arena, json, .{ .allocate = .alloc_always }),
    });
    if (post) return "null";
    return self.answers.get(name) orelse error.UnknownHostHandler;
}

pub fn expect(self: *Host, post: bool, raw: Bytes) !void {
    const actual = if (post) self.posts.items else self.calls.items;
    const expected = try std.json.parseFromSliceLeaky([]const Message, self.arena, raw, .{});
    if (expected.len == actual.len) {
        for (actual, expected) |a, b| {
            if (!std.mem.eql(u8, a.name, b.name) or !equal(a.data, b.data)) break;
        } else return;
    }
    std.debug.print("[test] expected host {s} {s}, got {f}\n", .{ if (post) "posts" else "calls", raw, std.json.fmt(actual, .{}) });
    return error.HostMessageMismatch;
}

// Order matters for arrays and the message history, but not object members.
pub fn equal(a: Value, b: Value) bool {
    // JS exposes a single number type. Compare integral floats exactly
    // without rounding a potentially large integer to the nearest double.
    if (a == .float and b == .integer) return equal(b, a);
    if (a == .integer and b == .float) {
        const n = b.float;
        return n >= -0x1p63 and n < 0x1p63 and @trunc(n) == n and a.integer == @as(i64, @intFromFloat(n));
    }
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    switch (a) {
        .object => |obj| {
            if (obj.count() != b.object.count()) return false;
            var it = obj.iterator();
            while (it.next()) |entry| {
                if (!equal(entry.value_ptr.*, b.object.get(entry.key_ptr.*) orelse return false)) return false;
            }
        },
        .array => |arr| {
            if (arr.items.len != b.array.items.len) return false;
            for (arr.items, b.array.items) |x, y| if (!equal(x, y)) return false;
        },
        .string => |s| return std.mem.eql(u8, s, b.string),
        .number_string => |s| return std.mem.eql(u8, s, b.number_string),
        .null => {},
        .bool => |v| return v == b.bool,
        .integer => |v| return v == b.integer,
        .float => |v| return v == b.float,
    }
    return true;
}
