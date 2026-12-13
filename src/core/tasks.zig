//! Single-engine scheduling. Both queues use indexed min-heaps so cancelling
//! a far-future task releases its callback and its heap entry immediately.
const std = @import("std");
const trace = @import("trace.zig");
const Allocator = std.mem.Allocator;

pub const Callback = struct {
    // Private engine deadlines cannot be cancelled by JS clearTimeout.
    internal: bool = false,
    ptr: *anyopaque,
    invoke: *const fn (*anyopaque, ?f64) void,
    release: *const fn (*anyopaque) void,
};

const Task = struct {
    callback: Callback,
    at: u64,
    interval: ?u64,
    index: usize,
};

const Queue = struct {
    heap: std.ArrayList(u32) = .empty,
    tasks: std.AutoHashMapUnmanaged(u32, Task) = .empty,
    serial: u32 = 0,

    fn deinit(self: *Queue, alloc: Allocator) void {
        var it = self.tasks.valueIterator();
        while (it.next()) |task| task.callback.release(task.callback.ptr);
        self.tasks.deinit(alloc);
        self.heap.deinit(alloc);
        self.* = .{};
    }

    fn before(self: *const Queue, i: usize, j: usize) bool {
        const a = self.heap.items[i];
        const b = self.heap.items[j];
        const left = self.tasks.getPtr(a).?.at;
        const right = self.tasks.getPtr(b).?.at;
        return if (left == right) a < b else left < right;
    }

    fn swap(self: *Queue, i: usize, j: usize) void {
        std.mem.swap(u32, &self.heap.items[i], &self.heap.items[j]);
        self.tasks.getPtr(self.heap.items[i]).?.index = i;
        self.tasks.getPtr(self.heap.items[j]).?.index = j;
    }

    fn fix(self: *Queue, index: usize) void {
        var i = index;
        while (i > 0 and self.before(i, (i - 1) / 2)) {
            self.swap(i, (i - 1) / 2);
            i = (i - 1) / 2;
        }
        const len = self.heap.items.len;
        while (2 * i + 1 < len) {
            var j = 2 * i + 1;
            if (j + 1 < len and self.before(j + 1, j)) j += 1;
            if (!self.before(j, i)) break;
            self.swap(i, j);
            i = j;
        }
    }

    fn add(self: *Queue, alloc: Allocator, at: ?u64, interval: ?u64, callback: Callback) !u32 {
        while (true) {
            self.serial = @max(1, self.serial +% 1);
            if (!self.tasks.contains(self.serial)) break;
        }
        const id = self.serial;
        const deadline = at orelse {
            callback.release(callback.ptr);
            return id;
        };
        const i = self.heap.items.len;
        try self.heap.ensureUnusedCapacity(alloc, 1);
        try self.tasks.put(alloc, id, .{ .callback = callback, .at = deadline, .interval = interval, .index = i });
        self.heap.appendAssumeCapacity(id);
        self.fix(i);
        return id;
    }

    fn remove(self: *Queue, id: u32) ?Callback {
        const task = (self.tasks.fetchRemove(id) orelse return null).value;
        _ = self.heap.swapRemove(task.index);
        if (task.index < self.heap.items.len) {
            self.tasks.getPtr(self.heap.items[task.index]).?.index = task.index;
            self.fix(task.index);
        }
        return task.callback;
    }

    fn first(self: *const Queue) ?u32 {
        return if (self.heap.items.len == 0) null else self.heap.items[0];
    }

    fn run(self: *Queue, until: u64, frame_ms: ?f64) void {
        // A callback may cancel itself or any other callback, grow the
        // table or schedule another frame. Never keep a pointer across it.
        var remaining: usize = self.heap.items.len;
        while (remaining != 0) : (remaining -= 1) {
            const id = self.first() orelse break;
            const task = self.tasks.getPtr(id).?;
            if (task.at > until) break;
            const cb = task.callback;
            if (task.interval) |period| {
                const next = task.at +| period;
                task.at = if (next > until) next else until +| period;
                self.fix(0);
                cb.invoke(cb.ptr, null);
            } else {
                _ = self.remove(id);
                cb.invoke(cb.ptr, frame_ms);
                cb.release(cb.ptr);
            }
        }
    }
};

pub const Scheduler = struct {
    timers: Queue = .{},
    frames: Queue = .{},
    origin: u64 = 0,
    virtual_ns: ?u64 = null,
    frame_no: u64 = 0,

    pub fn deinit(self: *Scheduler, alloc: Allocator) void {
        self.timers.deinit(alloc);
        self.frames.deinit(alloc);
    }

    pub fn now(self: *const Scheduler) u64 {
        return self.virtual_ns orelse trace.now();
    }

    pub fn millis(self: *const Scheduler, ns: u64) f64 {
        return @as(f64, @floatFromInt(ns -| self.origin)) / std.time.ns_per_ms;
    }

    pub fn schedule(self: *Scheduler, alloc: Allocator, delay: f64, repeat: bool, frame: bool, callback: Callback) !u32 {
        if (frame) return self.frames.add(alloc, self.frame_no + 1, null, callback);
        const ns = if (std.math.isFinite(delay) and delay > 0) delay * std.time.ns_per_ms else 0;
        if (ns >= 0x1p64) return self.timers.add(alloc, null, null, callback);
        const delta: u64 = @intFromFloat(ns);
        const at = std.math.add(u64, self.now(), delta) catch return self.timers.add(alloc, null, null, callback);
        return self.timers.add(alloc, at, if (repeat) @max(std.time.ns_per_ms, delta) else null, callback);
    }

    pub fn cancel(self: *Scheduler, id: u32, frame: bool) void {
        const queue = if (frame) &self.frames else &self.timers;
        if (queue.tasks.getPtr(id)) |task| if (task.callback.internal) return;
        if (queue.remove(id)) |cb| cb.release(cb.ptr);
    }

    pub fn scheduleInternalAt(self: *Scheduler, alloc: Allocator, at: u64, ptr: *anyopaque, invoke: *const fn (*anyopaque, ?f64) void) !u32 {
        return self.timers.add(alloc, at, null, .{ .internal = true, .ptr = ptr, .invoke = invoke, .release = struct {
            fn release(_: *anyopaque) void {}
        }.release });
    }

    pub fn cancelInternal(self: *Scheduler, id: u32) void {
        if (self.timers.remove(id)) |cb| {
            std.debug.assert(cb.internal);
            cb.release(cb.ptr);
        }
    }

    pub fn deadline(self: *const Scheduler) ?u64 {
        return self.timers.tasks.getPtr(self.timers.first() orelse return null).?.at;
    }

    pub fn wantsFrame(self: *const Scheduler) bool {
        return self.frames.first() != null;
    }

    pub fn runTimers(self: *Scheduler) void {
        self.timers.run(self.now(), null);
    }

    pub fn runFrame(self: *Scheduler, timestamp: u64) void {
        self.frame_no += 1;
        self.frames.run(self.frame_no, self.millis(timestamp));
    }
};
