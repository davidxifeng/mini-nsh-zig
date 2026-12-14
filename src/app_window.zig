//! A secondary NSWindow keeps its engine until the application exits.
//! AppKit owns both surfaces. The engines only share the archive, storage
//! and synchronized window channel.
const std = @import("std");
const mini = @import("mini_nsh");
const Launch = @import("js_launch.zig");
const Surface = @import("platform/apple/macos.zig").MacosBackend;
const Engine = mini.core.engine.Engine;
const Pair = @This();

const Sources = mini.core.diagnostic.Sources;
const Channel = mini.js.WindowChannel;

// One immutable archive and source map per pair. Old VM cleanup continues
// to target the old channel, even after both replacement VMs are prepared.
const Version = struct {
    primary: Launch,
    secondary: Launch,
    channel: Channel,
    sources: Sources,

    fn create(template: Launch, options: Launch.Options, sources: *Sources) !*Version {
        const v = try template.alloc.create(Version);
        v.* = .{
            .primary = template,
            .secondary = template,
            .channel = .{ .alloc = template.alloc, .name = options.channel },
            .sources = sources.*,
        };
        sources.* = .{};
        v.primary.shared_sources = &v.sources;
        v.secondary.shared_sources = &v.sources;
        v.primary.window = .{ .channel = &v.channel, .options = options, .role = .main };
        v.secondary.window = .{ .channel = &v.channel, .options = options, .role = .child };
        return v;
    }

    fn destroy(self: *Version) void {
        const alloc = self.primary.alloc;
        self.channel.deinit();
        if (self.secondary.child_params) |params| alloc.free(params);
        if (self.primary.archive) |archive| archive.destroy();
        self.sources.deinit(alloc);
        alloc.destroy(self);
    }
};

main: *Surface,
options: Launch.Options,
template: Launch,
active: *Version = undefined,
mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
child: ?struct { surface: *Surface, engine: *Engine } = null,
closed: bool = false,
failed: bool = false,

pub fn install(self: *Pair) !mini.core.engine.ScriptHooks {
    self.active = try Version.create(self.template, self.options, &self.main.engine_ptr.?.sources);
    self.template.archive = null;
    self.main.after_mount = .{ .ptr = self, .run = update };
    self.main.threaded_test = self.main.offscreen;
    return self.active.primary.hooks();
}

fn lock(self: *Pair) void {
    _ = std.c.pthread_mutex_lock(&self.mu);
}

fn unlock(self: *Pair) void {
    _ = std.c.pthread_mutex_unlock(&self.mu);
}

const Pending = struct {
    pair: *Pair,
    next: *Version,

    fn ready(ptr: *anyopaque) !void {
        const pending: *Pending = @ptrCast(@alignCast(ptr));
        const pair = pending.pair;
        const next = pending.next;
        // Serialize the swap with first open. The child, once created,
        // lives through watcher shutdown. Never hold the UI lock while
        // either engine evaluates application code.
        pair.lock();
        if (pair.child) |child| {
            pair.unlock();
            // Swap at the child's last fallible boundary. Its first mount
            // may reach AppKit before reloadAndWait returns to the parent.
            return child.engine.reloadAndWait(next.secondary.archive.?.bytes, next.secondary.hooks(), .{ .ptr = pending, .run = publish });
        }
        pair.active = next;
        pair.unlock();
    }

    fn publish(ptr: *anyopaque) !void {
        const pending: *Pending = @ptrCast(@alignCast(ptr));
        pending.pair.lock();
        defer pending.pair.unlock();
        pending.pair.active = pending.next;
    }
};

/// The single watcher hands over ownership of both allocations. It joins
/// before either engine stops. A failed build leaves both VMs in place.
pub fn reload(self: *Pair, code: []u8, sources: *Sources) !void {
    var template = self.template;
    template.archive = mini.js.project.Archive.createOwned(template.alloc, code) catch |err| {
        sources.deinit(template.alloc);
        return err;
    };
    const next = Version.create(template, self.options, sources) catch |err| {
        template.archive.?.destroy();
        sources.deinit(template.alloc);
        return err;
    };
    errdefer next.destroy();
    self.lock();
    const previous = self.active;
    self.unlock();
    next.primary.inherit_from = &previous.channel;
    var pending = Pending{ .pair = self, .next = next };
    try self.main.engine_ptr.?.reloadAndWait(code, next.primary.hooks(), .{ .ptr = &pending, .run = Pending.ready });
    previous.destroy();
}

pub fn stopChild(self: *Pair) void {
    self.main.after_mount = null;
    if (self.child) |c| {
        c.surface.beginShutdown();
        c.engine.stopThread();
    }
}

pub fn deinit(self: *Pair) void {
    self.stopChild();
    if (self.child) |c| {
        c.surface.desktop.drain();
        c.engine.deinit();
        c.surface.deinit();
    }
    self.active.destroy();
    _ = std.c.pthread_mutex_destroy(&self.mu);
}

fn close(ptr: *anyopaque) void {
    const self: *Pair = @ptrCast(@alignCast(ptr));
    self.lock();
    defer self.unlock();
    self.active.channel.close() catch |err| self.failure(err);
}

fn failure(self: *Pair, err: anyerror) void {
    self.failed = true;
    self.main.sink().report(.runtime, @errorName(err));
}

fn update(ptr: *anyopaque) void {
    const self: *Pair = @ptrCast(@alignCast(ptr));
    self.lock();
    defer self.unlock();
    const change = (self.active.channel.takePresentation() catch |err| return self.failure(err)) orelse return;
    defer self.template.alloc.free(change.title);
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
    const alloc = self.template.alloc;
    const w: f32 = @floatFromInt(self.options.width);
    const h: f32 = @floatFromInt(self.options.height);
    const surface = try Surface.create(alloc, title.ptr, w, h, self.main.offscreen, .{ .ptr = self, .run = close });
    errdefer surface.deinit();
    surface.project_id = self.main.project_id;
    surface.after_mount = self.main.after_mount;
    surface.threaded_test = self.main.threaded_test;
    const engine = try Engine.init(alloc, .{ .w = w, .h = h }, self.main.engine_ptr.?.text_engine, surface.sink());
    errdefer engine.deinit();
    errdefer surface.beginShutdown();
    surface.attachEngine(engine);
    try engine.startThreadWithScript(self.active.secondary.hooks());
    self.child = .{ .surface = surface, .engine = engine };
}

/// Only for offscreen smoke tests. No application loop or system input.
pub fn waitForClose(self: *Pair, ms: u32, watching: bool) !void {
    if (!self.main.offscreen) return error.OffscreenRequired;
    const end = mini.core.trace.now() + @as(u64, ms) * std.time.ns_per_ms;
    while (mini.core.trace.now() < end) {
        self.main.pumpTest();
        if (self.failed or (!watching and self.main.test_failure)) return error.JsCallbackFailed;
        if (self.child) |c| {
            c.surface.pumpTest();
            if (!watching and c.surface.test_failure) return error.JsCallbackFailed;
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
