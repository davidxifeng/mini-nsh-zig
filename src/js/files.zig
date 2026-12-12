//! NSH filesystem jobs. One lazily started serial worker per VM. Only IDs
//! cross the engine queue. JS handles are used and released on the VM thread.
const std = @import("std");
const c = std.c;
const access = @import("../core/file_access.zig");
const Bytes = []const u8;
const Z = [*:0]const u8;
const Allocator = std.mem.Allocator;
const max_write = 8 * 1024 * 1024;
const max_in_flight = 64 * 1024 * 1024;
const Operation = enum(u32) {
    read,
    write,
    mkdir,
    exists,
    unlink,
    rmdir,
    rename,
    stat,
    lstat,
    readlink,
    readdir,

    fn writes(op: Operation) bool {
        return switch (op) {
            .write, .mkdir, .unlink, .rmdir, .rename => true,
            else => false,
        };
    }
};

pub const Request = extern struct {
    task: *anyopaque,
    path: [*]const u8,
    path_len: usize,
    data: [*]const u8,
    len: usize,
    op: u32,
    flags: u32,
};

const Entry = extern struct {
    name: Z,
    directory: bool,

    fn less(_: void, a: Entry, b: Entry) bool {
        return std.mem.lessThan(u8, std.mem.span(a.name), std.mem.span(b.name));
    }
};

const Result = extern struct {
    code: ?Z = null,
    data: [*]const u8 = "",
    len: usize = 0,
    entries: ?[*]const Entry = null,
    size: f64 = 0,
    mtime: f64 = 0,
    atime: f64 = 0,
    birthtime: f64 = 0,
    mode: u32 = 0,
    found: bool = false,
};

extern fn qjs_file_finish(task: *anyopaque, result: ?*const Result) void;

pub const Service = struct {
    pending: std.AutoHashMapUnmanaged(u64, *Job) = .empty,
    mu: c.pthread_mutex_t = c.PTHREAD_MUTEX_INITIALIZER,
    cv: c.pthread_cond_t = c.PTHREAD_COND_INITIALIZER,
    thread: ?std.Thread = null,
    stop: bool = false,
    head: ?*Job = null,
    tail: ?*Job = null,
    bytes: std.atomic.Value(usize) = .init(0),

    pub fn shutdown(self: *Service, alloc: Allocator) void {
        if (self.thread) |thread| {
            _ = c.pthread_mutex_lock(&self.mu);
            self.stop = true;
            _ = c.pthread_cond_signal(&self.cv);
            _ = c.pthread_mutex_unlock(&self.mu);
            thread.join();
        }
        var it = self.pending.valueIterator();
        while (it.next()) |job| job.*.finish(false);
        self.pending.deinit(alloc);
    }

    pub fn poll(self: *Service, id: u64) bool {
        const entry = self.pending.fetchRemove(id) orelse return false;
        entry.value.finish(true);
        return true;
    }

    pub fn submit(self: *Service, rt: anytype, id: u64, req: *const Request) !void {
        if (self.pending.count() >= 1024) return error.Quota;
        const wake = rt.core.native_wake orelse return error.Unavailable;
        const op: Operation = @fromBackingInt(@intCast(req.op));
        const assets = rt.core.assets orelse return error.AccessDenied;
        const rules = (assets.file_rules orelse return error.AccessDenied).value;
        const job = try rt.alloc.create(Job);
        errdefer rt.alloc.destroy(job);
        job.* = .{
            .arena = std.heap.ArenaAllocator.init(rt.alloc),
            .service = self,
            .id = id,
            .wake = wake.send,
            .ptr = wake.ptr,
            .io = rt.dirs.io,
            .task = req.task,
            .op = op,
            .flags = req.flags,
            .grant = undefined,
        };
        errdefer job.arena.deinit();
        const a = job.arena.allocator();
        job.grant = try rt.dirs.grant(a, rules, req.path[0..req.path_len], op.writes());
        if (op == .rename) job.target = try rt.dirs.grant(a, rules, req.data[0..req.len], true);
        if (op == .write) {
            if (req.len > max_write) return error.TooLarge;
            try job.reserve(req.len);
        }
        errdefer _ = self.bytes.fetchSub(job.reserved, .monotonic);
        if (op == .write) job.payload = try a.dupe(u8, req.data[0..req.len]);
        try self.pending.put(rt.alloc, id, job);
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
            while (!self.stop and self.head == null) _ = c.pthread_cond_wait(&self.cv, &self.mu);
            if (self.stop) {
                _ = c.pthread_mutex_unlock(&self.mu);
                return;
            }
            const job = self.head.?;
            self.head = job.next;
            if (self.head == null) self.tail = null;
            _ = c.pthread_mutex_unlock(&self.mu);
            job.execute() catch |err| {
                job.result.code = switch (err) {
                    error.System => job.system_code,
                    error.Quota => "ERR_NSH_QUOTA_EXCEEDED",
                    error.TooLarge => "ERR_OUT_OF_RANGE",
                    error.AccessDenied => "ERR_ACCESS_DENIED",
                    error.Directory => "EISDIR",
                    error.InvalidFile => "EINVAL",
                    error.OutOfMemory => "ENOMEM",
                    else => "EIO",
                };
            };
            job.wake(job.ptr, job.id);
        }
    }
};

