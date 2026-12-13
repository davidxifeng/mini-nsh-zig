// Layout remains at committed bounds. A transient presentation follows the
// previous frame (or an interrupted transition) until the next commit.
const std = @import("std");
const mount = @import("mount.zig");
const curve = @import("curve.zig");

pub const Phase = struct {
    driver: curve.Driver = .{},
    delay: f64 = 0,
    scale: bool = false,
    fitted: bool = false,
};
pub const Config = struct {
    create: ?Phase = null,
    update: ?Phase = null,
    delete: ?Phase = null,
};

// Resolve affected frames while the complete shadow tree is available.
// A resized sibling passes the motion on to its children unless it also
// changed membership. A moved sibling needs no child translation.
pub fn scopeFrames(alloc: std.mem.Allocator, tree: anytype, packets: anytype, items: []mount.MountItem) !void {
    var scoped = false;
    for (packets) |packet| {
        const cmd = &packet.data.?.value;
        if (cmd.op != .layout) continue;
        if (cmd.node == 0) return; // A whole-layout animation takes precedence.
        scoped = true;
    }
    if (!scoped) return;
    var resized: std.AutoHashMapUnmanaged(u32, bool) = .empty;
    defer resized.deinit(alloc);
    for (items) |item| switch (item) {
        .frame => |frame| if (frame.previous) |old| {
            if (!frame.rect.sizeEql(old)) {
                const entry = try resized.getOrPut(alloc, frame.id);
                if (!entry.found_existing) entry.value_ptr.* = true;
            }
        },
        .insert => |v| try resized.put(alloc, v.parent, false),
        .remove => |v| try resized.put(alloc, v.parent, false),
        else => {},
    };
    var ancestors: std.ArrayList(u32) = .empty;
    defer ancestors.deinit(alloc);
    for (packets) |packet| {
        const cmd = &packet.data.?.value;
        if (cmd.op != .layout) continue;
        const owner = tree.getNode(cmd.node) orelse continue;
        ancestors.clearRetainingCapacity();
        var parent = owner.parent;
        while (parent) |id| {
            try ancestors.append(alloc, id);
            parent = (tree.getNode(id) orelse break).parent;
        }
        for (items) |*item| {
            if (item.* != .frame or item.frame.scope != 0 or item.frame.previous == null) continue;
            var id = item.frame.id;
            var carried = true;
            while (tree.getNode(id)) |n| {
                if (id == cmd.node or (carried and n.parent != null and std.mem.indexOfScalar(u32, ancestors.items, n.parent.?) != null)) {
                    item.frame.scope = cmd.node;
                    break;
                }
                id = n.parent orelse break;
                carried = carried and (resized.get(id) orelse false);
            }
        }
    }
}

// The time it takes a spring released at rest to stay within 0.1% of
// its target. Use the stable reciprocal for the overdamped slow root.
pub fn settleMs(stiffness: f64, damping: f64, mass: f64) f64 {
    if (stiffness <= 0 or damping <= 0 or mass <= 0) return 0;
    const omega = @sqrt(stiffness / mass);
    const zeta = damping / (2 * mass * omega);
    const decay = @log(@as(f64, 1000));
    const seconds = if (@abs(zeta - 1) < 0.001) 9.233 / omega else if (zeta < 1) decay / (omega * zeta) else blk: {
        const root = @sqrt(zeta * zeta - 1);
        const weight = (zeta + root) / (2 * root);
        break :blk (decay + @log(weight)) * (zeta + root) / omega;
    };
    return if (std.math.isFinite(seconds)) std.math.clamp(seconds * 1000, 0, 10000) else 1000;
}

test "layout spring lifetime is bounded and matches the critical response" {
    try std.testing.expectApproxEqAbs(@as(f64, 1154.125), settleMs(64, 16, 1), 0.001);
    try std.testing.expectEqual(0, settleMs(64, 0, 1));
    try std.testing.expectEqual(10000, settleMs(1, 1e9, 1));
}

