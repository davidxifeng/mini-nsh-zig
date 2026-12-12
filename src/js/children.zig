//! Per-VM macOS subprocesses. Only a task ID crosses the engine wake queue.
//! A child has one blocking kqueue supervisor for its three nonblocking pipes,
//! deadline, exit and control requests. The VM owns every QuickJS reference.
const std = @import("std");
const c = std.c;
const now = @import("../core/trace.zig").now;
const access = @import("../core/file_access.zig");
const Graph = @import("../core/reactive.zig").Graph;
const Rules = @import("../core/process.zig").Rules;
const Allocator = std.mem.Allocator;
const heap = std.heap.c_allocator;
const Z = [*:0]const u8;
const Buffer = std.ArrayList(u8);
const limit = 8 * 1024 * 1024;
const quota: Z = "ERR_NSH_QUOTA_EXCEEDED";
const unavailable: Z = "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM";
const mac = @import("builtin").os.tag == .macos;
extern "c" fn _NSGetEnviron() *[*:null]const ?Z;
extern fn qjs_process_output(task: *anyopaque, stream: u32, data: [*]const u8, len: usize, capture: bool) void;
extern fn qjs_process_finish(task: *anyopaque, status: c_int, failure: ?Z, deliver: bool) void;

pub const Request = extern struct {
    task: *anyopaque,
    argv: [*:null]const ?Z,
    cwd: ?Z,
    timeout_ms: f64,
    capture: bool,
    pipe: bool,
    id: u64,
    pid: c_int,
};

pub const Service = struct {
    pending: std.AutoHashMapUnmanaged(u64, *Child) = .empty,

    pub fn shutdown(self: *Service, alloc: Allocator) void {
        if (!mac) return;
        var it = self.pending.valueIterator();
        while (it.next()) |item| item.*.stop(true);
        it = self.pending.valueIterator();
        while (it.next()) |item| item.*.finish(false);
        self.pending.deinit(alloc);
    }

    pub fn start(self: *Service, rt: anytype, req: *Request, rules: Rules) ?Z {
        if (!mac) return unavailable;
        const command = std.mem.span(req.argv[0].?);
        if (!rules.allows(command)) return "ERR_ACCESS_DENIED";
        if (rt.isolated or rt.core.tasks.virtual_ns != null) {
            const test_rules = Rules{ .execute = rt.core.test_process };
            if (!test_rules.allows(command)) return "ERR_ACCESS_DENIED";
        }
        if (self.pending.count() >= 32) return quota;
        const wake = rt.core.native_wake orelse return unavailable;
        self.pending.ensureUnusedCapacity(rt.alloc, 1) catch return "ENOMEM";
        const child = heap.create(Child) catch return "ENOMEM";
        child.* = .{ .id = req.id, .task = req.task, .ptr = wake.ptr, .wake = wake.send, .capture = req.capture };
        var arena = std.heap.ArenaAllocator.init(heap);
        defer arena.deinit();
        const store = rt.core.assets.?;
        const fs = if (store.file_rules) |f| f.value else access.Rules{};
        child.launch(arena.allocator(), req, rules, rt.dirs, fs) catch |err| {
            const code = switch (err) {
                error.AccessDenied, error.InvalidPath => "cwd",
                error.NoDirectory => "directory",
                error.OutOfMemory => "ENOMEM",
                error.FileNotFound => "ENOENT",
                error.System => child.failure.?,
                else => "EIO",
            };
            child.release();
            return code;
        };
        const graph = rt.graph;
        if (graph.current_owner != 0 or graph.current_effect != null) {
            child.graph = graph;
            child.owner = graph.current_owner;
            if (graph.current_effect) |eid| {
                const effect = graph.effects.items[eid];
                if (effect.alive and effect.owner == child.owner) child.effect = eid;
            }
            graph.onCleanup(child, Child.cancel) catch {
                child.stop(true);
                child.thread.join();
                child.release();
                return "ENOMEM";
            };
        }
        req.pid = child.pid;
        self.pending.putAssumeCapacity(req.id, child);
        return null;
    }

    pub fn control(self: *Service, id: u64, op: u32, text: []const u8) ?Z {
        if (!mac) return unavailable;
        const child = self.pending.get(id) orelse return "EPIPE";
        if (op == 2) {
            child.stop(false);
            return null;
        }
        child.lock();
        defer child.unlock();
        if (child.closed or child.done) return "EPIPE";
        if (op == 1) {
            child.closed = true;
        } else {
            if (text.len > 1024 * 1024 - child.input.items.len + child.offset) return quota;
            if (child.offset != 0) {
                const rest = child.input.items[child.offset..];
                std.mem.copyForwards(u8, child.input.items[0..rest.len], rest);
                child.input.items.len = rest.len;
                child.offset = 0;
            }
            child.input.appendSlice(heap, text) catch return "ENOMEM";
        }
        child.trigger();
        return null;
    }

    pub fn poll(self: *Service, id: u64) bool {
        if (!mac) return false;
        const child = self.pending.get(id) orelse return false;
        child.lock();
        const done = child.done;
        const output = child.output;
        child.output = .{ .empty, .empty };
        child.notified = false;
        if (child.paused and !done) child.trigger();
        child.unlock();

        // JS listeners may spawn another child, resizing the pending map.
        if (done) _ = self.pending.remove(id);
        for (output, 0..) |buf, i| {
            var owned = buf;
            defer owned.deinit(heap);
            if (buf.items.len != 0) qjs_process_output(child.task, @intCast(i), buf.items.ptr, buf.items.len, child.capture);
        }
        if (done) child.finish(true);
        return true;
    }
};

