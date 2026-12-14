//! Synchronous UI tests. Only app-level events enter the engine. No OS input,
//! application event loop, focus change or display timer is needed.
const std = @import("std");
const mini = @import("mini_nsh");
const core = mini.core;
const ops = core.ops;
const macos = @import("platform/apple/macos.zig");

pub const Step = union(enum) {
    tap_text: []const u8,
    press_target: []const u8,
    view_event: []const u8,
    expect_listener: []const u8,
    view_state: []const u8,
    expect_desktop: []const u8,
    desktop_event: []const u8,
    show_menu_id: []const u8,
    expect_menu: []const u8,
    choose_menu: []const u8,
    answer_alert: []const u8,
    expect_dialog: []const u8,
    hover: []const u8,
    expect_tab: []const u8,
    adjust: []const u8,
    slide: []const u8,
    key: []const u8,
    system_scheme: []const u8,
    system_locale: []const u8,
    device_event: []const u8,
    reduce_motion: []const u8,
    screen_reader: []const u8,
    display: []const u8,
    repeat_key: []const u8,
    press: []const u8,
    press_id: []const u8,
    editor: []const u8,
    select_text: []const u8,
    expect_label: []const u8,
    expect_window_title: []const u8,
    resize: []const u8,
    type_id: []const u8,
    fill_id: []const u8,
    focus_id: []const u8,
    blur_id: []const u8,
    submit_id: []const u8,
    expect_input: []const u8,
    host_event: []const u8,
    expect_host_calls: []const u8,
    expect_host_posts: []const u8,
    expect_id: []const u8,
    expect_no_id: []const u8,
    await_text: []const u8,
    await_shown: []const u8,
    await_gone: []const u8,
    await_alert: []const u8,
    await_native: []const u8,
    switch_engine: []const u8,
    advance_ms: []const u8,
    next_frame: []const u8,
    wheel_id: []const u8,
    trackpad_id: []const u8,
    zoom_id: []const u8,
    pixel_ratio: []const u8,
    scroll_id: []const u8,
    expect_log: []const u8,
    expect_log_fragment: []const u8,
    expect_text: []const u8,
    expect_text_contains: []const u8,
    expect_offset: []const u8,
    mouse: []const u8,
    touch: []const u8,
    monitor: []const u8,
    expect_frame_rate: []const u8,
    expect_animated: []const u8,
    settled_animated: []const u8,
    sample_animated: []const u8,
    expect_layer: []const u8,
    sample_gpu: []const u8,
    expect_hit: []const u8,
    expect_accessibility: []const u8,
    expect_native_props: []const u8,
    native_event: []const u8,
    file_drag: []const u8,
    expect_drag: []const u8,
    click: []const u8,
    click_id: []const u8,
    expect_statusbar: []const u8,
    expect_drawing: []const u8,
    expect_no_drawing: []const u8,
    expect_prop: []const u8,
    expect_no_prop: []const u8,
    expect_no_style: []const u8,
    expect_style: []const u8,
    expect_frame: []const u8,
    expect_origin: []const u8,
    expect_absent: []const u8,

    pub fn option(arg: []const u8) ?std.meta.Tag(Step) {
        if (std.mem.eql(u8, arg, "--switch-engine")) return .switch_engine;
        if (std.mem.eql(u8, arg, "--editor")) return .editor;
        if (std.mem.eql(u8, arg, "--select-text")) return .select_text;
        if (std.mem.eql(u8, arg, "--expect-label")) return .expect_label;
        if (std.mem.eql(u8, arg, "--expect-window-title")) return .expect_window_title;
        if (std.mem.eql(u8, arg, "--resize")) return .resize;
        if (std.mem.eql(u8, arg, "--type-id")) return .type_id;
        if (std.mem.eql(u8, arg, "--fill-id")) return .fill_id;
        if (std.mem.eql(u8, arg, "--focus-id")) return .focus_id;
        if (std.mem.eql(u8, arg, "--blur-id")) return .blur_id;
        if (std.mem.eql(u8, arg, "--submit-id")) return .submit_id;
        if (std.mem.eql(u8, arg, "--expect-input")) return .expect_input;
        if (std.mem.eql(u8, arg, "--expect-host-calls")) return .expect_host_calls;
        if (std.mem.eql(u8, arg, "--expect-host-posts")) return .expect_host_posts;
        if (std.mem.eql(u8, arg, "--expect-id")) return .expect_id;
        if (std.mem.eql(u8, arg, "--expect-no-id")) return .expect_no_id;
        if (std.mem.eql(u8, arg, "--host-event")) return .host_event;
        if (std.mem.eql(u8, arg, "--await-alert")) return .await_alert;
        if (std.mem.eql(u8, arg, "--await-text")) return .await_text;
        if (std.mem.eql(u8, arg, "--await-shown")) return .await_shown;
        if (std.mem.eql(u8, arg, "--await-gone")) return .await_gone;
        if (std.mem.eql(u8, arg, "--await-native")) return .await_native;
        if (std.mem.eql(u8, arg, "--advance-ms")) return .advance_ms;
        if (std.mem.eql(u8, arg, "--hover")) return .hover;
        if (std.mem.eql(u8, arg, "--expect-tab")) return .expect_tab;
        if (std.mem.eql(u8, arg, "--expect-dialog")) return .expect_dialog;
        if (std.mem.eql(u8, arg, "--press-target")) return .press_target;
        if (std.mem.eql(u8, arg, "--view-event")) return .view_event;
        if (std.mem.eql(u8, arg, "--expect-listener")) return .expect_listener;
        if (std.mem.eql(u8, arg, "--view-state")) return .view_state;
        if (std.mem.eql(u8, arg, "--expect-desktop")) return .expect_desktop;
        if (std.mem.eql(u8, arg, "--desktop-event")) return .desktop_event;
        if (std.mem.eql(u8, arg, "--show-menu-id")) return .show_menu_id;
        if (std.mem.eql(u8, arg, "--expect-menu")) return .expect_menu;
        if (std.mem.eql(u8, arg, "--choose-menu")) return .choose_menu;
        if (std.mem.eql(u8, arg, "--answer-alert")) return .answer_alert;
        if (std.mem.eql(u8, arg, "--adjust")) return .adjust;
        if (std.mem.eql(u8, arg, "--slide")) return .slide;
        if (std.mem.eql(u8, arg, "--key")) return .key;
        if (std.mem.eql(u8, arg, "--system-scheme")) return .system_scheme;
        if (std.mem.eql(u8, arg, "--device-event")) return .device_event;
        if (std.mem.eql(u8, arg, "--system-locale")) return .system_locale;
        if (std.mem.eql(u8, arg, "--reduce-motion")) return .reduce_motion;
        if (std.mem.eql(u8, arg, "--display")) return .display;
        if (std.mem.eql(u8, arg, "--screen-reader")) return .screen_reader;
        if (std.mem.eql(u8, arg, "--repeat-key")) return .repeat_key;
        if (std.mem.eql(u8, arg, "--tap-text")) return .tap_text;
        if (std.mem.eql(u8, arg, "--press")) return .press;
        if (std.mem.eql(u8, arg, "--wheel-id")) return .wheel_id;
        if (std.mem.eql(u8, arg, "--trackpad-id")) return .trackpad_id;
        if (std.mem.eql(u8, arg, "--zoom-id")) return .zoom_id;
        if (std.mem.eql(u8, arg, "--pixel-ratio")) return .pixel_ratio;
        if (std.mem.eql(u8, arg, "--scroll-id")) return .scroll_id;
        if (std.mem.eql(u8, arg, "--press-id")) return .press_id;
        if (std.mem.eql(u8, arg, "--expect-offset")) return .expect_offset;
        if (std.mem.eql(u8, arg, "--mouse")) return .mouse;
        if (std.mem.eql(u8, arg, "--touch")) return .touch;
        if (std.mem.eql(u8, arg, "--sample-animated")) return .sample_animated;
        if (std.mem.eql(u8, arg, "--settled-animated")) return .settled_animated;
        if (std.mem.eql(u8, arg, "--monitor")) return .monitor;
        if (std.mem.eql(u8, arg, "--expect-frame-rate")) return .expect_frame_rate;
        if (std.mem.eql(u8, arg, "--expect-animated")) return .expect_animated;
        if (std.mem.eql(u8, arg, "--sample-gpu")) return .sample_gpu;
        if (std.mem.eql(u8, arg, "--expect-layer")) return .expect_layer;
        if (std.mem.eql(u8, arg, "--click-id")) return .click_id;
        if (std.mem.eql(u8, arg, "--click")) return .click;
        if (std.mem.eql(u8, arg, "--expect-native-props")) return .expect_native_props;
        if (std.mem.eql(u8, arg, "--native-event")) return .native_event;
        if (std.mem.eql(u8, arg, "--expect-accessibility")) return .expect_accessibility;
        if (std.mem.eql(u8, arg, "--file-drag")) return .file_drag;
        if (std.mem.eql(u8, arg, "--expect-drag")) return .expect_drag;
        if (std.mem.eql(u8, arg, "--expect-hit")) return .expect_hit;
        if (std.mem.eql(u8, arg, "--expect-no-prop")) return .expect_no_prop;
        if (std.mem.eql(u8, arg, "--expect-no-style")) return .expect_no_style;
        if (std.mem.eql(u8, arg, "--expect-statusbar")) return .expect_statusbar;
        if (std.mem.eql(u8, arg, "--expect-drawing")) return .expect_drawing;
        if (std.mem.eql(u8, arg, "--expect-no-drawing")) return .expect_no_drawing;
        if (std.mem.eql(u8, arg, "--expect-prop")) return .expect_prop;
        if (std.mem.eql(u8, arg, "--expect-style")) return .expect_style;
        if (std.mem.eql(u8, arg, "--expect-frame")) return .expect_frame;
        if (std.mem.eql(u8, arg, "--expect-origin")) return .expect_origin;
        if (std.mem.eql(u8, arg, "--expect-log")) return .expect_log;
        if (std.mem.eql(u8, arg, "--expect-log-fragment")) return .expect_log_fragment;
        if (std.mem.eql(u8, arg, "--expect-text")) return .expect_text;
        if (std.mem.eql(u8, arg, "--expect-text-contains")) return .expect_text_contains;
        if (std.mem.eql(u8, arg, "--expect-absent")) return .expect_absent;
        return null;
    }
};

