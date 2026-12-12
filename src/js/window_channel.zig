//! One main engine serves requests from a retained secondary engine.
//! Methods run on the embedding thread. Replies and events always cross
//! the engine queue, so application code cannot re-enter the other VM.
const std = @import("std");
const host = @import("../core/host.zig");
const Engine = @import("../core/engine.zig").Engine;
const qjs = @import("quickjs.zig");
const Bytes = []const u8;
const Value = std.json.Value;
const Allocator = std.mem.Allocator;
const Channel = @This();
const Item = struct { id: u32, data: Bytes };

alloc: Allocator,
name: Bytes,
main_adapter: qjs.NativeAdapter = undefined,
child_adapter: qjs.NativeAdapter = undefined,
port: ?Engine.HostPort = null,
open: bool = false,
state: ?Bytes = null,
title: ?[:0]const u8 = null,
queue: std.ArrayList(Item) = .empty,
pending: std.AutoHashMapUnmanaged(u32, u64) = .empty,
next: u32 = 1,

pub fn deinit(self: *Channel) void {
    if (self.state) |data| self.alloc.free(data);
    if (self.title) |title| self.alloc.free(title);
    self.clear();
    self.queue.deinit(self.alloc);
    self.pending.deinit(self.alloc);
}

pub const Role = enum { main, child };

pub fn bind(self: *Channel, role: Role, rt: *qjs.QuickJsRuntime, module: [:0]const u8, name: [:0]const u8) !void {
    const adapter = if (role == .main) &self.main_adapter else &self.child_adapter;
    adapter.* = .{ .ptr = self, .invoke = if (role == .main) invoke else childInvoke };
    try rt.bindNative(module, name, adapter);
}

fn childInvoke(ptr: *anyopaque, arena: Allocator, name: Bytes, raw: Bytes) !?Bytes {
    if (!std.mem.eql(u8, name, "close") and !std.mem.eql(u8, name, "isOpen")) return error.MainWindowRequired;
    return invoke(ptr, arena, name, raw);
}

pub fn attach(self: *Channel, engine: *Engine, rt: *qjs.QuickJsRuntime) void {
    self.port = engine.hostPort();
    rt.channel.async_handler = .{ .ptr = self, .send = send, .cancel = cancel };
}

fn send(ptr: *anyopaque, req: host.Request) !?Bytes {
    const self: *Channel = @ptrCast(@alignCast(ptr));
    if (!std.mem.eql(u8, req.name, self.name)) return error.UnknownWindowHandler;
    const ticket = req.id orelse return error.CallRequired;
    if (self.pending.count() >= host.max_pending) return error.WindowQueueFull;
    while (self.next == 0 or self.pending.contains(self.next)) self.next +%= 1;
    const id = self.next;
    self.next +%= 1;
    const data = try self.alloc.dupe(u8, req.data);
    errdefer self.alloc.free(data);
    try self.pending.put(self.alloc, id, ticket);
    errdefer _ = self.pending.remove(id);
    try self.queue.append(self.alloc, .{ .id = id, .data = data });
    return null;
}

fn cancel(ptr: *anyopaque, ticket: u64) void {
    const self: *Channel = @ptrCast(@alignCast(ptr));
    var it = self.pending.iterator();
    while (it.next()) |pair| {
        if (pair.value_ptr.* != ticket) continue;
        const id = pair.key_ptr.*;
        _ = self.pending.remove(id);
        for (self.queue.items, 0..) |item, i| {
            if (item.id != id) continue;
            self.alloc.free(self.queue.orderedRemove(i).data);
            break;
        }
        break;
    }
}

fn clear(self: *Channel) void {
    for (self.queue.items) |item| self.alloc.free(item.data);
    self.queue.clearRetainingCapacity();
}

fn notify(self: *Channel, name: Bytes, json: Bytes) !void {
    if (self.port) |port| try port.send(.{ .kind = .event, .name = name, .data = json });
}

fn invoke(ptr: *anyopaque, arena: Allocator, name: Bytes, raw: Bytes) !?Bytes {
    const self: *Channel = @ptrCast(@alignCast(ptr));
    const eq = std.mem.eql;
    if (eq(u8, name, "isOpen")) return if (self.open) "true" else "false";
    if (eq(u8, name, "close")) {
        self.open = false;
        try self.notify("visibility", "false");
        return null;
    }
    if (eq(u8, name, "takeRequests")) {
        if (self.queue.items.len == 0) return "[]";
        const json = try std.json.Stringify.valueAlloc(arena, self.queue.items, .{});
        self.clear();
        return json;
    }
    const args = try std.json.parseFromSliceLeaky([]const Value, arena, raw, .{});
    if (eq(u8, name, "reply")) {
        if (args.len != 3 or args[0] != .integer or args[1] != .string or (args[2] != .null and args[2] != .string)) return error.InvalidWindowReply;
        const id = std.math.cast(u32, args[0].integer) orelse return error.InvalidWindowReply;
        const ticket = self.pending.get(id) orelse return null;
        const port = self.port orelse return error.WindowUnavailable;
        const failed = args[2] == .string;
        try port.send(.{ .kind = if (failed) .reject else .resolve, .id = ticket, .data = if (failed) args[2].string else args[1].string });
        _ = self.pending.remove(id);
        return null;
    }
    const opening = eq(u8, name, "open");
    if (!opening and !eq(u8, name, "publish")) return error.UnknownWindowMethod;
    const index: usize = @intFromBool(opening);
    if (args.len != index + 1 or args[0] != .string or args[index] != .string) return error.InvalidWindowState;
    const state = args[index].string;
    if (!try std.json.validate(arena, state)) return error.InvalidWindowState;
    if (opening) {
        const title = try self.alloc.dupeSentinel(u8, args[0].string, 0);
        if (self.title) |old| self.alloc.free(old);
        self.title = title;
    }
    const data = try self.alloc.dupe(u8, state);
    if (self.state) |old| self.alloc.free(old);
    self.state = data;
    if (opening) {
        self.open = true;
        try self.notify("open", data);
        try self.notify("visibility", "true");
    } else try self.notify("state", data);
    return null;
}

test "window channel enforces roles and drops calls cancelled before or after draining" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var channel = Channel{ .alloc = t.allocator, .name = "preferences" };
    defer channel.deinit();
    try t.expectError(error.MainWindowRequired, childInvoke(&channel, a, "reply", "[1,\"null\",null]"));
    try t.expectError(error.InvalidWindowState, invoke(&channel, a, "open", "[\"Prefs\",\"bad\"]"));
    try t.expect(!channel.open);
    _ = try invoke(&channel, a, "open", "[\"Prefs\",\"{}\"]");
    try t.expect(channel.open);
    try t.expectError(error.UnknownWindowHandler, send(&channel, .{ .name = "other", .id = 2, .data = "null" }));
    for (10..13) |id| {
        _ = try send(&channel, .{ .name = "preferences", .id = id, .data = "42" });
    }
    cancel(&channel, 11);
    try t.expectEqualStrings(
        \\[{"id":1,"data":"42"},{"id":3,"data":"42"}]
    , (try invoke(&channel, a, "takeRequests", "[]")).?);
    try t.expectEqualStrings("[]", (try invoke(&channel, a, "takeRequests", "[]")).?);
    cancel(&channel, 10);
    _ = try invoke(&channel, a, "reply", "[1,\"null\",null]");
    try t.expectEqual(1, channel.pending.count());
    _ = try childInvoke(&channel, a, "close", "[]");
    try t.expect(!channel.open);
    try t.expectEqualStrings("{}", channel.state.?);
}
