//! The embedding application supplies the handler. An archive only declares
//! which names it requests. The handler decides which operations it serves.
const std = @import("std");
const Bytes = []const u8;

pub const max_pending = 1024;

/// Borrowed during send. Copy the name and payload before returning if
/// work outlives the callback. A null id is a fire-and-forget post.
pub const Request = struct { id: ?u64, name: Bytes, data: Bytes };
pub const AsyncHandler = struct {
    ptr: *anyopaque,
    /// Queue a request on the engine thread. Return an error message to
    /// reject immediately, or null to answer later through Engine.hostPort.
    send: *const fn (*anyopaque, Request) anyerror!?Bytes,
    /// Stop any outstanding work when a call expires or the VM goes away.
    cancel: ?*const fn (*anyopaque, u64) void = null,
};

pub const Delivery = struct {
    kind: enum { resolve, reject, event },
    id: u64 = 0,
    name: Bytes = "",
    data: Bytes,

    pub fn deinit(self: Delivery, alloc: std.mem.Allocator) void {
        alloc.free(self.name);
        alloc.free(self.data);
    }
};

pub const Channel = struct {
    async_handler: ?AsyncHandler = null,
    params: [:0]const u8 = "{}",
    handler: ?struct {
        ptr: *anyopaque,
        /// Runs on the engine thread. The reply is JSON, borrowed until
        /// the end of this call turn. Use the temporary allocator for it.
        send: *const fn (*anyopaque, std.mem.Allocator, bool, Bytes, Bytes) anyerror!Bytes,
    } = null,
};

pub fn validName(name: Bytes) bool {
    if (name.len == 0 or name.len > 128 or std.mem.indexOf(u8, name, "..") != null) return false;
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "_.:-", c) == null) return false;
    return true;
}

pub fn validRule(rule: Bytes) bool {
    if (std.mem.endsWith(u8, rule, "*")) return rule.len == 1 or validName(rule[0 .. rule.len - 1]);
    return validName(rule);
}

pub fn allows(rules: Bytes, name: Bytes) bool {
    if (!validName(name)) return false;
    var it = std.mem.splitScalar(u8, rules, '\n');
    while (it.next()) |rule| {
        if (std.mem.endsWith(u8, rule, "*")) {
            if (std.mem.startsWith(u8, name, rule[0 .. rule.len - 1])) return true;
        } else if (std.mem.eql(u8, rule, name)) return true;
    }
    return false;
}