pub const Plan = struct {
    host: ?*@import("test_host.zig") = null,
    test_http_port: u16 = 0,
    test_audio: bool = false,
    scripted_images: bool = false,
    instant_scroll: bool = false,
    native_order: bool = false,
    test_process: std.ArrayList([]const u8) = .empty,
    headless: bool = false,
    smoke: bool = false,
    screenshot: ?[:0]const u8 = null,
    steps: std.ArrayList(Step) = .empty,

    pub fn enabled(self: Plan) bool {
        return self.headless or self.smoke or self.screenshot != null or self.steps.items.len > 0;
    }

    pub fn backend(self: Plan, alloc: std.mem.Allocator, title: [*:0]const u8, width: f32, height: f32) !?*macos.MacosBackend {
        if (self.enabled() and self.screenshot == null and !self.smoke) {
            for (self.steps.items) |step| {
                if (step == .key or step == .repeat_key) break;
                if (step == .view_event and std.mem.indexOf(u8, step.view_event, "\tonAccessibilityAction\t") != null) break;
                if (step == .wheel_id or step == .trackpad_id or step == .zoom_id or step == .file_drag or step == .show_menu_id or step == .expect_accessibility or step == .editor or step == .select_text or step == .expect_desktop or step == .desktop_event or step == .expect_menu or step == .choose_menu or step == .hover or step == .click or step == .click_id or step == .expect_drag or step == .expect_hit or step == .mouse or step == .touch or step == .adjust or step == .answer_alert or step == .await_alert or step == .expect_tab or step == .expect_dialog or step == .monitor or step == .expect_frame_rate or step == .expect_layer or step == .expect_statusbar or step == .expect_prop or step == .expect_no_prop or step == .sample_gpu) break;
            } else return null;
        }
        return try macos.MacosBackend.init(alloc, title, width, height, self.enabled());
    }

    pub fn run(self: Plan, eng: *core.engine.Engine, native: ?*macos.MacosBackend, runtime: ?*mini.js.quickjs.QuickJsRuntime) !void {
        const initial = self.execute(eng, native, runtime, self.steps.items) catch |err| {
            if (native) |b| if (err == error.JsCallbackFailed) try b.finishTest(self.screenshot);
            return err;
        };
        if (native) |b| try b.finishTest(self.screenshot);
        if (runtime) |rt| {
            eng.graph.disposeOwner(0);
            try rt.checkCallbacks();
        }
        std.debug.print("[{s}] initial_items={d} steps={d} passed\n", .{
            if (native != null) "offscreen" else "headless", initial.items_emitted, self.steps.items.len,
        });
    }

    // Visit each deadline so interval counts and timers created by promises
    // are deterministic even when one step advances many seconds.
    fn advance(eng: *core.engine.Engine, native: ?*macos.MacosBackend, runtime: ?*mini.js.quickjs.QuickJsRuntime, delta: u64) !void {
        const tasks = &eng.core.tasks;
        const end = try std.math.add(u64, tasks.virtual_ns orelse return error.VirtualClockRequired, delta);
        var turns: usize = 0;
        while (tasks.deadline()) |at| {
            if (at > end) break;
            if (turns >= 100000) return error.TimerLoop;
            turns += 1;
            if (native) |surface| try surface.advanceVisual(at -| tasks.virtual_ns.?);
            tasks.virtual_ns = @max(at, tasks.virtual_ns.?);
            _ = try eng.stepEvent(.timer);
            if (runtime) |rt| try rt.checkCallbacks();
        }
        if (native) |surface| try surface.advanceVisual(end - tasks.virtual_ns.?);
        tasks.virtual_ns = end;
    }

    // Polling for presence or removal must deliver animation completions,
    // even when there are no JS timers to force a commit.
    fn advanceDisplay(eng: *core.engine.Engine, native: ?*macos.MacosBackend, runtime: ?*mini.js.quickjs.QuickJsRuntime, delta: u64) !void {
        try advance(eng, native, runtime, delta);
        if (eng.core.blur_held and delta >= std.time.ns_per_s / 60) {
            _ = try eng.stepEvent(.frame);
            if (runtime) |rt| try rt.checkCallbacks();
        } else if (eng.test_timeline.active() or eng.core.scroll_motions.count() != 0) {
            _ = try eng.commitAndSubmit();
            if (runtime) |rt| try rt.checkCallbacks();
        }
    }

    fn drainSurfaceEvents(eng: *core.engine.Engine, native: ?*macos.MacosBackend, runtime: ?*mini.js.quickjs.QuickJsRuntime) !void {
        var rounds: usize = 0;
        if (native) |surface| surface.pumpComponents();
        while ((native != null and native.?.test_surface_events) or eng.core.test_focus_request != null) {
            if (rounds >= 100) return error.SurfaceEventLoop;
            rounds += 1;
            // Complete programmatic focus after mounting. Offscreen surfaces
            // never make an AppKit window key or change first responder.
            if (eng.core.test_focus_request) |request| {
                eng.core.test_focus_request = null;
                const id = request.id;
                if (!request.focused) {
                    const old = eng.core.focus_id orelse continue;
                    if (id != ops.ROOT_ID and old != id) continue;
                    if (id == ops.ROOT_ID and (eng.core.getNode(old) orelse continue).tag != .input) continue;
                    _ = try eng.stepEvent(.{ .focus = .{ .id = old, .focused = false } });
                    if (runtime) |rt| try rt.checkCallbacks();
                    continue;
                }
                const n = eng.core.getNode(id) orelse continue;
                if (n.interaction.disabled or n.access.focusable == 2 or n.interaction.focused or (native != null and native.?.focusCovered(id))) continue;
                if (eng.core.focus_id) |old| _ = try eng.stepEvent(.{ .focus = .{ .id = old, .focused = false } });
                if (eng.core.getNode(id) != null) _ = try eng.stepEvent(.{ .focus = .{ .id = id, .focused = true } });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            native.?.test_surface_events = false;
            _ = try eng.stepReady();
            if (runtime) |rt| try rt.checkCallbacks();
        }
    }

    pub fn execute(self: Plan, eng: *core.engine.Engine, native: ?*macos.MacosBackend, runtime: ?*mini.js.quickjs.QuickJsRuntime, steps: []const Step) !core.mount.CommitStats {
        if (native) |surface| surface.test_scripted_images = self.scripted_images;
        eng.core.instant_scroll = self.instant_scroll;
        if (eng.test_components == null) {
            for (self.steps.items) |step| if (step == .native_event or step == .expect_native_props) {
                eng.test_components = .empty;
                break;
            };
        }
        for (steps) |step| {
            if (step == .switch_engine) return error.HostWindowRequired;
            if (step == .next_frame) eng.core.paced_lists = true;
        }
        var touch_slider: ?ops.NodeId = null;
        var touch_root: ops.NodeId = ops.ROOT_ID;
        var anchor: [2]f32 = .{ 0, 0 };
        var last: ?[2]f32 = null;
        const initial = try eng.commitAndSubmit();
        if (runtime) |rt| try rt.checkCallbacks();

        for (steps, 1..) |step, index| {
            // Labels and actions can repeat. Report the exact one-based index
            // so external script drivers can map a failure to its source line.
            errdefer std.debug.print("[test] failed step={d} action={s}\n", .{ index, @tagName(step) });
            try drainSurfaceEvents(eng, native, runtime);
            if (native) |surface| if (surface.test_cancel) |cancel| {
                surface.test_cancel = null;
                var event = cancel;
                event.timestamp = @as(f64, @floatFromInt(eng.core.tasks.now())) / std.time.ns_per_ms;
                _ = try eng.stepEvent(.{ .touch = event });
                if (runtime) |rt| try rt.checkCallbacks();
            };
            var label = switch (step) {
                inline else => |s| s,
            };
            if (step == .press_target) {
                const target = try visualTargetOn(native, &eng.core, label);
                const n = eng.core.getNode(target).?;
                if (try spanText(label)) |needle| {
                    if (!n.event_mask.input_change or n.interaction.disabled) return error.TestTargetMissing;
                    const runs = try spanRuns(n, needle);
                    const token = runs[0].link;
                    if (token == 0) return error.TestTargetMissing;
                    for (runs[1..]) |segment| if (segment.link != token) return error.AmbiguousPress;
                    var buf: [10]u8 = undefined;
                    const data = try std.fmt.bufPrint(&buf, "{d}", .{token});
                    _ = try eng.stepEvent(.{ .input_change = .{ .id = target, .text = data } });
                    if (runtime) |rt| try rt.checkCallbacks();
                    continue;
                }
                if (!n.event_mask.press or n.interaction.disabled) return error.TestTargetMissing;
                _ = try eng.stepEvent(.{ .press = .{ .id = target, .clicks = 1 } });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .view_event or step == .expect_listener or step == .view_state) {
                const selector, const args = std.mem.cut(u8, label, "\t") orelse return error.InvalidHostEvent;
                var target = try visualTargetOn(native, &eng.core, selector);
                if (step == .view_state) {
                    var words = std.mem.tokenizeScalar(u8, args, ' ');
                    var flags = ops.InteractionState{};
                    while (words.next()) |word| {
                        const key = std.meta.stringToEnum(enum { none, hovered, pressed, focused }, word) orelse return error.InvalidState;
                        switch (key) {
                            .none => if (!std.mem.eql(u8, args, "none")) return error.InvalidState,
                            .hovered => flags.hovered = true,
                            .pressed => flags.active = true,
                            .focused => flags.focused = true,
                        }
                    }
                    eng.core.setInteractionState(target, flags.hovered, flags.active, flags.focused);
                } else {
                    const rt = runtime orelse return error.NoRuntime;
                    if (step == .expect_listener) {
                        const found = if (std.meta.stringToEnum(ViewEvent, args)) |kind| kind.listens(eng.core.getNode(target).?) else false;
                        if (!found) {
                            var buf: [32]u8 = undefined;
                            const field = try rt.hostField(target, args, &buf);
                            if (field != .value or !std.mem.eql(u8, field.value, "true")) return error.MissingListener;
                        }
                        continue;
                    }
                    const name, const data = std.mem.cut(u8, args, "\t") orelse return error.InvalidHostEvent;
                    if (eng.core.getNode(target).?.tag == .editor and std.mem.startsWith(u8, selector, "text:\"") and
                        (std.mem.eql(u8, name, "onMouseMove") or std.mem.eql(u8, name, "onMouseLeave") or std.mem.eql(u8, name, "onContextMenu")))
                    {
                        const mouse = try std.json.parseFromSlice(ViewEvent.Mouse, eng.alloc, data, .{});
                        defer mouse.deinit();
                        const e = mouse.value;
                        if (!try editorCommand(eng, native, target, .{ .rowEvent = .{ selector[6 .. selector.len - 1], name, e.position.x, e.position.y, e.modifiers.bits() } }))
                            return error.EditorMismatch;
                        try drainSurfaceEvents(eng, native, runtime);
                        continue;
                    }
                    if (std.mem.eql(u8, name, "onAccessibilityAction")) {
                        const surface = native orelse return error.OffscreenRequired;
                        const thumb = eng.core.getNode(target).?.slider_part;
                        if (thumb == .start or thumb == .end) {
                            const payload = try std.json.parseFromSlice(struct { actionName: enum { increment, decrement } }, eng.alloc, data, .{});
                            defer payload.deinit();
                            try sendSlide(eng, surface, eng.core.sliderOwner(target) orelse return error.ExpectedSlider, .{
                                .phase = if (thumb == .start) .key_start else .key_end,
                                .key = if (payload.value.actionName == .increment) core.keymap.named("up") else core.keymap.named("down"),
                            });
                            try rt.checkCallbacks();
                            continue;
                        }
                        if (!eng.core.getNode(target).?.actions.ax_action and (surface.testSplitter(target, null) catch null) != null) {
                            const payload = try std.json.parseFromSlice(struct { actionName: enum { increment, decrement } }, eng.alloc, data, .{});
                            defer payload.deinit();
                            try adjust(eng, surface, target, if (payload.value.actionName == .increment) .increment else .decrement);
                            try rt.checkCallbacks();
                            continue;
                        }
                        const control = eng.core.getNode(target).?;
                        if (control.interaction.disabled and control.actions.ax_action) {
                            // The platform must refuse this action. An explicit
                            // script event still exercises the handler's guard.
                            if (surface.performAccessibilityAction(target, data)) return error.DisabledActionAccepted;
                            const payload = try std.json.parseFromSlice(struct { actionName: []const u8 }, eng.alloc, data, .{});
                            defer payload.deinit();
                            if (payload.value.actionName.len == 0) return error.MissingAction;
                            try inputPayload(eng, target, .ax_action, payload.value);
                            try rt.checkCallbacks();
                            continue;
                        }
                        if (!surface.performAccessibilityAction(target, data)) return error.MissingAction;
                        try drainSurfaceEvents(eng, surface, runtime);
                        continue;
                    }
                    if (std.meta.stringToEnum(ViewEvent, name)) |kind| {
                        if (try kind.dispatch(eng, target, data)) {
                            try rt.checkCallbacks();
                            continue;
                        }
                    }
                    while (!try rt.dispatchHostEvent(target, name, data)) {
                        target = eng.core.getNode(target).?.parent orelse return error.MissingListener;
                    }
                }
                // A state snapshot includes a display frame. Raw focus/blur
                // actions can still form a transfer within one frame.
                if (step == .view_state and eng.core.blur_held) {
                    _ = try eng.stepEvent(.frame);
                } else _ = try eng.commitAndSubmit();
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .expect_log or step == .expect_log_fragment) {
                const rt = runtime orelse return error.NoRuntime;
                const seen = if (step == .expect_log) rt.logs.get(label) else rt.log_fragments.get(label);
                if (!(seen orelse false)) {
                    std.debug.print("[test] missing console message '{s}'\n", .{label});
                    return error.MissingLog;
                }
                continue;
            }
            var root: ops.NodeId = ops.ROOT_ID;
            if ((step == .key or step == .repeat_key or step == .expect_tab or step == .expect_dialog or step == .click or step == .expect_drag or step == .expect_hit or step == .expect_menu or step == .choose_menu or step == .answer_alert or step == .await_alert) and
                std.mem.startsWith(u8, label, "id:"))
            {
                const selector, const action = std.mem.cut(u8, label[3..], " ") orelse return error.InvalidSelector;
                const id = try find(&eng.core, selector, false, true) orelse return error.TestTargetMissing;
                root = eng.core.windowRoot(eng.core.getNode(id).?);
                label = action;
            }
            if (step == .device_event) {
                const change = try std.json.parseFromSlice(core.device.Change, eng.alloc, label, .{});
                defer change.deinit();
                _ = try eng.stepEvent(.{ .device = change.value });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .system_scheme or step == .system_locale) {
                if (step == .system_scheme) {
                    const dark = if (std.mem.eql(u8, label, "dark")) true else if (std.mem.eql(u8, label, "light")) false else return error.InvalidSystemScheme;
                    _ = try eng.stepEvent(.{ .system_scheme = dark });
                } else {
                    if (label.len == 0 or label.len >= 256 or !std.ascii.isAlphabetic(label[0])) return error.InvalidSystemLocale;
                    _ = try eng.stepEvent(.{ .system_locale = label });
                }
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .reduce_motion or step == .screen_reader) {
                const bit: u8 = if (step == .reduce_motion) 1 else 2;
                const value: u8 = if (std.mem.eql(u8, label, "on")) bit else if (std.mem.eql(u8, label, "off")) 0 else return error.InvalidAccessibilitySetting;
                const flags = (eng.core.accessibilityFlags() & ~bit) | value;
                if (native) |surface| try surface.testPreferences(flags);
                _ = try eng.stepEvent(.{ .accessibility = flags });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .hover) {
                const surface = native orelse return error.OffscreenRequired;
                const sep = std.mem.lastIndexOfScalar(u8, label, ' ') orelse return error.InvalidHover;
                const id = try visualTargetOn(native, &eng.core, label[0..sep]);
                const action = label[sep + 1 ..];
                const entered = std.mem.eql(u8, action, "enter");
                if (!entered and !std.mem.eql(u8, action, "leave")) return error.InvalidHover;
                // A coordinate-free enter/leave may address a JS mouse
                // listener, native hover tracking (links, styles, hints),
                // or both. AppKit's synthetic tracking event has no NSEvent
                // from which to route the ordinary mouse callback.
                const kind: ViewEvent = if (entered) .onMouseEnter else .onMouseLeave;
                const node = eng.core.getNode(id) orelse return error.TestTargetMissing;
                const listener = kind.listens(node);
                const tracking = node.last_track_hover;
                if (tracking or !listener) try surface.testHover(id, entered);
                if (listener) _ = try kind.dispatch(eng, id, "{}");
                if (tracking and eng.core.getNode(id) != null)
                    _ = try eng.stepEvent(.{ .hover = .{ .id = id, .entered = entered } });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .expect_tab) {
                const surface = native orelse return error.OffscreenRequired;
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                const from = args.next() orelse return error.InvalidTab;
                const action = args.next() orelse return error.InvalidTab;
                const to = args.next() orelse return error.InvalidTab;
                const reverse = std.mem.eql(u8, action, "previous");
                const is_initial = std.mem.eql(u8, action, "initial");
                if (args.next() != null or (!reverse and !is_initial and !std.mem.eql(u8, action, "next"))) return error.InvalidTab;
                const id = if (std.mem.eql(u8, from, "none")) 0 else try find(&eng.core, from, false, true) orelse return error.TestTargetMissing;
                const expected = if (std.mem.eql(u8, to, "none")) 0 else try find(&eng.core, to, false, true) orelse return error.TestTargetMissing;
                const actual = surface.modalStop(root, id, reverse, is_initial);
                if (actual != expected) {
                    std.debug.print("[test] tab {s}: expected {d}, got {d}\n", .{ label, expected, actual });
                    return error.TabMismatch;
                }
                continue;
            }
            if (step == .expect_dialog) {
                const surface = native orelse return error.OffscreenRequired;
                if (!surface.dialogMatches(root, label)) return error.DialogMismatch;
                continue;
            }
            if (step == .expect_desktop or step == .desktop_event) {
                const surface = native orelse return error.OffscreenRequired;
                if (step == .desktop_event) _ = try surface.desktop.testDesktop(eng, label, true);
                var turns: usize = 0;
                while (try eng.stepReady()) {
                    if (runtime) |rt| try rt.checkCallbacks();
                    turns += 1;
                    if (turns > 1024) return error.DesktopEventLoop;
                }
                if (step == .expect_desktop) _ = try surface.desktop.testDesktop(eng, label, false);
                continue;
            }
            if (step == .expect_menu or step == .choose_menu) {
                const surface = native orelse return error.OffscreenRequired;
                try surface.desktop.testMenu(root, label, step == .choose_menu);
                if (step == .choose_menu) {
                    try eng.stepPending(core.trace.now() + std.time.ns_per_s);
                    if (runtime) |rt| try rt.checkCallbacks();
                }
                continue;
            }
            if (step == .answer_alert) {
                const surface = native orelse return error.OffscreenRequired;
                if (try surface.desktop.answerAlert(root, label)) {
                    try eng.stepPending(core.trace.now() + std.time.ns_per_s);
                    if (runtime) |rt| try rt.checkCallbacks();
                }
                continue;
            }
            if (step == .adjust) {
                const sep = std.mem.lastIndexOfScalar(u8, label, ' ') orelse return error.InvalidAdjustment;
                const id = try find(&eng.core, label[0..sep], false, true) orelse return error.TestTargetMissing;
                const command = label[sep + 1 ..];
                const surface = native orelse return error.OffscreenRequired;
                if (std.meta.stringToEnum(core.resizable.Action, command)) |action| {
                    try adjust(eng, surface, id, action);
                    if (runtime) |rt| try rt.checkCallbacks();
                } else {
                    const value = try surface.testSplitter(id, null);
                    if (!std.mem.eql(u8, command, "check")) {
                        const expected = try std.fmt.parseFloat(f64, command);
                        if (!std.math.isFinite(expected) or @abs(value - expected) > 0.01) return error.NativeAdjustmentMismatch;
                    }
                }
                continue;
            }
            if (step == .slide) {
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                const id = try find(&eng.core, args.next() orelse return error.InvalidSlide, false, true) orelse return error.TestTargetMissing;
                if (eng.core.getNode(id).?.slider_state == null) return error.ExpectedSlider;
                var count: usize = 0;
                while (args.next()) |phase| {
                    var input = core.slider.Input{ .phase = std.meta.stringToEnum(core.slider.Phase, phase) orelse return error.InvalidSlide };
                    switch (input.phase) {
                        .key_start, .key_end => input.key = (try core.keymap.Stroke.parse(args.next() orelse return error.InvalidSlide)).key,
                        .release => {},
                        else => {
                            input.position = try std.fmt.parseFloat(f64, args.next() orelse return error.InvalidSlide);
                            if (!std.math.isFinite(input.position)) return error.InvalidSlide;
                        },
                    }
                    if (native) |surface|
                        try sendSlide(eng, surface, id, input)
                    else
                        _ = try eng.stepEvent(.{ .slider = .{ .id = id, .input = input } });
                    if (runtime) |rt| try rt.checkCallbacks();
                    count += 1;
                }
                if (count == 0) return error.InvalidSlide;
                continue;
            }
            if (step == .key or step == .repeat_key) {
                var focus = core.keymap.Focus{ .root = root };
                const stroke = try core.keymap.Stroke.parse(label);
                if (stroke.mods & (core.keymap.ctrl | core.keymap.alt | core.keymap.cmd) == 0 and eng.core.modality != .keyboard)
                    _ = try eng.stepEvent(.{ .modality = .keyboard });
                var slider_id: ops.NodeId = 0;
                var start_thumb = false;
                var choice: ops.NodeId = 0;
                var focused: ops.NodeId = 0;
                var live_nodes = eng.core.slots.iterator();
                while (live_nodes.next()) |node| {
                    if (!node.interaction.focused or eng.core.windowRoot(node) != focus.root) continue;
                    focused = node.id;
                    if (native) |surface| if (surface.focusCovered(node.id)) {
                        focus.covered = true;
                        break;
                    };
                    if ((node.choice.isMember() or node.choice.isCheckbox()) and !node.interaction.disabled and
                        (node.links.axes != 0 or node.links.entry != 0)) choice = node.id;
                    if (node.access.canFocus(node.event_mask.press) and node.choice == .none and node.event_mask.press and
                        !node.interaction.disabled and node.slider_state == null) choice = node.id;
                    focus.editing = node.tag == .input or node.tag == .editor;
                    if (node.slider_state != null) slider_id = node.id;
                    if (node.slider_part == .start or node.slider_part == .end) {
                        start_thumb = node.slider_part == .start;
                        slider_id = eng.core.sliderOwner(node.id) orelse return error.ExpectedSlider;
                    }
                    focus.control = !focus.editing and (node.event_mask.press or slider_id != 0);
                    break;
                }
                const binding = core.keymap.find(eng.core.keys.entries.items, stroke, focus, step == .repeat_key);
                var raw: [2]ops.KeyTransition = @splat(.{ .id = 0 });
                var typed: u32 = 0;
                if (native) |surface| try surface.testKey(stroke, focus, step == .repeat_key, binding, focused, &raw, &typed);
                for (raw) |event| if (event.id != 0) {
                    _ = try eng.stepEvent(.{ .key_transition = event });
                };
                if (raw[0].prevented != 0) {
                    if (typed != 0 and eng.core.getNode(typed) != null) {
                        try editInput(eng, .{ .focus_id = "" }, typed, "", "");
                        if (eng.core.getNode(typed)) |field| if (!field.event_mask.input.read_only) {
                            const value = try std.mem.concat(eng.alloc, u8, &.{ field.input_value, std.mem.sliceTo(&raw[0].key, 0) });
                            defer eng.alloc.free(value);
                            try editInput(eng, .{ .fill_id = value }, typed, "", value);
                        };
                    }
                    if (binding.id != 0) _ = try eng.stepEvent(.{ .key_command = .{ .id = binding.id, .key = stroke.key } });
                    if (runtime) |rt| try rt.checkCallbacks();
                    continue;
                }
                if (native) |surface| if (!binding.consume and surface.desktop.menuKey(stroke, focus.editing)) {
                    try eng.stepPending(core.trace.now() + std.time.ns_per_s);
                    if (runtime) |rt| try rt.checkCallbacks();
                    if (binding.id == 0) continue;
                };
                const target = if (choice != 0 and !binding.consume and stroke.mods == 0)
                    eng.core.getNode(choice).?.links.target(choice, stroke.key, false)
                else
                    0;
                if (native) |surface| if (choice != 0 and !binding.consume and stroke.mods == 0) try surface.testChoice(choice, stroke.key, target);
                if (binding.id != 0) _ = try eng.stepEvent(.{ .key_command = .{ .id = binding.id, .key = stroke.key } });
                if (!binding.consume and focused != 0 and !focus.covered) {
                    if (eng.core.getNode(focused)) |field| if (field.tag == .editor and !field.interaction.disabled) {
                        const key: ?[]const u8 = if (stroke.key == core.keymap.named("tab") and stroke.mods == core.keymap.shift)
                            "shiftTab"
                        else if (stroke.mods != 0)
                            null
                        else if (stroke.key == core.keymap.named("enter"))
                            "enter"
                        else if (stroke.key == core.keymap.named("tab"))
                            "tab"
                        else if (stroke.key == core.keymap.named("backspace"))
                            "backspace"
                        else
                            null;
                        if (key) |k| if (try editorCommand(eng, native, focused, .{ .key = k })) {
                            try drainSurfaceEvents(eng, native, runtime);
                            continue;
                        };
                    };
                }
                // Let pass-through callbacks settle before resolving the next mounted stop.
                // Dispatch engine events only. Never ask AppKit to change the responder.
                if (!binding.consume and stroke.key == core.keymap.named("tab") and (stroke.mods == 0 or stroke.mods == core.keymap.shift)) {
                    const surface = native orelse return error.OffscreenRequired;
                    if (eng.core.getNode(focused) == null) focused = 0;
                    const next = surface.modalStop(root, focused, stroke.mods != 0, false);
                    if (next == std.math.maxInt(u32)) return error.InvalidTab;
                    if (next != focused) {
                        if (focused != 0) _ = try eng.stepEvent(.{ .focus = .{ .id = focused, .focused = false } });
                        if (next != 0 and eng.core.getNode(next) != null)
                            _ = try eng.stepEvent(.{ .focus = .{ .id = next, .focused = true } });
                    }
                }
                if (slider_id != 0 and !binding.consume and stroke.mods == 0)
                    _ = try eng.stepEvent(.{ .slider = .{ .id = slider_id, .input = .{ .phase = if (start_thumb) .key_start else .key_end, .key = stroke.key } } });
                if (target != 0 and eng.core.getNode(target) != null) {
                    const bar_item = eng.core.getNode(target).?.choice.isBarItem();
                    if (target != choice) {
                        _ = try eng.stepEvent(.{ .focus = .{ .id = choice, .focused = false } });
                        _ = try eng.stepEvent(.{ .focus = .{ .id = target, .focused = true } });
                    }
                    if (!bar_item or stroke.key == ' ' or stroke.key == core.keymap.named("enter"))
                        _ = try eng.stepEvent(.{ .press = .{ .id = target } });
                }
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .file_drag) {
                const name, const action = std.mem.cut(u8, label, " ") orelse return error.InvalidFileDrag;
                const id = try find(&eng.core, name, false, true) orelse return error.TestTargetMissing;
                const surface = native orelse return error.OffscreenRequired;
                if (!surface.testFileDrag(id, action)) return error.InvalidFileDrag;
                try drainSurfaceEvents(eng, surface, runtime);
                continue;
            }
            if (step == .editor) {
                const name, const action = std.mem.cut(u8, label, " ") orelse return error.InvalidEditorAction;
                const id = try find(&eng.core, name, false, true) orelse return error.TestTargetMissing;
                const surface = native orelse return error.OffscreenRequired;
                if (!surface.testEditor(editorSurface(&eng.core, id), action, eng.core.getNode(id).?.interaction.focused)) {
                    std.debug.print("[test] editor '{s}' failed {s}\n", .{ name, action });
                    return error.EditorMismatch;
                }
                try drainSurfaceEvents(eng, surface, runtime);
                continue;
            }
            if (step == .select_text) {
                const text = std.mem.startsWith(u8, label, "text:\"");
                const name, const args = if (text)
                    std.mem.cut(u8, label[6..], "\" ") orelse return error.InvalidSelection
                else
                    std.mem.cut(u8, label, " ") orelse return error.InvalidSelection;
                var fields = std.mem.splitScalar(u8, args, ' ');
                const offset = try std.fmt.parseInt(u32, fields.next() orelse return error.InvalidSelection, 10);
                const expected = fields.rest();
                if (expected.len == 0) return error.InvalidSelection;
                const id = try find(&eng.core, name, false, !text) orelse return error.TestTargetMissing;
                const surface = native orelse return error.OffscreenRequired;
                if (!surface.selectText(id, offset, expected)) return error.NativeSelectionMismatch;
                continue;
            }
            if (step == .expect_native_props or step == .native_event) {
                try componentStep(eng, step, label);
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .show_menu_id) {
                const surface = native orelse return error.OffscreenRequired;
                const id = try find(&eng.core, label, false, true) orelse return error.TestTargetMissing;
                if (!surface.testShowMenu(id)) return error.ShowMenuUnavailable;
                try drainSurfaceEvents(eng, surface, runtime);
                continue;
            }
            if (step == .expect_accessibility) {
                const surface = native orelse return error.OffscreenRequired;
                const end = try selectorEnd(label);
                const json = label[end + 1 ..];
                const id = try visualTargetOn(native, &eng.core, label[0..end]);
                if (!surface.testAccessibility(id, json)) {
                    std.debug.print("[test] accessibility mismatch for {s}\n", .{label});
                    return error.AccessibilityMismatch;
                }
                continue;
            }
            if (step == .expect_label) {
                const sep = std.mem.indexOfScalar(u8, label, ' ') orelse return error.InvalidLabel;
                const id = try find(&eng.core, label[0..sep], false, true) orelse return error.TestTargetMissing;
                const expected = label[sep + 1 ..];
                if (!std.mem.eql(u8, expected, eng.core.getNode(id).?.label)) return error.LabelMismatch;
                if (native) |surface| if (!surface.labelMatches(id, expected)) return error.NativeLabelMismatch;
                continue;
            }
            if (step == .expect_window_title) {
                if (native) |surface| if (!surface.titleMatches(label)) return error.NativeWindowTitleMismatch;
                if (!std.mem.eql(u8, label, eng.core.window.title orelse return error.NoWindowTitle)) return error.WindowTitleMismatch;
                continue;
            }
            if (step == .display) {
                const snapshot: ?[]u8 = if (std.mem.eql(u8, label, "none")) null else json: {
                    const sep = std.mem.indexOfScalar(u8, label, 'x') orelse return error.InvalidDisplay;
                    const w = try std.fmt.parseInt(u16, label[0..sep], 10);
                    const h = try std.fmt.parseInt(u16, label[sep + 1 ..], 10);
                    if (w == 0 or h == 0) return error.InvalidDisplay;
                    const rect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = w, .height = h } };
                    break :json try std.json.Stringify.valueAlloc(eng.alloc, .{.{ .id = "0000000000000001", .name = "Virtual", .primary = true, .scaleFactor = 1, .refreshRate = 60, .bounds = rect, .visibleBounds = rect, .cutouts = [_]@TypeOf(rect){} }}, .{});
                };
                defer if (snapshot) |bytes| eng.alloc.free(bytes);
                _ = try eng.stepEvent(.{ .displays = snapshot orelse "[]" });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .resize) {
                const sep = std.mem.indexOfScalar(u8, label, 'x') orelse return error.InvalidViewport;
                const w = try std.fmt.parseInt(u16, label[0..sep], 10);
                const h = try std.fmt.parseInt(u16, label[sep + 1 ..], 10);
                if (w == 0 or h == 0) return error.InvalidViewport;
                _ = try eng.stepEvent(.{ .resize = .{ .w = @floatFromInt(w), .h = @floatFromInt(h) } });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .type_id) {
                if (eng.core.modality != .keyboard) _ = try eng.stepEvent(.{ .modality = .keyboard });
                const sep = try selectorEnd(label);
                const selector = label[0..sep];
                var chars = (try std.unicode.Utf8View.init(label[sep + 1 ..])).iterator();
                // Resolve once. Typing may filter out the row used to
                // locate a search field, or unmount the input entirely.
                const target = try inputTarget(&eng.core, selector);
                while (chars.nextCodepointSlice()) |ch| {
                    const input = eng.core.getNode(target) orelse return error.TestTargetMissing;
                    if (input.tag == .editor) {
                        if (!try editorCommand(eng, native, target, .{ .insert = ch })) return error.EditorMismatch;
                        try drainSurfaceEvents(eng, native, runtime);
                        continue;
                    }
                    if (input.tag != .input) return error.ExpectedInput;
                    if (input.event_mask.input.read_only) return error.ReadOnlyInput;
                    const selected = input.selection_listener;
                    const value = try std.mem.concat(eng.alloc, u8, &.{ input.input_value, ch });
                    defer eng.alloc.free(value);
                    if (input.input_observers.key_press) try inputPayload(eng, target, .key_press, .{ .key = ch });
                    try editInput(eng, .{ .fill_id = value }, target, selector, value);
                    if (selected) if (eng.core.getNode(target)) |current| {
                        const end = try std.unicode.calcUtf16LeLen(current.input_value);
                        try inputPayload(eng, target, .selection_change, .{ .start = end, .end = end });
                    };
                    if (runtime) |rt| try rt.checkCallbacks();
                }
                continue;
            }
            if (step == .fill_id or step == .focus_id or step == .blur_id or step == .submit_id or step == .expect_input) {
                try inputStep(eng, step, label);
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .expect_host_calls or step == .expect_host_posts) {
                const host = self.host orelse return error.HostHandlersRequired;
                try host.expect(step == .expect_host_posts, label);
                continue;
            }
            if (step == .expect_id or step == .expect_no_id) {
                const present = try find(&eng.core, label, false, true) != null;
                if (present != (step == .expect_id)) {
                    std.debug.print("[test] {s} failed for '{s}'\n", .{ @tagName(step), label });
                    return if (present) error.TestTargetPresent else error.TestTargetMissing;
                }
                continue;
            }
            if (step == .host_event) {
                const rt = runtime orelse return error.NativeRuntimeRequired;
                const sep = std.mem.indexOfScalar(u8, label, ' ') orelse label.len;
                try rt.deliverHost(label[0..sep], if (sep == label.len) "null" else label[sep + 1 ..]);
                _ = try eng.commitAndSubmit();
                try rt.checkCallbacks();
                continue;
            }
            if (step == .await_text or step == .await_shown or step == .await_gone or step == .await_alert) {
                // Streams and alerts can stay open until the next UI action. Wake on
                // native events and tick the virtual JS timers in 16 ms steps.
                const sep = std.mem.indexOfScalar(u8, label, ' ') orelse return error.InvalidTextWait;
                const ms = try std.fmt.parseInt(u32, label[0..sep], 10);
                const text = label[sep + 1 ..];
                const tick = 16 * std.time.ns_per_ms;
                const start = core.trace.now();
                const end = start + @as(u64, ms) * std.time.ns_per_ms;
                var frame = start + tick;
                while (true) {
                    try drainSurfaceEvents(eng, native, runtime);
                    if (step == .await_alert) {
                        const surface = native orelse return error.OffscreenRequired;
                        if (surface.desktop.hasAlert(root, text)) break;
                    } else if (step == .await_gone) {
                        const visible = if (std.mem.cutPrefix(u8, text, "text:")) |label_text|
                            try findTarget(&eng.core, label_text, false, .visible_text)
                        else
                            try findTargetOn(native, &eng.core, text, false, .text);
                        if (visible == null) break;
                        if (core.trace.now() >= end) {
                            std.debug.print("[test] still mounted after {d}ms: '{s}'\n", .{ ms, text });
                            return error.TestTargetPresent;
                        }
                    } else if (try findTargetOn(native, &eng.core, text, false, if (step == .await_shown) .shown else .text) != null) break;
                    if (core.trace.now() >= end) {
                        std.debug.print("[test] timeout waiting for '{s}'\n", .{text});
                        return if (step == .await_alert) error.AlertTimeout else error.TextTimeout;
                    }
                    eng.stepPending(@min(end, frame)) catch |err| switch (err) {
                        error.NativeTaskTimeout => {},
                        else => return err,
                    };
                    if (runtime) |rt| try rt.checkCallbacks();
                    if (core.trace.now() >= frame) {
                        try advanceDisplay(eng, native, runtime, tick);
                        frame += tick;
                    }
                }
                continue;
            }
            if (step == .await_native) {
                const rt = runtime orelse return error.NativeRuntimeRequired;
                const ms = try std.fmt.parseInt(u32, label, 10);
                const end = core.trace.now() + @as(u64, ms) * std.time.ns_per_ms;
                while (rt.hasPendingNative()) {
                    try eng.stepPending(end);
                    try rt.checkCallbacks();
                }
                continue;
            }
            if (step == .advance_ms) {
                const ms = try std.fmt.parseInt(u32, label, 10);
                try advanceDisplay(eng, native, runtime, @as(u64, ms) * std.time.ns_per_ms);
                continue;
            }
            if (step == .next_frame) {
                if (runtime != null) try advance(eng, native, runtime, std.time.ns_per_s / 60);
                _ = try eng.stepEvent(.frame);
                if (native) |surface| try surface.testGpuFrame();
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .wheel_id) {
                const surface = native orelse return error.OffscreenRequired;
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                const selector = args.next() orelse return error.InvalidScroll;
                const id = if (std.mem.startsWith(u8, selector, "ancestor:") or std.mem.startsWith(u8, selector, "text:"))
                    try scrollTarget(&eng.core, selector, false)
                else
                    try find(&eng.core, selector, false, true) orelse return error.TestTargetMissing;
                const input = std.meta.stringToEnum(core.scroll.Input, args.next() orelse return error.InvalidScroll) orelse return error.InvalidScroll;
                const x = try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidScroll);
                const y = try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidScroll);
                if (!std.math.isFinite(x) or !std.math.isFinite(y)) return error.InvalidScroll;
                var mods: u8 = 0;
                while (args.next()) |key| {
                    const flags = std.StaticStringMap(u8).initComptime(.{
                        .{ "ctrl", core.keymap.ctrl },   .{ "alt", core.keymap.alt },
                        .{ "shift", core.keymap.shift }, .{ "cmd", core.keymap.cmd },
                    });
                    mods |= flags.get(key) orelse return error.InvalidScroll;
                }
                try surface.testWheel(id, input, x, y, mods);
                try drainSurfaceEvents(eng, surface, runtime);
                continue;
            }
            if (step == .trackpad_id) {
                const surface = native orelse return error.OffscreenRequired;
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                const id = try visualTargetOn(native, &eng.core, args.next() orelse return error.InvalidGesture);
                const kind = std.meta.stringToEnum(enum { pinch, rotation }, args.next() orelse return error.InvalidGesture) orelse return error.InvalidGesture;
                const phase = std.meta.stringToEnum(enum(u8) { start, move, end }, args.next() orelse return error.InvalidGesture) orelse return error.InvalidGesture;
                var values: [3]f32 = undefined;
                for (&values) |*v| {
                    v.* = try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidGesture);
                    if (!std.math.isFinite(v.*)) return error.InvalidGesture;
                }
                if (args.next() != null) return error.InvalidGesture;
                try surface.testTrackpad(id, kind == .rotation, @backingInt(phase), values[0], values[1], values[2]);
                try drainSurfaceEvents(eng, surface, runtime);
                continue;
            }
            if (step == .zoom_id) {
                const surface = native orelse return error.OffscreenRequired;
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                const id = try scrollTarget(&eng.core, args.next() orelse return error.InvalidZoom, false);
                const kind = args.next() orelse return error.InvalidZoom;
                const absolute = std.mem.eql(u8, kind, "offset");
                const pan = absolute or std.mem.eql(u8, kind, "pan");
                const phase: u8 = if (std.mem.eql(u8, kind, "pinch")) 1 else if (std.mem.eql(u8, kind, "release")) 2 else 0;
                const factor: f32 = if (pan) 0 else if (phase == 2) 1 else try std.fmt.parseFloat(f32, if (phase == 1) args.next() orelse return error.InvalidZoom else kind);
                if (!pan and factor <= 0) return error.InvalidZoom;
                const x = try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidZoom);
                const y = try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidZoom);
                if (args.next() != null) return error.InvalidZoom;
                const prev = if (absolute) if (eng.core.getNode(id).?.zoom_state) |z| z.view else core.zoom.View{} else core.zoom.View{};
                const state = try surface.testZoom(id, phase, factor, x - prev.x, y - prev.y);
                if (phase != 0 and !state.pinch) continue;
                const frame = eng.core.getNode(id).?.last_frame orelse return error.MissingFrame;
                _ = try eng.stepEvent(.{ .scroll = .{ .id = id, .offset_x = state.x, .offset_y = state.y, .viewport_h = frame.h, .scale = state.scale } });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .pixel_ratio) {
                const ratio = try std.fmt.parseFloat(f32, label);
                if (!std.math.isFinite(ratio) or ratio <= 0) return error.InvalidPixelRatio;
                _ = try eng.stepEvent(.{ .pixel_ratio = ratio });
                continue;
            }
            if (step == .scroll_id) {
                const sep = std.mem.lastIndexOfScalar(u8, label, ' ') orelse return error.InvalidScroll;
                const offset = try std.fmt.parseFloat(f32, label[sep + 1 ..]);
                if (!std.math.isFinite(offset) or offset < 0) return error.InvalidScroll;
                const selector = label[0..sep];
                const target = scrollTarget(&eng.core, selector, false) catch |err| blk: {
                    if (err != error.TestTargetMissing or !std.mem.startsWith(u8, selector, "text:\"")) return err;
                    const id = try visualTargetOn(native, &eng.core, selector);
                    if (eng.core.getNode(id).?.tag != .editor) return err;
                    break :blk id;
                };
                if (eng.core.getNode(target).?.tag == .editor) {
                    if (!try editorCommand(eng, native, target, .{ .scrollY = offset })) return error.EditorMismatch;
                    try drainSurfaceEvents(eng, native, runtime);
                    continue;
                }
                const node = eng.core.getNode(target).?;
                const frame = node.last_frame orelse return error.MissingFrame;
                const content = node.last_scroll_content_size orelse return error.MissingFrame;
                const zoom = if (node.zoom_state) |z| z.view else core.zoom.View{};
                const inset = if (node.scroll_config) |config| config.policy.inset else core.scroll.Insets{};
                const y = std.math.clamp(offset, -inset.top, inset.end(content.h * zoom.scale, frame.h));
                // A real scroll is already applied by AppKit before its
                // event reaches the engine. Keep subsequent hit tests aligned.
                if (native) |surface| surface.testScroll(target, y);
                _ = try eng.stepEvent(.{ .scroll = .{ .id = target, .offset_y = y, .viewport_h = frame.h, .offset_x = zoom.x, .scale = zoom.scale } });
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .expect_offset) {
                const sep = std.mem.lastIndexOfScalar(u8, label, ' ') orelse return error.InvalidScroll;
                const node = eng.core.getNode(try scrollTarget(&eng.core, label[0..sep], true)).?;
                const value = label[sep + 1 ..];
                if (std.mem.eql(u8, value, "none")) {
                    if (node.requested_y != null) return error.UnexpectedOffset;
                } else {
                    const expected = if (std.mem.eql(u8, value, "end")) blk: {
                        const frame = node.last_frame orelse return error.MissingFrame;
                        const content = node.last_scroll_content_size orelse return error.MissingFrame;
                        const inset = if (node.scroll_config) |config| config.policy.inset else core.scroll.Insets{};
                        break :blk inset.end(content.h * (if (node.zoom_state) |z| z.view.scale else 1), frame.h);
                    } else try std.fmt.parseFloat(f32, value);
                    if (!std.math.isFinite(expected) or @abs(node.scroll_y - expected) > 0.01) {
                        std.debug.print("[test] expected offset {s}, got {d}\n", .{ label, node.scroll_y });
                        return error.OffsetMismatch;
                    }
                }
                continue;
            }
            if (step == .touch or step == .mouse) {
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                var kind = args.next() orelse return error.InvalidTouch;
                const mouse = step == .mouse;
                const tick = !mouse and std.mem.eql(u8, kind, "tick");
                if (tick) {
                    // A scripted touch advances by one reference test tick.
                    try advance(eng, native, runtime, 16 * std.time.ns_per_ms);
                    kind = args.next() orelse return error.InvalidTouch;
                }
                const phase = if (mouse) std.StaticStringMap(core.touch.Phase).initComptime(.{
                    .{ "move", core.touch.Phase.mouse_move }, .{ "exit", core.touch.Phase.mouse_leave },
                    .{ "up", core.touch.Phase.mouse_up },     .{ "pick", core.touch.Phase.mouse_enter },
                }).get(kind) orelse return error.InvalidMouse else std.meta.stringToEnum(core.touch.Phase, kind) orelse return error.InvalidTouch;
                if (!mouse and @backingInt(phase) > @backingInt(core.touch.Phase.context)) return error.InvalidTouch;
                var arg = args.next();
                var origin = anchor;
                var named_target: ops.NodeId = 0;
                if (mouse or phase == .start or phase == .context) {
                    origin = .{ 0, 0 };
                    if (arg) |first| if (std.mem.startsWith(u8, first, "label:") or std.mem.startsWith(u8, first, "id:") or std.mem.startsWith(u8, first, "text:") or std.mem.startsWith(u8, first, "parent:")) {
                        const rest = label[args.index - first.len ..];
                        const target = rest[0..try selectorEnd(rest)];
                        args = std.mem.tokenizeScalar(u8, rest[target.len..], ' ');
                        const text = std.mem.cutPrefix(u8, target, "text:");
                        const selector = text orelse std.mem.cutPrefix(u8, target, "id:") orelse target;
                        // A named touch starts on the first matching control in
                        // shared scripts, e.g. identically keyed columns in two grids.
                        const node = if (!mouse and phase == .start and std.mem.startsWith(u8, target, "id:"))
                            try findTarget(&eng.core, selector, false, .first_id) orelse return error.TestTargetMissing
                        else if (std.mem.startsWith(u8, target, "parent:") or std.mem.indexOfScalar(u8, selector, '"') != null)
                            try visualTargetOn(native, &eng.core, target)
                        else
                            try find(&eng.core, selector, false, text == null) orelse return error.TestTargetMissing;
                        if (phase == .start and !std.mem.startsWith(u8, target, "id:")) named_target = node;
                        var rect: [6]f32 = undefined;
                        if (!eng.core.measureFrame(node, &rect)) return error.MissingFrame;
                        root = eng.core.windowRoot(eng.core.getNode(node).?);
                        origin = .{ rect[4], rect[5] };
                        arg = args.next();
                    };
                }
                if (phase == .start) {
                    anchor = origin;
                    touch_root = root;
                } else if (!mouse and phase != .context) root = touch_root;
                const point: [2]f32 = if (arg) |sx| .{
                    origin[0] + try std.fmt.parseFloat(f32, sx),
                    origin[1] + try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidTouch),
                } else if (phase == .end or phase == .cancel) last orelse return error.InvalidTouch else return error.InvalidTouch;
                const x, const y = point;
                if (!mouse and phase != .context) last = if (phase == .end or phase == .cancel) null else point;
                var mods: u8 = 0;
                var button: u8 = 0;
                var pending = false;
                while (args.next()) |key| {
                    if (mouse) {
                        if (std.mem.eql(u8, key, "pending")) {
                            pending = true;
                            continue;
                        }
                        if (std.StaticStringMap(u8).initComptime(.{ .{ "left", 1 }, .{ "right", 2 }, .{ "middle", 3 }, .{ "back", 4 }, .{ "forward", 5 } }).get(key)) |b| {
                            button = b;
                            continue;
                        }
                    } else if (phase != .start and phase != .context) return error.InvalidTouch;
                    const flags = std.StaticStringMap(u8).initComptime(.{
                        .{ "ctrl", core.keymap.ctrl },   .{ "alt", core.keymap.alt },
                        .{ "shift", core.keymap.shift }, .{ "cmd", core.keymap.cmd },
                    });
                    mods |= flags.get(key) orelse return error.InvalidTouch;
                }
                if (!std.math.isFinite(x) or !std.math.isFinite(y)) return error.InvalidTouch;
                const surface = native orelse return error.OffscreenRequired;
                if (mouse) {
                    var event = std.mem.zeroes(core.touch.Event);
                    event.phase = phase;
                    event.page_x = x;
                    event.page_y = y;
                    event.mods = mods;
                    if (phase == .mouse_up) event.button = button else event.pressed_button = button;
                    try surface.testMouse(root, event, pending);
                    try drainSurfaceEvents(eng, surface, runtime);
                    continue;
                }
                if (phase == .start) touch_slider = if (named_target != 0) eng.core.sliderOwner(named_target) else null;
                if (touch_slider) |id| {
                    const n = eng.core.getNode(id) orelse return error.TestTargetMissing;
                    const track = eng.core.getNode(n.children.items[0]) orelse return error.ExpectedSlider;
                    var rect: [6]f32 = undefined;
                    if (!eng.core.measureFrame(track.children.items[0], &rect) or rect[2] <= 0 or rect[3] <= 0) return error.MissingFrame;
                    const vertical = n.slider_state.?.shown.flags & core.slider.vertical != 0;
                    const pos = if (vertical) 1 - (y - rect[5]) / rect[3] else (x - rect[4]) / rect[2];
                    const action: core.slider.Phase = switch (phase) {
                        .start => switch (eng.core.getNode(named_target).?.slider_part) {
                            .start => .start,
                            .end => .end,
                            else => .track,
                        },
                        .move => .move,
                        .end, .cancel => .release,
                        else => return error.InvalidTouch,
                    };
                    try sendSlide(eng, surface, id, .{ .phase = action, .position = pos });
                    if (action == .release) touch_slider = null;
                    if (runtime) |rt| try rt.checkCallbacks();
                    continue;
                }
                var outside: ops.NodeId = 0;
                const touch = try surface.testTouch(root, phase, x, y, mods, eng.core.tasks.now(), named_target, tick, &outside);
                if (outside != 0) _ = try eng.stepEvent(.{ .press = ops.Press.outside(outside, x, y) });
                _ = try eng.stepEvent(touch);
                try drainSurfaceEvents(eng, surface, runtime);
                if (runtime) |rt| try rt.checkCallbacks();
                continue;
            }
            if (step == .sample_gpu) {
                const surface = native orelse return error.OffscreenRequired;
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                const selector = args.next() orelse return error.InvalidGpuSample;
                const name = args.next() orelse return error.InvalidGpuSample;
                var frames: u8 = 0;
                var idle = false;
                if (args.next()) |mode| {
                    if (std.mem.eql(u8, mode, "idle")) {
                        idle = true;
                    } else if (std.mem.eql(u8, mode, "live")) {
                        frames = if (args.next()) |n| std.fmt.parseInt(u8, n, 10) catch return error.InvalidGpuSample else 2;
                        if (frames < 2 or frames > 60) return error.InvalidGpuSample;
                    } else return error.InvalidGpuSample;
                }
                if (args.next() != null or name.len > 64) return error.InvalidGpuSample;
                for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return error.InvalidGpuSample;
                const id = try find(&eng.core, selector, false, true) orelse return error.TestTargetMissing;
                try surface.testGpuFrame();
                try surface.sampleGpu(id, name, frames, idle);
                continue;
            }
            if (step == .monitor) {
                const surface = native orelse return error.OffscreenRequired;
                try surface.testMonitor(label);
                continue;
            }
            if (step == .expect_frame_rate) {
                const surface = native orelse return error.OffscreenRequired;
                const rate = eng.test_timeline.frameRate();
                if (rate != try std.fmt.parseFloat(f32, label) or !surface.testFrameRate(rate)) return error.FrameRateMismatch;
                continue;
            }
            if (step == .expect_animated or step == .settled_animated or step == .sample_animated or step == .expect_layer) {
                if (step == .settled_animated or step == .sample_animated) {
                    // Advance the actual graph at NSH's headless display
                    // cadence, never polling for a particular numeric match.
                    var frames: usize = 0;
                    while (eng.test_timeline.pending()) : (frames += 1) {
                        // nsh-testing stops waiting for a quiet frame after
                        // SETTLE (2s). The animation stays live for the next
                        // action. Explicit settlement still requires an end.
                        if (step == .sample_animated and frames >= 120) break;
                        if (frames >= 600) return error.AnimationTimeout;
                        try advance(eng, native, runtime, 16_667 * std.time.ns_per_us);
                        _ = try eng.commitAndSubmit();
                        try drainSurfaceEvents(eng, native, runtime);
                        if (runtime) |rt| try rt.checkCallbacks();
                    }
                }
                const end = try selectorEnd(label);
                var args = std.mem.tokenizeScalar(u8, label[end + 1 ..], ' ');
                const id = try visualTargetOn(native, &eng.core, label[0..end]);
                const key = args.next() orelse return error.InvalidAnimationCheck;
                const expected = try std.fmt.parseFloat(f64, args.next() orelse return error.InvalidAnimationCheck);
                if (args.next() != null or !std.math.isFinite(expected)) return error.InvalidAnimationCheck;
                const actual = if (step == .expect_layer)
                    try (native orelse return error.OffscreenRequired).testLayer(id, key)
                else
                    eng.test_timeline.sample(id, key) orelse return error.MissingAnimationBinding;
                if (!std.math.isFinite(actual) or @abs(actual - expected) > 0.001) {
                    std.debug.print("[test] {s} expected {s}, got {d}\n", .{ @tagName(step), label, actual });
                    return error.AnimationMismatch;
                }
                continue;
            }
            if (step == .expect_drag or step == .expect_hit or step == .click or step == .click_id) {
                const surface = native orelse return error.OffscreenRequired;
                var args = std.mem.tokenizeScalar(u8, label, ' ');
                const id = if (step == .expect_drag or step == .expect_hit) args.next() orelse return error.InvalidHit else label;
                var expected_press: ?ops.NodeId = null;
                var duration: u32 = 0;
                var x: f32 = undefined;
                var y: f32 = undefined;
                if (step == .click_id) {
                    const target = try find(&eng.core, id, true, true) orelse return error.TestTargetMissing;
                    root = eng.core.windowRoot(eng.core.getNode(target).?);
                    var frame: [6]f32 = undefined;
                    if (!eng.core.measureFrame(target, &frame)) return error.MissingFrame;
                    x = frame[4] + frame[2] / 2;
                    y = frame[5] + frame[3] / 2;
                    expected_press = target;
                } else {
                    x = try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidHit);
                    y = try std.fmt.parseFloat(f32, args.next() orelse return error.InvalidHit);
                    if (step == .click) {
                        if (args.next()) |ms| duration = try std.fmt.parseInt(u32, ms, 10);
                    }
                    if (args.next() != null or !std.math.isFinite(x) or !std.math.isFinite(y)) return error.InvalidHit;
                }
                if (step == .expect_drag) {
                    const wanted = if (std.mem.eql(u8, id, "yes")) true else if (std.mem.eql(u8, id, "no")) false else return error.InvalidHit;
                    const actual = surface.testDrag(root, x, y) orelse return error.InvalidHit;
                    if (wanted != actual) {
                        std.debug.print("[test] windowDrag mismatch at {s}\n", .{label});
                        return error.DragMismatch;
                    }
                    continue;
                }
                if (step != .expect_hit) {
                    if (eng.core.modality != .pointer) _ = try eng.stepEvent(.{ .modality = .pointer });
                    var outside: u32 = 0;
                    var link: u32 = 0;
                    var hint: u32 = 0;
                    var event: ops.Press = undefined;
                    var hold: ops.Press = .{ .id = 0 };
                    const target = surface.testClick(root, x, y, &outside, &link, &hint, &event, duration, &hold);
                    if (expected_press) |wanted| if (target != wanted) {
                        std.debug.print("[test] click '{s}' at {d},{d} expected {d}, hit {d}\n", .{ label, x, y, wanted, target });
                        return error.HitMismatch;
                    };
                    if (outside != 0) _ = try eng.stepEvent(.{ .press = ops.Press.outside(outside, x, y) });
                    if (hint != 0) _ = try eng.stepEvent(.{ .hint_press = hint });
                    if (target != 0 and eng.core.getNode(target) != null) {
                        if (link != 0) {
                            var buf: [12]u8 = undefined;
                            const token = try std.fmt.bufPrint(&buf, "{d}", .{link});
                            _ = try eng.stepEvent(.{ .input_change = .{ .id = target, .text = token } });
                        } else {
                            event.kind = .down;
                            _ = try eng.stepEvent(.{ .press = event });
                            if (hold.id != 0) _ = try eng.stepEvent(.{ .press = hold });
                            event.kind = .up;
                            _ = try eng.stepEvent(.{ .press = event });
                            if (hold.id == 0) {
                                event.kind = .activate;
                                _ = try eng.stepEvent(.{ .press = event });
                            }
                        }
                    }
                    if (target == 0 and outside == 0 and hint == 0) return error.TestTargetMissing;
                    if (runtime) |rt| try rt.checkCallbacks();
                    continue;
                }
                const expected = try find(&eng.core, id, false, true) orelse return error.TestTargetMissing;
                const actual = surface.testHit(root, x, y);
                if (actual != expected) {
                    std.debug.print("[test] expected hit {s} ({d}), got node {d}\n", .{ label, expected, actual });
                    return error.HitMismatch;
                }
                continue;
            }
            if (step == .expect_statusbar) {
                const surface = native orelse return error.OffscreenRequired;
                const config = surface.status_bar orelse return error.NoStatusBarRequest;
                var fields = std.mem.tokenizeScalar(u8, label, ' ');
                var checked: usize = 0;
                while (fields.next()) |pair| {
                    const eq = std.mem.indexOfScalar(u8, pair, '=') orelse return error.InvalidStatusBarCheck;
                    const key = pair[0..eq];
                    const actual: []const u8 = if (std.mem.eql(u8, key, "foreground"))
                        @tagName(config.foreground)
                    else if (std.mem.eql(u8, key, "hidden"))
                        (if (config.hidden) "true" else "false")
                    else if (std.mem.eql(u8, key, "animated"))
                        (if (config.animated) "true" else "false")
                    else
                        return error.InvalidStatusBarCheck;
                    if (!std.mem.eql(u8, actual, pair[eq + 1 ..])) {
                        std.debug.print("[test] expected {s}, got {s}={s}\n", .{ pair, key, actual });
                        return error.StatusBarMismatch;
                    }
                    checked += 1;
                }
                if (checked == 0) return error.InvalidStatusBarCheck;
                continue;
            }
            if (step == .expect_drawing or step == .expect_no_drawing) {
                const end = try selectorEnd(label);
                const id = try visualTargetOn(native, &eng.core, label[0..end]);
                const found = try drawingContains(eng, native, id, label[end + 1 ..]);
                if (found != (step == .expect_drawing)) {
                    std.debug.print("[test] {s} drawing operation {s}\n", .{ if (found) "unexpected" else "missing", label });
                    return error.DrawingMismatch;
                }
                continue;
            }
            if (step == .expect_prop or step == .expect_no_prop) {
                const surface = native orelse return error.OffscreenRequired;
                const end = try selectorEnd(label);
                const selector = label[0..end];
                const check = label[end + 1 ..];
                const scroll = try nestedEditor(native, &eng.core, selector, "scroll:scroll:");
                const id = scroll orelse try visualTargetOn(native, &eng.core, selector);
                if (!std.mem.startsWith(u8, check, "webview ")) {
                    if (surface.mediaProperty(id, check)) |ok| {
                        if (!ok) return error.PropMismatch;
                        continue;
                    }
                }
                if (runtime) |rt| {
                    const key, const expected = std.mem.cut(u8, check, " ") orelse .{ check, "" };
                    var buf: [4096]u8 = undefined;
                    switch (try rt.hostField(id, key, &buf)) {
                        .unknown => {},
                        .absent => if (step == .expect_no_prop) continue else return error.PropMismatch,
                        .value => |actual| {
                            if (step == .expect_no_prop or !std.mem.eql(u8, actual, expected)) {
                                std.debug.print("[test] expected {s}, got {s}\n", .{ label, actual });
                                return error.PropMismatch;
                            }
                            continue;
                        },
                    }
                }
                if (step == .expect_no_prop) {
                    if (std.mem.eql(u8, check, "role") or std.meta.stringToEnum(core.gesture.Field, check) != null or (eng.core.getNode(id).?.tag == .input and (std.mem.eql(u8, check, "masked") or std.mem.eql(u8, check, "value") or
                        std.mem.eql(u8, check, "readonly") or std.mem.eql(u8, check, "maxLength") or std.mem.eql(u8, check, "submitBehavior") or std.mem.eql(u8, check, "selectedRange"))) or
                        std.mem.eql(u8, check, "selectableView") or std.mem.eql(u8, check, "delayLongPress") or std.mem.eql(u8, check, "refreshIndicator") or
                        (eng.core.getNode(id).?.image != null and (std.mem.eql(u8, check, "placeholder") or std.mem.eql(u8, check, "fadeDuration") or std.mem.eql(u8, check, "src"))))
                    {
                        var buf: [128]u8 = undefined;
                        if (try viewField(&eng.core, surface, id, check, &buf) != null) return error.PropMismatch;
                        continue;
                    }
                    if (std.mem.startsWith(u8, check, "accessib") or std.mem.eql(u8, check, "focusable") or std.mem.eql(u8, check, "contentOffset")) {
                        var field_buf: [512]u8 = undefined;
                        const field = try viewField(&eng.core, surface, id, check, &field_buf) orelse return error.InvalidPropCheck;
                        if (field.len != 0 and !std.mem.eql(u8, field, "unset")) return error.PropMismatch;
                        continue;
                    }
                    if (!std.mem.eql(u8, check, "macos.backdrop")) return error.InvalidPropCheck;
                    const visual = eng.core.getNode(id).?.last_visual orelse return error.MissingVisual;
                    if (visual.backdrop.macos.material != .none) return error.PropMismatch;
                    continue;
                }
                const name, const value = std.mem.cut(u8, check, " ") orelse return error.InvalidPropCheck;
                if (eng.core.getNode(id).?.tag == .editor and (std.mem.eql(u8, name, "multiline") or std.mem.eql(u8, name, "caret"))) {
                    const expected = if (std.mem.eql(u8, value, "true")) true else if (std.mem.eql(u8, value, "false")) false else return error.InvalidPropCheck;
                    const pass = if (std.mem.eql(u8, name, "caret"))
                        try editorCommand(eng, native, id, .{ .caret = expected })
                    else
                        try editorCommand(eng, native, id, .{ .multiline = expected });
                    if (!pass) return error.PropMismatch;
                    continue;
                }
                if (std.mem.eql(u8, name, "webview")) {
                    const grant = std.StaticStringMap(u8).initComptime(.{ .{ "denied", 0 }, .{ "view", 1 }, .{ "input", 3 } }).get(value) orelse return error.InvalidPropCheck;
                    if (!surface.testWebView(id, grant)) return error.PropMismatch;
                    continue;
                }
                if (std.mem.eql(u8, name, "role") and std.mem.eql(u8, value, "tab")) {
                    if (!surface.testAccessibility(id, "{\"subrole\":\"AXTabButton\"}")) return error.PropMismatch;
                    continue;
                }
                if (std.mem.eql(u8, name, "macos.backdrop")) {
                    const visual = eng.core.getNode(id).?.last_visual orelse return error.MissingVisual;
                    try checkMaterial(surface, id, visual.backdrop.macos, value);
                    continue;
                }
                var field_buf: [512]u8 = undefined;
                if (try viewField(&eng.core, surface, id, name, &field_buf)) |actual| {
                    if (!std.mem.eql(u8, actual, value)) {
                        std.debug.print("[test] expected prop {s}, got {s}\n", .{ label, actual });
                        return error.PropMismatch;
                    }
                    continue;
                }
                const mounted = try surface.testWindowParts(id);
                const key = std.mem.cutPrefix(u8, name, "desktop.") orelse name;
                const actual: []const u8 = if (std.mem.eql(u8, key, "windowControl"))
                    @tagName(mounted.control)
                else if (std.mem.eql(u8, key, "windowResize"))
                    @tagName(mounted.resize)
                else if (std.mem.eql(u8, key, "windowDrag")) switch (mounted.drag) {
                    .allow => "true",
                    .prevent => "false",
                    .inherit => "inherit",
                } else return error.InvalidPropCheck;
                if (!std.mem.eql(u8, value, actual)) {
                    std.debug.print("[test] expected prop {s}, got {s}\n", .{ label, actual });
                    return error.PropMismatch;
                }
                continue;
            }
            if (step == .expect_frame or step == .expect_origin or step == .expect_style or step == .expect_no_style) {
                var selector = label;
                var parents: usize = 0;
                while (std.mem.startsWith(u8, selector, "parent:")) {
                    selector = selector["parent:".len..];
                    parents += 1;
                }
                var part: core.slider.Role = .none;
                for ([_]core.slider.Role{ .fill, .start, .end }) |role| {
                    const prefix = @tagName(role);
                    if (selector.len > prefix.len and selector[prefix.len] == ':' and std.mem.startsWith(u8, selector, prefix)) {
                        part = role;
                        selector = selector[prefix.len + 1 ..];
                        break;
                    }
                }
                const indicator = std.mem.startsWith(u8, selector, "indicator:");
                if (indicator) selector = selector["indicator:".len..];
                const sep = try selectorEnd(selector);
                const gutter = if (step == .expect_frame and parents == 0) try nestedEditor(native, &eng.core, selector[0..sep], "below:scroll:") else null;
                var node = gutter orelse visualTargetOn(native, &eng.core, selector[0..sep]) catch |err| blk: {
                    if (!self.native_order or err != error.AmbiguousFrame or step != .expect_frame) return err;
                    break :blk try findTarget(&eng.core, selector[0..sep], false, .first_id) orelse return err;
                };
                while (parents > 0) : (parents -= 1) node = eng.core.getNode(node).?.parent orelse return error.TestTargetMissing;
                if (part != .none) {
                    if (eng.core.getNode(node).?.slider_state == null) return error.ExpectedSlider;
                    for (0..2) |_| {
                        const children = eng.core.getNode(node).?.children.items;
                        if (children.len == 0) return error.TestTargetMissing;
                        node = children[0];
                    }
                    for (eng.core.getNode(node).?.children.items) |child| {
                        if (eng.core.getNode(child).?.slider_part == part) {
                            node = child;
                            break;
                        }
                    } else return error.TestTargetMissing;
                }
                if (indicator) {
                    for (eng.core.getNode(node).?.children.items) |child| {
                        if (eng.core.getNode(child).?.choice == .indicator) {
                            node = child;
                            break;
                        }
                    } else return error.TestTargetMissing;
                }
                var args = std.mem.tokenizeScalar(u8, selector[sep + 1 ..], ' ');
                if (step == .expect_style or step == .expect_no_style) {
                    const name = args.next() orelse return error.InvalidStyleCheck;
                    if (step == .expect_style and eng.core.getNode(node).?.tag == .editor and
                        (std.mem.startsWith(u8, selector, "text:\"") or std.mem.startsWith(u8, selector, "span:\"")))
                    {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if (!try editorCommand(eng, native, node, .{ .textStyle = .{ selector[6 .. sep - 1], selector[0] == 's', name, expected } }))
                            return error.StyleMismatch;
                        continue;
                    }
                    if (try spanText(label[0..try selectorEnd(label)])) |needle| {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        const text = eng.core.getNode(node).?;
                        // Screen::span_style resolves the first character.
                        // Link taps still require one token across the range.
                        try checkRun(eng.core.fontMultiplier(text), text, (try spanRuns(text, needle))[0], name, expected);
                        continue;
                    }
                    if (std.mem.eql(u8, name, "fontWeight") and step == .expect_style) {
                        const text = eng.core.getNode(node).?;
                        const expected = args.next() orelse return error.InvalidStyleCheck;
                        if (text.tag != .text or args.next() != null) return error.InvalidStyleCheck;
                        if (text.text_runs.len > 0) {
                            try checkRun(eng.core.fontMultiplier(text), text, text.text_runs[0], name, expected);
                        } else if (!std.mem.eql(u8, if (text.style.paragraph.semibold) "600" else if (text.style.font_bold) "700" else "400", expected)) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.eql(u8, name, "userSelect")) {
                        const mode = eng.core.getNode(node).?.style.user_select;
                        if (step == .expect_no_style) {
                            if (mode != .unspecified or args.next() != null) return error.StyleMismatch;
                        } else if (mode == .unspecified or !std.mem.eql(u8, args.next() orelse return error.InvalidStyleCheck, @tagName(mode)) or args.next() != null) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.cutPrefix(u8, name, "textShadow")) |key| {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        const field = std.meta.stringToEnum(enum { Color, Offset, Radius }, key) orelse return error.InvalidStyleCheck;
                        var buf: [128]u8 = undefined;
                        const actual = if (eng.core.getNode(node).?.textShadow()) |l| switch (field) {
                            .Color => try std.fmt.bufPrint(&buf, "#{x:0>8}", .{std.mem.readInt(u32, &l.rgba, .big)}),
                            .Offset => try std.fmt.bufPrint(&buf, "width={d} height={d}", .{ l.x, l.y }),
                            .Radius => try std.fmt.bufPrint(&buf, "{d}", .{l.blur}),
                        } else "";
                        if (!std.mem.eql(u8, expected, actual)) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.eql(u8, name, "filter") or std.mem.eql(u8, name, "backdropFilter")) {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        const view = eng.core.getNode(node).?;
                        var drops: [2]core.filter.Filter = undefined;
                        const list = if (name[0] == 'b') view.style.filters[view.style.filter_count..] else view.foregroundFilters(&drops);
                        var buf: [4096]u8 = undefined;
                        var writer = std.Io.Writer.fixed(&buf);
                        for (list, 0..) |f, i| {
                            if (i != 0) try writer.writeByte(' ');
                            try f.write(view.last_text_color.rgba(), &writer);
                        }
                        if (!std.mem.eql(u8, expected, writer.buffered())) {
                            std.debug.print("[test] expected {s}, got '{s}'\n", .{ label, writer.buffered() });
                            return error.StyleMismatch;
                        }
                        continue;
                    }
                    if (std.mem.eql(u8, name, "backgroundImage") or std.mem.eql(u8, name, "maskImage")) {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        const v = eng.core.getNode(node).?;
                        var buf: [4096]u8 = undefined;
                        var writer = std.Io.Writer.fixed(&buf);
                        try core.gradient.print(if (name[0] == 'm') v.maskStops() else v.backgroundStops(), v.last_text_color.rgba(), &writer);
                        if (!std.mem.eql(u8, expected, writer.buffered())) {
                            std.debug.print("[test] expected {s}, got '{s}'\n", .{ label, writer.buffered() });
                            return error.StyleMismatch;
                        }
                        continue;
                    }
                    if (std.mem.eql(u8, name, "clipPath")) {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        var buf: [512]u8 = undefined;
                        var writer = std.Io.Writer.fixed(&buf);
                        if (eng.core.getNode(node).?.style.clip_path) |d| try d.print(&writer);
                        if (!std.mem.eql(u8, expected, writer.buffered())) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.eql(u8, name, "boxShadow")) {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        const view = eng.core.getNode(node).?;
                        var buffer: core.shadow.Classes.Buffer = undefined;
                        var buf: [4096]u8 = undefined;
                        var out = std.Io.Writer.fixed(&buf);
                        for (view.shadowLayers(&buffer), 0..) |layer, i| {
                            if (i > 0) try out.writeAll(", ");
                            if (layer.inset != 0) try out.writeAll("inset ");
                            const rgba = if (layer.current != 0) view.last_text_color.rgba() else std.mem.readInt(u32, &layer.rgba, .big);
                            try out.print("{d} {d} {d} {d} #{x:0>8}", .{ layer.x, layer.y, layer.blur, layer.spread, rgba });
                        }
                        if (!std.mem.eql(u8, expected, out.buffered())) {
                            std.debug.print("[test] expected {s}, got '{s}'\n", .{ label, out.buffered() });
                            return error.StyleMismatch;
                        }
                        continue;
                    }
                    if (std.mem.eql(u8, name, "transform") or std.mem.eql(u8, name, "transformOrigin") or std.mem.eql(u8, name, "backfaceVisibility")) {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        var buf: [1024]u8 = undefined;
                        var out = std.Io.Writer.fixed(&buf);
                        if (eng.core.getNode(node).?.last_transform) |t| {
                            if (std.mem.eql(u8, name, "transform")) try t.print(&out) else if (std.mem.eql(u8, name, "transformOrigin")) {
                                if (t.mask & core.transform.Spec.origin_bit != 0) try t.origin.print(&out);
                            } else if (t.back != 0) try out.writeAll(if (t.back == 2) "hidden" else "visible");
                        }
                        if (!std.mem.eql(u8, expected, out.buffered())) {
                            std.debug.print("[test] expected {s}, got '{s}'\n", .{ label, out.buffered() });
                            return error.StyleMismatch;
                        }
                        continue;
                    }
                    const animation = std.mem.startsWith(u8, name, "animation");
                    if (animation or std.mem.startsWith(u8, name, "transition")) {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        var buf: [180]u8 = undefined;
                        const style = &eng.core.getNode(node).?.style;
                        const value = if (animation) try keyframeField(style.animation(), name[9..], &buf) else try transitionField(style.transition, name[10..], &buf);
                        if (!std.mem.eql(u8, expected, value)) {
                            std.debug.print("[test] expected {s}, got '{s}'\n", .{ label, value });
                            return error.StyleMismatch;
                        }
                        continue;
                    }
                    if (std.mem.eql(u8, name, "visibility") or std.mem.eql(u8, name, "cursor") or std.mem.eql(u8, name, "tintColor")) {
                        const view = eng.core.getNode(node).?;
                        const expected = args.next() orelse return error.InvalidStyleCheck;
                        if (args.next() != null) return error.InvalidStyleCheck;
                        if (name[0] == 't') {
                            const tint = view.style.tint_color orelse return error.StyleMismatch;
                            if (expected.len != 9 or expected[0] != '#' or tint.rgba() != try std.fmt.parseInt(u32, expected[1..], 16)) return error.StyleMismatch;
                        } else {
                            const visual = view.last_visual orelse return error.MissingVisual;
                            const actual = if (name[0] == 'c') (if (visual.cursor == .unset) "auto" else @tagName(visual.cursor)) else (if (visual.visibility == .hidden) "hidden" else "visible");
                            if (!std.mem.eql(u8, expected, actual)) return error.StyleMismatch;
                        }
                        continue;
                    }
                    if (std.mem.startsWith(u8, name, "border") or std.mem.startsWith(u8, name, "outline")) {
                        const expected = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                        if ((expected.len == 0) != (step == .expect_no_style)) return error.InvalidStyleCheck;
                        const visual = eng.core.getNode(node).?.last_visual orelse return error.MissingVisual;
                        var buf: [80]u8 = undefined;
                        // A suppressed outline has no mounted stroke and its computed width is zero.
                        if (step == .expect_no_style and std.mem.eql(u8, name, "outlineWidth") and visual.outline.style == .none and visual.outline.width == 0) continue;
                        // A computed width defaults to zero. A missing declaration
                        // differs from an explicit border-0 or state override.
                        if (step == .expect_no_style and std.mem.eql(u8, name, "borderWidth") and visual.sides.width_mask == 0) {
                            var color: ops.Color = undefined;
                            if (!eng.core.getNode(node).?.resolveVisual(&color).has_border_width) continue;
                        }
                        const actual = try borderField(visual, name, &buf);
                        if (!std.mem.eql(u8, expected, actual)) {
                            std.debug.print("[test] expected {s}, got '{s}'\n", .{ label, actual });
                            return error.StyleMismatch;
                        }
                        continue;
                    }
                    if (step == .expect_no_style) {
                        if (args.next() != null) return error.InvalidStyleCheck;
                        if (std.mem.eql(u8, name, "opacity")) {
                            var color: ops.Color = undefined;
                            if (eng.core.getNode(node).?.resolveVisual(&color).has_opacity) return error.StyleMismatch;
                            continue;
                        }
                        if (std.mem.eql(u8, name, "backgroundColor")) {
                            const visual = eng.core.getNode(node).?.last_visual orelse return error.MissingVisual;
                            if (visual.bg != null) return error.StyleMismatch;
                            continue;
                        }
                        const visual = eng.core.getNode(node).?.last_visual orelse return error.MissingVisual;
                        if (std.mem.eql(u8, name, "glassEffect")) {
                            if (visual.backdrop.glass != 0) return error.StyleMismatch;
                            continue;
                        }
                        if (!std.mem.eql(u8, name, "glassTintColor")) return error.InvalidStyleCheck;
                        if (visual.backdrop.has_tint != 0) return error.StyleMismatch;
                        continue;
                    }
                    const value = std.mem.trim(u8, selector[sep + 1 ..][args.index..], " ");
                    if (value.len == 0) return error.InvalidStyleCheck;
                    if (std.mem.eql(u8, name, "overflow")) {
                        const mode = eng.core.getNode(node).?.style.overflow;
                        if (!std.mem.eql(u8, value, @tagName(mode))) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.eql(u8, name, "pointerEvents")) {
                        const mode = eng.core.getNode(node).?.style.pointer_events;
                        const expected = switch (mode) {
                            .box_none => "box-none",
                            .box_only => "box-only",
                            .inherit => "auto",
                            else => @tagName(mode),
                        };
                        if (!std.mem.eql(u8, value, expected)) return error.StyleMismatch;
                        continue;
                    }
                    if (std.meta.stringToEnum(enum { fontSize, numberOfLines, lineHeight, letterSpacing, textIndent, textOverflow }, name)) |field| {
                        const text = eng.core.getNode(node).?;
                        const p = text.style.paragraph;
                        const scale = if (text.fit) |fit| fit.scale else 1;
                        const multiplier = eng.core.fontMultiplier(text);
                        const actual: f32 = switch (field) {
                            .fontSize => text.style.font_size * multiplier * scale,
                            .numberOfLines => @floatFromInt(p.lines),
                            .lineHeight => p.line_height * multiplier * scale,
                            .letterSpacing => p.tracking * scale,
                            .textIndent => p.indent * scale,
                            .textOverflow => {
                                const names = [_][]const u8{ "ellipsis", "clip", "ellipsis-start", "ellipsis-middle" };
                                if (!std.mem.eql(u8, names[@backingInt(p.overflow)], value)) return error.StyleMismatch;
                                continue;
                            },
                        };
                        const expected = try std.fmt.parseFloat(f32, value);
                        if (!std.math.isFinite(expected) or @abs(actual - expected) > 0.001) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.eql(u8, name, "objectPosition")) {
                        var buf: [160]u8 = undefined;
                        var writer = std.Io.Writer.fixed(&buf);
                        try eng.core.getNode(node).?.style.image_position.print(&writer);
                        if (!std.mem.eql(u8, value, writer.buffered())) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.eql(u8, name, "textTransform")) {
                        const t = eng.core.getNode(node).?.style.text_transform;
                        if (!std.mem.eql(u8, value, if (t.active()) @tagName(t) else "none")) return error.StyleMismatch;
                        continue;
                    }
                    if (try checkDecoration(name, value, eng.core.getNode(node).?.style.decoration)) continue;
                    if (std.mem.eql(u8, name, "fontStyle")) {
                        const s = eng.core.getNode(node).?.style;
                        if (!std.mem.eql(u8, value, if (s.italic orelse false) "italic" else "normal")) return error.StyleMismatch;
                        continue;
                    }
                    const para_style = eng.core.getNode(node).?.style.paragraph;
                    if (std.mem.eql(u8, name, "textAlign") or std.mem.eql(u8, name, "writingDirection")) {
                        const actual: []const u8 = if (name[0] == 'w') @tagName(para_style.writing) else if (para_style.horizontal == .natural) "auto" else @tagName(para_style.directed().horizontal);
                        if (!std.mem.eql(u8, value, actual)) return error.StyleMismatch;
                        continue;
                    }
                    if (try checkFeatures(name, value, para_style.features, para_style.variant)) continue;
                    if (std.mem.eql(u8, name, "fontFamily")) {
                        const text = eng.core.getNode(node).?;
                        const para = text.style.paragraph;
                        if (!familyMatches(para.family, para.mono != 0, value)) return error.StyleMismatch;
                        continue;
                    }
                    if (std.mem.eql(u8, name, "fontBold")) {
                        const text = eng.core.getNode(node).?;
                        if (text.tag != .text or !(std.mem.eql(u8, value, "true") or std.mem.eql(u8, value, "false"))) return error.InvalidStyleCheck;
                        if (text.style.font_bold != std.mem.eql(u8, value, "true")) return error.StyleMismatch;
                        continue;
                    }
                    const visual = eng.core.getNode(node).?.last_visual orelse return error.MissingVisual;
                    if (std.mem.eql(u8, name, "opacity")) {
                        const expected = try std.fmt.parseFloat(f32, value);
                        if (!std.math.isFinite(expected) or @abs(visual.opacity - expected) > 0.001) return error.StyleMismatch;
                    } else if (std.meta.stringToEnum(ops.EditColors.Field, name)) |field| {
                        if (value.len != 9 or value[0] != '#') return error.InvalidStyleCheck;
                        const color = eng.core.getNode(node).?.style.edit_colors.get(field) orelse return error.StyleMismatch;
                        if (color != try std.fmt.parseInt(u32, value[1..], 16)) return error.StyleMismatch;
                    } else if ((std.mem.eql(u8, name, "backgroundColor") or std.mem.eql(u8, name, "color")) and value.len == 9 and value[0] == '#') {
                        const hex = try std.fmt.parseInt(u32, value[1..], 16);
                        const expected = ops.Color.fromHex(@intCast(hex >> 8), @as(f32, @floatFromInt(hex & 255)) / 255);
                        const actual = if (name[0] == 'c') eng.core.getNode(node).?.last_text_color else visual.bg orelse ops.Color.transparent;
                        // Screen comparisons use the serialized 8-bit color.
                        // 50% opacity and #80 are equal at this boundary.
                        inline for (.{ "r", "g", "b", "a" }) |ch| {
                            if (@round(@field(actual, ch) * 255) != @round(@field(expected, ch) * 255)) return error.StyleMismatch;
                        }
                    } else try checkEffect(visual.backdrop, name, value);
                    continue;
                }
                const measured = eng.core.getNode(node).?;
                var f = if (gutter) |id| (try native.?.editorParts(id)).gutter else measured.last_frame orelse return error.MissingFrame;
                // NSH reports layout before the -50% transform. The explicit
                // start:/end: probe still checks the final painted rectangle.
                if (part == .none and (measured.slider_part == .start or measured.slider_part == .end)) {
                    f.x += f.w / 2;
                    f.y += f.h / 2;
                }
                if (step == .expect_origin) {
                    // Absolute layout origin in document space. The scroll
                    // offset and presentation transforms apply after layout.
                    var ancestor = measured;
                    while (!ancestor.tag.isOverlay()) {
                        ancestor = eng.core.getNode(ancestor.parent orelse break) orelse return error.MissingFrame;
                        if (ancestor.tag == .span) continue;
                        const parent_frame = ancestor.last_frame orelse return error.MissingFrame;
                        f.x += parent_frame.x;
                        f.y += parent_frame.y;
                    }
                }
                const fields = [_]f32{ f.x, f.y, f.w, f.h };
                const field_count: usize = if (step == .expect_origin) 2 else 4;
                // ApproxTextEngine scripts can express a Text frame in
                // fractional points. NSH and Taffy both snap the two edges
                // to the headless pixel grid. Inline attachments retain
                // their offsets inside the shaped line.
                const snap = step == .expect_frame and measured.tag == .text and eng.text_engine.vtable.measure == &core.mount.approximateMeasure;
                var origin: [2]f32 = undefined;
                for (fields[0..field_count], 0..) |actual, i| {
                    const field = args.next() orelse return error.InvalidFrame;
                    var parts = std.mem.splitScalar(u8, field, '~');
                    const raw = try std.fmt.parseFloat(f32, parts.first());
                    if (i < 2) origin[i] = raw;
                    const expected = if (!snap) raw else if (i < 2) @round(raw) else @round(origin[i - 2] + raw) - @round(origin[i - 2]);
                    const tolerance = if (parts.next()) |epsilon| try std.fmt.parseFloat(f32, epsilon) else 0.01;
                    if (parts.next() != null or !std.math.isFinite(tolerance) or tolerance < 0) return error.InvalidFrame;
                    if (!std.math.isFinite(expected) or !std.math.isFinite(actual) or @abs(actual - expected) > tolerance) {
                        std.debug.print("[test] expected frame {s}, got {d} {d} {d} {d}\n", .{ label, f.x, f.y, f.w, f.h });
                        return error.FrameMismatch;
                    }
                }
                if (args.next() != null) return error.InvalidFrame;
                continue;
            }
            const press = step == .press or step == .press_id or step == .tap_text;
            const match = if (step == .expect_absent and std.mem.startsWith(u8, label, "text:"))
                try findTarget(&eng.core, label[5..], false, .visible_text)
            else if (step == .tap_text)
                try findTarget(&eng.core, label, true, .tap_text)
            else if (step == .expect_text_contains)
                try findTarget(&eng.core, label, false, .contains)
            else
                try find(&eng.core, label, press, step == .press_id);
            if (step == .expect_absent) {
                if (match != null) {
                    std.debug.print("[test] unexpected mounted text '{s}'\n", .{label});
                    return error.TestTargetPresent;
                }
                continue;
            }
            if (match == null and step == .tap_text) {
                if (try findTargetOn(native, &eng.core, label, false, .text)) |id| {
                    if (eng.core.getNode(id).?.tag == .editor and try editorCommand(eng, native, id, .{ .tapText = label })) {
                        try drainSurfaceEvents(eng, native, runtime);
                        continue;
                    }
                }
            }
            const target = match orelse {
                std.debug.print("[test] {s} target missing or disabled: '{s}'\n", .{ @tagName(step), label });
                return error.TestTargetMissing;
            };
            if (press) {
                _ = try eng.stepEvent(.{ .press = .{ .id = target, .clicks = 1 } });
                if (runtime) |rt| try rt.checkCallbacks();
            }
        }
        if (native) |surface| {
            var turns: usize = 0;
            while (surface.test_wait_shader) : (turns += 1) {
                if (turns >= 32) return error.ShaderReadyLoop;
                try surface.testGpuFrame();
                if (runtime) |rt| try rt.checkCallbacks();
            }
        }
        if (eng.core.getNode(ops.ROOT_ID).?.children.items.len == 0) return error.EmptyMount;
        try drainSurfaceEvents(eng, native, runtime);
        return initial;
    }
};

