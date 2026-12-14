//! Engines sharing an application borrow one store. Its mutex orders
//! mutations and notifications. Only the writer takes a full snapshot.
const std = @import("std");
const Store = @This();
const Notification = @import("../core/storage_change.zig");
const Observer = struct { sink: Notification.Sink, through: u32 };
const Bytes = []const u8;
const quota = 5 * 1024 * 1024;
const Pair = struct { key: Bytes, value: Bytes };

alloc: std.mem.Allocator,
disk: ?struct { io: std.Io, path: Bytes } = null,
entries: std.StringHashMapUnmanaged(Bytes) = .empty,
observers: std.AutoHashMapUnmanaged(*anyopaque, Observer) = .empty,
size: usize = 0,
loaded: bool = false,
mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
cv: std.c.pthread_cond_t = std.c.PTHREAD_COND_INITIALIZER,
thread: ?std.Thread = null,
dirty: bool = false,
revision: u64 = 0,
stopping: bool = false,

pub fn deinit(self: *Store) void {
    if (self.thread) |thread| {
        _ = std.c.pthread_mutex_lock(&self.mu);
        self.stopping = true;
        _ = std.c.pthread_cond_signal(&self.cv);
        _ = std.c.pthread_mutex_unlock(&self.mu);
        thread.join();
    }
    self.clear();
    self.entries.deinit(self.alloc);
    self.observers.deinit(self.alloc);
}

fn clear(self: *Store) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        self.alloc.free(entry.key_ptr.*);
        self.alloc.free(entry.value_ptr.*);
    }
    self.entries.clearRetainingCapacity();
    self.size = 0;
}

fn set(self: *Store, key: Bytes, value: Bytes) !bool {
    const prev = self.entries.get(key);
    const next = self.size - (if (prev) |v| v.len else 0) + (if (prev == null) key.len else 0) + value.len;
    if (next > quota) return error.StorageFull;
    if (prev) |v| if (std.mem.eql(u8, value, v)) return false;
    const owned = try self.alloc.dupe(u8, value);
    errdefer self.alloc.free(owned);
    if (prev) |v| {
        self.entries.getPtr(key).?.* = owned;
        self.alloc.free(v);
    } else {
        const k = try self.alloc.dupe(u8, key);
        errdefer self.alloc.free(k);
        try self.entries.putNoClobber(self.alloc, k, owned);
    }
    self.size = next;
    return true;
}

fn load(self: *Store) !void {
    if (self.loaded) return;
    if (self.disk) |disk| {
        var arena = std.heap.ArenaAllocator.init(self.alloc);
        defer arena.deinit();
        const a = arena.allocator();
        const bytes = std.Io.Dir.cwd().readFileAlloc(disk.io, disk.path, a, .limited(quota * 8)) catch |err| switch (err) {
            error.FileNotFound => {
                self.loaded = true;
                return;
            },
            else => return err,
        };
        const root = try std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{});
        if (root != .object) return error.InvalidStorage;
        errdefer self.clear();
        var it = root.object.iterator();
        while (it.next()) |entry| {
            if (entry.value_ptr.* != .string) return error.InvalidStorage;
            _ = try self.set(entry.key_ptr.*, entry.value_ptr.string);
        }
    }
    self.loaded = true;
}

/// Borrow entries only while converting them to owned VM strings.
pub fn beginRead(self: *Store) !void {
    _ = std.c.pthread_mutex_lock(&self.mu);
    errdefer self.endRead();
    try self.load();
}

pub fn endRead(self: *Store) void {
    _ = std.c.pthread_mutex_unlock(&self.mu);
}

pub fn get(self: *Store, key: Bytes) ?Bytes {
    return self.entries.get(key);
}

pub fn watch(self: *Store, owner: *anyopaque, sink: Notification.Sink, through: u32) !void {
    _ = std.c.pthread_mutex_lock(&self.mu);
    defer _ = std.c.pthread_mutex_unlock(&self.mu);
    try self.observers.put(self.alloc, owner, .{ .sink = sink, .through = through });
}

pub fn unwatch(self: *Store, owner: *anyopaque) void {
    _ = std.c.pthread_mutex_lock(&self.mu);
    defer _ = std.c.pthread_mutex_unlock(&self.mu);
    _ = self.observers.remove(owner);
}

fn less(_: void, a: Bytes, b: Bytes) bool {
    return std.mem.lessThan(u8, a, b);
}

pub fn keys(self: *Store, a: std.mem.Allocator) ![]Bytes {
    const result = try a.alloc(Bytes, self.entries.count());
    var it = self.entries.keyIterator();
    for (result) |*key| key.* = it.next().?.*;
    std.mem.sort(Bytes, result, {}, less);
    return result;
}

pub const Change = enum { set, remove, clear };

