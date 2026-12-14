//! Fine-grained reactive graph (SolidJS-style: run-once components, signals, effects, owners).
//!
//! Mirrors `nsh-core/src/reactive.rs`:
//! - `Signal(T)`: copyable handle (`SignalId` + `*Graph`), skips notification on equal writes.
//! - `createEffect`: tracks all signals read during execution, cleans up old subscriptions before re-run.
//! - `OwnerId`: hierarchical ownership tree; disposing an owner recursively disposes child owners,
//!   effects, and cleanups (essential for `when()` conditional branches so unmounted subtrees leak nothing).
//! - `batch`: coalesces multiple signal writes so effects flush once at the end of the outermost batch.

const std = @import("std");

pub const SignalId = u64;
pub const EffectId = u64;
pub const OwnerId = u64;

pub const INVALID_OWNER: OwnerId = std.math.maxInt(OwnerId);
const none = std.math.maxInt(u32);

// Only handles cross a callback boundary. Links on the free list are indices
// embedded in dead slots, so teardown cannot fail for lack of memory.
const Slot = struct {
    generation: u32 = 0,
    next_free: u32 = none,
    alive: bool = true,
};

inline fn index(id: u64) u32 {
    return @truncate(id);
}

inline fn live(items: anytype, id: u64) bool {
    return matches(items, id) and items[index(id)].slot.alive;
}

inline fn matches(items: anytype, id: u64) bool {
    const i = index(id);
    return i < items.len and items[i].slot.generation == id >> 32;
}

fn insertSlot(comptime T: type, list: *std.ArrayList(T), free: *u32, alloc: std.mem.Allocator, value: T) !u64 {
    if (free.* == none) {
        const i = list.items.len;
        if (i >= none) return error.OutOfMemory;
        try list.append(alloc, value);
        return i;
    }
    const i = free.*;
    const old = list.items[i].slot;
    free.* = old.next_free;
    list.items[i] = value;
    list.items[i].slot.generation = old.generation + 1;
    return (@as(u64, old.generation + 1) << 32) | i;
}

fn recycle(slot: *Slot, id: u64, free: *u32) void {
    std.debug.assert(!slot.alive and slot.generation == id >> 32);
    // Retire an exhausted slot rather than allowing an ancient handle to alias.
    if (slot.generation == std.math.maxInt(u32)) return;
    slot.next_free = free.*;
    free.* = index(id);
}

pub const CleanupFn = struct {
    ptr: *anyopaque,
    call: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator) void,
};

pub const EffectFn = *const fn (ctx: *anyopaque, graph: *Graph) void;

// Each side remembers the matching entry in the other adjacency list.
// swapRemove only needs to repair the one edge moved into the hole.
const Observer = struct { effect: EffectId, dep: u32 };
const Dependency = struct { signal: SignalId, observer: u32 };

const SignalSlot = struct {
    slot: Slot = .{},
    value_ptr: *anyopaque,
    deinit_fn: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator) void,
    producer: ?EffectId = null,
    subscribers: std.ArrayList(Observer) = .empty,
};

const EffectSlot = struct {
    slot: Slot = .{},
    owner: OwnerId,
    ctx: *anyopaque,
    run_fn: EffectFn,
    ctx_deinit: ?*const fn (ptr: *anyopaque, alloc: std.mem.Allocator) void = null,
    deps: std.ArrayList(Dependency) = .empty,
    cleanups: std.ArrayList(CleanupFn) = .empty,
    scheduled: bool = false,
    running: bool = false,
    computed: bool = false,
    checking: bool = false,
    checked_at: u64 = 0,
};

const OwnerSlot = struct {
    slot: Slot = .{},
    parent: ?OwnerId = null,
    last_child: ?OwnerId = null,
    previous: ?OwnerId = null,
    next: ?OwnerId = null,
    effects: std.ArrayList(EffectId) = .empty,
    signals: std.ArrayList(SignalId) = .empty,
    cleanups: std.ArrayList(CleanupFn) = .empty,
};

