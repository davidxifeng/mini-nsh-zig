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
            var scoped = false;
            for (packets) |packet| {
                const cmd = &packet.data.?.value;
                if (cmd.op != .layout or (cmd.node != node and (cmd.node != 0 or scoped))) continue;
                config = cmd.layout;
                token = cmd.token;
                scoped = cmd.node != 0;
            }
            const c = config orelse continue;
            const deleting = item == .delete;
            const creating = !deleting and item.frame.previous == null;
            const phase = (if (deleting) c.delete else if (creating) c.create else c.update) orelse continue;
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