fn editorCommand(eng: *core.engine.Engine, native: ?*macos.MacosBackend, id: ops.NodeId, payload: anytype) !bool {
    const surface = native orelse return error.OffscreenRequired;
    const bytes = try std.json.Stringify.valueAlloc(eng.alloc, payload, .{});
    defer eng.alloc.free(bytes);
    return surface.testEditor(id, bytes, false);
}

// A composite mark owns a group of recordings. Keep a direct canvas
// assertion local, and search only the selected subtree for a group.
fn drawingContains(eng: *core.engine.Engine, native: ?*macos.MacosBackend, root: ops.NodeId, expected: []const u8) !bool {
    const a = eng.core.alloc;
    var pending: std.ArrayList(ops.NodeId) = .empty;
    defer pending.deinit(a);
    var id = root;
    var saw_canvas = false;
    while (true) {
        const drawing = if (native) |s| s.testDrawing(id) else if (eng.test_timeline.canvases.get(id)) |c| c.drawing else null;
        if (drawing) |bytes| {
            saw_canvas = true;
            if (try @import("canvas_test.zig").contains(bytes, expected)) return true;
        } else if (eng.core.getNode(id)) |node| {
            try pending.appendSlice(a, node.children.items);
        }
        id = pending.pop() orelse break;
    }
    if (!saw_canvas) return error.MissingDrawing;
    return false;
}