pub fn update(self: *Store, owner: *anyopaque, change: Change, key: Bytes, value: Bytes) !void {
    _ = std.c.pthread_mutex_lock(&self.mu);
    defer _ = std.c.pthread_mutex_unlock(&self.mu);
    try self.load();
    if (self.disk != null and self.thread == null) self.thread = try std.Thread.spawn(.{}, worker, .{self});
    switch (change) {
        .set => if (!try self.set(key, value)) return,
        .remove => {
            const pair = self.entries.fetchRemove(key) orelse return;
            self.size -= pair.key.len + pair.value.len;
            self.alloc.free(pair.key);
            self.alloc.free(pair.value);
        },
        .clear => {
            if (self.size == 0 and self.entries.count() == 0) return;
            self.clear();
        },
    }
    // Sinks only enqueue byte copies. Holding the lock until enqueue
    // prevents races with observer shutdown and preserves write order.
    if (self.observers.count() != 0) {
        var it = self.observers.iterator();
        while (it.next()) |item| {
            if (item.key_ptr.* == owner) continue;
            const observer = item.value_ptr.*;
            observer.sink.send(observer.sink.ptr, .{
                .key = if (change == .clear) null else key,
                .value = if (change == .set) value else null,
                .through = observer.through,
            });
        }
    }
    self.revision +%= 1;
    if (self.thread != null and !self.dirty) {
        self.dirty = true;
        _ = std.c.pthread_cond_signal(&self.cv);
    }
}

fn worker(self: *Store) void {
    var retry = false;
    while (true) {
        _ = std.c.pthread_mutex_lock(&self.mu);
        while (!self.stopping and !self.dirty) _ = std.c.pthread_cond_wait(&self.cv, &self.mu);
        if (!self.dirty) {
            _ = std.c.pthread_mutex_unlock(&self.mu);
            return;
        }
        const debounce = !self.stopping;
        _ = std.c.pthread_mutex_unlock(&self.mu);
        if (debounce) {
            var delay = std.c.timespec{ .sec = 0, .nsec = if (retry) 250 * std.time.ns_per_ms else 20 * std.time.ns_per_ms };
            _ = std.c.nanosleep(&delay, null);
        }
        self.persist() catch |err| {
            if (!retry or !debounce) std.log.warn("storage write failed ({s})", .{@errorName(err)});
            // On shutdown try the latest snapshot once, even after a
            // failed in-flight write. Never block shutdown on a full disk.
            if (!debounce) return;
            retry = true;
            continue;
        };
        retry = false;
    }
}

fn persist(self: *Store) !void {
    const disk = self.disk.?;
    var arena = std.heap.ArenaAllocator.init(self.alloc);
    defer arena.deinit();
    const a = arena.allocator();
    var revision: u64 = undefined;
    const pairs = blk: {
        _ = std.c.pthread_mutex_lock(&self.mu);
        defer _ = std.c.pthread_mutex_unlock(&self.mu);
        revision = self.revision;
        const copy = try a.alloc(Pair, self.entries.count());
        var it = self.entries.iterator();
        for (copy) |*pair| {
            const entry = it.next().?;
            pair.* = .{ .key = try a.dupe(u8, entry.key_ptr.*), .value = try a.dupe(u8, entry.value_ptr.*) };
        }
        break :blk copy;
    };
    var file = try std.Io.Dir.cwd().createFileAtomic(disk.io, disk.path, .{
        .make_path = true,
        .replace = true,
        .permissions = .fromMode(0o600),
    });
    defer file.deinit(disk.io);
    var buffer: [8192]u8 = undefined;
    var output = file.file.writer(disk.io, &buffer);
    var json = std.json.Stringify{ .writer = &output.interface };
    try json.beginObject();
    for (pairs) |pair| {
        try json.objectField(pair.key);
        try json.write(pair.value);
    }
    try json.endObject();
    try output.flush();
    try file.replace(disk.io);
    _ = std.c.pthread_mutex_lock(&self.mu);
    defer _ = std.c.pthread_mutex_unlock(&self.mu);
    if (revision == self.revision) self.dirty = false;
}

test "failed storage snapshot stays dirty until atomic replacement succeeds" {
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "store.json", .data = "{}" });
    const path = try tmp.dir.realPathFileAlloc(t.io, "store.json", t.allocator);
    defer t.allocator.free(path);
    var failing = t.FailingAllocator.init(t.allocator, .{});
    var store = Store{ .alloc = failing.allocator(), .disk = .{ .io = t.io, .path = path }, .dirty = true };
    defer store.deinit();
    _ = try store.set("key", "saved");
    failing.fail_index = failing.alloc_index;
    try t.expectError(error.OutOfMemory, store.persist());
    try t.expect(store.dirty);
    failing.fail_index = std.math.maxInt(usize);
    try store.persist();
    try t.expect(!store.dirty);
    const data = try tmp.dir.readFileAlloc(t.io, "store.json", t.allocator, .limited(256));
    defer t.allocator.free(data);
    try t.expectEqualStrings("{\"key\":\"saved\"}", data);
}
