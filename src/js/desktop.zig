//! The engine stores JS promises by ID. Only owned command data travels to
//! the main thread. A rejected reload never publishes its queued commands.
const std = @import("std");
const files = @import("files.zig");
const system = @import("../core/desktop.zig");
const Runtime = @import("quickjs.zig").QuickJsRuntime;
const Allocator = std.mem.Allocator;
pub const Answer = *const fn (*anyopaque, u32, i32, [*]const u8, usize) callconv(.c) void;

// Kept on the VM thread. Native contexts outlive Pending, with outstanding
// requests cancelled by the context's own destructor on reload or shutdown.
pub const Recipient = union(enum) {
    discard,
    js: *anyopaque,
    file: *anyopaque,
    native: struct { context: *anyopaque, token: u32, answer: Answer },
};
const Task = struct { recipient: Recipient, bytes: usize, op: system.Op };

extern fn qjs_desktop_finish(handle: *anyopaque, status: i32, value: ?[*]const u8, len: usize, width: u32, height: u32, pick: ?*anyopaque) void;

pub const Pending = struct {
    tasks: std.AutoHashMapUnmanaged(u64, Task) = .empty,
    bytes: usize = 0,
    image_reads: usize = 0,

    pub fn deinit(self: *Pending, a: Allocator) void {
        var it = self.tasks.valueIterator();
        while (it.next()) |task| switch (task.recipient) {
            .js => |handle| qjs_desktop_finish(handle, 0, null, 0, 0, 0, null),
            .file => |handle| files.finishDesktop(handle, null),
            else => {},
        };
        self.tasks.deinit(a);
    }

    // NSH has already delivered a dismissed answer. Forget the recipient
    // before AppKit ends the sheet so a racing user reply becomes a no-op.
    pub fn closeAlert(self: *Pending, rt: *Runtime, context: *anyopaque, token: u32) !void {
        var it = self.tasks.iterator();
        while (it.next()) |entry| {
            const task = entry.value_ptr.*;
            if (task.op != .alert or task.recipient != .native) continue;
            const dest = task.recipient.native;
            if (dest.context != context or dest.token != token) continue;
            const id = entry.key_ptr.*;
            try rt.core.commands.append(rt.core.alloc, .{ .id = id, .op = .close_alert, .value = "", .extra = "" });
            self.bytes -= task.bytes;
            _ = self.tasks.remove(id);
            return;
        }
    }

    pub fn resolve(self: *Pending, reply: system.Reply) void {
        const task = (self.tasks.fetchRemove(reply.id) orelse return).value;
        self.bytes -= task.bytes;
        if (task.op == .read_image) self.image_reads -= 1;
        switch (task.recipient) {
            .discard => {},
            .file => |handle| files.finishDesktop(handle, reply),
            .js => |handle| qjs_desktop_finish(handle, reply.status, reply.value.ptr, reply.value.len, reply.width, reply.height, if (reply.pick) |p| p.data else null),
            .native => |dest| dest.answer(dest.context, dest.token, reply.status, reply.value.ptr, reply.value.len),
        }
    }

    pub fn start(self: *Pending, rt: *Runtime, id: u64, recipient: Recipient, op: system.Op, value: []const u8, html: []const u8) !void {
        const scheme = if (op == .open_url) try system.urlScheme(value) else null;
        if (op == .open_path or op == .reveal_path or op == .move_to_trash) {
            if (recipient != .file) return error.AccessDenied;
        } else if (rt.core.assets) |assets| if (assets.desktop) |rules| {
            const allowed = switch (op) {
                .alert, .dismiss_keyboard, .announce, .screen_color => true,
                .pick_files, .pick_images, .pick_save_path => rules.value.picker,
                .login_status, .login_set, .register_shortcut => rules.value.application,
                .open_url => rules.value.allows(scheme.?),
                .notification => rules.value.notifications,
                else => rules.value.clipboard,
            };
            if (!allowed) return error.AccessDenied;
        };
        if (rt.sink == null or !rt.sink.?.vtable.desktop) return error.Unavailable;
        const bytes = value.len + html.len;
        if (self.tasks.count() >= 256 or bytes + self.bytes > 64 * 1024 * 1024) return error.Quota;
        // A read retains a pasteboard snapshot until the worker has encoded it.
        if (op == .read_image and self.image_reads >= 4) return error.Quota;
        const a = rt.core.alloc;
        var extra = html;
        const first = if (op == .write_image) image: {
            if (!std.mem.startsWith(u8, value, "data:image/")) return error.InvalidImage;
            const mime, const encoded = std.mem.cut(u8, value[5..], ";base64,") orelse return error.InvalidImage;
            if (mime.len > 64 or encoded.len == 0) return error.InvalidImage;
            extra = mime;
            const decoder = std.base64.standard.Decoder;
            const size = decoder.calcSizeForSlice(encoded) catch return error.InvalidImage;
            if (size > 48 * 1024 * 1024) return error.Quota;
            const out = try a.alloc(u8, size);
            errdefer a.free(out);
            decoder.decode(out, encoded) catch return error.InvalidImage;
            break :image out;
        } else try a.dupe(u8, value);
        errdefer a.free(first);
        const second = try a.dupe(u8, extra);
        errdefer a.free(second);
        try self.tasks.ensureUnusedCapacity(rt.alloc, 1);
        try rt.core.commands.append(rt.core.alloc, .{ .id = id, .op = op, .value = first, .extra = second });
        self.tasks.putAssumeCapacity(id, .{ .recipient = recipient, .bytes = bytes, .op = op });
        if (op == .read_image) self.image_reads += 1;
        self.bytes += bytes;
    }
};