fn adjust(eng: *core.engine.Engine, surface: *macos.MacosBackend, id: ops.NodeId, action: core.resizable.Action) !void {
    _ = try surface.testSplitter(id, action);
    const disabled = eng.core.getNode(id).?.interaction.disabled;
    if (disabled != (surface.test_splitter == null)) return error.NativeAdjustmentMismatch;
    if (surface.test_splitter) |ev| {
        if (ev.id != id or ev.action != action) return error.NativeAdjustmentMismatch;
        _ = try eng.stepEvent(.{ .splitter = ev });
    }
}

// Use the same engine events as AppKit. The shared script supplies
// position in the receiving view, including when its child was hit.
const ViewEvent = enum {
    onPanStart,
    onPanEnd,
    onPinchStart,
    onPinchEnd,
    onRotationStart,
    onRotationEnd,
    onPinch,
    onKeyDown,
    onKeyUp,
    onPress,
    onAccessibilityAction,
    onSelectionChange,
    onChange,
    onSubmit,
    onCompositionChange,
    onKeyPress,
    onCaretMove,
    onPaste,
    onLongPress,
    onPressDown,
    onPressUp,
    onFocusIn,
    onFocusOut,
    onFocus,
    onBlur,
    onLayout,
    onScroll,
    onScrollDragStart,
    onScrollDragEnd,
    onMomentumStart,
    onMomentumEnd,
    onScrollEnd,
    onRefresh,
    onMouseEnter,
    onMouseMove,
    onMouseLeave,
    onMouseUp,
    onContextMenu,

    fn listens(self: ViewEvent, node: anytype) bool {
        const mask = node.event_mask;
        return switch (self) {
            inline .onPanStart, .onPanEnd, .onPinchStart, .onPinchEnd, .onRotationStart, .onRotationEnd, .onPinch => |kind| if (node.gestures) |g| g.listeners & @field(core.gesture.Event, @tagName(kind)).mask() != 0 else false,
            .onKeyDown => node.actions.key_down,
            .onKeyUp => node.actions.key_up,
            .onPress => mask.press,
            .onAccessibilityAction => node.actions.ax_action,
            .onSelectionChange => node.selection_listener,
            .onKeyPress => node.input_observers.key_press,
            .onCaretMove => node.input_observers.caret_move,
            .onCompositionChange => mask.input.composition,
            .onPaste => mask.input.paste,
            .onChange => mask.input_change,
            .onSubmit => mask.submit,
            .onLongPress => node.actions.long_press,
            .onPressDown => node.actions.press_down,
            .onPressUp => node.actions.press_up,
            .onFocusIn => node.focus_in,
            .onFocusOut => node.focus_out,
            .onFocus => node.tag == .editor or node.actions.focus or node.choice.isMember(),
            .onBlur => node.tag == .editor or node.actions.blur or node.choice.isMember(),
            inline .onScrollDragStart, .onScrollDragEnd, .onMomentumStart, .onMomentumEnd, .onScrollEnd, .onRefresh => |kind| node.scroll_flags.phases & @field(ops.ScrollPhase, @tagName(kind)).mask() != 0,
            .onScroll => mask.scroll,
            .onLayout => mask.layout,
            .onMouseEnter => mask.mouse.enter,
            .onMouseMove => mask.mouse.move,
            .onMouseLeave => mask.mouse.leave,
            .onMouseUp => mask.mouse.up,
            .onContextMenu => mask.context_menu,
        };
    }

    const Button = enum(u8) { left = 1, right, middle, back, forward };
    const Point = struct { x: f32 = 0, y: f32 = 0 };
    const Modifiers = struct {
        control: bool = false,
        alt: bool = false,
        shift: bool = false,
        platform: bool = false,
        altGraph: bool = false,

        fn bits(m: Modifiers) u8 {
            return @as(u8, @intFromBool(m.control)) | @as(u8, @intFromBool(m.alt)) << 1 |
                @as(u8, @intFromBool(m.shift)) << 2 | @as(u8, @intFromBool(m.platform)) << 3 |
                @as(u8, @intFromBool(m.altGraph)) << 4;
        }
    };
    const Mouse = struct {
        position: Point = .{},
        modifiers: Modifiers = .{},
        pointerType: ?enum { mouse } = .mouse,
        pressedButton: ?Button = null,
        button: ?Button = null,
    };

    fn dispatch(self: ViewEvent, eng: *core.engine.Engine, target: ops.NodeId, data: []const u8) !bool {
        if ((self == .onChange or self == .onCompositionChange) and eng.core.getNode(target).?.tag == .editor) return false;
        if (self == .onScroll or self == .onLayout or self == .onFocusIn or self == .onFocusOut) return false;
        if (self == .onKeyDown or self == .onKeyUp) {
            const parsed = try std.json.parseFromSlice(struct {
                key: []const u8 = "Unidentified",
                code: []const u8 = "",
                timestamp: f64 = 0,
                modifiers: Modifiers = .{},
                repeat: bool = false,
                defaultPrevented: bool = false,
                cancelled: bool = false,
                isComposing: bool = false,
            }, eng.alloc, data, .{});
            defer parsed.deinit();
            const e = parsed.value;
            var event = ops.KeyTransition{ .id = target, .timestamp = e.timestamp, .modifiers = e.modifiers.bits(), .up = @intFromBool(self == .onKeyUp), .repeat = @intFromBool(e.repeat), .prevented = @intFromBool(e.defaultPrevented), .cancelled = @intFromBool(e.cancelled), .composing = @intFromBool(e.isComposing) };
            if (e.key.len >= event.key.len or e.code.len >= event.code.len) return error.InvalidKey;
            @memcpy(event.key[0..e.key.len], e.key);
            @memcpy(event.code[0..e.code.len], e.code);
            var node = eng.core.getNode(target) orelse return error.TestTargetMissing;
            while (!self.listens(node) or node.interaction.disabled) node = eng.core.getNode(node.parent orelse return false) orelse return false;
            _ = try eng.stepEvent(.{ .key_transition = event });
            return true;
        }
        var node = eng.core.getNode(target) orelse return error.TestTargetMissing;
        while (!self.listens(node)) node = eng.core.getNode(node.parent orelse return false) orelse return false;
        if (node.interaction.disabled) return error.DisabledTarget;
        const id = node.id;
        switch (self) {
            .onKeyDown, .onKeyUp => unreachable,
            .onPanStart, .onPanEnd, .onPinchStart, .onPinchEnd, .onRotationStart, .onRotationEnd, .onPinch => {
                var sample = core.gesture.Sample{ .id = id, .kind = std.meta.stringToEnum(core.gesture.Event, @tagName(self)).? };
                if (self == .onPanStart or self == .onPanEnd) {
                    const parsed = try std.json.parseFromSlice(struct { origin: Point = .{}, translationX: f32 = 0, translationY: f32 = 0, velocityX: f32 = 0, velocityY: f32 = 0, cancelled: bool = false }, eng.alloc, data, .{});
                    defer parsed.deinit();
                    const e = parsed.value;
                    sample.origin = .{ e.origin.x, e.origin.y };
                    sample.delta = .{ e.translationX, e.translationY };
                    sample.velocity = .{ e.velocityX, e.velocityY };
                    sample.cancelled = e.cancelled;
                } else if (self == .onPinch) {
                    const parsed = try std.json.parseFromSlice(struct { position: Point = .{}, modifiers: Modifiers = .{}, phase: @FieldType(core.gesture.Sample, "phase"), delta: f64 }, eng.alloc, data, .{});
                    defer parsed.deinit();
                    const e = parsed.value;
                    var frame: [6]f32 = undefined;
                    if (!eng.core.measureFrame(id, &frame)) return error.MissingFrame;
                    sample.origin = .{ e.position.x, e.position.y };
                    sample.delta = .{ e.position.x + frame[4], e.position.y + frame[5] };
                    sample.mods = e.modifiers.bits();
                    sample.phase = e.phase;
                    sample.value[0] = e.delta;
                } else {
                    const parsed = try std.json.parseFromSlice(struct { scale: f64 = 1, rotation: f64 = 0, velocity: f32 = 0 }, eng.alloc, data, .{});
                    defer parsed.deinit();
                    const e = parsed.value;
                    sample.velocity[0] = e.velocity;
                    sample.value[0] = if (self == .onPinchStart or self == .onPinchEnd) e.scale else e.rotation;
                }
                _ = try eng.stepEvent(.{ .gesture = sample });
            },
            .onChange, .onSubmit => {
                const parsed = try std.json.parseFromSlice(struct { text: []const u8 }, eng.alloc, data, .{});
                defer parsed.deinit();
                if (self == .onChange) {
                    try editInput(eng, .{ .fill_id = parsed.value.text }, id, "", parsed.value.text);
                } else {
                    _ = try eng.stepEvent(.{ .input_change = .{ .id = id, .action = .submit, .text = parsed.value.text } });
                }
            },
            .onCaretMove => {
                const bounds = struct { origin: Point = .{}, size: struct { width: f32 = 0, height: f32 = 0 } = .{} };
                const parsed = try std.json.parseFromSlice(bounds, eng.alloc, data, .{});
                defer parsed.deinit();
                var frame: [6]f32 = undefined;
                if (!eng.core.measureFrame(id, &frame)) return error.MissingFrame;
                var page = parsed.value;
                page.origin.x += frame[4];
                page.origin.y += frame[5];
                try inputPayload(eng, id, .caret_move, .{ .bounds = parsed.value, .pageBounds = page });
            },
            .onKeyPress, .onSelectionChange, .onCompositionChange, .onPaste => {
                const action: ops.InputAction = switch (self) {
                    .onKeyPress => .key_press,
                    .onCompositionChange => .composition,
                    .onPaste => .paste,
                    else => .selection_change,
                };
                _ = try eng.stepEvent(.{ .input_change = .{ .id = id, .action = action, .text = data } });
            },
            .onScrollDragStart, .onScrollDragEnd, .onMomentumStart, .onMomentumEnd, .onScrollEnd, .onRefresh => {
                const parsed = try std.json.parseFromSlice(Point, eng.alloc, data, .{});
                defer parsed.deinit();
                _ = try eng.stepEvent(.{ .scroll_signal = .{ .id = id, .phase = std.meta.stringToEnum(ops.ScrollPhase, @tagName(self)).?, .x = parsed.value.x, .y = parsed.value.y } });
            },
            .onPress, .onLongPress, .onPressDown, .onPressUp => {
                const parsed = try std.json.parseFromSlice(struct {
                    position: Point = .{},
                    pagePosition: ?Point = null,
                    modifiers: Modifiers = .{},
                    clickCount: u32 = 1,
                }, eng.alloc, data, .{});
                defer parsed.deinit();
                const e = parsed.value;
                var frame: [6]f32 = undefined;
                if (!eng.core.measureFrame(id, &frame)) return error.MissingFrame;
                const page = e.pagePosition orelse Point{ .x = frame[4] + e.position.x, .y = frame[5] + e.position.y };
                _ = try eng.stepEvent(.{ .press = .{
                    .id = id,
                    .clicks = e.clickCount,
                    .mods = e.modifiers.bits(),
                    .x = e.position.x,
                    .y = e.position.y,
                    .page_x = page.x,
                    .page_y = page.y,
                    .kind = if (self == .onPressDown) .down else if (self == .onPressUp) .up else if (self == .onLongPress) .long else .activate,
                } });
            },
            .onFocus, .onBlur => {
                if (self == .onFocus) {
                    if (eng.core.focus_id) |old| if (old != id) {
                        _ = try eng.stepEvent(.{ .focus = .{ .id = old, .focused = false } });
                    };
                }
                // An explicit listener event is delivered even without a
                // corresponding state transition (e.g. change then blur).
                const focused = self == .onFocus;
                const view = eng.core.getNode(id) orelse return error.TestTargetMissing;
                if (view.interaction.focused == focused) {
                    _ = try eng.stepEvent(.{ .input_change = .{ .id = id, .action = if (focused) .focus else .blur, .text = "" } });
                } else _ = try eng.stepEvent(.{ .focus = .{ .id = id, .focused = focused } });
            },
            else => {
                const parsed = try std.json.parseFromSlice(Mouse, eng.alloc, data, .{});
                defer parsed.deinit();
                const event = parsed.value;
                const mods = event.modifiers;
                var frame: [6]f32 = undefined;
                if (!eng.core.measureFrame(id, &frame)) return error.MissingFrame;
                _ = try eng.stepEvent(.{ .touch = .{
                    .phase = switch (self) {
                        .onMouseEnter => .mouse_enter,
                        .onMouseMove => .mouse_move,
                        .onMouseLeave => .mouse_leave,
                        .onMouseUp => .mouse_up,
                        .onContextMenu => .context,
                        else => unreachable,
                    },
                    .target = id,
                    .identifier = if (self == .onContextMenu) 0 else 1,
                    .timestamp = @as(f64, @floatFromInt(eng.core.tasks.now())) / std.time.ns_per_ms,
                    .page_x = frame[4] + event.position.x,
                    .page_y = frame[5] + event.position.y,
                    .local_x = event.position.x,
                    .local_y = event.position.y,
                    .mods = mods.bits(),
                    .no_pointer = @intFromBool(event.pointerType == null),
                    .pressed_button = if (event.pressedButton) |button| @backingInt(button) else 0,
                    .button = if (event.button) |button| @backingInt(button) else 0,
                } });
            },
        }
        return true;
    }
};