pub fn Signal(comptime T: type) type {
    return struct {
        id: SignalId,
        graph: *Graph,

        const Self = @This();

        pub fn alive(self: Self) bool {
            return live(self.graph.signals.items, self.id);
        }

        pub fn get(self: Self) T {
            self.graph.track(self.id);
            return self.getUntracked();
        }

        pub fn getUntracked(self: Self) T {
            if (!self.alive()) @panic("read of disposed signal");
            const slot = &self.graph.signals.items[index(self.id)];
            const ptr: *const T = @ptrCast(@alignCast(slot.value_ptr));
            return ptr.*;
        }

        pub fn set(self: Self, next: T) void {
            if (!self.alive()) return;
            const slot = &self.graph.signals.items[index(self.id)];
            const ptr: *T = @ptrCast(@alignCast(slot.value_ptr));
            if (eqlValue(T, ptr.*, next)) return;
            ptr.* = next;
            self.graph.notify(self.id);
        }

        pub fn update(self: Self, comptime func: fn (T) T) void {
            if (self.alive()) self.set(func(self.getUntracked()));
        }
    };
}

fn eqlValue(comptime T: type, a: T, b: T) bool {
    const info = @typeInfo(T);
    switch (info) {
        .pointer => |p| {
            if (p.size == .slice and p.child == u8) {
                return std.mem.eql(u8, a, b);
            }
            return a == b;
        },
        .optional => |o| return if (a) |value| b != null and eqlValue(o.child, value, b.?) else b == null,
        .@"struct", .@"enum", .@"union" => {
            if (@hasDecl(T, "eql")) {
                return T.eql(a, b);
            }
            return std.meta.eql(a, b);
        },
        else => return a == b,
    }
}

