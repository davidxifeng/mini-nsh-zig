//! Fine-grained reactive graph (SolidJS-style: run-once components, signals, effects, owners).
//!
//! Mirrors `nsh-core/src/reactive.rs`:
//! - `Signal(T)`: copyable handle (`SignalId` + `*Graph`), skips notification on equal writes.
//! - `createEffect`: tracks all signals read during execution, cleans up old subscriptions before re-run.
//! - `OwnerId`: hierarchical ownership tree; disposing an owner recursively disposes child owners,
//!   effects, and cleanups (essential for `when()` conditional branches so unmounted subtrees leak nothing).
//! - `batch`: coalesces multiple signal writes so effects flush once at the end of the outermost batch.

const std = @import("std");

pub const SignalId = u32;
pub const EffectId = u32;
pub const OwnerId = u32;

pub const INVALID_OWNER: OwnerId = std.math.maxInt(OwnerId);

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
    alive: bool = true,
    value_ptr: *anyopaque,
    deinit_fn: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator) void,
    producer: ?EffectId = null,
    subscribers: std.ArrayList(Observer) = .empty,
};

const EffectSlot = struct {
    alive: bool = true,
    owner: OwnerId,
    ctx: *anyopaque,
    run_fn: EffectFn,
    ctx_deinit: ?*const fn (ptr: *anyopaque, alloc: std.mem.Allocator) void = null,
    deps: std.ArrayList(Dependency) = .empty,
    cleanups: std.ArrayList(CleanupFn) = .empty,
    scheduled: bool = false,
    computed: bool = false,
    checking: bool = false,
    checked_at: u64 = 0,
};