// Match AppKit's native drag path, including its immediate frame preview.
// The named touch target identifies the track or one of its thumbs.
fn sendSlide(eng: *core.engine.Engine, surface: *macos.MacosBackend, id: ops.NodeId, input: core.slider.Input) !void {
    const node = eng.core.getNode(id) orelse return error.TestTargetMissing;
    if (!node.interaction.disabled) try surface.testSlide(id, input, (node.slider_state orelse return error.ExpectedSlider).*);
    _ = try eng.stepEvent(.{ .slider = .{ .id = id, .input = input } });
}

fn formatInsets(inset: core.scroll.Insets, buf: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buf);
    inline for (@typeInfo(core.scroll.Insets).@"struct".field_names) |f| {
        const value = @field(inset, f);
        if (value != 0) try writer.print("{s}={d} ", .{ f, value });
    }
    return if (writer.buffered().len == 0) "{}" else std.mem.trimEnd(u8, writer.buffered(), " ");
}

fn viewField(tree: *const core.Core, surface: *macos.MacosBackend, id: ops.NodeId, name: []const u8, buf: []u8) !?[]const u8 {
    const n = tree.getNode(id) orelse return error.TestTargetMissing;
    const ax = n.accessibility();
    const eq = std.mem.eql;
    if (eq(u8, name, "tag")) return @tagName(n.tag);
    if (n.tag == .editor and eq(u8, name, "scrollbarInset")) return try formatInsets((try surface.editorParts(id)).inset, buf);
    if (std.meta.stringToEnum(core.gesture.Field, name)) |kind| {
        const g = surface.testGestures(id);
        var out = std.Io.Writer.fixed(buf);
        switch (kind) {
            .panActivation => {
                if (!g.gated) return null;
                const a = g.activation;
                inline for (.{ "activeOffsetX", "activeOffsetY", "failOffsetX", "failOffsetY" }, .{ a.active_x, a.active_y, a.fail_x, a.fail_y }) |key, value| if (value >= 0) {
                    try out.print("{s}={d} ", .{ key, value });
                };
                if (a.direction != .none) try out.print("direction={s} ", .{@tagName(a.direction)});
                if (a.edge != .none) try out.print("edge={s} ", .{@tagName(a.edge)});
                if (out.buffered().len == 0) return "{}";
            },
            .pan => {
                if (g.x != 0) try out.print("x={d} ", .{surface.gestureValue(g.x)});
                if (g.y != 0) try out.print("y={d} ", .{surface.gestureValue(g.y)});
            },
            .pinch => if (g.scale != 0) {
                try out.print("scale={d}", .{surface.gestureValue(g.scale)});
            },
            .rotation => if (g.angle != 0) {
                try out.print("angle={d}", .{surface.gestureValue(g.angle)});
            },
            .listener => return error.InvalidPropCheck,
        }
        if (out.buffered().len == 0) return null;
        return std.mem.trimEnd(u8, out.buffered(), " ");
    }
    if (n.tag == .input) {
        const cfg = if (n.input_config) |c| c.* else ops.input.Config{};
        const flags = n.event_mask.input;
        if (eq(u8, name, "value")) return if (n.input_has_value) n.input_value else null;
        if (eq(u8, name, "readonly")) return if (flags.read_only) "true" else null;
        if (eq(u8, name, "multiline")) return if (flags.multiline) "true" else null;
        if (eq(u8, name, "maxLength")) return if (n.input_max_length == 0) null else try std.fmt.bufPrint(buf, "{d}", .{n.input_max_length});
        if (eq(u8, name, "pasteMaxSize")) return try std.fmt.bufPrint(buf, "{d}", .{surface.testPasteLimit(id) orelse return null});
        if (eq(u8, name, "pasteBehavior")) return if (flags.report_paste) "report" else "insert";
        if (eq(u8, name, "autoCorrect")) return if (flags.no_correct) "false" else "true";
        if (std.meta.stringToEnum(ops.input.Field, name)) |field| return switch (field) {
            inline .keyboardType, .returnKeyType, .autoCapitalize, .autoComplete => |k| @tagName(@field(cfg, @tagName(k))),
            .submitBehavior => if (cfg.submitBehavior) |s| @tagName(s) else null,
            .masked => if (cfg.masked) "true" else null,
            .selectTextOnFocus => if (cfg.selectTextOnFocus) "true" else "false",
            .caret => if (cfg.caret) "true" else "false",
            .selectedRange => if (cfg.selectedRange) |r| try std.fmt.bufPrint(buf, "start={d} end={d}", .{ r.start, r.end }) else null,
        };
    }
    if (eq(u8, name, "selectableView")) return if (n.selectable) "true" else null;
    if (eq(u8, name, "delayLongPress")) return if (n.press_delay < 0) null else try std.fmt.bufPrint(buf, "{d}", .{n.press_delay});
    if (eq(u8, name, "autoFocus")) return if (n.event_mask.auto_focus) "true" else "false";
    if (n.tag == .input and eq(u8, name, "placeholder")) return n.input_placeholder;
    if (n.tag == .popup) {
        const popup = tree.popups.get(id) orelse return null;
        if (eq(u8, name, "placement")) return @tagName((popup.position orelse return null).side);
        if (eq(u8, name, "align")) return @tagName(popup.config.alignment);
    }
    if (n.image) |image| {
        if (eq(u8, name, "src")) return if (image.src.len != 0) tree.imageName(image.src) else null;
        if (eq(u8, name, "placeholder")) return if (image.placeholder.len != 0) tree.imageName(image.placeholder) else null;
        if (eq(u8, name, "resizeMode")) return (n.style.object_fit orelse image.fit).resizeMode();
        if (eq(u8, name, "blurRadius")) return try std.fmt.bufPrint(buf, "{d}", .{image.blur});
        if (eq(u8, name, "fadeDuration")) return if (image.fade) |v| try std.fmt.bufPrint(buf, "{d}", .{v}) else null;
    }
    if (n.tag == .scroll or n.tag == .list) {
        const z = if (n.zoom_state) |state| state.view else core.zoom.View{};
        if (eq(u8, name, "minimumZoomScale")) return try std.fmt.bufPrint(buf, "{d}", .{z.min});
        if (eq(u8, name, "maximumZoomScale")) return try std.fmt.bufPrint(buf, "{d}", .{z.max});
        if (eq(u8, name, "zoomScale")) return try std.fmt.bufPrint(buf, "{d}", .{z.scale});
        if (eq(u8, name, "centerContent")) return if (z.center) "true" else "false";
        if (eq(u8, name, "zoomable")) return if (z.pinch) "true" else "false";
        if (eq(u8, name, "bouncesZoom")) return if (z.bounce) "true" else "false";
        const policy = if (n.scroll_config) |config| config.policy else core.scroll.Policy{};
        if (eq(u8, name, "pagingEnabled")) return if (policy.snap.paging) "true" else "false";
        if (eq(u8, name, "disableIntervalMomentum")) return if (policy.snap.single) "true" else "false";
        if (eq(u8, name, "smoothWheel")) return if (policy.snap.smooth) "true" else "false";
        if (eq(u8, name, "decelerationRate")) return try std.fmt.bufPrint(buf, "{d}", .{policy.snap.rate});
        if (eq(u8, name, "snapToInterval")) return try std.fmt.bufPrint(buf, "{d}", .{policy.snap.interval});
        if (eq(u8, name, "snapToAlignment")) return @tagName(policy.snap.alignment);
        if (eq(u8, name, "snapToOffsets")) {
            var writer = std.Io.Writer.fixed(buf);
            if (n.scroll_config) |config| for (config.points, 0..) |point, i| {
                if (i > 0) try writer.writeAll(", ");
                try writer.print("{d}", .{point});
            };
            return writer.buffered();
        }
        if (eq(u8, name, "scrollable")) return if (policy.disabled) "false" else "true";
        if (eq(u8, name, "bounces")) return if (policy.rigid) "false" else "true";
        if (eq(u8, name, "scrollbar")) return if (n.scroll_flags.hide_bar) "false" else "true";
        if (eq(u8, name, "horizontal")) return if (n.scroll_flags.horizontal) "true" else "false";
        if (eq(u8, name, "scrollsToTop")) return if (policy.scrolls_to_top) "true" else "false";
        if (eq(u8, name, "wheelLineHeight")) return try std.fmt.bufPrint(buf, "{d}", .{policy.line});
        if (eq(u8, name, "keyboardDismissMode")) return @tagName(policy.dismiss);
        if (eq(u8, name, "keyboardShouldPersistTaps")) return @tagName(policy.taps);
        if (eq(u8, name, "contentInset") or eq(u8, name, "scrollbarInset")) {
            const inset = if (name[0] == 'c') policy.inset else policy.bar;
            return try formatInsets(inset, buf);
        }
        if (eq(u8, name, "stickyHeaderIndices")) {
            var writer = std.Io.Writer.fixed(buf);
            for (tree.sticky_ranges.values()) |range| {
                if (range.owner != id) continue;
                if (writer.buffered().len != 0) try writer.writeAll(", ");
                try writer.print("start={d} end={d}", .{ range.start, range.end });
            }
            const list = n.list_state orelse return writer.buffered();
            for (list.sticky_indices.items) |idx| {
                for (list.cells.items) |cell| {
                    const range = cell.sticky orelse continue;
                    if (cell.bound_index != idx) continue;
                    if (writer.buffered().len != 0) try writer.writeAll(", ");
                    try writer.print("start={d} end=", .{range.start});
                    if (std.math.isInf(range.end)) try writer.writeAll("Infinity") else try writer.print("{d}", .{range.end});
                    break;
                }
            }
            return writer.buffered();
        }
        const settings = if (n.scroll_config) |config| config.ui else core.scroll.Settings{};
        if (eq(u8, name, "refreshing")) return if (settings.refreshing) "true" else "false";
        if (eq(u8, name, "refreshIndicator")) return if (settings.indicator > 0) try std.fmt.bufPrint(buf, "height={d}", .{settings.indicator}) else null;
        if (eq(u8, name, "pullValue") or eq(u8, name, "scrollValue")) {
            const binding = if (name[0] == 'p') settings.pull_value else settings.scroll_value;
            const engine = surface.engine_ptr orelse return null;
            return try std.fmt.bufPrint(buf, "{d}", .{engine.test_animated_inputs.get(binding) orelse return null});
        }
    }
    if (eq(u8, name, "contentOffset") and (n.tag == .scroll or n.tag == .list)) {
        var writer = std.Io.Writer.fixed(buf);
        if (n.zoom_state) |state| if (state.view.x != 0) {
            try writer.print("x={d} ", .{state.view.x});
        };
        if (n.scroll_y != 0 or (n.requested_y != null and !n.scroll_flags.horizontal)) try writer.print("y={d} ", .{n.scroll_y});
        return std.mem.trimEnd(u8, writer.buffered(), " ");
    }
    if (eq(u8, name, "role")) {
        const names = [_][]const u8{ "none", "button", "header", "tab", "image", "text", "link", "checkbox", "radio", "group", "switch", "listbox", "option", "region", "navigation", "tree", "treeitem", "menuitemcheckbox", "menuitemradio", "dialog", "alertdialog", "textbox", "tabpanel", "status", "toolbar", "radiogroup", "tablist", "slider", "menu", "menuitem", "combobox", "spinbutton", "alert", "progressbar", "grid", "row", "cell", "table", "rowgroup", "columnheader", "adjustable" };
        if (n.slider_part == .start or n.slider_part == .end) return "adjustable";
        if (ax.role != 0) return names[ax.role];
        if (n.tag == .dialog) return "dialog";
        if (n.tag == .alert_dialog) return "alertdialog";
        if ((surface.testSplitter(id, null) catch null) != null) return "adjustable";
        return switch (n.choice) {
            .tabs, .tabs_horizontal, .tabs_vertical => "tablist",
            .tab, .selected_tab => "tab",
            .radio_group, .radios_horizontal, .radios_vertical => "radiogroup",
            .radio, .checked_radio => "radio",
            .menu_item => "menuitem",
            .menu_checkbox, .menu_checked => "menuitemcheckbox",
            .menu_radio, .menu_selected => "menuitemradio",
            .option, .option_selected, .option_checked => "option",
            .section_heading => "header",
            .combo, .combo_open => "combobox",
            .listbox, .listbox_busy => "listbox",
            else => null,
        };
    }
    if (eq(u8, name, "accessibilityLiveRegion")) return switch (ax.live_region) {
        1 => "polite",
        2 => "assertive",
        else => "none",
    };
    if (eq(u8, name, "accessibilityActions") or eq(u8, name, "accessibilityValue"))
        return try surface.accessibilityData(id, eq(u8, name, "accessibilityActions"), buf);
    if (eq(u8, name, "accessibilityLabel")) return n.label;
    if (eq(u8, name, "accessibilityHint")) return if (tree.descriptions.get(id)) |d| d.hint else "";
    if (eq(u8, name, "accessibilityDescription")) return if (tree.descriptions.get(id)) |d| d.resolved[0..d.description_len] else "";
    if (eq(u8, name, "accessibilityElementsHidden")) return if (ax.hidden != 0) "true" else "false";
    if (eq(u8, name, "accessible") or eq(u8, name, "focusable")) {
        const flag = if (name[0] == 'a') ax.accessible else ax.focusable;
        if (name[0] == 'f' and n.choice.isMember()) return if (n.links.entry != 0) "true" else "false";
        return switch (flag) {
            1 => "true",
            2 => "false",
            else => "unset",
        };
    }
    var out = std.Io.Writer.fixed(buf);
    if (eq(u8, name, "accessibilityState.current")) return if (ax.state & 64 != 0) "page" else "unset";
    if (eq(u8, name, "accessibilityState.invalid")) return if (ax.state & 8 != 0) "true" else "false";
    if (eq(u8, name, "accessibilityState")) {
        if (ax.state & 4 != 0 or n.interaction.disabled) try out.writeAll("disabled=true ");
        if (ax.state & 1 != 0 or n.choice == .checked_radio or n.choice == .selected_tab or n.choice == .option_selected) try out.writeAll("selected=true ");
        if (ax.details & 1 == 0) switch (n.choice) {
            .checked_radio, .menu_selected, .menu_checked, .option_checked, .checked_checkbox => try out.writeAll("checked=true "),
            .radio, .menu_radio, .menu_checkbox, .checkbox => try out.writeAll("checked=false "),
            else => {},
        };
        if (ax.state & 32 != 0) try out.writeAll("checked=mixed ") else if (ax.details & 1 != 0)
            try out.print("checked={} ", .{ax.state & 16 != 0});
        if (ax.details & 4 != 0 or n.choice == .listbox_busy) try out.writeAll("busy=true ");
        if (ax.details & 2 != 0) try out.print("expanded={} ", .{ax.state & 2 != 0});
        if (ax.details & 8 != 0) try out.writeAll("hasPopup=true ");
        // The shared script format omits pressed on toggle buttons.
        // The offscreen AX probe checks both pressed values separately.
        // Invalid and current are checked separately from the compact state list.
    } else if (eq(u8, name, "hitSlop")) {
        for (try surface.hitSlop(id), [_][]const u8{ "top", "right", "bottom", "left" }) |side, key| {
            if (side != 0) try out.print("{s}={d} ", .{ key, side });
        }
    } else return null;
    return if (out.end == 0) "{}" else out.buffered()[0 .. out.end - 1];
}