pub const Graph = struct {
    alloc: std.mem.Allocator,
    signals: std.ArrayList(SignalSlot) = .empty,
    effects: std.ArrayList(EffectSlot) = .empty,
    owners: std.ArrayList(OwnerSlot) = .empty,

    free_signal: u32 = none,
    free_effect: u32 = none,
    free_owner: u32 = none,
    current_owner: OwnerId = 0,
    current_effect: ?EffectId = null,
    batch_depth: u32 = 0,
    tracking: bool = true,
    flushing: bool = false,
    revision: u64 = 1,
    pending_computeds: std.ArrayList(EffectId) = .empty,
    pending_effects: std.ArrayList(EffectId) = .empty,

    pub fn init(alloc: std.mem.Allocator) !Graph {
        var g = Graph{ .alloc = alloc };
        // Owner 0 is the root owner.
        try g.owners.append(alloc, .{});
        return g;
    }

    pub fn deinit(self: *Graph) void {
        self.disposeOwner(0);
        self.signals.deinit(self.alloc);
        self.effects.deinit(self.alloc);
        self.owners.deinit(self.alloc);
        self.pending_computeds.deinit(self.alloc);
        self.pending_effects.deinit(self.alloc);
    }

    pub fn resetRoot(self: *Graph) !void {
        self.disposeOwner(0);
        // Keep generations across reloads. Only the root is a stable sentinel.
        self.owners.items[0] = .{};
        self.pending_computeds.clearRetainingCapacity();
        self.pending_effects.clearRetainingCapacity();
        self.current_owner = 0;
        self.current_effect = null;
        self.batch_depth = 0;
    }

    pub fn rootOwner(self: *const Graph) OwnerId {
        _ = self;
        return 0;
    }

    pub fn ownerAlive(self: *const Graph, id: OwnerId) bool {
        return live(self.owners.items, id);
    }

    pub fn effectOwner(self: *const Graph, id: EffectId) ?OwnerId {
        return if (live(self.effects.items, id)) self.effects.items[index(id)].owner else null;
    }

    pub fn lastChild(self: *const Graph, id: OwnerId) ?OwnerId {
        if (!self.ownerAlive(id)) return null;
        return self.owners.items[index(id)].last_child;
    }

    pub fn previousSibling(self: *const Graph, id: OwnerId) ?OwnerId {
        if (!self.ownerAlive(id)) return null;
        return self.owners.items[index(id)].previous;
    }

    pub fn createOwner(self: *Graph, parent: ?OwnerId) !OwnerId {
        const p = parent orelse self.current_owner;
        if (!self.ownerAlive(p)) return error.DisposedOwner;
        const previous = self.owners.items[index(p)].last_child;
        const id = try insertSlot(OwnerSlot, &self.owners, &self.free_owner, self.alloc, .{ .parent = p, .previous = previous });
        if (previous) |sibling| self.owners.items[index(sibling)].next = id;
        self.owners.items[index(p)].last_child = id;
        return id;
    }

    pub fn enterOwner(self: *Graph, id: OwnerId) OwnerId {
        const prev = self.current_owner;
        self.current_owner = id;
        return prev;
    }

    pub fn leaveOwner(self: *Graph, prev: OwnerId) void {
        self.current_owner = prev;
    }

    pub fn onCleanup(self: *Graph, ptr: *anyopaque, call: *const fn (*anyopaque, std.mem.Allocator) void) !void {
        const item = CleanupFn{ .ptr = ptr, .call = call };
        if (self.current_effect) |eid| {
            if (self.effectOwner(eid) == self.current_owner) {
                try self.effects.items[index(eid)].cleanups.append(self.alloc, item);
                return;
            }
        }
        if (self.ownerAlive(self.current_owner)) {
            try self.owners.items[index(self.current_owner)].cleanups.append(self.alloc, item);
        } else {
            call(ptr, self.alloc);
        }
    }

    /// Forget a completed native operation without running its cancellation
    /// hook. Preserve LIFO order for the owner's remaining effects/resources.
    pub fn removeCleanup(self: *Graph, owner: OwnerId, effect: ?EffectId, ptr: *anyopaque) void {
        // A sibling cleanup may finish the operation during disposal.
        if (!matches(self.owners.items, owner)) return;
        if (effect) |eid| {
            if (!matches(self.effects.items, eid) or self.effects.items[index(eid)].owner != owner) return;
        }
        const list = if (effect) |eid| &self.effects.items[index(eid)].cleanups else &self.owners.items[index(owner)].cleanups;
        var i = list.items.len;
        while (i > 0) {
            i -= 1;
            if (list.items[i].ptr == ptr) {
                _ = list.orderedRemove(i);
                return;
            }
        }
    }

    pub fn disposeOwner(self: *Graph, id: OwnerId) void {
        if (!self.ownerAlive(id)) return;
        const i = index(id);
        const owner = &self.owners.items[i];
        owner.slot.alive = false;
        // Intrusive sibling links keep LIFO teardown even when an arbitrary
        // keyed row disappears. Unlink before calling reentrant cleanups.
        if (owner.previous) |prev| self.owners.items[index(prev)].next = owner.next;
        if (owner.next) |next| {
            self.owners.items[index(next)].previous = owner.previous;
        } else if (owner.parent) |p| {
            self.owners.items[index(p)].last_child = owner.previous;
        }
        self.beginBatch();
        defer self.endBatch();
        // Never keep a slot pointer or cleanup slice across a callback. It
        // may grow the arena, dispose a sibling or unregister another hook.
        while (self.owners.items[i].last_child) |child| self.disposeOwner(child);
        for (self.owners.items[i].effects.items) |eid| self.disposeEffect(eid);
        while (self.owners.items[i].cleanups.pop()) |item| self.runCleanup(item);
        for (self.owners.items[i].signals.items) |sid| {
            const s = &self.signals.items[index(sid)];
            s.slot.alive = false;
            self.clearSignalObservers(sid);
            s.deinit_fn(s.value_ptr, self.alloc);
            s.subscribers.clearAndFree(self.alloc);
            recycle(&s.slot, sid, &self.free_signal);
        }
        const dead = &self.owners.items[i];
        dead.effects.clearAndFree(self.alloc);
        dead.signals.clearAndFree(self.alloc);
        dead.cleanups.clearAndFree(self.alloc);
        if (id != 0) recycle(&dead.slot, id, &self.free_owner);
    }

    fn disposeEffect(self: *Graph, eid: EffectId) void {
        if (!live(self.effects.items, eid)) return;
        const i = index(eid);
        self.effects.items[i].slot.alive = false;
        self.effects.items[i].scheduled = false;
        self.clearEffectDeps(eid);
        while (self.effects.items[i].cleanups.pop()) |item| self.runCleanup(item);
        if (!self.effects.items[i].running) self.releaseEffect(eid);
    }

    fn releaseEffect(self: *Graph, eid: EffectId) void {
        const i = index(eid);
        const effect = &self.effects.items[i];
        effect.deps.clearAndFree(self.alloc);
        effect.cleanups.clearAndFree(self.alloc);
        if (effect.ctx_deinit) |df| df(effect.ctx, self.alloc);
        recycle(&self.effects.items[i].slot, eid, &self.free_effect);
    }

    pub fn createSignal(self: *Graph, comptime T: type, initial: T) !Signal(T) {
        if (!self.ownerAlive(self.current_owner)) return error.DisposedOwner;
        const owned = &self.owners.items[index(self.current_owner)].signals;
        try owned.ensureUnusedCapacity(self.alloc, 1);
        const box = try self.alloc.create(T);
        errdefer self.alloc.destroy(box);
        box.* = initial;
        const id = try insertSlot(SignalSlot, &self.signals, &self.free_signal, self.alloc, .{
            .value_ptr = box,
            .deinit_fn = struct {
                fn call(p: *anyopaque, a: std.mem.Allocator) void {
                    const typed: *T = @ptrCast(@alignCast(p));
                    a.destroy(typed);
                }
            }.call,
        });
        owned.appendAssumeCapacity(id);
        return .{ .id = id, .graph = self };
    }

    pub fn createEffect(
        self: *Graph,
        ctx: *anyopaque,
        run_fn: EffectFn,
        ctx_deinit: ?*const fn (*anyopaque, std.mem.Allocator) void,
    ) !EffectId {
        if (!self.ownerAlive(self.current_owner)) return error.DisposedOwner;
        const owned = &self.owners.items[index(self.current_owner)].effects;
        try owned.ensureUnusedCapacity(self.alloc, 1);
        const eid = try insertSlot(EffectSlot, &self.effects, &self.free_effect, self.alloc, .{
            .owner = self.current_owner,
            .ctx = ctx,
            .run_fn = run_fn,
            .ctx_deinit = ctx_deinit,
        });
        owned.appendAssumeCapacity(eid);
        self.runEffect(eid);
        return eid;
    }

    pub const Callback = struct {
        ctx: *anyopaque,
        run: EffectFn,
        destroy: *const fn (*anyopaque, std.mem.Allocator) void,
    };

    /// Borrow the normal tracking slot so reads, nested cleanup and writes
    /// observe the same id as a retained effect. Never flush a stack callback.
    pub fn probeBinding(self: *Graph, ctx: *anyopaque, first: EffectFn, promote: *const fn (*anyopaque, std.mem.Allocator) error{OutOfMemory}!Callback) !void {
        const owner = self.current_owner;
        if (!self.ownerAlive(owner)) return error.DisposedOwner;
        const before = self.lastChild(owner);
        const pos = self.owners.items[index(owner)].effects.items.len;
        self.beginBatch();
        defer self.endBatch();
        const id = try self.createEffect(ctx, first, null);
        if (!live(self.effects.items, id)) return; // first run disposed its own owner
        var retained = false;
        defer if (!retained) {
            _ = self.owners.items[index(owner)].effects.orderedRemove(pos);
            self.disposeEffect(id);
        };
        const e = self.effects.items[index(id)];
        if (e.deps.items.len == 0 and e.cleanups.items.len == 0 and self.lastChild(owner) == before) return;
        const cb = try promote(ctx, self.alloc);
        const slot = &self.effects.items[index(id)];
        slot.ctx = cb.ctx;
        slot.run_fn = cb.run;
        slot.ctx_deinit = cb.destroy;
        retained = true;
    }

    pub fn batch(self: *Graph, ctx: *anyopaque, func: *const fn (*anyopaque, *Graph) void) void {
        self.batch_depth += 1;
        defer {
            self.batch_depth -= 1;
            if (self.batch_depth == 0) {
                self.flush();
            }
        }
        func(ctx, self);
    }

    pub fn beginBatch(self: *Graph) void {
        self.batch_depth += 1;
    }

    pub fn endBatch(self: *Graph) void {
        if (self.batch_depth > 0) {
            self.batch_depth -= 1;
            if (self.batch_depth == 0) {
                self.flush();
            }
        }
    }

    /// Link a derived signal to its producing effect. Readers inside a batch
    /// can now pull pending dependencies before the ordinary effects flush.
    pub fn linkComputed(self: *Graph, sid: SignalId, eid: EffectId) void {
        if (!live(self.signals.items, sid) or !live(self.effects.items, eid)) return;
        self.effects.items[index(eid)].computed = true;
        self.signals.items[index(sid)].producer = eid;
    }

    pub fn setTracking(self: *Graph, enabled: bool) bool {
        const prev = self.tracking;
        self.tracking = enabled;
        return prev;
    }

    pub fn track(self: *Graph, sid: SignalId) void {
        if (!live(self.signals.items, sid)) return;
        if (self.pending_computeds.items.len != 0) {
            if (self.signals.items[index(sid)].producer) |producer| {
                self.refresh(producer);
                if (!live(self.signals.items, sid)) return;
            }
        }
        if (!self.tracking) return;
        const eid = self.current_effect orelse return;
        if (!live(self.effects.items, eid)) return;
        const eff = &self.effects.items[index(eid)];
        const sig = &self.signals.items[index(sid)];

        // A typical list binding reads a handful of signals while the
        // shared source can have thousands of readers. Search the smaller side.
        if (eff.deps.items.len <= sig.subscribers.items.len) {
            for (eff.deps.items) |dep| if (dep.signal == sid) return;
        } else {
            for (sig.subscribers.items) |sub| if (sub.effect == eid) return;
        }
        sig.subscribers.ensureUnusedCapacity(self.alloc, 1) catch return;
        eff.deps.ensureUnusedCapacity(self.alloc, 1) catch return;
        const observer: u32 = @intCast(sig.subscribers.items.len);
        const dep: u32 = @intCast(eff.deps.items.len);
        sig.subscribers.appendAssumeCapacity(.{ .effect = eid, .dep = dep });
        eff.deps.appendAssumeCapacity(.{ .signal = sid, .observer = observer });
    }

    pub fn notify(self: *Graph, sid: SignalId) void {
        if (!live(self.signals.items, sid)) return;
        const sig = &self.signals.items[index(sid)];

        self.revision +%= 1;
        for (sig.subscribers.items) |sub| {
            const eid = sub.effect;
            const eff = &self.effects.items[index(eid)];
            if (eff.slot.alive and !eff.scheduled) {
                const queue = if (eff.computed) &self.pending_computeds else &self.pending_effects;
                queue.append(self.alloc, eid) catch continue;
                eff.scheduled = true;
            }
        }
        if (self.batch_depth == 0) {
            self.flush();
        }
    }

    fn refresh(self: *Graph, eid: EffectId) void {
        if (!live(self.effects.items, eid)) return;
        const i = index(eid);
        const effect = &self.effects.items[i];
        if (effect.checking or effect.checked_at == self.revision) return;
        effect.checking = true;
        defer if (live(self.effects.items, eid)) {
            self.effects.items[i].checking = false;
            if (!self.effects.items[i].scheduled) self.effects.items[i].checked_at = self.revision;
        };
        var n: usize = 0;
        while (n < self.effects.items[i].deps.items.len) {
            const sid = self.effects.items[i].deps.items[n].signal;
            if (self.signals.items[index(sid)].producer) |producer| {
                self.refresh(producer);
                if (!live(self.effects.items, eid)) return;
                // A dependency may have been swap-removed by the producer.
                const deps = self.effects.items[i].deps.items;
                if (n >= deps.len or deps[n].signal != sid) continue;
            }
            n += 1;
        }
        if (self.effects.items[i].scheduled) {
            self.effects.items[i].scheduled = false;
            self.runEffect(eid);
        }
    }

    fn flush(self: *Graph) void {
        if (self.flushing) return;
        self.flushing = true;
        defer self.flushing = false;
        var idx: usize = 0;
        while (true) {
            var i: usize = 0;
            while (i < self.pending_computeds.items.len) : (i += 1) {
                const eid = self.pending_computeds.items[i];
                if (live(self.effects.items, eid) and self.effects.items[index(eid)].scheduled) self.refresh(eid);
            }
            self.pending_computeds.clearRetainingCapacity();
            if (idx >= self.pending_effects.items.len) break;
            const eid = self.pending_effects.items[idx];
            idx += 1;
            if (live(self.effects.items, eid) and self.effects.items[index(eid)].scheduled) {
                self.effects.items[index(eid)].scheduled = false;
                self.runEffect(eid);
            }
        }
        self.pending_effects.clearRetainingCapacity();
    }

    fn runEffect(self: *Graph, eid: EffectId) void {
        if (!live(self.effects.items, eid)) return;
        const i = index(eid);
        const was_running = self.effects.items[i].running;
        self.effects.items[i].running = true;
        defer {
            self.effects.items[i].running = was_running;
            if (!was_running and !self.effects.items[i].slot.alive) self.releaseEffect(eid);
        }
        self.clearEffectDeps(eid);
        while (self.effects.items[i].cleanups.pop()) |item| {
            self.runCleanup(item);
            if (!self.effects.items[i].slot.alive) return;
        }

        const tracked = self.setTracking(true);
        defer _ = self.setTracking(tracked);
        const prev_effect = self.current_effect;
        const prev_owner = self.current_owner;
        self.current_effect = eid;
        self.current_owner = self.effects.items[index(eid)].owner;
        defer {
            self.current_effect = prev_effect;
            self.current_owner = prev_owner;
        }

        const eff = self.effects.items[index(eid)];
        eff.run_fn(eff.ctx, self);
    }

    fn clearEffectDeps(self: *Graph, eid: EffectId) void {
        const deps = &self.effects.items[index(eid)].deps;
        while (deps.pop()) |dep| {
            const subs = &self.signals.items[index(dep.signal)].subscribers;
            _ = subs.swapRemove(dep.observer);
            if (dep.observer < subs.items.len) {
                const moved = subs.items[dep.observer];
                self.effects.items[index(moved.effect)].deps.items[moved.dep].observer = dep.observer;
            }
        }
    }

    fn clearSignalObservers(self: *Graph, sid: SignalId) void {
        const subs = &self.signals.items[index(sid)].subscribers;
        while (subs.pop()) |sub| {
            const deps = &self.effects.items[index(sub.effect)].deps;
            _ = deps.swapRemove(sub.dep);
            if (sub.dep < deps.items.len) {
                const moved = deps.items[sub.dep];
                self.signals.items[index(moved.signal)].subscribers.items[moved.observer].dep = sub.dep;
            }
        }
    }

    fn runCleanup(self: *Graph, item: CleanupFn) void {
        const tracked = self.setTracking(false);
        defer _ = self.setTracking(tracked);
        item.call(item.ptr, self.alloc);
    }
};

