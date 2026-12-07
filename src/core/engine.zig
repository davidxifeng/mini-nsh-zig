//! Dedicated Engine Thread + Event Queue + Synchronous Headless Stepper.
//!
//! Mirrors `nsh-engine/src/lib.rs`:
//! - Owns `Graph`, `Core`, `UiContext`, `TextEngine`, and `MountSink`.
//! - Never blocks the platform main thread: platform posts `UiEvent`s into a pthread mutex+cond queue.
//! - Each wake-up drains queued events, runs reactive handlers/effects, calls `Core::commit()` ONCE,
//!   and delivers one `MountBatch` to `MountSink`.

const std = @import("std");
const reactive = @import("reactive.zig");
const ops = @import("ops.zig");
const mount = @import("mount.zig");
const Core = @import("core.zig").Core;
const UiContext = @import("ui.zig").UiContext;

pub const UiEvent = union(enum) {
    press: ops.NodeId,
    hover: struct { id: ops.NodeId, entered: bool },
    active: struct { id: ops.NodeId, pressed: bool },
    input_change: struct { id: ops.NodeId, text: []u8 },
    resize: mount.Size,
    shutdown,
};

pub const Engine = struct {
    alloc: std.mem.Allocator,
    graph: reactive.Graph,
    core: Core,
    ui: UiContext,
    text_engine: mount.TextEngine,
    sink: mount.MountSink,

    // Event queue for dedicated Engine thread.
    mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
    cv: std.c.pthread_cond_t = std.c.PTHREAD_COND_INITIALIZER,
    queue: std.ArrayList(UiEvent) = .empty,
    running: bool = false,
    thread: ?std.Thread = null,

    script_ptr: ?*anyopaque = null,
    script_press_fn: ?*const fn (?*anyopaque, ops.NodeId) void = null,
    script_input_fn: ?*const fn (?*anyopaque, ops.NodeId, []const u8) void = null,

    pub fn init(
        alloc: std.mem.Allocator,
        initial_viewport: mount.Size,
        text_engine: mount.TextEngine,
        sink: mount.MountSink,
    ) !*Engine {
        const eng = try alloc.create(Engine);
        errdefer alloc.destroy(eng);

        var graph = try reactive.Graph.init(alloc);
        errdefer graph.deinit();

        var core = try Core.init(alloc, initial_viewport);
        errdefer core.deinit();

        eng.* = .{
            .alloc = alloc,
            .graph = graph,
            .core = core,
            .ui = undefined,
            .text_engine = text_engine,
            .sink = sink,
        };
        eng.ui = UiContext.init(alloc, &eng.graph, &eng.core);
        return eng;
    }

    pub fn deinit(self: *Engine) void {
        self.stopThread();
        _ = std.c.pthread_mutex_lock(&self.mu);
        for (self.queue.items) |ev| {
            if (ev == .input_change) {
                self.alloc.free(ev.input_change.text);
            }
        }
        self.queue.deinit(self.alloc);
        _ = std.c.pthread_mutex_unlock(&self.mu);

        self.ui.deinit();
        self.core.deinit();
        self.graph.deinit();
        self.alloc.destroy(self);
    }

    pub fn attachScript(
        self: *Engine,
        ptr: *anyopaque,
        press_fn: *const fn (?*anyopaque, ops.NodeId) void,
        input_fn: *const fn (?*anyopaque, ops.NodeId, []const u8) void,
    ) void {
        self.script_ptr = ptr;
        self.script_press_fn = press_fn;
        self.script_input_fn = input_fn;
    }

    /// Commits initial mount batch synchronously (before starting thread or in tests).
    pub fn commitAndSubmit(self: *Engine) !mount.CommitStats {
        const batch = try self.core.commit(self.text_engine);
        const stats = batch.stats;
        self.sink.submit(batch);
        return stats;
    }

    /// Synchronous single-event step (used in headless tests).
    pub fn stepEvent(self: *Engine, ev: UiEvent) !mount.CommitStats {
        self.handleEvent(ev);
        return self.commitAndSubmit();
    }

    pub fn startThread(self: *Engine) !void {
        if (self.thread != null) return;
        self.running = true;
        self.thread = try std.Thread.spawn(.{}, engineThreadMain, .{self});
    }

    pub fn stopThread(self: *Engine) void {
        if (self.thread) |t| {
            self.postEvent(.shutdown);
            t.join();
            self.thread = null;
        }
    }

    pub fn postEvent(self: *Engine, ev: UiEvent) void {
        _ = std.c.pthread_mutex_lock(&self.mu);
        defer _ = std.c.pthread_mutex_unlock(&self.mu);
        self.queue.append(self.alloc, ev) catch {
            if (ev == .input_change) self.alloc.free(ev.input_change.text);
            return;
        };
        _ = std.c.pthread_cond_signal(&self.cv);
    }

    pub fn postInputChangeCopy(self: *Engine, id: ops.NodeId, slice: []const u8) void {
        const duped = self.alloc.dupe(u8, slice) catch return;
        self.postEvent(.{ .input_change = .{ .id = id, .text = duped } });
    }

    fn engineThreadMain(self: *Engine) void {
        // Initial commit on engine thread so all TextEngine layouts happen off main thread.
        _ = self.commitAndSubmit() catch {};

        var local_events: std.ArrayList(UiEvent) = .empty;
        defer local_events.deinit(self.alloc);

        while (true) {
            _ = std.c.pthread_mutex_lock(&self.mu);
            while (self.queue.items.len == 0 and self.running) {
                _ = std.c.pthread_cond_wait(&self.cv, &self.mu);
            }
            while (self.queue.items.len > 0) {
                const ev = self.queue.orderedRemove(0);
                local_events.append(self.alloc, ev) catch {};
            }
            const should_run = self.running;
            _ = std.c.pthread_mutex_unlock(&self.mu);

            var got_shutdown = !should_run;
            if (local_events.items.len > 0) {
                self.graph.beginBatch();
                for (local_events.items) |ev| {
                    if (ev == .shutdown) {
                        got_shutdown = true;
                    } else {
                        self.handleEvent(ev);
                    }
                    if (ev == .input_change) {
                        self.alloc.free(ev.input_change.text);
                    }
                }
                self.graph.endBatch();
                local_events.clearRetainingCapacity();

                if (!got_shutdown) {
                    _ = self.commitAndSubmit() catch {};
                }
            }

            if (got_shutdown) break;
        }
    }

    fn handleEvent(self: *Engine, ev: UiEvent) void {
        switch (ev) {
            .press => |id| {
                self.ui.dispatchPress(id);
                if (self.script_press_fn) |f| f(self.script_ptr, id);
            },
            .hover => |h| self.core.setInteractionState(h.id, h.entered, null),
            .active => |a| self.core.setInteractionState(a.id, null, a.pressed),
            .input_change => |ic| {
                self.ui.dispatchInputChange(ic.id, ic.text);
                if (self.script_input_fn) |f| f(self.script_ptr, ic.id, ic.text);
            },
            .resize => |sz| self.core.setViewport(sz),
            .shutdown => {},
        }
    }
};
