//! Dedicated Engine Thread + Event Queue + Synchronous Headless Stepper.
//!
//! Mirrors `nsh-engine/src/lib.rs`:
//! - Owns `Graph`, `Core`, `UiContext`, `TextEngine`, and `MountSink`.
//! - Never blocks the platform main thread: platform posts `UiEvent`s into a pthread mutex+cond queue.
//! - Each wake-up drains queued events, runs reactive handlers/effects, calls `Core::commit()` ONCE,
//!   and delivers one `MountBatch` to `MountSink`.

const std = @import("std");
const Sources = @import("diagnostic.zig").Sources;
const reactive = @import("reactive.zig");
const ops = @import("ops.zig");
const mount = @import("mount.zig");
const Core = @import("core.zig").Core;
const list_mod = @import("list.zig");
const UiContext = @import("ui.zig").UiContext;

pub const UiEvent = union(enum) {
    press: ops.NodeId,
    hover: struct { id: ops.NodeId, entered: bool },
    active: struct { id: ops.NodeId, pressed: bool },
    focus: struct { id: ops.NodeId, focused: bool },
    input_change: struct { id: ops.NodeId, text: []u8 },
    scroll: struct { id: ops.NodeId, offset_y: f32, viewport_h: f32 },
    resize: mount.Size,
    reload_script: struct { code: []u8, sources: Sources = .{} },
    shutdown,
};

pub const ScriptHooks = struct {
    init_ctx: *anyopaque,
    on_thread_start: *const fn (init_ctx: *anyopaque, eng: *Engine) anyerror!?*anyopaque,
    on_press: *const fn (script_ptr: *anyopaque, id: ops.NodeId) void,
    on_input: *const fn (script_ptr: *anyopaque, id: ops.NodeId, text: []const u8) void,
    on_scroll: ?*const fn (script_ptr: *anyopaque, id: ops.NodeId, offset_y: f32, viewport_h: f32) void = null,
    on_bind_list_cells: ?*const fn (script_ptr: *anyopaque, binds: []const list_mod.CellBind) void = null,
    on_thread_exit: *const fn (script_ptr: *anyopaque) void,
    on_reload: ?*const fn (init_ctx: *anyopaque, eng: *Engine, new_code: []const u8) anyerror!?*anyopaque = null,
};