const OwnerSlot = struct {
    alive: bool = true,
    parent: ?OwnerId = null,
    children: std.ArrayList(OwnerId) = .empty,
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
            return self.graph.signals.items[self.id].alive;
        }

        pub fn get(self: Self) T {
            self.graph.track(self.id);
            return self.getUntracked();
        }

        pub fn getUntracked(self: Self) T {
            const slot = &self.graph.signals.items[self.id];
            std.debug.assert(slot.alive);
            const ptr: *const T = @ptrCast(@alignCast(slot.value_ptr));
            return ptr.*;
        }

        pub fn set(self: Self, next: T) void {
            const slot = &self.graph.signals.items[self.id];
            if (!slot.alive) return;
            const ptr: *T = @ptrCast(@alignCast(slot.value_ptr));
            if (eqlValue(T, ptr.*, next)) return;
            ptr.* = next;
            self.graph.notify(self.id);
        }

        pub fn update(self: Self, comptime func: fn (T) T) void {
            self.set(func(self.getUntracked()));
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
        // Dispose root owner first so user cleanups run cleanly.
        if (self.owners.items.len > 0 and self.owners.items[0].alive) {
            self.disposeOwner(0);
        }
        for (self.signals.items) |*s| {
            if (s.alive) {
                s.deinit_fn(s.value_ptr, self.alloc);
            }
            s.subscribers.deinit(self.alloc);
        }
        self.signals.deinit(self.alloc);

        for (self.effects.items) |*e| {
            e.deps.deinit(self.alloc);
            e.cleanups.deinit(self.alloc);
        }
        self.effects.deinit(self.alloc);

        for (self.owners.items) |*o| {
            o.children.deinit(self.alloc);
            o.effects.deinit(self.alloc);
            o.signals.deinit(self.alloc);
            o.cleanups.deinit(self.alloc);
        }
        self.owners.deinit(self.alloc);
        self.pending_computeds.deinit(self.alloc);
        self.pending_effects.deinit(self.alloc);
    }

    pub fn resetRoot(self: *Graph) !void {
        if (self.owners.items.len > 0 and self.owners.items[0].alive) {
            self.disposeOwner(0);
        }
        for (self.signals.items) |*s| {
            if (s.alive) s.deinit_fn(s.value_ptr, self.alloc);
            s.subscribers.deinit(self.alloc);
        }
        self.signals.clearRetainingCapacity();
        for (self.effects.items) |*e| {
            e.deps.deinit(self.alloc);
            e.cleanups.deinit(self.alloc);
        }
        self.effects.clearRetainingCapacity();
        for (self.owners.items) |*o| {
            o.children.deinit(self.alloc);
            o.effects.deinit(self.alloc);
            o.signals.deinit(self.alloc);
            o.cleanups.deinit(self.alloc);
        }
        self.owners.clearRetainingCapacity();
        self.pending_computeds.clearRetainingCapacity();
        self.pending_effects.clearRetainingCapacity();
        self.current_owner = 0;
        self.current_effect = null;
        self.batch_depth = 0;
        try self.owners.append(self.alloc, .{});
    }

    pub fn rootOwner(self: *const Graph) OwnerId {
        _ = self;
        return 0;
    }

    pub fn createOwner(self: *Graph, parent: ?OwnerId) !OwnerId {
        const p = parent orelse self.current_owner;
        const id: OwnerId = @intCast(self.owners.items.len);
        try self.owners.append(self.alloc, .{ .parent = p });
        if (p < self.owners.items.len and self.owners.items[p].alive) {
            try self.owners.items[p].children.append(self.alloc, id);
        }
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
            if (self.effects.items[eid].alive and self.effects.items[eid].owner == self.current_owner) {
                try self.effects.items[eid].cleanups.append(self.alloc, item);
                return;
            }
        }
        if (self.current_owner < self.owners.items.len and self.owners.items[self.current_owner].alive) {
            try self.owners.items[self.current_owner].cleanups.append(self.alloc, item);
        } else {
            call(ptr, self.alloc);
        }
    }

    /// Forget a completed native operation without running its cancellation
    /// hook. Preserve LIFO order for the owner's remaining effects/resources.
    pub fn removeCleanup(self: *Graph, owner: OwnerId, effect: ?EffectId, ptr: *anyopaque) void {
        const list = if (effect) |eid| &self.effects.items[eid].cleanups else &self.owners.items[owner].cleanups;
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
        if (id >= self.owners.items.len) return;
        if (!self.owners.items[id].alive) return;
        self.owners.items[id].alive = false;
        // Cleanup writes must not rerun effects on a partially disposed subtree.
        self.beginBatch();
        defer self.endBatch();

        // Dispose children first (LIFO).
        const children = self.owners.items[id].children.items;
        var ci = children.len;
        while (ci > 0) {
            ci -= 1;
            self.disposeOwner(children[ci]);
        }

        // Dispose effects owned by this owner.
        const effs = self.owners.items[id].effects.items;
        for (effs) |eid| {
            self.disposeEffect(eid);
        }

        // Run owner cleanups in LIFO order.
        const cleanups = self.owners.items[id].cleanups.items;
        var ki = cleanups.len;
        while (ki > 0) {
            ki -= 1;
            self.runCleanup(cleanups[ki]);
        }
        self.owners.items[id].cleanups.clearRetainingCapacity();

        // Dispose signals owned by this owner.
        const sigs = self.owners.items[id].signals.items;
        for (sigs) |sid| {
            const s = &self.signals.items[sid];
            if (s.alive) {
                s.alive = false;
                s.deinit_fn(s.value_ptr, self.alloc);
                self.clearSignalObservers(sid);
            }
        }
    }

    fn disposeEffect(self: *Graph, eid: EffectId) void {
        if (eid >= self.effects.items.len) return;
        const eff = self.effects.items[eid];
        if (!eff.alive) return;
        self.effects.items[eid].alive = false;
        self.effects.items[eid].scheduled = false;

        self.clearEffectDeps(eid);
        self.runEffectCleanups(eid);

        if (eff.ctx_deinit) |df| {
            df(eff.ctx, self.alloc);
        }
    }

    pub fn createSignal(self: *Graph, comptime T: type, initial: T) !Signal(T) {
        const box = try self.alloc.create(T);
        box.* = initial;
        const id: SignalId = @intCast(self.signals.items.len);
        const deinit_fn = struct {
            fn call(p: *anyopaque, a: std.mem.Allocator) void {
                const typed: *T = @ptrCast(@alignCast(p));
                a.destroy(typed);
            }
        }.call;

        try self.signals.append(self.alloc, .{
            .alive = true,
            .value_ptr = box,
            .deinit_fn = deinit_fn,
        });
        if (self.current_owner < self.owners.items.len and self.owners.items[self.current_owner].alive) {
            try self.owners.items[self.current_owner].signals.append(self.alloc, id);
        }
        return .{ .id = id, .graph = self };
    }

    pub fn createEffect(
        self: *Graph,
        ctx: *anyopaque,
        run_fn: EffectFn,
        ctx_deinit: ?*const fn (*anyopaque, std.mem.Allocator) void,
    ) !EffectId {
        const eid: EffectId = @intCast(self.effects.items.len);
        try self.effects.append(self.alloc, .{
            .alive = true,
            .owner = self.current_owner,
            .ctx = ctx,
            .run_fn = run_fn,
            .ctx_deinit = ctx_deinit,
        });
        if (self.current_owner < self.owners.items.len and self.owners.items[self.current_owner].alive) {
            try self.owners.items[self.current_owner].effects.append(self.alloc, eid);
        }
        self.runEffect(eid);
        return eid;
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
        self.effects.items[eid].computed = true;
        self.signals.items[sid].producer = eid;
    }

    pub fn setTracking(self: *Graph, enabled: bool) bool {
        const prev = self.tracking;
        self.tracking = enabled;
        return prev;
    }

    fn track(self: *Graph, sid: SignalId) void {
        if (self.pending_computeds.items.len != 0) {
            if (self.signals.items[sid].producer) |producer| self.refresh(producer);
        }
        if (!self.tracking) return;
        const eid = self.current_effect orelse return;
        const eff = &self.effects.items[eid];
        if (!eff.alive) return;
        const sig = &self.signals.items[sid];
        if (!sig.alive) return;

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

    fn notify(self: *Graph, sid: SignalId) void {
        const sig = &self.signals.items[sid];
        if (!sig.alive) return;

        self.revision +%= 1;
        for (sig.subscribers.items) |sub| {
            const eid = sub.effect;
            const eff = &self.effects.items[eid];
            if (eff.alive and !eff.scheduled) {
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
        const effect = self.effects.items[eid];
        if (!effect.alive or effect.checking or effect.checked_at == self.revision) return;
        self.effects.items[eid].checking = true;
        defer {
            self.effects.items[eid].checking = false;
            if (!self.effects.items[eid].scheduled) self.effects.items[eid].checked_at = self.revision;
        }
        // Refresh the previous dependencies first. Computing a changed value
        // schedules its readers, including this effect if it needs to rerun.
        for (self.effects.items[eid].deps.items) |dep| {
            if (self.signals.items[dep.signal].producer) |producer| self.refresh(producer);
        }
        if (self.effects.items[eid].scheduled) {
            self.effects.items[eid].scheduled = false;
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
                if (self.effects.items[eid].scheduled) self.refresh(eid);
            }
            self.pending_computeds.clearRetainingCapacity();
            if (idx >= self.pending_effects.items.len) break;
            const eid = self.pending_effects.items[idx];
            idx += 1;
            if (self.effects.items[eid].alive) {
                self.effects.items[eid].scheduled = false;
                self.runEffect(eid);
            }
        }
        self.pending_effects.clearRetainingCapacity();
    }

    fn runEffect(self: *Graph, eid: EffectId) void {
        if (eid >= self.effects.items.len) return;
        if (!self.effects.items[eid].alive) return;

        self.clearEffectDeps(eid);
        self.runEffectCleanups(eid);

        const tracked = self.setTracking(true);
        defer _ = self.setTracking(tracked);
        const prev_effect = self.current_effect;
        const prev_owner = self.current_owner;
        self.current_effect = eid;
        self.current_owner = self.effects.items[eid].owner;
        defer {
            self.current_effect = prev_effect;
            self.current_owner = prev_owner;
        }

        const eff = self.effects.items[eid];
        eff.run_fn(eff.ctx, self);
    }

    fn clearEffectDeps(self: *Graph, eid: EffectId) void {
        const deps = &self.effects.items[eid].deps;
        while (deps.pop()) |dep| {
            const subs = &self.signals.items[dep.signal].subscribers;
            _ = subs.swapRemove(dep.observer);
            if (dep.observer < subs.items.len) {
                const moved = subs.items[dep.observer];
                self.effects.items[moved.effect].deps.items[moved.dep].observer = dep.observer;
            }
        }
    }

    fn clearSignalObservers(self: *Graph, sid: SignalId) void {
        const subs = &self.signals.items[sid].subscribers;
        while (subs.pop()) |sub| {
            const deps = &self.effects.items[sub.effect].deps;
            _ = deps.swapRemove(sub.dep);
            if (sub.dep < deps.items.len) {
                const moved = deps.items[sub.dep];
                self.signals.items[moved.signal].subscribers.items[moved.observer].dep = sub.dep;
            }
        }
    }

    fn runCleanup(self: *Graph, item: CleanupFn) void {
        const tracked = self.setTracking(false);
        defer _ = self.setTracking(tracked);
        item.call(item.ptr, self.alloc);
    }

    fn runEffectCleanups(self: *Graph, eid: EffectId) void {
        const cleanups = self.effects.items[eid].cleanups.items;
        var i = cleanups.len;
        while (i > 0) {
            i -= 1;
            self.runCleanup(cleanups[i]);
        }
        self.effects.items[eid].cleanups.clearRetainingCapacity();
    }
};
