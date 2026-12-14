//! Common runtime setup for the interactive main and secondary engines.
const std = @import("std");
const mini = @import("mini_nsh");
const core = mini.core;
const Channel = mini.js.WindowChannel;
const Runtime = mini.js.quickjs.QuickJsRuntime;
const Launch = @This();

pub const Options = struct {
    module: []const u8,
    name: []const u8,
    channel: []const u8,
    flag: []const u8,
    width: u16 = 820,
    height: u16 = 640,
};

pub fn bind(channel: *Channel, role: Channel.Role, rt: *Runtime, options: Options, arena: std.mem.Allocator) !void {
    if (!mini.core.host.validName(options.channel) or options.width == 0 or options.height == 0 or
        std.mem.eql(u8, options.flag, "state") or options.flag.len == 0 or
        std.mem.indexOfScalar(u8, options.module, 0) != null or std.mem.indexOfScalar(u8, options.name, 0) != null)
        return error.InvalidWindowOptions;
    try channel.bind(role, rt, try arena.dupeSentinel(u8, options.module, 0), try arena.dupeSentinel(u8, options.name, 0));
}

dirs: mini.js.quickjs.Directories,
host_params: [:0]const u8,
storage: *mini.js.quickjs.Storage,
alloc: std.mem.Allocator,
archive: ?*mini.js.project.Archive,
// A private launch may release its index after evaluation. Paired engines
// share an archive, so their coordinator owns it through the last join.
release_after_load: bool = false,
isolated: bool = false,
test_http_port: u16 = 0,
shared_sources: ?*const core.diagnostic.Sources = null,
child_params: ?[:0]u8 = null,
inherit_from: ?*Channel = null,
window: ?struct { channel: *Channel, options: Options, role: Channel.Role } = null,

fn onStart(ctx_ptr: *anyopaque, e: *core.engine.Engine) anyerror!?*anyopaque {
    const c: *@This() = @ptrCast(@alignCast(ctx_ptr));
    const archive = c.archive orelse return null;
    defer if (c.release_after_load) {
        std.debug.assert(c.window == null);
        c.archive = null;
        archive.destroy();
    };
    return load(c, e, .{ .archive = archive });
}

fn onReload(ctx_ptr: *anyopaque, e: *core.engine.Engine, new_code: []const u8) anyerror!?*anyopaque {
    const c: *@This() = @ptrCast(@alignCast(ctx_ptr));
    // Paired reloads carry a fresh archive in their replacement hooks.
    // Standalone reloads borrow the queue payload only during evaluation.
    return load(c, e, if (c.window != null) .{ .archive = c.archive.? } else .{ .borrowed = new_code });
}

const Input = union(enum) { archive: *mini.js.project.Archive, borrowed: []const u8 };

fn load(c: *Launch, e: *core.engine.Engine, input: Input) anyerror!?*anyopaque {
    e.assertEngineThread();
    const qjs = try Runtime.init(c.alloc, &e.ui);
    errdefer qjs.deinit();
    if (e.trace != null) qjs.traceNative();
    qjs.isolated = c.isolated;
    // Reapply the isolated loopback grant to each new core before evaluation.
    if (c.isolated) e.core.test_http_port = c.test_http_port;
    qjs.dirs = c.dirs;
    qjs.channel.params = c.host_params;
    qjs.storage = c.storage;
    qjs.sink = e.sink;
    qjs.reloading = e.generation != 0;
    qjs.sources = c.shared_sources orelse &e.sources;
    if (c.window) |w| {
        var temp = std.heap.ArenaAllocator.init(c.alloc);
        defer temp.deinit();
        try bind(w.channel, w.role, qjs, w.options, temp.allocator());
        // Snapshot on the main engine at the reload boundary, after
        // earlier opens/publishes and before evaluating the replacement.
        if (c.inherit_from) |previous| {
            try w.channel.inheritState(previous);
            c.inherit_from = null;
        }
        if (w.role == .child) {
            c.child_params = try w.channel.connectRetained(e, w.options.flag);
            qjs.child_channel = w.channel;
            qjs.channel.params = c.child_params.?;
        }
    }
    switch (input) {
        .archive => |archive| try qjs.evalArchive(archive),
        .borrowed => |bytes| try qjs.evalBytecode(bytes),
    }
    return qjs;
}

fn onPress(sp: *anyopaque, event: core.ops.Press) void {
    const r: *Runtime = @ptrCast(@alignCast(sp));
    r.dispatchPress(event);
}

fn onInput(sp: *anyopaque, id: core.ops.NodeId, txt: []const u8) void {
    const r: *Runtime = @ptrCast(@alignCast(sp));
    r.dispatchInputChange(id, txt);
}

fn onScroll(sp: *anyopaque, id: core.ops.NodeId, oy: f32, vh: f32) void {
    const r: *Runtime = @ptrCast(@alignCast(sp));
    r.dispatchScroll(id, oy, vh);
}

fn onBindListCells(sp: *anyopaque, binds: []const core.list.CellBind) void {
    const r: *Runtime = @ptrCast(@alignCast(sp));
    r.bindListCells(binds);
}

fn check(sp: *anyopaque) anyerror!void {
    const r: *Runtime = @ptrCast(@alignCast(sp));
    try r.checkCallbacks();
}

fn onExit(sp: *anyopaque) void {
    const r: *Runtime = @ptrCast(@alignCast(sp));
    r.deinit();
}

pub fn hooks(self: *Launch) core.engine.ScriptHooks {
    return .{
        .init_ctx = self,
        .on_thread_start = onStart,
        .on_press = onPress,
        .on_input = onInput,
        .on_scroll = onScroll,
        .on_bind_list_cells = onBindListCells,
        .on_thread_exit = onExit,
        .on_reload = onReload,
        .check_callbacks = check,
    };
}