fn checkMaterial(surface: *macos.MacosBackend, id: u32, spec: ops.MacBackdrop, value: []const u8) !void {
    var expected = ops.MacBackdrop{ .material = .popover };
    var args = std.mem.tokenizeScalar(u8, value, ' ');
    while (args.next()) |pair| {
        const key, const token = std.mem.cut(u8, pair, "=") orelse return error.InvalidPropCheck;
        inline for (.{ "material", "blending", "state" }) |field| {
            if (std.mem.eql(u8, key, field)) {
                @field(expected, field) = std.meta.stringToEnum(@TypeOf(@field(spec, field)), token) orelse return error.InvalidPropCheck;
                break;
            }
        } else return error.InvalidPropCheck;
    }
    if (!std.meta.eql(spec, expected)) {
        std.debug.print("[test] expected {s}, got material={s} blending={s} state={s}\n", .{
            value, @tagName(spec.material), @tagName(spec.blending), @tagName(spec.state),
        });
        return error.PropMismatch;
    }
    inline for (.{ "material", "blending", "state" }, .{ "materialRole", "materialBehind", "materialState" }) |field, key| {
        const actual = try surface.testLayer(id, key);
        const wanted: f64 = @floatFromInt(@backingInt(@field(spec, field)));
        if (actual != wanted) {
            std.debug.print("[test] expected {s} {d}, got {d}\n", .{ key, wanted, actual });
            return error.NativeMaterialMismatch;
        }
    }
}

