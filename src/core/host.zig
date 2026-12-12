//! The embedding application supplies the handler. An archive only declares
//! which names it requests. The handler decides which operations it serves.
const std = @import("std");
const Bytes = []const u8;

pub const Channel = struct {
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
