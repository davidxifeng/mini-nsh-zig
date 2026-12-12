//! A secondary NSWindow keeps its engine until the application exits.
//! AppKit owns both surfaces. The engines only share the archive, storage
//! and synchronized window channel.
const std = @import("std");
const mini = @import("mini_nsh");
const Launch = @import("js_launch.zig");
const Surface = @import("platform/apple/macos.zig").MacosBackend;
const Engine = mini.core.engine.Engine;
const Pair = @This();

main: *Surface,
channel: *mini.js.WindowChannel,
options: Launch.Options,
launch: Launch,
child: ?struct { surface: *Surface, engine: *Engine } = null,
closed: bool = false,
failed: bool = false,

pub fn install(self: *Pair, primary: *Launch) void {
    primary.window = .{ .channel = self.channel, .options = self.options, .role = .main };
    self.main.after_mount = .{ .ptr = self, .run = update };
    self.main.threaded_test = self.main.offscreen;
}

pub fn deinit(self: *Pair) void {
    self.main.after_mount = null;
    if (self.child) |c| {
        c.surface.beginShutdown();
        c.engine.stopThread();
        self.channel.disconnect();
        c.surface.desktop.drain();
        c.engine.deinit();
        c.surface.deinit();
        self.launch.alloc.free(self.launch.host_params);
    }
}

fn close(ptr: *anyopaque) void {
    const self: *Pair = @ptrCast(@alignCast(ptr));
    self.channel.close() catch |err| self.failure(err);
}

fn failure(self: *Pair, err: anyerror) void {
    self.failed = true;
    self.main.sink().report(.runtime, @errorName(err));
}

fn update(ptr: *anyopaque) void {
    const self: *Pair = @ptrCast(@alignCast(ptr));
    const change = (self.channel.takePresentation() catch |err| return self.failure(err)) orelse return;
    defer self.launch.alloc.free(change.title);
    if (self.child == null and change.visible) {
        self.start(change.title) catch |err| {
            if (err != error.ChildWindowNotOpen) self.failure(err);
            return;
        };
    }
    if (self.child) |c| {
        c.surface.setChildVisibility(change.visible, change.title);
        self.closed = !change.visible;
    }
}

fn start(self: *Pair, title: [:0]const u8) !void {
    const alloc = self.launch.alloc;
    const w: f32 = @floatFromInt(self.options.width);
    const h: f32 = @floatFromInt(self.options.height);
    const surface = try Surface.create(alloc, title.ptr, w, h, self.main.offscreen, .{ .ptr = self, .run = close });
    errdefer surface.deinit();
    surface.project_id = self.main.project_id;
    surface.after_mount = self.main.after_mount;
    surface.threaded_test = self.main.threaded_test;
    const engine = try Engine.init(alloc, .{ .w = w, .h = h }, self.main.engine_ptr.?.text_engine, surface.sink());
    errdefer engine.deinit();
    surface.attachEngine(engine);
    self.launch.window = .{ .channel = self.channel, .options = self.options, .role = .child };
    self.launch.host_params = try self.channel.connect(engine, self.options.flag);
    errdefer alloc.free(self.launch.host_params);
    errdefer self.channel.disconnect();
    try engine.startThreadWithScript(self.launch.hooks());
    self.child = .{ .surface = surface, .engine = engine };
}

/// Only for offscreen smoke tests. No application loop or system input.
pub fn waitForClose(self: *Pair, ms: u32) !void {
    if (!self.main.offscreen) return error.OffscreenRequired;
    const end = mini.core.trace.now() + @as(u64, ms) * std.time.ns_per_ms;
    while (mini.core.trace.now() < end) {
        self.main.pumpTest();
        if (self.failed or self.main.test_failure) return error.JsCallbackFailed;
        if (self.child) |c| {
            c.surface.pumpTest();
            if (c.surface.test_failure) return error.JsCallbackFailed;
            if (self.closed) {
                try c.surface.finishTest(null);
                try self.main.finishTest(null);
                std.debug.print("[offscreen] two engine threads opened and closed the child window\n", .{});
                return;
            }
        }
        var delay = std.c.timespec{ .sec = 0, .nsec = std.time.ns_per_ms };
        _ = std.c.nanosleep(&delay, null);
    }
    return error.ChildWindowTimeout;
}