fn borderField(v: ops.VisualStyle, name: []const u8, buf: []u8) ![]const u8 {
    const eq = std.mem.eql;
    const print = std.fmt.bufPrint;
    if (std.mem.cutPrefix(u8, name, "outline")) |field| {
        if (eq(u8, field, "Style")) return @tagName(v.outline.style);
        if (eq(u8, field, "Width")) return print(buf, "{d}", .{v.outline.width});
        if (eq(u8, field, "Offset")) return print(buf, "{d}", .{v.outline.offset});
        if (eq(u8, field, "Color")) return print(buf, "#{x:0>8}", .{std.mem.readInt(u32, &v.outline.rgba, .big)});
        return error.InvalidStyleCheck;
    }
    const key = name[6..];
    const s = &v.sides;
    if (eq(u8, key, "Style")) return if (s.suppressed() or s.pattern == .unset) "solid" else @tagName(s.pattern);
    if (eq(u8, key, "Curve")) return if (s.curve == .continuous) "continuous" else "circular";
    if (eq(u8, key, "Radius")) return print(buf, "{d}", .{v.corner_radius});
    inline for (.{ "TopLeft", "TopRight", "BottomLeft", "BottomRight" }, 0..) |corner, i| {
        if (eq(u8, key, corner ++ "Radius")) return print(buf, "{d}", .{s.radius(i, v.corner_radius)});
    }
    var widths: [4]f32 = undefined;
    var colors: [4]u32 = undefined;
    inline for (.{ "Top", "Right", "Bottom", "Left" }, 0..) |side, i| {
        widths[i] = if (s.width_mask & (1 << i) != 0) s.widths[i] else v.border_width;
        colors[i] = if (s.color_mask & (1 << i) != 0) std.mem.readInt(u32, &s.colors[i], .big) else (v.border_color orelse ops.Color.transparent).rgba();
        if (eq(u8, key, side ++ "Width")) return print(buf, "{d}", .{widths[i]});
        if (eq(u8, key, side ++ "Color")) return print(buf, "#{x:0>8}", .{colors[i]});
    }
    if (eq(u8, key, "Width")) {
        for (widths[1..]) |w| if (w != widths[0]) return "";
        return print(buf, "{d}", .{widths[0]});
    }
    if (eq(u8, key, "Color")) {
        for (colors[1..]) |c| if (c != colors[0]) return "";
        return print(buf, "#{x:0>8}", .{colors[0]});
    }
    return error.InvalidStyleCheck;
}

fn checkEffect(spec: ops.Backdrop, name: []const u8, value: []const u8) !void {
    var buf: [64]u8 = undefined;
    const actual: []const u8 = if (std.mem.eql(u8, name, "glassTintColor"))
        (if (spec.has_tint == 0) "none" else try std.fmt.bufPrint(&buf, "#{x}", .{&spec.tint}))
    else if (std.mem.eql(u8, name, "glassEffect"))
        try std.fmt.bufPrint(&buf, "{s}{s}", .{ ([_][]const u8{ "none", "regular", "clear" })[spec.glass], if (spec.interactive != 0) " interactive" else "" })
    else if (std.mem.eql(u8, name, "mixBlendMode"))
        @tagName(spec.blend)
    else
        return error.InvalidStyleCheck;
    if (!std.mem.eql(u8, actual, value)) {
        std.debug.print("[test] expected {s} {s}, got {s}\n", .{ name, value, actual });
        return error.StyleMismatch;
    }
}

fn componentStep(eng: *core.engine.Engine, step: Step, label: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(eng.alloc);
    defer arena.deinit();
    const alloc = arena.allocator();
    const selector, const rest = std.mem.cut(u8, label, " ") orelse return error.InvalidSelector;
    const id = try find(&eng.core, selector, false, true) orelse {
        if (step == .expect_native_props and std.mem.eql(u8, rest, "null")) return;
        return error.TestTargetMissing;
    };
    const c = eng.test_components.?.get(id) orelse return error.NotNativeComponent;
    const Json = std.json.Value;
    if (step == .native_event) {
        if (!c.listens) return error.NoNativeListener;
        const name, const data = std.mem.cut(u8, rest, " ") orelse return error.InvalidNativeEvent;
        if (name.len == 0) return error.InvalidNativeEvent;
        const payload = try std.json.parseFromSliceLeaky(Json, alloc, data, .{});
        const encoded = try std.json.Stringify.valueAlloc(alloc, .{ name, payload }, .{});
        const json = try alloc.dupeSentinel(u8, encoded, 0);
        _ = try eng.stepEvent(.{ .component_event = .{ .id = id, .json = json } });
        return;
    }

    const Expected = struct { name: []const u8, props: Json };
    const expected = try std.json.parseFromSliceLeaky(?Expected, alloc, rest, .{});
    var props = try std.json.parseFromSliceLeaky(Json, alloc, c.props, .{});
    if (props == .array) {
        // Animated packets carry [static props, slot names]. Inspect the
        // last samples without advancing stateful expressions like diffClamp.
        const slots = props.array.items[1].array.items;
        props = props.array.items[0];
        const binding = eng.test_timeline.uniforms.get(id) orelse return error.MissingAnimationBinding;
        if (binding.dirty or slots.len != binding.samples.len) return error.MissingAnimationBinding;
        for (slots, binding.samples) |slot, n| try props.object.put(alloc, slot.string, .{ .float = n });
    }
    if (expected) |want| {
        if (std.mem.eql(u8, want.name, c.name) and @import("test_host.zig").equal(want.props, props)) return;
    }
    std.debug.print("[test] expected {s}, got {s} {f}\n", .{ label, c.name, std.json.fmt(props, .{}) });
    return error.NativePropsMismatch;
}

// Model editing on the engine thread. Never ask AppKit for a first responder.
fn inputStep(eng: *core.engine.Engine, step: Step, label: []const u8) !void {
    const text_arg = step == .fill_id or step == .expect_input;
    const sep = if (text_arg) selectorEnd(label) catch label.len else label.len;
    const selector = label[0..sep];
    const value = if (sep == label.len) "" else label[sep + 1 ..];
    return editInput(eng, step, try inputTarget(&eng.core, selector), selector, value);
}

// Composite editor test IDs identify the outer frame. Input actions and
// TextKit commands go to its native editing child.
fn editorSurface(tree: *const core.Core, id: ops.NodeId) ops.NodeId {
    const node = tree.getNode(id) orelse return id;
    if (node.tag == .view and node.children.items.len != 0) {
        const child = node.children.items[0];
        if (tree.getNode(child).?.tag == .editor) return child;
    }
    return id;
}

fn inputTarget(tree: *const core.Core, selector: []const u8) !ops.NodeId {
    if (std.mem.startsWith(u8, selector, "below:") or std.mem.startsWith(u8, selector, "parent:")) return visualTarget(tree, selector);
    const quoted = std.mem.startsWith(u8, selector, "label:\"") and selector.len > 7 and selector[selector.len - 1] == '"';
    const key = if (quoted) try std.mem.concat(tree.alloc, u8, &.{ "label:", selector[7 .. selector.len - 1] }) else selector;
    defer if (quoted) tree.alloc.free(key);
    return editorSurface(tree, try findTarget(tree, key, false, .input) orelse return error.TestTargetMissing);
}

fn inputPayload(eng: *core.engine.Engine, id: ops.NodeId, action: ops.InputAction, payload: anytype) !void {
    const json = try std.json.Stringify.valueAlloc(eng.alloc, payload, .{});
    defer eng.alloc.free(json);
    _ = try eng.stepEvent(.{ .input_change = .{ .id = id, .action = action, .text = json } });
}

fn editInput(eng: *core.engine.Engine, step: Step, id: ops.NodeId, selector: []const u8, value: []const u8) !void {
    const node = eng.core.getNode(id) orelse return error.TestTargetMissing;
    if (node.tag != .input and !((step == .focus_id or step == .blur_id) and (node.tag == .editor or node.choice.focusable() or node.choice.isMember() or node.access.canFocus(node.event_mask.press) or node.slider_state != null))) return error.ExpectedInput;
    if (step == .expect_input) {
        if (!std.mem.eql(u8, value, node.input_value)) {
            std.debug.print("[test] input '{s}' expected '{s}', got '{s}'\n", .{ selector, value, node.input_value });
            return error.InputMismatch;
        }
        return;
    }
    var ancestor = node;
    while (true) {
        if (ancestor.interaction.disabled) return error.TestTargetMissing;
        ancestor = eng.core.getNode(ancestor.parent orelse break) orelse break;
    }
    if (step == .fill_id) {
        if (node.event_mask.input.read_only) return error.ReadOnlyInput;
        var text = value;
        if (node.input_max_length != 0) {
            var left = node.input_max_length;
            var it = (try std.unicode.Utf8View.init(value)).iterator();
            var end: usize = 0;
            while (it.nextCodepointSlice()) |cp| {
                const units: u32 = if (cp.len == 4) 2 else 1;
                if (units > left) break;
                left -= units;
                end += cp.len;
            }
            text = value[0..end];
        }
        try eng.core.pushOp(.{ .set_input_value = .{ .id = id, .value = text } });
        _ = try eng.stepEvent(.{ .input_change = .{ .id = id, .text = text } });
    } else if (step == .submit_id) {
        const blur = !node.event_mask.keep_focus and node.interaction.focused;
        _ = try eng.stepEvent(.{ .input_change = .{ .id = id, .text = node.input_value, .action = .submit } });
        if (blur) _ = try eng.stepEvent(.{ .focus = .{ .id = id, .focused = false } });
    } else {
        if (step == .focus_id) {
            var live_nodes = eng.core.slots.iterator();
            while (live_nodes.next()) |prev| {
                if (prev.interaction.focused and prev.id != id and eng.core.windowRoot(prev) == eng.core.windowRoot(node)) {
                    _ = try eng.stepEvent(.{ .focus = .{ .id = prev.id, .focused = false } });
                    break;
                }
            }
        }
        _ = try eng.stepEvent(.{ .focus = .{ .id = id, .focused = step == .focus_id } });
    }
}

fn scrollTarget(tree: *const core.Core, selector: []const u8, allow_child: bool) !ops.NodeId {
    const ancestor = std.mem.startsWith(u8, selector, "ancestor:");
    const text = std.mem.startsWith(u8, selector, "text:\"") and std.mem.endsWith(u8, selector, "\"") and selector.len > 7;
    const key = if (text) selector[6 .. selector.len - 1] else if (ancestor) selector[9..] else selector;
    const origin = try find(tree, key, false, !text) orelse return error.TestTargetMissing;
    var node = tree.getNode(origin).?;
    while (node.tag != .list and node.tag != .scroll) {
        if (!allow_child and !ancestor and !text) return error.NotScrollable;
        node = tree.getNode(node.parent orelse return error.NotScrollable) orelse return error.NotScrollable;
    }
    return node.id;
}

fn bezierText(p: [4]f32, buf: []u8) ![]const u8 {
    return std.fmt.bufPrint(buf, "cubic-bezier({d}, {d}, {d}, {d})", .{ p[0], p[1], p[2], p[3] });
}