pub const Engine = struct {
    alloc: std.mem.Allocator,
    graph: reactive.Graph,
    sources: Sources = .{},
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
    engine_thread_id: ?std.Thread.Id = null,

    script_hooks: ?ScriptHooks = null,
    script_ptr: ?*anyopaque = null,
    script_press_fn: ?*const fn (?*anyopaque, ops.NodeId) void = null,
    script_input_fn: ?*const fn (?*anyopaque, ops.NodeId, []const u8) void = null,
    script_scroll_fn: ?*const fn (?*anyopaque, ops.NodeId, f32, f32) void = null,
    script_bind_list_fn: ?*const fn (?*anyopaque, []const list_mod.CellBind) void = null,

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
        for (self.queue.items) |ev| self.freeEvent(ev);
        self.queue.deinit(self.alloc);
        _ = std.c.pthread_mutex_unlock(&self.mu);

        self.sources.deinit(self.alloc);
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
        return self.commitAndSubmitWithHooks(null);
    }

    fn commitAndSubmitWithHooks(self: *Engine, hook_script_ptr: ?*anyopaque) !mount.CommitStats {
        const BindAdapter = struct {
            eng: *Engine,
            hook_sp: ?*anyopaque,

            fn call(ctx_ptr: ?*anyopaque, binds: []const list_mod.CellBind) void {
                const a: *@This() = @ptrCast(@alignCast(ctx_ptr.?));
                a.eng.graph.beginBatch();
                defer a.eng.graph.endBatch();
                if (a.hook_sp) |sp| {
                    if (a.eng.script_hooks) |hooks| {
                        if (hooks.on_bind_list_cells) |bf| {
                            bf(sp, binds);
                            return;
                        }
                    }
                }
                if (a.eng.script_bind_list_fn) |bf| {
                    bf(a.eng.script_ptr, binds);
                }
            }
        };
        var adapter = BindAdapter{ .eng = self, .hook_sp = hook_script_ptr };
        const has_binder = (hook_script_ptr != null and self.script_hooks != null and self.script_hooks.?.on_bind_list_cells != null) or
            (self.script_bind_list_fn != null);
        const batch = try self.core.commitWithBinder(
            self.text_engine,
            if (has_binder) &adapter else null,
            if (has_binder) BindAdapter.call else null,
        );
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

    pub fn startThreadWithScript(self: *Engine, hooks: ScriptHooks) !void {
        if (self.thread != null) return;
        self.script_hooks = hooks;
        self.running = true;
        self.thread = try std.Thread.spawn(.{}, engineThreadMain, .{self});
    }

    pub fn assertEngineThread(self: *const Engine) void {
        if (self.engine_thread_id) |tid| {
            std.debug.assert(tid == std.Thread.getCurrentId());
        }
    }

    pub fn stopThread(self: *Engine) void {
        if (self.thread) |t| {
            self.postEvent(.shutdown);
            t.join();
            self.thread = null;
        }
    }

    fn freeEvent(self: *Engine, ev: UiEvent) void {
        switch (ev) {
            .input_change => |ic| self.alloc.free(ic.text),
            .reload_script => |payload| {
                self.alloc.free(payload.code);
                var sources = payload.sources;
                sources.deinit(self.alloc);
            },
            else => {},
        }
    }

    pub fn postEvent(self: *Engine, ev: UiEvent) void {
        _ = std.c.pthread_mutex_lock(&self.mu);
        defer _ = std.c.pthread_mutex_unlock(&self.mu);
        self.queue.append(self.alloc, ev) catch {
            self.freeEvent(ev);
            return;
        };
        _ = std.c.pthread_cond_signal(&self.cv);
    }

    pub fn postInputChangeCopy(self: *Engine, id: ops.NodeId, slice: []const u8) void {
        const duped = self.alloc.dupe(u8, slice) catch return;
        self.postEvent(.{ .input_change = .{ .id = id, .text = duped } });
    }

    pub fn postReloadScriptCopy(self: *Engine, code: []const u8) void {
        const duped = self.alloc.dupe(u8, code) catch return;
        self.postEvent(.{ .reload_script = .{ .code = duped } });
    }

    fn engineThreadMain(self: *Engine) void {
        self.engine_thread_id = std.Thread.getCurrentId();

        var hook_script_ptr: ?*anyopaque = null;
        if (self.script_hooks) |hooks| {
            hook_script_ptr = hooks.on_thread_start(hooks.init_ctx, self) catch |err| blk: {
                std.debug.print("[Engine] script init error: {}\n", .{err});
                break :blk null;
            };
        }
        defer {
            if (hook_script_ptr) |sp| {
                if (self.script_hooks) |hooks| {
                    hooks.on_thread_exit(sp);
                }
            }
            self.engine_thread_id = null;
        }

        // Initial commit on engine thread so all TextEngine layouts happen off main thread.
        _ = self.commitAndSubmitWithHooks(hook_script_ptr) catch {};

        var local_events: std.ArrayList(UiEvent) = .empty;
        defer local_events.deinit(self.alloc);

        while (true) {
            _ = std.c.pthread_mutex_lock(&self.mu);
            while (self.queue.items.len == 0 and self.running) {
                _ = std.c.pthread_cond_wait(&self.cv, &self.mu);
            }
            // Transfer ownership of queued payloads in one step. The next producer
            // reuses the empty buffer from the previous engine turn.
            std.mem.swap(std.ArrayList(UiEvent), &self.queue, &local_events);
            const should_run = self.running;
            _ = std.c.pthread_mutex_unlock(&self.mu);

            var got_shutdown = !should_run;
            if (local_events.items.len > 0) {
                // Coalesce burst resize events: only keep the latest resize in the batch.
                var last_resize_idx: ?usize = null;
                for (local_events.items, 0..) |ev, idx| {
                    if (ev == .resize) last_resize_idx = idx;
                }

                self.graph.beginBatch();
                for (local_events.items, 0..) |ev, idx| {
                    if (ev == .shutdown) {
                        got_shutdown = true;
                    } else if (ev == .reload_script) {
                        if (self.script_hooks) |hooks| {
                            if (hooks.on_reload) |reload_fn| {
                                if (hook_script_ptr) |sp| {
                                    hooks.on_thread_exit(sp);
                                    hook_script_ptr = null;
                                }
                                self.graph.resetRoot() catch {};
                                self.ui.press_handlers.clearRetainingCapacity();
                                self.ui.input_handlers.clearRetainingCapacity();
                                var it = self.ui.owner_nodes.valueIterator();
                                while (it.next()) |list| list.deinit(self.alloc);
                                self.ui.owner_nodes.clearRetainingCapacity();
                                self.core.clearRootChildren() catch {};
                                self.sources.deinit(self.alloc);
                                self.sources = ev.reload_script.sources;
                                self.sink.report(.clear, "");
                                hook_script_ptr = reload_fn(hooks.init_ctx, self, ev.reload_script.code) catch |err| blk: {
                                    std.debug.print("[Engine] hot reload error: {}\n", .{err});
                                    break :blk null;
                                };
                            }
                        }
                        if (self.script_hooks != null and self.script_hooks.?.on_reload != null) self.alloc.free(ev.reload_script.code) else self.freeEvent(ev);
                    } else if (ev == .resize) {
                        if (last_resize_idx == idx) {
                            self.handleEventWithHooks(ev, hook_script_ptr);
                        }
                    } else if (ev == .scroll) {
                        // Coalesce burst scroll events per scroll node: keep only the latest offset.
                        var is_last_scroll = true;
                        var j: usize = idx + 1;
                        while (j < local_events.items.len) : (j += 1) {
                            if (local_events.items[j] == .scroll and local_events.items[j].scroll.id == ev.scroll.id) {
                                is_last_scroll = false;
                                break;
                            }
                        }
                        if (is_last_scroll) {
                            self.handleEventWithHooks(ev, hook_script_ptr);
                        }
                    } else {
                        self.handleEventWithHooks(ev, hook_script_ptr);
                    }
                    if (ev == .input_change) {
                        self.alloc.free(ev.input_change.text);
                    }
                }
                self.graph.endBatch();
                local_events.clearRetainingCapacity();

                if (!got_shutdown) {
                    _ = self.commitAndSubmitWithHooks(hook_script_ptr) catch {};
                }
            }

            if (got_shutdown) break;
        }
    }

    fn handleEventWithHooks(self: *Engine, ev: UiEvent, hook_script_ptr: ?*anyopaque) void {
        switch (ev) {
            .press => |id| {
                self.ui.dispatchPress(id);
                if (self.script_press_fn) |f| f(self.script_ptr, id);
                if (hook_script_ptr) |sp| {
                    if (self.script_hooks) |hooks| hooks.on_press(sp, id);
                }
            },
            .hover => |h| self.core.setInteractionState(h.id, h.entered, null, null),
            .active => |a| self.core.setInteractionState(a.id, null, a.pressed, null),
            .focus => |f| self.core.setInteractionState(f.id, null, null, f.focused),
            .input_change => |ic| {
                self.ui.dispatchInputChange(ic.id, ic.text);
                if (self.script_input_fn) |f| f(self.script_ptr, ic.id, ic.text);
                if (hook_script_ptr) |sp| {
                    if (self.script_hooks) |hooks| hooks.on_input(sp, ic.id, ic.text);
                }
            },
            .scroll => |sc| {
                self.core.onScroll(sc.id, sc.offset_y, sc.viewport_h);
                if (self.script_scroll_fn) |f| f(self.script_ptr, sc.id, sc.offset_y, sc.viewport_h);
                if (hook_script_ptr) |sp| {
                    if (self.script_hooks) |hooks| {
                        if (hooks.on_scroll) |sf| sf(sp, sc.id, sc.offset_y, sc.viewport_h);
                    }
                }
            },
            .resize => |sz| self.core.setViewport(sz),
            .reload_script, .shutdown => {},
        }
    }

    fn handleEvent(self: *Engine, ev: UiEvent) void {
        self.handleEventWithHooks(ev, null);
    }
};