test "disposed graph slots release their buffers and stale handles cannot target replacements" {
    const t = std.testing;
    var g = try Graph.init(t.allocator);
    defer g.deinit();
    const State = struct {
        signal: Signal(u32) = undefined,
        runs: usize = 0,
        cleanups: usize = 0,

        fn run(ptr: *anyopaque, graph: *Graph) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            _ = self.signal.get();
            self.runs += 1;
            graph.onCleanup(self, clean) catch unreachable;
        }
        fn clean(ptr: *anyopaque, _: std.mem.Allocator) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.cleanups += 1;
        }
    };
    var state = State{};
    var old_owner = INVALID_OWNER;
    var old_effect: EffectId = std.math.maxInt(EffectId);
    var old_signal: ?Signal(u32) = null;
    for (0..2048) |n| {
        if (n == 1024) try g.resetRoot();
        const owner = try g.createOwner(null);
        const saved = g.enterOwner(owner);
        state.signal = try g.createSignal(u32, 1);
        try g.onCleanup(&state, State.clean);
        const eid = try g.createEffect(&state, State.run, null);
        g.leaveOwner(saved);
        if (old_signal) |stale| {
            try t.expect(!stale.alive());
            stale.set(7);
            try t.expectEqual(1, state.signal.get());
            try t.expectError(error.DisposedOwner, g.createOwner(old_owner));
            g.disposeOwner(old_owner);
            g.removeCleanup(owner, old_effect, &state);
            g.removeCleanup(old_owner, null, &state);
            g.linkComputed(state.signal.id, old_effect);
            try t.expect(g.signals.items[0].producer == null);
            g.endBatch();
            try t.expectEqual(n + 1, state.runs);
        }
        g.beginBatch();
        state.signal.set(2);
        old_signal = state.signal;
        old_owner = owner;
        old_effect = eid;
        g.disposeOwner(owner);
        try t.expectEqual(null, g.lastChild(0));
        try t.expectEqual(2 * (n + 1), state.cleanups);
        try t.expectEqual(0, g.effects.items[0].deps.capacity + g.effects.items[0].cleanups.capacity);
        try t.expectEqual(0, g.signals.items[0].subscribers.capacity);
        const dead = g.owners.items[1];
        try t.expectEqual(0, dead.signals.capacity + dead.effects.capacity + dead.cleanups.capacity);
    }
    g.endBatch();
    try t.expectEqual(2, g.owners.items.len);
    try t.expectEqual(1, g.signals.items.len);
    try t.expectEqual(1, g.effects.items.len);
}