fn transitionField(s: core.transition.Spec, key: []const u8, buf: []u8) ![]const u8 {
    const field = std.meta.stringToEnum(enum { Property, Duration, Delay, TimingFunction }, key) orelse return error.InvalidStyleCheck;
    if (s.specified == 0) return "";
    return switch (field) {
        .Property => blk: {
            if (s.mask == 255) break :blk "all";
            if (s.mask == 0) break :blk "none";
            var w: std.Io.Writer = .fixed(buf);
            for (core.transition.names, 0..) |name, i| {
                if (s.mask & (@as(u8, 1) << @intCast(i)) == 0) continue;
                if (w.end > 0) try w.writeAll(", ");
                try w.writeAll(name);
            }
            break :blk w.buffered();
        },
        .Duration => try std.fmt.bufPrint(buf, "{d}", .{s.duration}),
        .Delay => try std.fmt.bufPrint(buf, "{d}", .{s.delay}),
        .TimingFunction => if (s.mode == .spring) try std.fmt.bufPrint(buf, "spring({d}, {d}, {d})", .{ s.params[0], s.params[1], s.params[2] }) else try bezierText(s.params, buf),
    };
}

fn keyframeField(s: core.keyframes.Spec, key: []const u8, buf: []u8) ![]const u8 {
    const field = std.meta.stringToEnum(enum { Name, Duration, Delay, TimingFunction, IterationCount, FrameRate }, key) orelse return error.InvalidStyleCheck;
    if (s.name == .none) return "";
    return switch (field) {
        .Name => @tagName(s.name),
        .Duration => try std.fmt.bufPrint(buf, "{d}", .{s.duration}),
        .Delay => try std.fmt.bufPrint(buf, "{d}", .{s.delay}),
        .TimingFunction => try bezierText(s.easing, buf),
        .IterationCount => if (s.iterations == core.keyframes.infinite) "infinite" else try std.fmt.bufPrint(buf, "{d}", .{s.iterations}),
        .FrameRate => if (s.rate > 0) try std.fmt.bufPrint(buf, "{d}", .{s.rate}) else "",
    };
}

fn selectorEnd(value: []const u8) !usize {
    var quoted = false;
    for (value, 0..) |c, i| {
        if (c == '"') quoted = !quoted;
        if (c == ' ' and !quoted) return i;
    }
    return error.InvalidSelector;
}

fn spanText(selector: []const u8) !?[]const u8 {
    const s = std.mem.cutPrefix(u8, selector, "span:\"") orelse return null;
    const needle = std.mem.cutSuffix(u8, s, "\"") orelse return error.InvalidSelector;
    if (needle.len == 0) return error.InvalidSelector;
    return needle;
}

// Rich paragraphs are one native node. Resolve the whole requested range,
// including nested formatting, in the same UTF-16 units as TextKit.
fn spanRuns(text: anytype, needle: []const u8) ![]const ops.TextRun {
    const i = std.mem.indexOf(u8, text.text_content, needle) orelse return error.TestTargetMissing;
    const start = try std.unicode.calcUtf16LeLen(text.text_content[0..i]);
    const end = start + try std.unicode.calcUtf16LeLen(needle);
    var first: usize = 0;
    for (text.text_runs, 0..) |run, j| {
        if (run.end <= start) first = j + 1;
        if (run.end >= end) return text.text_runs[first .. j + 1];
    }
    return error.TestTargetMissing;
}

extern fn nsh_font_name([*]const u8, usize) u32;

fn familyMatches(key: u32, mono: bool, expected: []const u8) bool {
    if (key != 0) return key == nsh_font_name(expected.ptr, expected.len);
    return std.mem.eql(u8, if (mono) "Menlo" else "", expected);
}

fn checkDecoration(name: []const u8, value: []const u8, d: ops.Decoration) !bool {
    if (!std.mem.startsWith(u8, name, "text")) return false;
    const field = std.meta.stringToEnum(enum { textDecorationLine, textDecorationStyle, textDecorationColor, textDecorationThickness, textUnderlineOffset }, name) orelse return false;
    var buf: [48]u8 = undefined;
    const actual: []const u8 = switch (field) {
        .textDecorationLine => switch (d.lines) {
            .inherit, .none => "none",
            .strike => "line-through",
            .underline => "underline",
            .both => "underline line-through",
        },
        .textDecorationStyle => if (d.pattern == .inherit) "solid" else @tagName(d.pattern),
        .textDecorationColor => if (d.fields & ops.Decoration.ink != 0) try std.fmt.bufPrint(&buf, "#{x}", .{&d.rgba}) else "",
        .textDecorationThickness => if (d.thickness == 0) "auto" else try std.fmt.bufPrint(&buf, "{d}", .{d.thickness}),
        .textUnderlineOffset => if (d.fields & ops.Decoration.distance == 0) "auto" else try std.fmt.bufPrint(&buf, "{d}", .{d.offset}),
    };
    if (!std.mem.eql(u8, value, actual)) return error.StyleMismatch;
    return true;
}

fn checkFeatures(name: []const u8, value: []const u8, features: u16, variant: u8) !bool {
    const variants = std.mem.eql(u8, name, "fontVariant");
    if (!variants and !std.mem.eql(u8, name, "fontFeatureSettings")) return false;
    var buf: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    if (variants) try core.font_features.printVariant(variant, &writer) else try core.font_features.printSettings(features, &writer);
    if (!std.mem.eql(u8, value, writer.buffered())) return error.StyleMismatch;
    return true;
}

fn checkRun(multiplier: f32, text: anytype, run: ops.TextRun, name: []const u8, value: []const u8) !void {
    const eq = std.mem.eql;
    const f = run.flags;
    if (try checkFeatures(name, value, run.features, run.variant)) return;
    if (eq(u8, name, "textTransform")) {
        if (!eq(u8, value, if (run.text_transform.active()) @tagName(run.text_transform) else "none")) return error.StyleMismatch;
        return;
    }
    var d = run.decoration;
    d.lines = if (f & 16 != 0) (if (f & 4 != 0) .both else .underline) else if (f & 4 != 0) .strike else .none;
    if (try checkDecoration(name, value, d)) return;
    if (eq(u8, name, "fontFamily")) {
        const key = if (run.family != 0 or f & 256 != 0) run.family else text.style.paragraph.family;
        if (!familyMatches(key, f & 8 != 0, value)) return error.StyleMismatch;
        return;
    }
    if (eq(u8, name, "color") or eq(u8, name, "backgroundColor")) {
        const bg = name[0] == 'b';
        if (value.len != 9 or value[0] != '#') return error.InvalidStyleCheck;
        const hex = try std.fmt.parseInt(u32, value[1..], 16);
        const expected = ops.Color.fromHex(@intCast(hex >> 8), @as(f32, @floatFromInt(hex & 255)) / 255);
        const vals = if (bg) run.background else run.color;
        const actual: ops.Color = if (f & @as(u32, if (bg) 128 else 64) != 0)
            .{ .r = vals[0], .g = vals[1], .b = vals[2], .a = vals[3] }
        else if (bg) ops.Color.transparent else text.last_text_color;
        if (!actual.eql(expected)) return error.StyleMismatch;
        return;
    }
    if (eq(u8, name, "fontSize") or eq(u8, name, "letterSpacing") or eq(u8, name, "lineHeight")) {
        const actual = if (eq(u8, name, "letterSpacing")) run.tracking else if (eq(u8, name, "lineHeight")) run.line_height * multiplier else (if (run.size > 0) run.size else text.style.font_size) * multiplier;
        const expected = try std.fmt.parseFloat(f32, value);
        if (!std.math.isFinite(expected) or @abs(expected - actual) > 0.001) return error.StyleMismatch;
        return;
    }
    const result: []const u8 = if (eq(u8, name, "fontWeight"))
        (if (f & 512 != 0 or (f & 257 == 0 and text.style.paragraph.semibold)) "600" else if (f & 1 != 0 or (f & 256 == 0 and text.style.font_bold)) "700" else "400")
    else if (eq(u8, name, "fontStyle")) (if (f & 2 != 0) "italic" else "normal") else return error.InvalidStyleCheck;
    if (!eq(u8, result, value)) return error.StyleMismatch;
}

fn nestedEditor(native: ?*macos.MacosBackend, tree: *const core.Core, selector: []const u8, prefix: []const u8) !?ops.NodeId {
    const inner = std.mem.cutPrefix(u8, selector, prefix) orelse return null;
    if (native == null or !std.mem.startsWith(u8, inner, "span:")) return null;
    const id = try visualTargetOn(native, tree, inner);
    return if (tree.getNode(id).?.tag == .editor) id else null;
}

fn visualTarget(tree: *const core.Core, label: []const u8) !ops.NodeId {
    return visualTargetOn(null, tree, label);
}

fn visualTargetOn(native: ?*macos.MacosBackend, tree: *const core.Core, label: []const u8) !ops.NodeId {
    var selector = label;
    var parents: usize = 0;
    while (std.mem.cutPrefix(u8, selector, "parent:")) |rest| {
        selector = rest;
        parents += 1;
    }
    if (std.mem.cutPrefix(u8, selector, "below:")) |child| {
        const ref = try visualTargetOn(native, tree, child);
        const parent = tree.getNode(ref).?.parent orelse return error.TestTargetMissing;
        const siblings = tree.getNode(parent).?.children.items;
        var index = std.mem.indexOfScalar(ops.NodeId, siblings, ref) orelse return error.TestTargetMissing;
        // Conditional insertion anchors are absent from the public tree.
        while (index != 0) : (index -= 1) {
            const sibling = tree.getNode(siblings[index - 1]) orelse return error.TestTargetMissing;
            if (sibling.tag != .region or sibling.children.items.len != 0) break;
        }
        if (index == 0) return error.TestTargetMissing;
        var target = siblings[index - 1];
        if (index >= 2 and tree.getNode(target).?.slider_part == .start) {
            const owner = tree.sliderOwner(target) orelse return error.ExpectedSlider;
            if (tree.getNode(owner).?.slider_state.?.shown.flags & core.slider.range == 0) target = siblings[index - 2];
        }
        while (parents > 0) : (parents -= 1) target = tree.getNode(target).?.parent orelse return error.TestTargetMissing;
        return target;
    }
    const scroll = std.mem.cutPrefix(u8, selector, "scroll:");
    if (scroll) |child| selector = child;
    const by_label = std.mem.startsWith(u8, selector, "label:\"") and std.mem.endsWith(u8, selector, "\"");
    const label_key = if (by_label) try std.mem.concat(tree.alloc, u8, &.{ "label:", selector[7 .. selector.len - 1] }) else selector;
    defer if (by_label) tree.alloc.free(label_key);
    const exact = std.mem.cutPrefix(u8, selector, "text:\"");
    const name = if (exact) |s| std.mem.cutSuffix(u8, s, "\"") orelse return error.TestTargetMissing else label_key;
    const span = try spanText(selector);
    var id = (if (span) |needle| try findTargetOn(native, tree, needle, false, .span) else try findTargetOn(native, tree, name, false, if (exact == null) .id else .text)) orelse blk: {
        if (span != null) return error.TestTargetMissing;
        // Covered navigation pages stay mounted with their native options.
        // Never use this fallback for a press or a text visibility assertion.
        if (exact == null and tree.test_ids != null) {
            var it = tree.test_ids.?.iterator();
            var matched: ?ops.NodeId = null;
            while (it.next()) |entry| {
                if (!std.mem.eql(u8, entry.value_ptr.*, name)) continue;
                if (matched != null) return error.AmbiguousFrame;
                matched = entry.key_ptr.*;
            }
            if (matched) |found| break :blk found;
        }
        return error.TestTargetMissing;
    };
    if (scroll != null) {
        while (tree.getNode(id).?.tag != .scroll and tree.getNode(id).?.tag != .list)
            id = tree.getNode(id).?.parent orelse return error.NotScrollable;
    }
    while (parents > 0) : (parents -= 1) id = tree.getNode(id).?.parent orelse return error.TestTargetMissing;
    return id;
}

fn find(tree: *const core.Core, label: []const u8, press: bool, by_id: bool) !?ops.NodeId {
    return findTarget(tree, label, press, if (by_id) .id else .text);
}

// Screen::shows trims Unicode White_Space only at the two edges.
// Local --expect-text and text selectors retain exact comparisons.
fn trimShown(raw: []const u8) []const u8 {
    var s = std.mem.trim(u8, raw, &std.ascii.whitespace);
    while (s.len > 0 and (s[0] >= 128 or s[s.len - 1] >= 128)) {
        const prev = s.len;
        for ([_][]const u8{ "\u{85}", "\u{a0}", "\u{1680}", "\u{2000}", "\u{2001}", "\u{2002}", "\u{2003}", "\u{2004}", "\u{2005}", "\u{2006}", "\u{2007}", "\u{2008}", "\u{2009}", "\u{200a}", "\u{2028}", "\u{2029}", "\u{202f}", "\u{205f}", "\u{3000}" }) |space| {
            if (std.mem.cutPrefix(u8, s, space)) |rest| s = rest;
            if (std.mem.cutSuffix(u8, s, space)) |rest| s = rest;
        }
        if (s.len == prev) break;
        s = std.mem.trim(u8, s, &std.ascii.whitespace);
    }
    return s;
}

const Query = enum { text, shown, visible_text, contains, span, id, input, first_id, tap_text };

fn findTarget(tree: *const core.Core, label: []const u8, press: bool, kind: Query) !?ops.NodeId {
    return findTargetOn(null, tree, label, press, kind);
}

fn findTargetOn(native: ?*macos.MacosBackend, tree: *const core.Core, label: []const u8, press: bool, kind: Query) !?ops.NodeId {
    if (kind == .contains and label.len == 0) return error.EmptyTextPattern;
    const input = kind == .input;
    const by_id = kind == .id or input or kind == .first_id;
    const image_label = by_id and std.mem.startsWith(u8, label, "image:label:");
    const by_label = by_id and std.mem.startsWith(u8, label, "label:");
    const hidden = by_id and std.mem.startsWith(u8, label, "hidden:") and !press;
    var match: ?ops.NodeId = null;
    var live_nodes = tree.slots.iterator();
    outer: while (live_nodes.next()) |candidate| {
        if (image_label) {
            // A dialog title and its image can have the same accessible name.
            if (candidate.tag != .image or label.len == 12 or !std.mem.eql(u8, label[12..], candidate.label)) continue;
        } else if (by_label) {
            // An input may share the accessible name of its listbox.
            if (input and candidate.tag != .input and candidate.tag != .editor and !candidate.choice.focusable() and !candidate.choice.isMember() and !candidate.access.canFocus(candidate.event_mask.press) and candidate.slider_state == null) continue;
            if (label.len == 6 or !std.mem.eql(u8, label[6..], candidate.label)) continue;
        } else if (by_id) {
            const ids = if (tree.test_ids) |*ids| ids else continue;
            if (!std.mem.eql(u8, if (hidden) label[7..] else label, ids.get(candidate.id) orelse continue)) continue;
        } else if (kind == .visible_text and candidate.tag == .input) {
            const shown = if (candidate.input_value.len > 0) candidate.input_value else candidate.input_placeholder;
            if (!std.mem.eql(u8, label, shown)) continue;
        } else if (candidate.tag == .editor and native != null and !press) {
            if (!native.?.editorText(candidate.id, label, kind == .shown, kind == .span)) continue;
        } else {
            if (candidate.tag != .text) continue;
            if (kind == .contains or kind == .span) {
                if (kind == .span and candidate.text_runs.len == 0) continue;
                if (std.mem.indexOf(u8, candidate.text_content, label) == null) continue;
            } else if (kind == .shown) {
                if (!std.mem.eql(u8, label, trimShown(candidate.text_content))) continue;
            } else if (!std.mem.eql(u8, label, candidate.text_content)) continue;
        }
        var node = tree.getNode(candidate.id).?;
        var target: ?ops.NodeId = if (press) null else candidate.id;
        while (true) {
            if (node.id == candidate.id and hidden) {
                if (node.style.display != .none) continue :outer;
            } else if (node.style.display == .none) continue :outer;
            if ((press or !by_id) and node.style.visibility == .hidden) continue :outer;
            // A clipped, closing subtree can stay mounted for its exit
            // motion. Text queries observe the committed visible region.
            // Frame and listener checks still address its mounted ids.
            if (!by_id and node.style.overflow == .hidden and !node.tag.isOverlay()) {
                if (node.last_frame) |f| if (f.w <= 0 or f.h <= 0) continue :outer;
            }
            if (press and node.interaction.disabled) {
                // A tap can hit a disabled control. Deliver to the engine
                // so its disabled guard decides, never a pressable parent.
                // The local --press contract still requires activation.
                target = if (kind == .tap_text and node.event_mask.press) node.id else null;
            } else if (target == null and node.event_mask.press) target = node.id;
            if (node.parent == null and tree.visibleRoot(node.id)) break;
            const parent = tree.getNode(node.parent orelse continue :outer) orelse continue :outer;
            if (parent.list_state) |list| {
                for (list.cells.items) |cell| {
                    if (cell.node_id == node.id and cell.hidden) continue :outer;
                }
            }
            node = parent;
        }
        if (target) |id| {
            if (!press and !by_id) return id;
            if (!press and kind == .first_id) {
                // As in stackBefore, equal ranks preserve insertion order.
                // Leave strict CLI selectors and ambiguous presses unchanged.
                if (match) |old| {
                    const prior = tree.getNode(old).?;
                    if (prior.parent != candidate.parent or candidate.parent == null) continue;
                    const z = candidate.style.z_index orelse 0;
                    const previous = prior.style.z_index orelse 0;
                    if (z > previous) continue;
                    if (z == previous) for (tree.getNode(candidate.parent.?).?.children.items) |sibling| {
                        if (sibling == old) continue :outer;
                        if (sibling == id) break;
                    };
                }
                match = id;
                continue;
            }
            if (!press and match != null) return error.AmbiguousFrame;
            if (match != null and match.? != id) {
                std.debug.print("[test] ambiguous press target '{s}'\n", .{label});
                return error.AmbiguousPress;
            }
            match = id;
        }
    }
    return match;
}

pub const Headless = struct {
    eng: *core.engine.Engine = undefined,
    desktop: @import("platform/apple/desktop.zig").Service = .{ .private = true },

    pub fn sink(self: *Headless) core.mount.MountSink {
        return .{ .ptr = self, .vtable = &.{ .desktop = true, .submit = submit } };
    }

    fn submit(ctx: *anyopaque, batch: core.mount.MountBatch) void {
        const self: *Headless = @ptrCast(@alignCast(ctx));
        // AppKit samples bindings during mount. Do the same for purely
        // headless native-component queries, even on frames without a query.
        if (self.eng.test_components) |*components| {
            const timeline = &self.eng.test_timeline;
            var inputs = timeline.uniforms.iterator();
            while (inputs.next()) |binding| {
                if (components.contains(binding.key_ptr.*)) _ = binding.value_ptr.refresh(timeline);
            }
        }
        self.desktop.apply(self.eng, &batch);
        var owned = batch;
        owned.runMainTasks();
        owned.deinit(self.eng.text_engine);
    }
};

pub fn discardSink(te: *macos.AppleTextEngine) core.mount.MountSink {
    return .{ .ptr = te, .vtable = &.{ .submit = discard } };
}

fn discard(ctx: *anyopaque, batch: core.mount.MountBatch) void {
    const te: *macos.AppleTextEngine = @ptrCast(@alignCast(ctx));
    var owned = batch;
    owned.deinit(te.engine());
}

pub fn attach(eng: *core.engine.Engine, runtime: *mini.js.quickjs.QuickJsRuntime) void {
    const Adapter = struct {
        fn js(ptr: ?*anyopaque) *mini.js.quickjs.QuickJsRuntime {
            return @ptrCast(@alignCast(ptr.?));
        }
        fn onPress(ptr: ?*anyopaque, event: ops.Press) void {
            js(ptr).dispatchPress(event);
        }
        fn onInput(ptr: ?*anyopaque, id: ops.NodeId, txt: []const u8) void {
            js(ptr).dispatchInputChange(id, txt);
        }
        fn onScroll(ptr: ?*anyopaque, id: ops.NodeId, oy: f32, vh: f32) void {
            js(ptr).dispatchScroll(id, oy, vh);
        }
        fn onBind(ptr: ?*anyopaque, binds: []const core.list.CellBind) void {
            js(ptr).bindListCells(binds);
        }
    };
    eng.attachScript(runtime, Adapter.onPress, Adapter.onInput);
    eng.script_scroll_fn = Adapter.onScroll;
    eng.script_bind_list_fn = Adapter.onBind;
}
