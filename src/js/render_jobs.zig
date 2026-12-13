//! Canvas and font jobs use one serial worker per active VM. Only IDs go
//! through the engine queue. Releasing the VM stops queued work, joins the
//! active render and drops every remaining promise on the engine thread.
const std = @import("std");
const c = std.c;
const Allocator = std.mem.Allocator;
const Scheduler = @import("../core/tasks.zig").Scheduler;
const Core = @import("../core/core.zig").Core;

extern fn qjs_render_finish(handle: *anyopaque, code: ?[*:0]const u8, data: ?[*]const u8, len: usize) void;

const Size = struct { w: u32, h: u32 };
fn dimensions(width: f32, height: f32, scale: f32) !Size {
    for ([_]f32{ width, height, scale }) |n| if (!std.math.isFinite(n) or n <= 0) return error.InvalidSize;
    const w = @ceil(@as(f64, width) * scale);
    const h = @ceil(@as(f64, height) * scale);
    if (w > 16384 or h > 16384 or w * h > 64 * 1024 * 1024) return error.Quota;
    return .{ .w = @intFromFloat(w), .h = @intFromFloat(h) };
}

extern fn nsh_install_font([*]const u8, usize, [*]u8) usize;
extern fn nsh_font_name([*]const u8, usize) u32;
const Work = union(enum) {
    canvas: struct {
        render: std.meta.Child(@TypeOf(@as(Core, undefined).render_canvas)),
        pixels: Size,
        scale: f32,
    },
    font: *Core,
};

const Job = struct {
    id: u64,
    handle: ?*anyopaque,
    timer: u32 = 0,
    clock: *Scheduler,
    work: Work,
    wake: std.meta.Child(@TypeOf(@as(Core, undefined).native_wake)),
    bytes: []const u8,
    next: ?*Job = null,
    cancelled: std.atomic.Value(bool) = .init(false),
    output: ?[*]u8 = null,
    size: usize = 0,

    fn timeout(ptr: *anyopaque, _: ?f64) void {
        const job: *Job = @ptrCast(@alignCast(ptr));
        const handle = job.handle orelse return;
        job.timer = 0;
        job.handle = null;
        job.cancelled.store(true, .release);
        qjs_render_finish(handle, "ETIMEDOUT", null, 0);
    }

    fn finish(job: *Job, alloc: Allocator, deliver: bool) void {
        if (job.timer != 0) job.clock.cancelInternal(job.timer);
        if (job.handle) |handle| {
            if (deliver) {
                if (comptime @import("builtin").os.tag == .macos) {
                    if (job.work == .font and job.output != null)
                        job.work.font.fontsChanged(nsh_font_name(job.output.?, job.size));
                }
                qjs_render_finish(handle, if (job.output == null) "EIO" else null, job.output, job.size);
            } else qjs_render_finish(handle, null, null, 0);
        }
        if (job.output) |bytes| c.free(bytes);
        alloc.free(job.bytes);
        alloc.destroy(job);
    }
};

