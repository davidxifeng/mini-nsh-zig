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
const animation = @import("animation.zig");
const Touch = @import("touch.zig").Event;
const Core = @import("core.zig").Core;
const list_mod = @import("list.zig");
const UiContext = @import("ui.zig").UiContext;

// Darwin's relative wait uses elapsed time, so wall clock corrections
// cannot delay a timer. Input and reloads wake the same condition variable.
extern "c" fn pthread_cond_timedwait_relative_np(*std.c.pthread_cond_t, *std.c.pthread_mutex_t, *const std.c.timespec) c_int;

pub const UiEvent = union(enum) {
    timer,
    native_ready: u64,
    animation_reply: animation.Reply,
    storage_change: @import("storage_change.zig"),
    host_delivery: @import("host.zig").Delivery,
    desktop_reply: @import("desktop.zig").Reply,
    system_scheme: bool,
    system_locale: []const u8,
    device: @import("device.zig").Change,
    displays: []const u8,
    accessibility: u8,
    modality: ops.Modality,
    performance: @import("perf.zig").State,
    image_load: ops.ImageLoad,
    component_size: struct { id: ops.NodeId, width: f32, height: f32 },
    component_event: struct { id: ops.NodeId, json: [:0]const u8 },
    shader_result: struct { id: ops.NodeId, token: u32, refused: bool = false },
    touch: Touch,
    splitter: @import("resizable.zig").Event,
    slider: @import("slider.zig").Event,
    key_command: struct { id: u32, key: u8 },
    gesture: @import("gesture.zig").Sample,
    key_transition: ops.KeyTransition,
    press: ops.Press,
    hint_press: ops.NodeId,
    hover: struct { id: ops.NodeId, entered: bool },
    focus: struct { id: ops.NodeId, focused: bool, pointer: bool = false },
    file_transfer: struct { id: ops.NodeId, kind: u8, packet: @import("desktop.zig").Pick },
    keep_selection: struct { cell: u32, keep: bool },
    input_change: struct { id: ops.NodeId, text: []const u8, action: ?ops.InputAction = null },
    scroll_signal: ops.ScrollSignal,
    scroll: struct { id: ops.NodeId, offset_y: f32, viewport_h: f32, offset_x: f32 = 0, scale: f32 = 1, content_height: ?f32 = null },
    pixel_ratio: f32,
    resize: mount.Size,
    checked_reload: *CheckedReload,
    reload_script: struct { code: []u8, sources: Sources = .{} },
    build_error: []u8,
    frame,
    shutdown,
};

pub const ScriptHooks = struct {
    init_ctx: *anyopaque,
    on_thread_start: *const fn (init_ctx: *anyopaque, eng: *Engine) anyerror!?*anyopaque,
    on_press: *const fn (script_ptr: *anyopaque, ops.Press) void,
    on_input: *const fn (script_ptr: *anyopaque, id: ops.NodeId, text: []const u8) void,
    on_scroll: ?*const fn (script_ptr: *anyopaque, id: ops.NodeId, offset_y: f32, viewport_h: f32) void = null,
    on_bind_list_cells: ?*const fn (script_ptr: *anyopaque, binds: []const list_mod.CellBind) void = null,
    on_thread_exit: *const fn (script_ptr: *anyopaque) void,
    check_callbacks: ?*const fn (*anyopaque) anyerror!void = null,
    on_reload: ?*const fn (init_ctx: *anyopaque, eng: *Engine, new_code: []const u8) anyerror!?*anyopaque = null,
};

/// Last fallible step before replacing a session. A coordinator can require
/// another engine to accept the same archive before this session publishes.
pub const BeforePublish = struct {
    ptr: *anyopaque,
    run: *const fn (*anyopaque) anyerror!void,
};

const CheckedReload = struct {
    code: []const u8,
    hooks: ScriptHooks,
    ready: ?BeforePublish,
    result: anyerror!void = error.ReloadCancelled,
    mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
    cv: std.c.pthread_cond_t = std.c.PTHREAD_COND_INITIALIZER,
    done: bool = false,

    fn complete(self: *CheckedReload) void {
        _ = std.c.pthread_mutex_lock(&self.mu);
        self.done = true;
        _ = std.c.pthread_cond_signal(&self.cv);
        _ = std.c.pthread_mutex_unlock(&self.mu);
    }
};

const Queued = struct { event: UiEvent, generation: ?u64, timestamp: u64 = 0 };

pub const TestComponent = struct {
    name: []const u8,
    listens: bool,
    props: []const u8 = &.{},

    fn deinit(self: TestComponent, alloc: std.mem.Allocator) void {
        alloc.free(self.name);
        alloc.free(self.props);
    }
};

