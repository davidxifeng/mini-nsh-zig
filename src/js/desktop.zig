//! The engine stores JS promises by ID. Only owned command data travels to
//! the main thread. A rejected reload never publishes its queued commands.
const std = @import("std");
const system = @import("../core/desktop.zig");
const Runtime = @import("quickjs.zig").QuickJsRuntime;
const Allocator = std.mem.Allocator;
const Task = struct { handle: *anyopaque, bytes: usize };

extern fn qjs_desktop_finish(handle: *anyopaque, status: i32, value: ?[*]const u8, len: usize) void;

pub const Pending = struct {
    tasks: std.AutoHashMapUnmanaged(u64, Task) = .empty,
    bytes: usize = 0,

    pub fn deinit(self: *Pending, a: Allocator) void {
        var it = self.tasks.valueIterator();
        while (it.next()) |task| qjs_desktop_finish(task.handle, 0, null, 0);
        self.tasks.deinit(a);
    }

    pub fn resolve(self: *Pending, reply: system.Reply) void {
        const task = (self.tasks.fetchRemove(reply.id) orelse return).value;
        self.bytes -= task.bytes;
        qjs_desktop_finish(task.handle, reply.status, reply.value.ptr, reply.value.len);
    }

    pub fn start(self: *Pending, rt: *Runtime, id: u64, handle: *anyopaque, op: system.Op, value: []const u8, html: []const u8) !void {
        const scheme = if (op == .open_url) try system.urlScheme(value) else null;
        if (rt.core.assets) |assets| if (assets.desktop) |rules| {
            const allowed = if (scheme) |s| rules.value.allows(s) else rules.value.clipboard;
            if (!allowed) return error.AccessDenied;
        };
        if (rt.sink == null or !rt.sink.?.vtable.desktop) return error.Unavailable;
        const bytes = value.len + html.len;
        if (self.tasks.count() >= 256 or bytes + self.bytes > 64 * 1024 * 1024) return error.Quota;
        const a = rt.alloc;
        const first = try a.dupe(u8, value);
        errdefer a.free(first);
        const second = try a.dupe(u8, html);
        errdefer a.free(second);
        try self.tasks.ensureUnusedCapacity(a, 1);
        try rt.core.commands.append(rt.core.alloc, .{ .id = id, .op = op, .value = first, .html = second });
        self.tasks.putAssumeCapacity(id, .{ .handle = handle, .bytes = bytes });
        self.bytes += bytes;
    }
};
