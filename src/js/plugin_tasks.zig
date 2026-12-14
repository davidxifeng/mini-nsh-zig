//! A queued mount can outlive its VM. The batch holds a ticket, never a
//! direct plugin pointer after close. Only the VM thread posts or closes.
const std = @import("std");
const mount = @import("../core/mount.zig");
const Group = @This();
const Ticket = struct {
    group: *Group,
    task: mount.MainTask,
    next: ?*Ticket = null,
    link: ?*?*Ticket = null,

    fn unlink(t: *Ticket) void {
        t.link.?.* = t.next;
        if (t.next) |n| n.link = t.link;
        t.link = null;
    }

    fn finish(ptr: *anyopaque, run: bool) callconv(.c) void {
        const t: *Ticket = @ptrCast(@alignCast(ptr));
        const g = t.group;
        g.lock();
        if (t.link != null) {
            t.unlink();
            g.running += 1;
            g.unlock();
            t.task.finish(t.task.ptr, run);
            g.lock();
            g.running -= 1;
            if (g.closing and g.running == 0) _ = std.c.pthread_cond_signal(&g.cv);
        }
        g.alloc.destroy(t);
        g.releaseLocked();
    }
};

alloc: std.mem.Allocator,
mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
cv: std.c.pthread_cond_t = std.c.PTHREAD_COND_INITIALIZER,
head: ?*Ticket = null,
refs: usize = 1,
running: usize = 0,
closing: bool = false,

fn lock(g: *Group) void {
    _ = std.c.pthread_mutex_lock(&g.mu);
}
fn unlock(g: *Group) void {
    _ = std.c.pthread_mutex_unlock(&g.mu);
}
fn releaseLocked(g: *Group) void {
    g.refs -= 1;
    const last = g.refs == 0;
    g.unlock();
    if (last) {
        _ = std.c.pthread_mutex_destroy(&g.mu);
        _ = std.c.pthread_cond_destroy(&g.cv);
        g.alloc.destroy(g);
    }
}

pub fn enqueue(slot: *?*Group, a: std.mem.Allocator, queue: *std.ArrayList(mount.MainTask), task: mount.MainTask) !void {
    try queue.ensureUnusedCapacity(a, 1);
    if (slot.* == null) {
        const g = try a.create(Group);
        g.* = .{ .alloc = a };
        slot.* = g;
    }
    const g = slot.*.?;
    const t = try a.create(Ticket);
    g.lock();
    defer g.unlock();
    t.* = .{ .group = g, .task = task, .next = g.head, .link = &g.head };
    if (g.head) |first| first.link = &t.next;
    g.head = t;
    g.refs += 1;
    queue.appendAssumeCapacity(.{ .ptr = t, .finish = Ticket.finish });
}

pub fn close(g: *Group) void {
    g.lock();
    g.closing = true;
    // Never wait for a queued main dispatch (main may be joining us).
    // A task already executing has claimed its payload under this mutex.
    while (g.running != 0) _ = std.c.pthread_cond_wait(&g.cv, &g.mu);
    while (g.head) |t| {
        const task = t.task;
        t.unlink();
        g.unlock();
        task.cancel();
        g.lock();
    }
    g.releaseLocked();
}

test "closing a plugin cancels unpublished and submitted work exactly once before context drop" {
    const State = struct {
        calls: usize = 0,
        cancelled: usize = 0,
        closed: bool = false,
        fn finish(ptr: *anyopaque, run: bool) callconv(.c) void {
            const s: *@This() = @ptrCast(@alignCast(ptr));
            std.debug.assert(!s.closed);
            s.calls += 1;
            if (!run) s.cancelled += 1;
        }
    };
    const a = std.testing.allocator;
    var slot: ?*Group = null;
    var q: std.ArrayList(mount.MainTask) = .empty;
    defer q.deinit(a);
    var s = State{};
    for (0..3) |_| try enqueue(&slot, a, &q, .{ .ptr = &s, .finish = State.finish });
    q.items[1].finish(q.items[1].ptr, true);
    slot.?.close();
    s.closed = true;
    q.items[0].cancel();
    q.items[2].finish(q.items[2].ptr, true);
    try std.testing.expectEqual(3, s.calls);
    try std.testing.expectEqual(2, s.cancelled);
}
