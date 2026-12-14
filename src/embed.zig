//! AppKit owns the event loop. Each embedded root has a stable launch
//! context, engine worker, window-local mount queue and storage lifetime.
const std = @import("std");
const mini = @import("mini_nsh");
const apple = @import("platform/apple/macos.zig");
const Launch = @import("js_launch.zig");
const Engine = mini.core.engine.Engine;
const alloc = std.heap.c_allocator;
const App = @This();

backend: *apple.MacosBackend,
text: apple.AppleTextEngine = .{},
engine: *Engine,
launch: Launch,
storage: mini.js.quickjs.Storage = .{ .alloc = alloc },
// The store owns its writer thread. Synchronous file I/O needs no global
// worker pool and must not install signal handlers in the host process.
io: std.Io.Threaded = .init_single_threaded,

fn archive(bytes: ?[*]const u8, len: usize) ![]u8 {
    const src = (bytes orelse return error.EmptyBundle)[0..len];
    if (len <= 8 or len > mini.js.project.max_bytes or
        (!mini.js.project.isProject(src) and !std.mem.startsWith(u8, src, "NSHB\x01\x00\x00\x00"))) return error.InvalidBundle;
    return alloc.dupe(u8, src);
}

fn init(container: *anyopaque, w: f32, h: f32, bytes: ?[*]const u8, len: usize, directory: ?[*:0]const u8) !*App {
    if (!std.math.isFinite(w) or !std.math.isFinite(h) or w < 0 or h < 0) return error.InvalidViewport;
    const self = try alloc.create(App);
    errdefer alloc.destroy(self);
    self.* = .{ .backend = undefined, .engine = undefined, .launch = undefined };
    if (directory) |path| {
        const storage = try std.fs.path.join(alloc, &.{ std.mem.span(path), "storage.json" });
        self.storage.disk = .{ .io = self.io.io(), .path = storage };
    }
    errdefer self.releaseStorage();
    self.launch = .{
        .alloc = alloc,
        .dirs = .{ .restrict_user_files = true },
        .host_params = "{}",
        .isolated = true,
        .release_after_load = true,
        .archive = try mini.js.project.Archive.createOwned(alloc, try archive(bytes, len)),
        .storage = &self.storage,
    };
    errdefer self.launch.archive.?.destroy();
    self.backend = try apple.MacosBackend.embed(alloc, container, w, h);
    errdefer self.backend.deinit();
    self.engine = try Engine.init(alloc, .{ .w = w, .h = h }, self.text.engine(), self.backend.sink());
    errdefer self.engine.deinit();
    self.engine.core.fixed_viewport = true;
    self.backend.attachEngine(self.engine);
    errdefer self.backend.beginShutdown();
    try self.engine.startThreadWithScript(self.launch.hooks());
    return self;
}

fn releaseStorage(self: *App) void {
    self.storage.deinit();
    if (self.storage.disk) |disk| alloc.free(disk.path);
}

export fn nsh_embed_create(container: *anyopaque, w: f32, h: f32, bytes: ?[*]const u8, len: usize, directory: ?[*:0]const u8) ?*App {
    return init(container, w, h, bytes, len, directory) catch null;
}

export fn nsh_embed_reload(self: *App, bytes: ?[*]const u8, len: usize) bool {
    const code = archive(bytes, len) catch return false;
    return self.engine.postReloadOwned(code);
}

export fn nsh_embed_stop(self: *App) void {
    self.backend.stopEmbedded(destroy, self);
}

fn destroy(ctx: ?*anyopaque) callconv(.c) void {
    const self: *App = @ptrCast(@alignCast(ctx.?));
    self.backend.beginShutdown();
    self.engine.stopThread();
    self.backend.desktop.drain();
    self.engine.deinit();
    self.backend.deinit();
    // A startup failure can precede the load hook.
    if (self.launch.archive) |initial| initial.destroy();
    self.releaseStorage();
    alloc.destroy(self);
}
