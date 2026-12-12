//! Delivered only to storage observers in other engines. A null key clears
//! all entries. A null value removes the key. Empty strings are values.
const std = @import("std");
const Bytes = []const u8;
const Change = @This();

key: ?Bytes,
value: ?Bytes,
through: u32,

pub const Sink = struct {
    ptr: *anyopaque,
    send: *const fn (*anyopaque, Change) void,
};

pub fn clone(self: Change, alloc: std.mem.Allocator) !Change {
    const key = if (self.key) |k| try alloc.dupe(u8, k) else null;
    errdefer if (key) |k| alloc.free(k);
    return .{
        .key = key,
        .value = if (self.value) |v| try alloc.dupe(u8, v) else null,
        .through = self.through,
    };
}

pub fn deinit(self: Change, alloc: std.mem.Allocator) void {
    if (self.key) |k| alloc.free(k);
    if (self.value) |v| alloc.free(v);
}