fn close(fd: *c_int) void {
    if (fd.* >= 0) _ = c.close(fd.*);
    fd.* = -1;
}

fn event(ident: c_int, filter: i16, flags: u16, fflags: u32) c.Kevent {
    return .{ .ident = @intCast(ident), .filter = filter, .flags = flags, .fflags = fflags, .data = 0, .udata = 0 };
}

const Child = struct {
    id: u64,
    task: *anyopaque,
    ptr: *anyopaque,
    wake: *const fn (*anyopaque, u64) void,
    capture: bool,
    // These handles are only used by the engine thread.
    graph: ?*Graph = null,
    owner: u32 = 0,
    effect: ?u32 = null,
    thread: std.Thread = undefined,
    pid: c_int = -1,
    queue: c_int = -1,
    out: [2]c_int = .{ -1, -1 },
    stdin: c_int = -1,
    deadline: u64 = 0,
    status: c_int = 0,
    failure: ?Z = null,

    mu: c.pthread_mutex_t = c.PTHREAD_MUTEX_INITIALIZER,
    input: Buffer = .empty,
    offset: usize = 0,
    output: [2]Buffer = .{ .empty, .empty },
    closed: bool = false,
    notified: bool = false,
    paused: bool = false,
    terminating: bool = false,
    shutdown: bool = false,
    done: bool = false,

    fn lock(self: *Child) void {
        _ = c.pthread_mutex_lock(&self.mu);
    }
    fn unlock(self: *Child) void {
        _ = c.pthread_mutex_unlock(&self.mu);
    }
    fn release(self: *Child) void {
        close(&self.queue);
        close(&self.stdin);
        for (&self.out) |*fd| close(fd);
        self.input.deinit(heap);
        for (&self.output) |*buf| buf.deinit(heap);
        _ = c.pthread_mutex_destroy(&self.mu);
        heap.destroy(self);
    }
    fn cancel(ptr: *anyopaque, _: Allocator) void {
        const self: *Child = @ptrCast(@alignCast(ptr));
        self.graph = null;
        self.stop(false);
    }

    fn finish(self: *Child, deliver: bool) void {
        if (self.graph) |graph| graph.removeCleanup(self.owner, self.effect, self);
        self.thread.join();
        qjs_process_finish(self.task, self.status, self.failure, deliver);
        self.release();
    }

    fn check(self: *Child, rc: c_int) error{System}!void {
        if (rc == 0) return;
        const err: c.E = if (rc < 0) c.errno(rc) else @fromBackingInt(@intCast(@as(u16, @intCast(rc))));
        self.failure = switch (err) {
            .NOENT => "ENOENT",
            .ACCES => "EACCES",
            .PERM => "EPERM",
            .NOEXEC => "ENOEXEC",
            .NOTDIR => "ENOTDIR",
            .LOOP => "ELOOP",
            .MFILE => "EMFILE",
            .NOMEM => "ENOMEM",
            .@"2BIG" => "E2BIG",
            else => "EIO",
        };
        return error.System;
    }

    fn descriptor(self: *Child, fd: c_int) !c_int {
        if (fd < 0) try self.check(fd);
        return fd;
    }

    // Pin each path component. A symlink or rename cannot redirect spawn
    // between checking fs.write and changing the child's working directory.
    fn directory(self: *Child, a: Allocator, dirs: access.Directories, fs: access.Rules, cwd: ?Z) !c_int {
        const grant = if (cwd) |raw| try dirs.grant(a, fs, std.mem.span(raw), true) else access.Grant{
            .root = dirs.data orelse return error.NoDirectory,
            .relative = "",
            .create_base = true,
            .at_boundary = true,
        };
        const flags: c.O = .{ .CLOEXEC = true, .DIRECTORY = true, .NOFOLLOW = true };
        var fd = c.open(grant.root.ptr, flags);
        if (fd < 0 and cwd == null and c.errno(fd) == .NOENT and dirs.io != null) {
            try std.Io.Dir.cwd().createDirPath(dirs.io.?, grant.root);
            fd = c.open(grant.root.ptr, flags);
        }
        _ = try self.descriptor(fd);
        errdefer close(&fd);
        var parts = std.mem.tokenizeScalar(u8, grant.relative, '/');
        while (parts.next()) |part| {
            const name = try a.dupeSentinel(u8, part, 0);
            const next = c.openat(fd, name.ptr, flags);
            if (next < 0) {
                const err = c.errno(next);
                if (err == .LOOP) return error.AccessDenied;
                // Darwin may return ENOTDIR before O_NOFOLLOW sees a link.
                if (err == .NOTDIR) {
                    var st: c.Stat = undefined;
                    if (c.fstatat(fd, name.ptr, &st, c.AT.SYMLINK_NOFOLLOW) == 0 and c.S.ISLNK(st.mode)) return error.AccessDenied;
                }
                try self.check(@backingInt(err));
            }
            close(&fd);
            fd = next;
        }
        return fd;
    }

    fn executable(a: Allocator, cmd: Z) !Z {
        if (cmd[0] == '/') return cmd;
        const name = std.mem.span(cmd);
        if (std.mem.indexOfScalar(u8, name, '/') != null) return error.FileNotFound;
        const path = c.getenv("PATH") orelse return error.FileNotFound;
        var dirs = std.mem.tokenizeScalar(u8, std.mem.span(path), ':');
        while (dirs.next()) |dir| {
            if (dir[0] != '/') continue;
            const candidate = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ dir, name }, 0);
            if (c.access(candidate.ptr, c.X_OK) != 0) continue;
            var st: c.Stat = undefined;
            if (c.stat(candidate.ptr, &st) == 0 and c.S.ISREG(st.mode)) return candidate.ptr;
        }
        return error.FileNotFound;
    }

    fn launch(self: *Child, a: Allocator, req: *Request, rules: Rules, dirs: access.Directories, fs: access.Rules) !void {
        const program = try executable(a, req.argv[0].?);
        const cwd = try self.directory(a, dirs, fs, req.cwd);
        defer _ = c.close(cwd);
        var env: std.ArrayList(?Z) = .empty;
        for (std.mem.span(_NSGetEnviron().*)) |entry| {
            const item = std.mem.span(entry.?);
            const eq = std.mem.indexOfScalar(u8, item, '=') orelse continue;
            if (rules.environment(item[0..eq], true)) try env.append(a, entry);
        }
        try env.append(a, null);

        var actions: c.posix_spawn_file_actions_t = undefined;
        try self.check(c.posix_spawn_file_actions_init(&actions));
        defer _ = c.posix_spawn_file_actions_destroy(&actions);
        try self.check(c.posix_spawn_file_actions_addfchdir_np(&actions, cwd));
        var attr: c.posix_spawnattr_t = undefined;
        try self.check(c.posix_spawnattr_init(&attr));
        defer _ = c.posix_spawnattr_destroy(&attr);
        try self.check(c.posix_spawnattr_setflags(&attr, .{ .CLOEXEC_DEFAULT = true, .SETPGROUP = true }));
        try self.check(c.posix_spawnattr_setpgroup(&attr, 0));
        self.queue = try self.descriptor(c.kqueue());
        try self.change(event(0, c.EVFILT.USER, c.EV.ADD | c.EV.CLEAR, 0));
        var ends: [3]c_int = @splat(-1);
        defer for (&ends) |*fd| close(fd);
        for (&ends, 0..) |*end, i| {
            var pipe: [2]c_int = undefined;
            try self.check(c.pipe(&pipe));
            const writing = @intFromBool(i == 0);
            const fd = pipe[writing];
            end.* = pipe[1 - writing];
            if (i == 0) self.stdin = fd else self.out[i - 1] = fd;
            try self.check(c.posix_spawn_file_actions_adddup2(&actions, end.*, @intCast(i)));
            try self.check(c.fcntl(fd, c.F.SETFL, @as(c_int, @bitCast(c.O{ .NONBLOCK = true }))));
            if (i == 0) {
                try self.check(c.fcntl(fd, c.F.SETNOSIGPIPE, @as(c_int, 1)));
                if (!req.pipe) {
                    self.closed = true;
                    close(&self.stdin);
                }
            } else try self.change(event(fd, c.EVFILT.READ, c.EV.ADD, 0));
        }
        if (req.timeout_ms > 0) self.deadline = now() + @as(u64, @intFromFloat(req.timeout_ms * 1e6));
        try self.check(c.posix_spawn(&self.pid, program, &actions, &attr, req.argv, @ptrCast(env.items.ptr)));
        errdefer self.abortAndReap();
        self.thread = try std.Thread.spawn(.{}, supervise, .{self});
    }

    fn change(self: *Child, ev: c.Kevent) !void {
        while (true) {
            const rc = c.kevent(self.queue, &.{ev}, 1, undefined, 0, null);
            if (rc == 0) return;
            if (c.errno(rc) != .INTR) return error.Event;
        }
    }

    fn trigger(self: *Child) void {
        self.change(event(0, c.EVFILT.USER, 0, c.NOTE.TRIGGER)) catch {};
    }

    fn stop(self: *Child, shutdown: bool) void {
        self.lock();
        defer self.unlock();
        self.terminating = true;
        self.shutdown = shutdown;
        self.trigger();
    }

    fn reap(self: *Child) void {
        while (c.waitpid(self.pid, &self.status, 0) < 0) {
            if (c.errno(-1) != .INTR) break;
        }
    }

    fn abortAndReap(self: *Child) void {
        _ = c.kill(-self.pid, .KILL);
        self.reap();
    }

    fn supervise(self: *Child) void {
        self.loop() catch {
            if (self.failure == null) self.failure = "EIO";
            self.abortAndReap();
        };
        self.lock();
        self.done = true;
        const wake = !self.notified and !self.shutdown;
        self.unlock();
        if (wake) self.wake(self.ptr, self.id);
    }

    fn flush(self: *Child) !void {
        self.lock();
        defer self.unlock();
        if (self.stdin < 0) return;
        while (self.offset < self.input.items.len) {
            const bytes = self.input.items[self.offset..];
            const n = c.write(self.stdin, bytes.ptr, bytes.len);
            if (n < 0) switch (c.errno(n)) {
                .INTR => continue,
                .AGAIN => return self.change(event(self.stdin, c.EVFILT.WRITE, c.EV.ADD | c.EV.ONESHOT, 0)),
                else => {
                    self.closed = true;
                    break;
                },
            };
            self.offset += @intCast(n);
        }
        self.offset = 0;
        self.input.clearRetainingCapacity();
        if (self.closed) close(&self.stdin);
    }

    fn readPipe(self: *Child, index: usize) !void {
        const fd = &self.out[index];
        var bytes: [32 * 1024]u8 = undefined;
        const n = c.read(fd.*, &bytes, bytes.len);
        if (n < 0) switch (c.errno(n)) {
            .INTR, .AGAIN => return,
            else => return error.Read,
        };
        if (n == 0) return close(fd);
        self.lock();
        var notify = false;
        defer {
            self.unlock();
            if (notify) self.wake(self.ptr, self.id);
        }
        const output = &self.output[index];
        if (self.capture and @as(usize, @intCast(n)) > limit - output.items.len) {
            self.failure = "ERR_CHILD_PROCESS_STDIO_MAXBUFFER";
            return error.Output;
        }
        try output.appendSlice(heap, bytes[0..@intCast(n)]);
        if (!self.capture) {
            if (!self.notified) {
                self.notified = true;
                notify = true;
            }
            // Stop reading until the VM consumes the batch. Deadlines and
            // control requests remain live even with a blocked producer.
            if (self.output[0].items.len + self.output[1].items.len > limit - bytes.len) {
                for (self.out) |pipe| if (pipe >= 0) try self.change(event(pipe, c.EVFILT.READ, c.EV.DISABLE, 0));
                self.paused = true;
            }
        }
    }

    fn loop(self: *Child) !void {
        var exited = false;
        // A short-lived command can already be a zombie at registration.
        self.change(event(self.pid, c.EVFILT.PROC, c.EV.ADD | c.EV.ONESHOT, c.NOTE.EXIT)) catch {
            if (c.errno(-1) != .SRCH) return error.Event;
            exited = true;
        };
        var draining = false;
        var stopping = false;
        var deadline = self.deadline;
        while (true) {
            self.lock();
            const stop_now = self.shutdown;
            const terminate = self.terminating;
            const resume_reads = self.paused and !self.notified;
            if (resume_reads) self.paused = false;
            self.unlock();
            if (stop_now) return self.abortAndReap();
            if (resume_reads) for (self.out) |fd| {
                if (fd >= 0) try self.change(event(fd, c.EVFILT.READ, c.EV.ENABLE, 0));
            };
            const stamp = now();
            const expired = deadline > 0 and stamp >= deadline;
            if (exited and !draining) {
                // The unreaped leader still pins the process group. Even a
                // detached descendant retaining a pipe must not stall exit.
                _ = c.kill(-self.pid, .KILL);
                draining = true;
                deadline = stamp + 100 * std.time.ns_per_ms;
            } else if (draining and expired) return self.reap();
            if (!exited and stopping and expired) return self.abortAndReap();
            if (!exited and !stopping and (terminate or expired)) {
                if (expired and !terminate) self.failure = "ETIMEDOUT";
                _ = c.kill(-self.pid, .TERM);
                stopping = true;
                deadline = stamp + 250 * std.time.ns_per_ms;
            }
            if (exited and self.out[0] < 0 and self.out[1] < 0) {
                return self.reap();
            }
            const ns = deadline -| stamp;
            const timeout: c.timespec = .{ .sec = @intCast(ns / std.time.ns_per_s), .nsec = @intCast(ns % std.time.ns_per_s) };
            var events: [5]c.Kevent = undefined;
            const n = c.kevent(self.queue, undefined, 0, &events, events.len, if (deadline != 0) &timeout else null);
            if (n < 0) {
                if (c.errno(n) == .INTR) continue;
                return error.Event;
            }
            for (events[0..@intCast(n)]) |ev| switch (ev.filter) {
                c.EVFILT.PROC => exited = true,
                c.EVFILT.USER, c.EVFILT.WRITE => try self.flush(),
                c.EVFILT.READ => if (!self.paused) {
                    const i: usize = if (self.out[0] == ev.ident) 0 else 1;
                    try self.readPipe(i);
                },
                else => {},
            };
        }
    }
};