pub const Engine = struct {
    // The interactive timeline lives on the UI thread. Only virtual time is stepped here.
    test_timeline: animation.Timeline = .{},
    // A script prop identifies the value created by the app. Its live UI
    // samples, including offsets from zoom commands, are tested separately.
    test_animated_inputs: std.AutoHashMapUnmanaged(u32, f64) = .empty,
    // Test drivers can opt into retaining the last native props. Production
    // mounts and normal benchmarks never copy component data here.
    test_components: ?std.AutoHashMapUnmanaged(ops.NodeId, TestComponent) = null,

    generation: u64 = 0,
    // Never reuse the epoch of a rejected VM. It may already have queued
    // storage changes or host events on the driver during initialization.
    next_generation: u64 = 1,
    driver: ?*Engine = null,
    trace: ?*@import("trace.zig").Recorder = null,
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
    queue: std.ArrayList(Queued) = .empty,
    touch_history: std.ArrayList(Touch) = .empty,
    running: bool = false,
    accepting_reloads: bool = false,
    thread: ?std.Thread = null,
    engine_thread_id: ?std.Thread.Id = null,

    script_hooks: ?ScriptHooks = null,
    script_ptr: ?*anyopaque = null,
    script_press_fn: ?*const fn (?*anyopaque, ops.Press) void = null,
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
        eng.core.text_metrics = text_engine;
        eng.core.storage_wake = .{ .ptr = eng, .send = wakeStorage };
        eng.core.native_wake = .{ .ptr = eng, .send = wakeNative };
        eng.ui = UiContext.init(alloc, &eng.graph, &eng.core);
        return eng;
    }

    pub fn deinit(self: *Engine) void {
        self.stopThread();
        _ = std.c.pthread_mutex_lock(&self.mu);
        for (self.queue.items) |q| self.freeEvent(q.event);
        self.queue.deinit(self.alloc);
        self.touch_history.deinit(self.alloc);
        _ = std.c.pthread_mutex_unlock(&self.mu);

        self.test_timeline.deinit(self.alloc);
        self.test_animated_inputs.deinit(self.alloc);
        if (self.test_components) |*components| {
            var it = components.valueIterator();
            while (it.next()) |c| c.deinit(self.alloc);
            components.deinit(self.alloc);
        }
        self.sources.deinit(self.alloc);
        self.ui.deinit();
        self.core.deinit();
        self.graph.deinit();
        self.alloc.destroy(self);
    }

    pub fn attachScript(
        self: *Engine,
        ptr: *anyopaque,
        press_fn: *const fn (?*anyopaque, ops.Press) void,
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
        const batch = try self.prepare(hook_script_ptr);
        const stats = batch.stats;
        self.publish(batch);
        try self.deliverMeasurements(hook_script_ptr);
        return stats;
    }

    // Promise continuations may mutate layout or request another measurement.
    // Reuse a stable layout for consecutive reads. Bound self-triggering jobs.
    fn deliverMeasurements(self: *Engine, script: ?*anyopaque) !void {
        var rounds: usize = 0;
        while (self.core.after_layout != null or self.test_timeline.replies.items.len != 0) {
            if (rounds == 1024) return error.MeasurementLoop;
            rounds += 1;
            if (self.core.after_layout) |hook| {
                self.core.after_layout = null;
                hook.run(hook.ptr);
            }
            if (self.test_timeline.replies.items.len != 0) {
                for (self.test_timeline.replies.items) |reply| self.handleEvent(.{ .animation_reply = reply });
                self.test_timeline.replies.clearRetainingCapacity();
            }
            if (self.core.animations.items.len != 0 or self.core.pending_ops.items.len != 0 or self.core.interaction_dirty or self.core.theme_dirty or self.core.window_dirty or self.core.perf.request.pending() or self.core.keys.dirty or self.core.commands.items.len > 0 or self.core.main_tasks.items.len > 0 or self.core.tasks.wantsFrame()) {
                if (self.trace) |trace| trace.begin("measure", 0);
                self.publish(try self.prepare(script));
            }
        }
    }

    fn publish(self: *Engine, prepared: mount.MountBatch) void {
        var batch = prepared;
        if (batch.cost.core != 0) {
            batch.cost.submitted = @import("trace.zig").now();
            batch.cost.core = batch.cost.submitted -| batch.cost.core;
        }
        if (self.trace) |trace| batch.trace = trace.finish(&batch);
        self.sink.submit(batch);
    }

    // A native module op can emit multiple platform commands. Expand each
    // marker where JS issued it, before handing the batch to the UI thread.
    fn expandModuleOps(self: *Engine) !void {
        const hook = self.core.native_poll orelse return error.NativeRuntimeRequired;
        var rounds: usize = 0;
        while (self.core.has_module_ops) {
            if (rounds == 1024) return error.NativeOpLoop;
            rounds += 1;
            self.core.has_module_ops = false;
            var pending = self.core.commands;
            self.core.commands = .empty;
            var consumed: usize = 0;
            defer {
                for (pending.items[consumed..]) |cmd| cmd.deinit(self.alloc);
                pending.deinit(self.alloc);
            }
            for (pending.items) |cmd| {
                if (cmd.op == .module_op) {
                    hook.run(hook.ptr, cmd.id);
                } else {
                    try self.core.commands.append(self.alloc, cmd);
                }
                consumed += 1;
            }
        }
    }

    fn keyboardTransition(self: *Engine, items: []const mount.MountItem, duration: f32) !void {
        for (self.core.animations.items) |packet| {
            if (packet.data.?.value.op == .layout) return;
        }
        for (items) |item| {
            if (item != .frame or item.frame.previous == null) continue;
            try self.core.animations.ensureUnusedCapacity(self.alloc, 1);
            self.core.animations.appendAssumeCapacity(try animation.Packet.keyboard(self.alloc, duration));
            return;
        }
    }

    fn prepare(self: *Engine, hook_script_ptr: ?*anyopaque) !mount.MountBatch {
        const BindAdapter = struct {
            eng: *Engine,
            hook_sp: ?*anyopaque,

            fn call(ctx_ptr: ?*anyopaque, binds: []const list_mod.CellBind) void {
                const a: *@This() = @ptrCast(@alignCast(ctx_ptr.?));
                a.eng.graph.beginBatch();
                defer a.eng.endScriptBatch();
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
        const core_start = if (self.core.perf.current.enabled) @import("trace.zig").now() else 0;
        if (self.trace) |trace| self.core.timing = trace.commit();
        defer self.core.timing = null;
        var batch = try self.core.commitWithBinder(
            self.text_engine,
            if (has_binder) &adapter else null,
            if (has_binder) BindAdapter.call else null,
        );
        errdefer batch.deinit(self.text_engine);
        batch.monitor = self.core.perf.request;
        self.core.perf.request = .{};
        if (core_start != 0) {
            const start = self.core.perf.started;
            self.core.perf.started = 0;
            batch.cost.script = if (start != 0) core_start -| start else 0;
            batch.cost.core = core_start;
        }
        if (self.core.keys.dirty)
            batch.keys = try self.alloc.dupe(@import("keymap.zig").Binding, self.core.keys.entries.items);
        if (self.core.window_dirty) {
            batch.window = try self.core.window.clone(self.alloc);
            self.core.window_dirty = false;
            self.core.window.size = null;
        }
        batch.reduce_motion = self.core.theme.reduce_motion;
        if (self.core.keyboard_moved) {
            self.core.keyboard_moved = false;
            const duration = self.core.device.current.keyboard.duration;
            if (!batch.reduce_motion and duration > 0 and std.math.isFinite(duration))
                try self.keyboardTransition(batch.items, duration);
        }
        if (!batch.reduce_motion and self.core.animations.items.len != 0)
            try @import("layout_animation.zig").scopeFrames(self.alloc, &self.core, self.core.animations.items, batch.items);
        if (self.core.tasks.virtual_ns) |now| {
            if (self.core.animations.items.len != 0 or self.test_timeline.layouts.tracks.count() != 0) {
                for (self.core.animations.items) |packet| {
                    const cmd = &packet.data.?.value;
                    switch (cmd.op) {
                        .create => try self.test_animated_inputs.put(self.alloc, cmd.node, cmd.value),
                        .drop => _ = self.test_animated_inputs.remove(cmd.node),
                        else => {},
                    }
                }
                try self.test_timeline.applyMount(self.alloc, self.core.animations.items, now, batch.items, batch.reduce_motion);
                for (self.core.animations.items) |packet| packet.deinit();
                self.core.animations.clearRetainingCapacity();
            } else if (self.test_timeline.active()) self.test_timeline.tick(now);
            if (self.test_components) |*components| {
                for (batch.items) |item| switch (item) {
                    .component => |update| switch (update.kind) {
                        .native => {
                            const name = try self.alloc.dupe(u8, update.data);
                            errdefer self.alloc.free(name);
                            if (try components.fetchPut(self.alloc, update.id, .{
                                .name = name,
                                .listens = update.ready_token != 0,
                            })) |old| old.value.deinit(self.alloc);
                        },
                        .props, .animated_props => if (components.getPtr(update.id)) |c| {
                            const next = try self.alloc.dupe(u8, update.data);
                            self.alloc.free(c.props);
                            c.props = next;
                        },
                        else => {},
                    },
                    .delete => |del| if (components.fetchRemove(del.id)) |old| old.value.deinit(self.alloc),
                    else => {},
                };
            }
            if (self.test_timeline.hasBindings()) {
                for (batch.items) |item| if (item == .delete) {
                    self.test_timeline.remove(item.delete.id);
                };
            }
        } else if (self.core.animations.items.len != 0) {
            batch.animations = try self.core.animations.toOwnedSlice(self.alloc);
        }
        if (self.core.has_module_ops) try self.expandModuleOps();
        if (self.core.commands.items.len > 0)
            batch.commands = try self.core.commands.toOwnedSlice(self.alloc);
        if (self.core.main_tasks.items.len > 0)
            batch.main_tasks = try self.core.main_tasks.toOwnedSlice(self.alloc);
        self.core.keys.dirty = false;
        batch.scheme = self.core.scheme;
        batch.generation = self.generation;
        // A post-layout reveal can move a viewport shared by virtual lists.
        batch.wants_frame = self.core.blur_held or self.core.tasks.wantsFrame() or self.core.scroll_motions.count() != 0 or self.core.list_cells_dirty;
        return batch;
    }

    /// Synchronous single-event step (used in headless tests).
    pub fn stepEvent(self: *Engine, ev: UiEvent) !mount.CommitStats {
        self.core.perf.begin();
        if (self.trace) |trace| trace.begin(@tagName(ev), 1);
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
        self.accepting_reloads = hooks.on_reload != null;
        errdefer self.accepting_reloads = false;
        self.thread = try std.Thread.spawn(.{}, engineThreadMain, .{self});
    }

    pub fn assertEngineThread(self: *const Engine) void {
        if (self.engine_thread_id) |tid| {
            std.debug.assert(tid == std.Thread.getCurrentId());
        }
    }

    pub fn stopThread(self: *Engine) void {
        if (self.thread) |t| {
            _ = std.c.pthread_mutex_lock(&self.mu);
            self.accepting_reloads = false;
            _ = std.c.pthread_mutex_unlock(&self.mu);
            self.postEvent(.shutdown);
            t.join();
            self.thread = null;
        }
    }

    fn freeEvent(self: *Engine, ev: UiEvent) void {
        switch (ev) {
            .component_event => |event| self.alloc.free(event.json),
            .displays, .system_locale => |bytes| self.alloc.free(bytes),
            .storage_change => |change| change.deinit(self.alloc),
            .host_delivery => |message| message.deinit(self.alloc),
            .desktop_reply => |reply| {
                if (reply.pick) |pick| pick.release(pick.data);
                self.alloc.free(reply.value);
            },
            .build_error => |text| self.alloc.free(text),
            .file_transfer => |paste| paste.packet.release(paste.packet.data),
            .input_change => |ic| self.alloc.free(ic.text),
            .checked_reload => |request| request.complete(),
            .reload_script => |payload| {
                self.alloc.free(payload.code);
                var sources = payload.sources;
                sources.deinit(self.alloc);
            },
            else => {},
        }
    }

    // A staged VM has its own graph, but the driver owns the queue.
    // The plugin disconnects its wakers before the engine can be freed.
    fn wakeStorage(ptr: *anyopaque, change: @import("storage_change.zig")) void {
        const self: *Engine = @ptrCast(@alignCast(ptr));
        const driver = self.driver orelse self;
        const owned = change.clone(driver.alloc) catch return;
        driver.postSurfaceEvent(self.generation, .{ .storage_change = owned });
    }

    fn wakeNative(ptr: *anyopaque, id: u64) void {
        const self: *Engine = @ptrCast(@alignCast(ptr));
        (self.driver orelse self).postSurfaceEvent(self.generation, .{ .native_ready = id });
    }

    /// Headless only. Sleep on the same condition as the interactive driver.
    /// Real I/O deadlines are independent of the virtual JS clock.
    pub fn stepPending(self: *Engine, deadline: u64) !void {
        _ = try self.drainPending(deadline);
    }

    /// Desktop events can synchronously enqueue another reply during
    /// commit. Run those turns without sleeping or advancing virtual time.
    pub fn stepReady(self: *Engine) !bool {
        return self.drainPending(null);
    }

    fn drainPending(self: *Engine, deadline: ?u64) !bool {
        var events: std.ArrayList(Queued) = .empty;
        {
            _ = std.c.pthread_mutex_lock(&self.mu);
            defer _ = std.c.pthread_mutex_unlock(&self.mu);
            while (true) {
                if (deadline == null) {
                    if (self.queue.items.len == 0) return false;
                    break;
                }
                const delay = deadline.? -| @import("trace.zig").now();
                if (delay == 0) return error.NativeTaskTimeout;
                if (self.queue.items.len != 0) break;
                const relative = std.c.timespec{
                    .sec = @intCast(delay / std.time.ns_per_s),
                    .nsec = @intCast(delay % std.time.ns_per_s),
                };
                _ = pthread_cond_timedwait_relative_np(&self.cv, &self.mu, &relative);
            }
            std.mem.swap(std.ArrayList(Queued), &self.queue, &events);
        }
        defer events.deinit(self.alloc);
        defer for (events.items) |q| self.freeEvent(q.event);
        try self.dispatch(events.items, null);
        return true;
    }

    pub fn postEvent(self: *Engine, ev: UiEvent) void {
        self.postSurfaceEvent(null, ev);
    }

    /// Dense node IDs are reused by a new VM. Native events carry the generation
    /// actually displayed when the user interacted, including during a reload.
    pub fn postSurfaceEvent(self: *Engine, generation: ?u64, ev: UiEvent) void {
        _ = self.enqueue(generation, ev);
    }

    fn enqueue(self: *Engine, generation: ?u64, ev: UiEvent) bool {
        _ = std.c.pthread_mutex_lock(&self.mu);
        defer _ = std.c.pthread_mutex_unlock(&self.mu);
        self.queue.append(self.alloc, .{
            .event = ev,
            .generation = generation,
            .timestamp = if (ev == .frame) @import("trace.zig").now() else 0,
        }) catch {
            self.freeEvent(ev);
            return false;
        };
        _ = std.c.pthread_cond_signal(&self.cv);
        return true;
    }

    /// Consumes the archive even if the queue allocation fails.
    pub fn postReloadOwned(self: *Engine, code: []u8) bool {
        return self.enqueue(null, .{ .reload_script = .{ .code = code } });
    }

    /// Capture once on the engine thread. The port may be used from other
    /// threads until the driver shuts down. Stop producers before deinit.
    pub fn hostPort(self: *Engine) HostPort {
        return .{ .driver = self.driver orelse self, .generation = self.generation };
    }

    pub const HostPort = struct {
        driver: *Engine,
        generation: u64,

        pub fn send(self: HostPort, message: @import("host.zig").Delivery) !void {
            if (message.kind == .event and (message.name.len == 0 or message.name.len > 256)) return error.InvalidHostEvent;
            const alloc = self.driver.alloc;
            const name = try alloc.dupe(u8, message.name);
            errdefer alloc.free(name);
            const data = try alloc.dupe(u8, message.data);
            self.driver.postSurfaceEvent(self.generation, .{ .host_delivery = .{
                .kind = message.kind,
                .id = message.id,
                .name = name,
                .data = data,
            } });
        }
    };

    pub fn postInputChangeCopy(self: *Engine, id: ops.NodeId, slice: []const u8) void {
        const duped = self.alloc.dupe(u8, slice) catch return;
        self.postEvent(.{ .input_change = .{ .id = id, .text = duped } });
    }

    pub fn postReloadScriptCopy(self: *Engine, code: []const u8) void {
        const duped = self.alloc.dupe(u8, code) catch return;
        self.postEvent(.{ .reload_script = .{ .code = duped } });
    }

    /// For a watcher or a different engine thread only. The archive is
    /// borrowed until return. On success the new hooks own the live session
    /// and their context must remain valid until replacement or shutdown.
    pub fn reloadAndWait(self: *Engine, code: []const u8, hooks: ScriptHooks, ready: ?BeforePublish) !void {
        if (hooks.on_reload == null) return error.MissingReloadHook;
        var request = CheckedReload{ .code = code, .hooks = hooks, .ready = ready };
        defer _ = std.c.pthread_cond_destroy(&request.cv);
        defer _ = std.c.pthread_mutex_destroy(&request.mu);
        {
            _ = std.c.pthread_mutex_lock(&self.mu);
            defer _ = std.c.pthread_mutex_unlock(&self.mu);
            if (!self.accepting_reloads) return error.EngineNotRunning;
            try self.queue.append(self.alloc, .{ .event = .{ .checked_reload = &request }, .generation = null });
            _ = std.c.pthread_cond_signal(&self.cv);
        }
        _ = std.c.pthread_mutex_lock(&request.mu);
        defer _ = std.c.pthread_mutex_unlock(&request.mu);
        while (!request.done) _ = std.c.pthread_cond_wait(&request.cv, &request.mu);
        return request.result;
    }

    const Session = struct {
        engine: *Engine,
        script: ?*anyopaque = null,

        fn close(self: Session, driver: *Engine) void {
            if (self.script) |sp| self.engine.script_hooks.?.on_thread_exit(sp);
            if (self.engine != driver) self.engine.deinit();
        }

        // A VM, its signals and its UiContext contain pointers into their engine.
        // Stage a whole session at a stable address and publish just one batch.
        fn replace(self: *Session, driver: *Engine, code: ?[]const u8, sources: *Sources, request: ?*CheckedReload) !void {
            const hooks = if (request) |r| r.hooks else driver.script_hooks.?;
            const next = try Engine.init(driver.alloc, self.engine.core.viewport, driver.text_engine, driver.sink);
            errdefer next.deinit();
            next.core.paced_lists = driver.core.paced_lists;
            next.core.render_canvas = driver.core.render_canvas;
            try next.core.setDisplays(self.engine.core.displays);
            next.core.setAccessibility(self.engine.core.accessibilityFlags());
            next.core.modality = self.engine.core.modality;
            next.core.device.current = self.engine.core.device.current;
            next.core.setPixelRatio(self.engine.core.pixel_ratio);
            next.core.perf.current = self.engine.core.perf.current;
            next.core.perf.begin();
            next.core.titlebar_inset = driver.core.titlebar_inset;
            next.core.fixed_viewport = code != null or driver.core.fixed_viewport;
            next.driver = driver;
            next.trace = driver.trace;
            if (next.trace) |trace| trace.begin(if (code == null) "initial" else "reload", 0);
            next.script_hooks = hooks;
            next.engine_thread_id = driver.engine_thread_id;
            if (code != null) {
                next.generation = driver.next_generation;
                driver.next_generation += 1;
            }
            std.mem.swap(Sources, &next.sources, sources);
            const script = if (code) |bytes| try hooks.on_reload.?(hooks.init_ctx, next, bytes) else try hooks.on_thread_start(hooks.init_ctx, next);
            errdefer if (script) |sp| hooks.on_thread_exit(sp);
            if (script) |sp| if (hooks.check_callbacks) |check| try check(sp);
            var batch = try next.prepare(script);
            errdefer batch.deinit(next.text_engine);
            if (script) |sp| if (hooks.check_callbacks) |check| try check(sp);
            if (code != null) {
                if (next.core.getNode(ops.ROOT_ID).?.children.items.len == 0) return error.EmptyMount;
                try batch.replaceTree(&self.engine.core.slots);
            }
            if (request) |r| {
                if (r.ready) |ready| try ready.run(ready.ptr);
            }
            self.close(driver);
            driver.script_hooks = hooks;
            self.* = .{ .engine = next, .script = script };
            next.publish(batch);
            if (code != null) driver.sink.report(.clear, "");
            next.deliverMeasurements(script) catch |err| next.failure(.runtime, err);
        }
    };

    fn failure(self: *Engine, stage: mount.ErrorStage, err: anyerror) void {
        std.debug.print("[Engine] {s} error: {s}\n", .{ @tagName(stage), @errorName(err) });
        // QuickJS already reported the symbolicated exception.
        if (err != error.JsEvalFailed and err != error.JsCallbackFailed and err != error.InvalidArchive)
            self.sink.report(stage, @errorName(err));
    }

    // ARC does not install a pool on pthreads. Drain the startup pool
    // before sleeping and bound each subsequent batch, including reloads.
    extern fn objc_autoreleasePoolPush() *anyopaque;
    extern fn objc_autoreleasePoolPop(pool: *anyopaque) void;

    fn engineThreadMain(self: *Engine) void {
        const outer = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(outer);
        self.engine_thread_id = std.Thread.getCurrentId();
        var live = Session{ .engine = self };
        defer {
            live.close(self);
            self.engine_thread_id = null;
        }
        {
            const startup = objc_autoreleasePoolPush();
            defer objc_autoreleasePoolPop(startup);
            if (self.script_hooks != null and self.script_hooks.?.on_reload != null) {
                live.replace(self, null, &self.sources, null) catch |err| self.failure(.load, err);
            } else {
                if (self.script_hooks) |hooks| {
                    live.script = hooks.on_thread_start(hooks.init_ctx, self) catch |err| {
                        self.failure(.load, err);
                        return;
                    };
                }
                _ = self.commitAndSubmitWithHooks(live.script) catch |err| self.failure(.load, err);
            }
        }
        var events: std.ArrayList(Queued) = .empty;
        defer events.deinit(self.alloc);
        while (true) {
            _ = std.c.pthread_mutex_lock(&self.mu);
            const scheduler = &live.engine.core.tasks;
            const deadline = scheduler.deadline();
            while (self.queue.items.len == 0 and self.running) {
                if (deadline) |at| {
                    const delay = at -| scheduler.now();
                    if (delay == 0) break;
                    const relative = std.c.timespec{
                        .sec = @intCast(@min(delay / std.time.ns_per_s, 86400)),
                        .nsec = @intCast(delay % std.time.ns_per_s),
                    };
                    _ = pthread_cond_timedwait_relative_np(&self.cv, &self.mu, &relative);
                } else _ = std.c.pthread_cond_wait(&self.cv, &self.mu);
            }
            std.mem.swap(std.ArrayList(Queued), &self.queue, &events);
            var stopping = !self.running;
            _ = std.c.pthread_mutex_unlock(&self.mu);

            const pool = objc_autoreleasePoolPush();
            defer objc_autoreleasePoolPop(pool);
            // Include a due wake-up even during sustained input. A successful
            // reload will drop the previous generation's timer event.
            if (!stopping and deadline != null and scheduler.now() >= deadline.?) {
                events.append(self.alloc, .{ .event = .timer, .generation = live.engine.generation }) catch |err| {
                    live.engine.failure(.runtime, err);
                };
            }

            // Build results form boundaries between coalesced event groups.
            var start: usize = 0;
            for (events.items, 0..) |*q, i| {
                const ev = &q.event;
                if (ev.* != .reload_script and ev.* != .checked_reload and ev.* != .build_error and ev.* != .shutdown) continue;
                if (!stopping) {
                    live.engine.dispatch(events.items[start..i], live.script) catch |err| live.engine.failure(.runtime, err);
                    switch (ev.*) {
                        .shutdown => stopping = true,
                        .build_error => |msg| self.sink.report(.compile, msg),
                        .checked_reload => |request| {
                            var sources = Sources{};
                            request.result = live.replace(self, request.code, &sources, request);
                            if (request.result) |_| {} else |err| self.failure(.reload, err);
                        },
                        .reload_script => |*payload| {
                            if (self.script_hooks != null and self.script_hooks.?.on_reload != null)
                                live.replace(self, payload.code, &payload.sources, null) catch |err| self.failure(.reload, err);
                        },
                        else => unreachable,
                    }
                }
                start = i + 1;
            }
            if (!stopping) live.engine.dispatch(events.items[start..], live.script) catch |err| live.engine.failure(.runtime, err);
            for (events.items) |q| self.freeEvent(q.event);
            events.clearRetainingCapacity();
            if (stopping) break;
        }
    }

    fn dispatch(self: *Engine, events: []const Queued, script: ?*anyopaque) !void {
        if (events.len == 0) return;
        self.core.perf.begin();
        if (self.trace) |trace| trace.begin(if (events.len == 1) @tagName(events[0].event) else "batch", events.len);
        var last_resize: ?usize = null;
        for (events, 0..) |q, i| {
            if (q.event == .resize) last_resize = i;
        }
        self.graph.beginBatch();
        var dirty = false;
        outer: for (events, 0..) |q, i| {
            if (q.generation) |gen| if (gen != self.generation) continue;
            switch (q.event) {
                .resize => if (i != last_resize.?) continue,
                // Merge only adjacent moves. Down, up, cancellation, other
                // input and reloads are ordering boundaries. Under allocation
                // pressure, flush a shorter group without dropping samples.
                .touch => |move| if (move.phase == .move and i + 1 < events.len) {
                    const next = events[i + 1];
                    if (next.generation == q.generation and next.event == .touch and
                        next.event.touch.phase == .move and next.event.touch.identifier == move.identifier and
                        next.event.touch.target == move.target)
                    {
                        if (self.touch_history.append(self.alloc, move)) |_| continue else |_| {}
                    }
                },
                .scroll => |sc| for (events[i + 1 ..]) |later| {
                    if (later.generation != q.generation) continue;
                    if (later.event == .scroll_signal and later.event.scroll_signal.id == sc.id) break;
                    if (later.event == .scroll and later.event.scroll.id == sc.id) continue :outer;
                },
                else => {},
            }
            self.handleEventWithHooks(q.event, script, q.timestamp);
            dirty = true;
        }
        self.endScriptBatch();
        if (dirty) _ = try self.commitAndSubmitWithHooks(script);
    }

    fn endScriptBatch(self: *Engine) void {
        self.graph.endBatch();
        // Effects and owner cleanup can settle promises after the last
        // event handler drained its jobs. Continue in this turn even when
        // cancellation removed the final source of native wakeups.
        if (self.core.after_batch) |hook| hook.run(hook.ptr);
    }

    fn dismissHints(self: *Engine, target: ops.NodeId) void {
        const hook = self.core.input_action orelse return;
        var id = target;
        while (self.core.getNode(id)) |node| {
            const parent = node.parent;
            if (node.event_mask.hint) hook.run(hook.ptr, id, .hint, "press");
            id = parent orelse break;
        }
    }

    fn handleEventWithHooks(self: *Engine, ev: UiEvent, hook_script_ptr: ?*anyopaque, timestamp: u64) void {
        switch (ev) {
            .animation_reply => |reply| if (self.core.animation_reply) |hook| hook.run(hook.ptr, reply),
            .storage_change => |change| if (self.core.storage_change) |hook| hook.send(hook.ptr, change),
            .host_delivery => |message| if (self.core.host_delivery) |hook| hook.run(hook.ptr, message),
            .desktop_reply => |reply| if (self.core.desktop_reply) |hook| hook.run(hook.ptr, reply),
            .displays => |json| self.core.setDisplays(json) catch {},
            .modality => |kind| self.core.setModality(kind),
            .device => |change| {
                const old = self.core.device.current;
                if (change == .keyboard and change.keyboard.height != old.keyboard.height) self.core.keyboard_moved = true;
                if (self.core.env_bindings.count() != 0) {
                    if ((change == .safe_area and !std.meta.eql(old.safe_area, change.safe_area)) or
                        (change == .keyboard and change.keyboard.height != old.keyboard.height))
                        self.core.env_dirty = true;
                }
                self.core.device.apply(change);
            },
            .accessibility => |flags| self.core.setAccessibility(flags),
            .performance => |reading| self.core.perf.update(reading),
            .system_scheme => |dark| if (self.core.preferences) |hook| hook.run(hook.ptr, dark, null),
            .system_locale => |tag| if (self.core.preferences) |hook| hook.run(hook.ptr, null, tag),
            .image_load => |event| {
                const node = self.core.getNode(event.id) orelse return;
                if (node.image_revision != event.revision or !node.event_mask.image_load) return;
                if (self.core.image_load) |hook| hook.run(hook.ptr, event);
            },
            .component_size => |size| self.core.pushOp(.{ .component_size = .{
                .id = size.id,
                .width = size.width,
                .height = size.height,
            } }) catch {},
            .component_event => |event| {
                // remove() can temporarily detach an entire branch without
                // disposing its JS handlers. Skip late frames until reinserted.
                var node = self.core.getNode(event.id) orelse return;
                while (node.parent) |id| node = self.core.getNode(id) orelse return;
                if (!self.core.visibleRoot(node.id)) return;
                if (self.core.component_event) |hook| hook.run(hook.ptr, event.id, event.json);
            },
            .shader_result => |event| {
                var node = self.core.getNode(event.id) orelse return;
                while (node.parent) |id| node = self.core.getNode(id) orelse return;
                if (!self.core.visibleRoot(node.id)) return;
                if (self.core.shader_result) |hook| hook.run(hook.ptr, event.id, event.token, event.refused);
            },
            .hint_press => |id| self.dismissHints(id),
            .gesture => |*event| {
                const node = self.core.getNode(event.id) orelse return;
                const cfg = node.gestures orelse return;
                if (cfg.listeners & event.kind.mask() != 0) if (self.core.gesture_action) |hook| hook.run(hook.ptr, event);
            },
            .key_transition => |*event| {
                // NSH key_path. Skip disabled nodes but continue to enabled
                // ancestors. A key handler cannot change native defaults.
                const hook = self.core.key_action orelse return;
                var target: ?ops.NodeId = event.id;
                while (target) |id| {
                    const node = self.core.getNode(id) orelse break;
                    target = if (self.core.surfaces.contains(id)) null else node.parent;
                    if (node.interaction.disabled) continue;
                    if (if (event.up != 0) node.actions.key_up else node.actions.key_down)
                        hook.run(hook.ptr, id, event);
                }
            },
            .touch => |event| {
                if (event.phase == .start or event.phase == .context) self.core.setModality(.pointer);
                if (event.phase == .start) self.dismissHints(event.target);
                if (self.core.touch_action) |hook| hook.run(hook.ptr, event, self.touch_history.items);
                self.touch_history.clearRetainingCapacity();
            },
            .splitter => |event| if (self.core.splitter_action) |hook| hook.run(hook.ptr, event),
            .slider => |event| self.core.sliderInput(event),
            .key_command => |event| if (self.core.key_command) |hook| hook.run(hook.ptr, event.id, event.key),
            .native_ready => |id| if (self.core.native_poll) |hook| hook.run(hook.ptr, id),
            .press => |event| {
                if (event.clicks > 0) self.core.setModality(.pointer);
                const id = event.id;
                const node = self.core.getNode(id) orelse return;
                if (node.interaction.disabled) return;
                switch (event.kind) {
                    .activate => {
                        if (node.event_mask.hint) if (self.core.input_action) |hook| hook.run(hook.ptr, id, .hint, "press");
                        self.ui.dispatchPress(id);
                    },
                    .down, .up => {
                        const pressed = event.kind == .down;
                        if (node.interaction.active == pressed) return;
                        self.core.setInteractionState(id, null, pressed, null);
                        if (!(if (pressed) node.actions.press_down else node.actions.press_up)) return;
                    },
                    .long, .outside => {},
                }
                if (self.script_press_fn) |f| f(self.script_ptr, event);
                if (hook_script_ptr) |sp| {
                    if (self.script_hooks) |hooks| hooks.on_press(sp, event);
                }
            },
            .hover => |h| {
                self.core.setInteractionState(h.id, h.entered, null, null);
                if (self.core.getNode(h.id)) |node| {
                    if (node.event_mask.hint) if (self.core.input_action) |hook| hook.run(hook.ptr, h.id, .hint, if (h.entered) "enter" else "leave");
                }
                const node = self.core.getNode(h.id) orelse return;
                if (node.choice.isMenuItem() or (h.entered and node.choice.isOption())) {
                    if (self.core.input_action) |hook| hook.run(hook.ptr, h.id, .menu_hover, if (h.entered) "enter" else "");
                }
            },
            .focus => |f| {
                if (f.pointer) self.core.setModality(.pointer);
                const node = self.core.getNode(f.id) orelse return;
                if (node.interaction.focused == f.focused) return;
                self.core.setInteractionState(f.id, null, null, f.focused);
                if (self.core.input_action) |hook| hook.run(hook.ptr, f.id, if (f.focused) .focus else .blur, "");
            },
            .file_transfer => |paste| {
                if (self.core.file_transfer) |hook| hook.run(hook.ptr, paste.id, paste.kind, paste.packet.data);
            },
            .keep_selection => |e| self.core.keepSelection(e.cell, e.keep),
            .input_change => |ic| {
                if (ic.action) |action| {
                    if (self.core.input_action) |hook| hook.run(hook.ptr, ic.id, action, ic.text);
                    return;
                }
                self.ui.dispatchInputChange(ic.id, ic.text);
                if (self.script_input_fn) |f| f(self.script_ptr, ic.id, ic.text);
                if (hook_script_ptr) |sp| {
                    if (self.script_hooks) |hooks| hooks.on_input(sp, ic.id, ic.text);
                }
            },
            .scroll_signal => |event| {
                const node = self.core.getNode(event.id) orelse return;
                if (node.scroll_flags.phases & event.phase.mask() != 0)
                    if (self.core.scroll_event) |hook| hook.send(hook.ptr, event);
            },
            .scroll => |sc| {
                if (sc.content_height) |height| self.core.onInputScrollSize(sc.id, height);
                self.core.onZoom(sc.id, sc.offset_x, sc.offset_y, sc.scale);
                self.core.onScroll(sc.id, sc.offset_y, sc.viewport_h);
                if (self.script_scroll_fn) |f| f(self.script_ptr, sc.id, sc.offset_y, sc.viewport_h);
                if (hook_script_ptr) |sp| {
                    if (self.script_hooks) |hooks| {
                        if (hooks.on_scroll) |sf| sf(sp, sc.id, sc.offset_y, sc.viewport_h);
                    }
                }
            },
            .timer => self.core.tasks.runTimers(),
            .frame => {
                self.core.tasks.runFrame(timestamp);
                self.core.advanceFrame();
            },
            .pixel_ratio => |ratio| self.core.setPixelRatio(ratio),
            .resize => |sz| self.core.setViewport(sz),
            .reload_script, .checked_reload, .build_error, .shutdown => {},
        }
    }

    fn handleEvent(self: *Engine, ev: UiEvent) void {
        self.handleEventWithHooks(ev, null, if (ev == .frame) self.core.tasks.now() else 0);
    }
};