test "owner disposal handles sibling removal and arena growth during LIFO cleanup" {
    const t = std.testing;
    var g = try Graph.init(t.allocator);
    defer g.deinit();
    const State = struct {
        graph: *Graph,
        digit: u32,
        log: *u32,
        sibling: ?OwnerId = null,

        fn clean(ptr: *anyopaque, _: std.mem.Allocator) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.log.* = self.log.* * 10 + self.digit;
            if (self.sibling) |id| {
                for (0..64) |_| _ = self.graph.createOwner(0) catch unreachable;
                self.graph.disposeOwner(id);
            }
        }
    };
    const parent = try g.createOwner(null);
    var log: u32 = 0;
    var states: [5]State = undefined;
    var ids: [5]OwnerId = undefined;
    for (&states, 0..) |*state, i| {
        state.* = .{ .graph = &g, .log = &log, .digit = @intCast(i + 1) };
        ids[i] = try g.createOwner(parent);
        const saved = g.enterOwner(ids[i]);
        try g.onCleanup(state, State.clean);
        g.leaveOwner(saved);
    }
    states[4].sibling = ids[1];
    g.disposeOwner(ids[2]);
    g.disposeOwner(parent);
    try t.expectEqual(35241, log);
}

test "disposing the currently executing effect defers context destruction" {
    var g = try Graph.init(std.testing.allocator);
    defer g.deinit();
    const State = struct {
        freed: bool = false,

        fn run(ptr: *anyopaque, graph: *Graph) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            graph.disposeOwner(graph.current_owner);
            std.debug.assert(!self.freed);
        }
        fn destroy(ptr: *anyopaque, _: std.mem.Allocator) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.freed = true;
        }
    };
    var state = State{};
    const saved = g.enterOwner(try g.createOwner(null));
    const eid = try g.createEffect(&state, State.run, State.destroy);
    g.leaveOwner(saved);
    try std.testing.expect(state.freed);
    try std.testing.expectEqual(null, g.effectOwner(eid));
}