pub const Track = struct {
    node: u32,
    kind: enum { create, update, delete },
    from: mount.Rect,
    to: mount.Rect,
    phase: Phase,
    start: u64,
    token: u32,
    progress: f64 = 0,
    done: bool = false,

    pub fn frame(t: Track) mount.Rect {
        const p: f32 = @floatCast(t.progress);
        var r: mount.Rect = undefined;
        inline for (.{ "x", "y", "w", "h" }) |key| {
            @field(r, key) = std.math.lerp(@field(t.from, key), @field(t.to, key), p);
        }
        r.w = @max(0, r.w);
        r.h = @max(0, r.h);
        return r;
    }

    fn advance(t: *Track, now: u64) void {
        const ms = @as(f64, @floatFromInt(now -| t.start)) / std.time.ns_per_ms - t.phase.delay;
        if (ms < 0) return;
        const d = t.phase.driver;
        const state = d.at(.{ .value = 0 }, ms);
        t.done = if (t.phase.fitted) ms >= d.duration else state.done;
        t.progress = if (t.done) 1 else state.value;
    }
};

pub const Player = struct {
    tracks: std.array_hash_map.Auto(u32, Track) = .empty,
    waiting: std.ArrayList(u32) = .empty,
    playing: bool = false,

    pub fn deinit(self: *Player, alloc: std.mem.Allocator) void {
        self.tracks.deinit(alloc);
        self.waiting.deinit(alloc);
    }

    pub fn tick(self: *Player, now: u64) void {
        self.playing = false;
        var i = self.tracks.count();
        while (i > 0) {
            i -= 1;
            const t = &self.tracks.values()[i];
            if (t.done) {
                self.tracks.swapRemoveAt(i);
                continue;
            }
            t.advance(now);
            if (!t.done) self.playing = true;
        }
    }

    pub fn deliver(self: *Player, replies: anytype) void {
        var i: usize = 0;
        outer: while (i < self.waiting.items.len) {
            const token = self.waiting.items[i];
            for (self.tracks.values()) |t| if (t.token == token and !t.done) {
                i += 1;
                continue :outer;
            };
            _ = self.waiting.orderedRemove(i);
            replies.appendAssumeCapacity(.{ .token = token, .value = 0, .finished = true });
        }
    }

    pub fn mountChanges(self: *Player, alloc: std.mem.Allocator, packets: anytype, items: []const mount.MountItem, now: u64, reduced: bool) !void {
        var configured = false;
        for (packets) |packet| {
            const cmd = &packet.data.?.value;
            if (cmd.op != .layout) continue;
            configured = true;
            if (cmd.token != 0) try self.waiting.append(alloc, cmd.token);
        }
        if (!configured and self.tracks.count() == 0) return;
        for (items) |item| {
            const node = switch (item) {
                .frame => |f| f.id,
                .delete => |d| d.id,
                else => continue,
            };
            if (node == 1) continue;
            const prior = self.tracks.get(node);
            _ = self.tracks.swapRemove(node);
            if (!configured or reduced) continue;
            var config: ?Config = null;
            var token: u32 = 0;
            const scope = if (item == .frame) item.frame.scope else 0;
            for (packets) |packet| {
                const cmd = &packet.data.?.value;
                if (cmd.op != .layout or cmd.node != scope) continue;
                config = cmd.layout;
                token = cmd.token;
            }
            const c = config orelse continue;
            const deleting = item == .delete;
            const creating = !deleting and item.frame.previous == null;
            var phase = (if (deleting) c.delete else if (creating) c.create else c.update) orelse continue;
            if (phase.driver.kind == .spring and !phase.fitted) {
                const d = phase.driver;
                phase.driver.duration = settleMs(d.stiffness, d.damping, d.mass);
                phase.fitted = true;
            }
            const from = if (prior) |prev| prev.frame() else if (deleting) mount.Rect{} else item.frame.previous orelse item.frame.rect;
            var track = Track{ .node = node, .kind = if (deleting) .delete else if (creating) .create else .update, .from = from, .to = if (deleting) from else item.frame.rect, .phase = phase, .start = now, .token = token };
            track.advance(now);
            if (!track.done) {
                try self.tracks.put(alloc, node, track);
                self.playing = true;
            }
        }
    }
};
