//! One main engine serves requests from a retained secondary engine.
//! Each VM may run on a different thread. Replies and events always cross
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
mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
visibility_dirty: std.atomic.Value(bool) = .init(false),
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
    _ = std.c.pthread_mutex_destroy(&self.mu);
}

pub const Role = enum { main, child };

pub fn bind(self: *Channel, role: Role, rt: *qjs.QuickJsRuntime, module: [:0]const u8, name: [:0]const u8) !void {
    const adapter = if (role == .main) &self.main_adapter else &self.child_adapter;
    adapter.* = .{ .ptr = self, .invoke = if (role == .main) invoke else childInvoke };
    try rt.bindNative(module, name, adapter);
    if (role == .child) rt.channel.async_handler = .{ .ptr = self, .send = send, .cancel = cancel };
}

fn childInvoke(ptr: *anyopaque, arena: Allocator, name: Bytes, raw: Bytes) !?Bytes {
    if (!std.mem.eql(u8, name, "close") and !std.mem.eql(u8, name, "isOpen")) return error.MainWindowRequired;
    return invoke(ptr, arena, name, raw);
}

fn lock(self: *Channel) void {
    _ = std.c.pthread_mutex_lock(&self.mu);
}

fn unlock(self: *Channel) void {
    _ = std.c.pthread_mutex_unlock(&self.mu);
}

/// Capture the initial parameters and subscribe to later state changes
/// atomically. Events arriving during child startup wait in its own queue.
pub fn connect(self: *Channel, engine: *Engine, flag: Bytes) ![:0]u8 {
    return self.connectWindow(engine, flag, false);
}

/// A replacement application starts with no requests and no open window.
/// Keep the last snapshot for an already-created but hidden settings VM.
pub fn inheritState(self: *Channel, previous: *Channel) !void {
    previous.lock();
    defer previous.unlock();
    if (previous.state) |state| self.state = try self.alloc.dupe(u8, state);
    if (previous.title) |title| self.title = try self.alloc.dupeSentinel(u8, title, 0);
    if (previous.open) self.visibility_dirty.store(true, .release);
}

pub fn connectRetained(self: *Channel, engine: *Engine, flag: Bytes) ![:0]u8 {
    return self.connectWindow(engine, flag, true);
}

fn connectWindow(self: *Channel, engine: *Engine, flag: Bytes, retained: bool) ![:0]u8 {
    const key = try std.json.Stringify.valueAlloc(self.alloc, flag, .{});
    defer self.alloc.free(key);
    self.lock();
    defer self.unlock();
    if (self.port != null) return error.WindowAlreadyConnected;
    if ((!self.open and !retained) or self.state == null) return error.ChildWindowNotOpen;
    const params = try std.fmt.allocPrintSentinel(self.alloc, "{{{s}:true,\"state\":{s}}}", .{ key, self.state.? }, 0);
    errdefer self.alloc.free(params);
    self.port = engine.hostPort();
    errdefer self.port = null;
    if (!self.open) try self.notify("visibility", "false");
    return params;
}

pub fn disconnect(self: *Channel) void {
    self.lock();
    defer self.unlock();
    self.port = null;
    self.clear();
    self.pending.clearRetainingCapacity();
}

pub const Presentation = struct { visible: bool, title: [:0]const u8 };

/// Called by the AppKit thread after a mount. No locking for ordinary frames.
pub fn takePresentation(self: *Channel) !?Presentation {
    if (!self.visibility_dirty.load(.acquire)) return null;
    self.lock();
    defer self.unlock();
    const title = try self.alloc.dupeSentinel(u8, self.title orelse "", 0);
    self.visibility_dirty.store(false, .release);
    return .{ .visible = self.open, .title = title };
}

pub fn close(self: *Channel) !void {
    self.lock();
    defer self.unlock();
    try self.closeLocked();
}

fn closeLocked(self: *Channel) !void {
    if (!self.open) return;
    self.open = false;
    self.visibility_dirty.store(true, .release);
    try self.notify("visibility", "false");
}

fn send(ptr: *anyopaque, req: host.Request) !?Bytes {
    const self: *Channel = @ptrCast(@alignCast(ptr));
    self.lock();
    defer self.unlock();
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
    self.lock();
    defer self.unlock();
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
    self.lock();
    defer self.unlock();
    const eq = std.mem.eql;
    if (eq(u8, name, "isOpen")) return if (self.open) "true" else "false";
    if (eq(u8, name, "close")) {
        try self.closeLocked();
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
        self.visibility_dirty.store(true, .release);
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
    _ = try send(&channel, .{ .name = "preferences", .id = 99, .data = "null" });
    channel.disconnect();
    try t.expectEqual(0, channel.pending.count());
    try t.expectEqual(0, channel.queue.items.len);
    _ = try invoke(&channel, a, "reply", "[3,\"null\",null]");
}