pub const Service = struct {
    pending: std.AutoHashMapUnmanaged(u64, *Job) = .empty,
    mu: c.pthread_mutex_t = c.PTHREAD_MUTEX_INITIALIZER,
    cv: c.pthread_cond_t = c.PTHREAD_COND_INITIALIZER,
    thread: ?std.Thread = null,
    stop: bool = false,
    head: ?*Job = null,
    tail: ?*Job = null,
    font_bytes: usize = 0,

    pub fn submit(self: *Service, alloc: Allocator, tree: *Core, id: u64, handle: *anyopaque, bytes: []const u8, width: f32, height: f32, ratio: ?f32) !void {
        const scale = ratio orelse tree.pixel_ratio;
        const size = try dimensions(width, height, scale);
        const render = tree.render_canvas orelse return error.Unavailable;
        return self.enqueue(alloc, tree, id, handle, bytes, .{ .canvas = .{ .render = render, .pixels = size, .scale = scale } });
    }

    pub fn font(self: *Service, alloc: Allocator, tree: *Core, id: u64, handle: *anyopaque, bytes: []const u8) !void {
        if (@import("builtin").os.tag != .macos) return error.Unavailable;
        if (bytes.len > 128 * 1024 * 1024 - self.font_bytes) return error.Quota;
        try self.enqueue(alloc, tree, id, handle, bytes, .{ .font = tree });
        self.font_bytes += bytes.len;
    }

    fn enqueue(self: *Service, alloc: Allocator, tree: *Core, id: u64, handle: *anyopaque, bytes: []const u8, work: Work) !void {
        if (self.pending.count() >= 16) return error.Quota;
        const wake = tree.native_wake orelse return error.Unavailable;
        const job = try alloc.create(Job);
        errdefer alloc.destroy(job);
        job.* = .{
            .id = id,
            .handle = handle,
            .clock = &tree.tasks,
            .work = work,
            .wake = wake,
            .bytes = try alloc.dupe(u8, bytes),
        };
        errdefer alloc.free(job.bytes);
        job.timer = try tree.tasks.scheduleInternalAt(alloc, tree.tasks.now() +| 30 * std.time.ns_per_s, job, Job.timeout);
        errdefer tree.tasks.cancelInternal(job.timer);
        try self.pending.put(alloc, id, job);
        errdefer _ = self.pending.remove(id);
        if (self.thread == null) self.thread = try std.Thread.spawn(.{}, run, .{self});
        _ = c.pthread_mutex_lock(&self.mu);
        if (self.tail) |last| last.next = job else self.head = job;
        self.tail = job;
        _ = c.pthread_cond_signal(&self.cv);
        _ = c.pthread_mutex_unlock(&self.mu);
    }

    fn run(self: *Service) void {
        while (true) {
            _ = c.pthread_mutex_lock(&self.mu);
            while (self.head == null and !self.stop) _ = c.pthread_cond_wait(&self.cv, &self.mu);
            if (self.stop) {
                _ = c.pthread_mutex_unlock(&self.mu);
                return;
            }
            const job = self.head.?;
            self.head = job.next;
            if (self.head == null) self.tail = null;
            _ = c.pthread_mutex_unlock(&self.mu);
            if (!job.cancelled.load(.acquire)) {
                switch (job.work) {
                    .canvas => |canvas| job.output = canvas.render(job.bytes.ptr, job.bytes.len, canvas.pixels.w, canvas.pixels.h, canvas.scale, &job.size),
                    .font => if (comptime @import("builtin").os.tag == .macos) {
                        if (c.malloc(1024)) |out| {
                            job.size = nsh_install_font(job.bytes.ptr, job.bytes.len, @ptrCast(out));
                            if (job.size != 0) job.output = @ptrCast(out) else c.free(out);
                        }
                    },
                }
            }
            job.wake.send(job.wake.ptr, job.id);
        }
    }

    pub fn poll(self: *Service, alloc: Allocator, id: u64) bool {
        const job = (self.pending.fetchRemove(id) orelse return false).value;
        if (job.work == .font) self.font_bytes -= job.bytes.len;
        job.finish(alloc, true);
        return true;
    }

    pub fn shutdown(self: *Service, alloc: Allocator) void {
        if (self.thread) |thread| {
            _ = c.pthread_mutex_lock(&self.mu);
            self.stop = true;
            _ = c.pthread_cond_signal(&self.cv);
            _ = c.pthread_mutex_unlock(&self.mu);
            thread.join();
            _ = c.pthread_cond_destroy(&self.cv);
            _ = c.pthread_mutex_destroy(&self.mu);
        }
        var it = self.pending.valueIterator();
        while (it.next()) |job| job.*.finish(alloc, false);
        self.pending.deinit(alloc);
    }
};

test "canvas limits apply after pixel rounding and before allocating any bitmap" {
    try std.testing.expectEqual(Size{ .w = 13, .h = 8 }, try dimensions(10, 6, 1.25));
    _ = try dimensions(16384, 4096, 1);
    try std.testing.expectError(error.Quota, dimensions(16384, 4097, 1));
    try std.testing.expectError(error.Quota, dimensions(8193, 1, 2));
    try std.testing.expectError(error.InvalidSize, dimensions(4, 1, std.math.nan(f32)));
}