const Parent = struct { fd: c_int, leaf: Z };
const directory: c.O = .{ .CLOEXEC = true, .DIRECTORY = true, .NOFOLLOW = true };
fn millis(time: c.timespec) f64 {
    return @as(f64, @floatFromInt(time.sec)) * 1000 + @as(f64, @floatFromInt(time.nsec)) / 1e6;
}

const Job = struct {
    arena: std.heap.ArenaAllocator,
    service: *Service,
    io: ?std.Io,
    id: u64,
    ptr: *anyopaque,
    wake: *const fn (*anyopaque, u64) void,
    task: *anyopaque,
    op: Operation,
    flags: u32,
    grant: access.Grant,
    target: ?access.Grant = null,
    payload: Bytes = "",
    next: ?*Job = null,
    reserved: usize = 0,
    system_code: Z = "EIO",
    result: Result = .{},

    fn finish(self: *Job, deliver: bool) void {
        const a = self.arena.child_allocator;
        _ = self.service.bytes.fetchSub(self.reserved, .monotonic);
        qjs_file_finish(self.task, if (deliver) &self.result else null);
        self.arena.deinit();
        a.destroy(self);
    }

    fn reserve(self: *Job, count: usize) !void {
        const old = self.service.bytes.fetchAdd(count, .monotonic);
        if (old + count > max_in_flight) {
            _ = self.service.bytes.fetchSub(count, .monotonic);
            return error.Quota;
        }
        self.reserved += count;
    }

    fn fail(self: *Job) error{System} {
        self.system_code = switch (c.errno(@as(c_int, -1))) {
            .NOENT => "ENOENT",
            .EXIST => "EEXIST",
            .ACCES => "EACCES",
            .NOTDIR => "ENOTDIR",
            .ISDIR => "EISDIR",
            .LOOP => "ELOOP",
            .INVAL => "EINVAL",
            .NOTEMPTY => "ENOTEMPTY",
            .PERM => "EPERM",
            .NOSPC => "ENOSPC",
            .ROFS => "EROFS",
            .XDEV => "EXDEV",
            .NAMETOOLONG => "ENAMETOOLONG",
            .MFILE => "EMFILE",
            else => "EIO",
        };
        return error.System;
    }

    // All operations below the trusted root use descriptors. Never validate
    // a path and then re-open it by absolute name. Reject link traversal.
    fn parent(self: *Job, grant: access.Grant, create: bool) !Parent {
        var fd = c.open(grant.root.ptr, directory);
        if (fd < 0 and c.errno(fd) == .NOENT and grant.create_base and self.io != null) {
            try std.Io.Dir.cwd().createDirPath(self.io.?, grant.root);
            fd = c.open(grant.root.ptr, directory);
        }
        if (fd < 0) return self.fail();
        errdefer _ = c.close(fd);
        var rest = grant.relative;
        while (std.mem.indexOfScalar(u8, rest, '/')) |i| {
            const name = try self.arena.allocator().dupeSentinel(u8, rest[0..i], 0);
            if (create) {
                const code = c.errno(c.mkdirat(fd, name, @intCast(self.flags & 0o777)));
                if (code != .SUCCESS and code != .EXIST) return self.fail();
            }
            const next = c.openat(fd, name, directory);
            if (next < 0) return self.fail();
            _ = c.close(fd);
            fd = next;
            rest = rest[i + 1 ..];
        }
        return .{ .fd = fd, .leaf = if (rest.len == 0) "." else rest.ptr };
    }

    fn execute(self: *Job) !void {
        self.perform() catch |err| {
            if (self.op == .exists and err == error.System and
                (std.mem.eql(u8, std.mem.span(self.system_code), "ENOENT") or std.mem.eql(u8, std.mem.span(self.system_code), "ENOTDIR"))) return;
            return err;
        };
    }

    fn perform(self: *Job) !void {
        const recursive = self.op == .mkdir and self.flags & 0o1000 != 0;
        if (self.grant.at_boundary and (self.op == .unlink or self.op == .rmdir or self.op == .rename)) return error.AccessDenied;
        const p = try self.parent(self.grant, recursive);
        defer _ = c.close(p.fd);
        var st: c.Stat = undefined;
        switch (self.op) {
            .read, .write => {
                var flags: c.O = .{ .CLOEXEC = true, .NOFOLLOW = true, .NONBLOCK = true };
                if (self.op == .write) {
                    flags.ACCMODE = .WRONLY;
                    flags.CREAT = true;
                }
                const fd = c.openat(p.fd, p.leaf, flags, @as(c_uint, 0o600));
                if (fd < 0) return self.fail();
                defer _ = c.close(fd);
                if (c.fstat(fd, &st) != 0) return self.fail();
                if (c.S.ISDIR(st.mode)) return error.Directory;
                if (!c.S.ISREG(st.mode)) return error.InvalidFile;
                if (self.op == .read) return self.read(fd, @intCast(st.size));
                if (st.nlink > 1) return error.AccessDenied;
                if (c.ftruncate(fd, 0) != 0) return self.fail();
                var bytes = self.payload;
                while (bytes.len != 0) {
                    const n = c.write(fd, bytes.ptr, bytes.len);
                    if (n < 0 and c.errno(n) == .INTR) continue;
                    if (n <= 0) return self.fail();
                    bytes = bytes[@intCast(n)..];
                }
            },
            .exists, .stat, .lstat => {
                if (c.fstatat(p.fd, p.leaf, &st, c.AT.SYMLINK_NOFOLLOW) != 0) return self.fail();
                if (self.op == .stat and c.S.ISLNK(st.mode)) return error.AccessDenied;
                self.result.found = true;
                self.result.mode = st.mode;
                self.result.size = @floatFromInt(st.size);
                self.result.mtime = millis(st.mtime());
                self.result.atime = millis(st.atime());
                self.result.birthtime = millis(st.birthtime());
            },
            .mkdir => {
                const code = c.errno(c.mkdirat(p.fd, p.leaf, @intCast(self.flags & 0o777)));
                if (code == .SUCCESS) return;
                if (!recursive or code != .EXIST) return self.fail();
                const dir = c.openat(p.fd, p.leaf, directory);
                if (dir < 0) return self.fail();
                _ = c.close(dir);
            },
            .unlink, .rmdir => if (c.unlinkat(p.fd, p.leaf, if (self.op == .rmdir) c.AT.REMOVEDIR else 0) != 0) return self.fail(),
            .rename => {
                if (self.target.?.at_boundary) return error.AccessDenied;
                const dest = try self.parent(self.target.?, false);
                defer _ = c.close(dest.fd);
                if (c.renameat(p.fd, p.leaf, dest.fd, dest.leaf) != 0) return self.fail();
            },
            .readlink => {
                const raw = try self.arena.allocator().alloc(u8, 4096);
                const len = c.readlinkat(p.fd, p.leaf, raw.ptr, raw.len);
                if (len < 0) return self.fail();
                self.result.data = raw.ptr;
                self.result.len = @intCast(len);
            },
            .readdir => try self.list(p),
        }
    }

    fn read(self: *Job, fd: c_int, size: usize) !void {
        if (size > max_in_flight) return error.TooLarge;
        try self.reserve(size);
        const buf = try self.arena.allocator().alloc(u8, size);
        var used: usize = 0;
        while (used < size) {
            const n = c.read(fd, buf[used..].ptr, size - used);
            if (n < 0 and c.errno(n) == .INTR) continue;
            if (n < 0) return self.fail();
            if (n == 0) break;
            used += @intCast(n);
        }
        self.result.data = if (used == 0) "" else buf.ptr;
        self.result.len = used;
    }

    fn list(self: *Job, p: Parent) !void {
        const fd = c.openat(p.fd, p.leaf, directory);
        if (fd < 0) return self.fail();
        const dir = c.fdopendir(fd) orelse {
            const err = self.fail();
            _ = c.close(fd);
            return err;
        };
        defer _ = c.closedir(dir);
        var entries: std.ArrayList(Entry) = .empty;
        const a = self.arena.allocator();
        while (true) {
            c._errno().* = 0;
            const item = c.readdir(dir) orelse {
                if (c._errno().* != 0) return self.fail();
                break;
            };
            const name = item.name[0..item.namlen];
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            if (entries.items.len >= 10000 or self.reserved + name.len > 1024 * 1024) return error.Quota;
            try self.reserve(name.len);
            const z = try a.dupeSentinel(u8, name, 0);
            try entries.append(a, .{ .name = z, .directory = item.type == c.DT.DIR });
        }
        std.mem.sort(Entry, entries.items, {}, Entry.less);
        self.result.entries = entries.items.ptr;
        self.result.len = entries.items.len;
    }
};
