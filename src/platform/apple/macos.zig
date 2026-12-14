//! macOS AppKit + CoreText backend implementing `TextEngine` and `MountSink`.
//!
//! - `AppleTextEngine`: uses shared `text_coretext.m` (macOS & iOS compatible), called from Engine thread.
//! - `MacosBackend`: owns `NshMacSurface*` on the main thread, receives `MountBatch` on Engine thread,
//!   and hops ONCE per commit to the main queue via a revocable window delegate.

const std = @import("std");
const mini_nsh = @import("mini_nsh");
const core = mini_nsh.core;
const ops = core.ops;
const mount = core.mount;
const Engine = core.engine.Engine;

pub const AppleTextEngine = @import("apple_text.zig").AppleTextEngine;

const transition = core.transition;

const MediaStore = core.assets.Store;

export fn nsh_media_release(store: *MediaStore) void {
    store.release();
}
export fn nsh_media_asset(store: ?*MediaStore, url: [*:0]const u8, length: *usize) ?[*]const u8 {
    const asset = (store orelse return null).files.get(std.mem.span(url)) orelse return null;
    length.* = asset.bytes.len;
    return asset.bytes.ptr;
}

export fn nsh_transition_start(track: *transition.Track, spec: *const transition.Spec, current: *const transition.Paint, target: *const transition.Paint, now: f64) void {
    track.start(spec.*, current.*, target.*, now);
}
export fn nsh_transition_sample(track: *transition.Track, now: f64, out: *transition.Paint) void {
    out.* = track.sample(now);
}

export fn nsh_resize_frame(parts: u8, frame: *[4]f64, dx: f64, dy: f64, min_w: f64, min_h: f64, max_w: f64, max_h: f64) void {
    const window: ops.WindowParts = @bitCast(parts);
    window.resizeFrame(frame, dx, dy, .{ min_w, min_h }, .{ max_w, max_h });
}

export fn nsh_zoom_gesture(view: *core.zoom.View, w: f32, h: f32, cw: f32, ch: f32, factor: f32, x: f32, y: f32) void {
    view.gesture(.{ .w = w, .h = h, .cw = cw, .ch = ch }, factor, .{ .x = x, .y = y });
}

export fn nsh_magnify(view: *core.zoom.View, w: f32, h: f32, cw: f32, ch: f32, scale: f32, x: f32, y: f32, elapsed: f32) void {
    const box = core.zoom.Box{ .w = w, .h = h, .cw = cw, .ch = ch };
    const at = core.zoom.Point{ .x = x, .y = y };
    if (elapsed < 0) view.magnify(box, scale, at, true) else view.recover(box, scale, at, elapsed);
}

// A trace uses fixed stack storage per batch. The normal mount path skips
// both the per-item clock and the report. Match it to commit/mount by ID.
const MountWork = struct {
    const Kind = std.meta.Tag(mount.MountItem);
    const Bucket = struct { count: usize = 0, ns: u64 = 0 };
    buckets: [@typeInfo(Kind).@"enum".field_names.len]Bucket = @splat(.{}),
    setup: u64,
    last: u64,
    peak: u64 = 0,
    slowest: Kind = .create,
    node: ops.NodeId = 0,

    fn begin(start: u64) MountWork {
        const now = core.trace.now();
        return .{ .setup = now -| start, .last = now };
    }

    fn record(self: *MountWork, item: *const mount.MountItem) void {
        const now = core.trace.now();
        const elapsed = now -| self.last;
        self.last = now;
        const kind: Kind = item.*;
        const bucket = &self.buckets[@backingInt(kind)];
        bucket.ns += elapsed;
        bucket.count += 1;
        if (elapsed > self.peak) {
            self.peak = elapsed;
            self.slowest = kind;
            self.node = switch (item.*) {
                .insert => |v| v.child,
                .haptic => ops.ROOT_ID,
                inline else => |v| v.id,
            };
        }
    }

    fn report(self: *const MountWork, id: u64, desktop: u64, end: u64) void {
        var buf: [1536]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buf);
        writer.print("[trace] mount_work={d} setup_us={d} finish_us={d} desktop_us={d}", .{
            id, self.setup / 1000, (desktop -| self.last) / 1000, (end -| desktop) / 1000,
        }) catch return;
        for (self.buckets, 0..) |bucket, i| {
            if (bucket.count == 0) continue;
            const tag: Kind = @fromBackingInt(@intCast(i));
            writer.print(" {s}_us={d} {s}_count={d}", .{ @tagName(tag), bucket.ns / 1000, @tagName(tag), bucket.count }) catch return;
        }
        if (self.peak != 0) writer.print(" slowest={s} node={d} peak_us={d}", .{
            @tagName(self.slowest), self.node, self.peak / 1000,
        }) catch return;
        std.debug.print("{s}\n", .{writer.buffered()});
    }
};

const macos_c = struct {
    extern fn macos_prepare_multiline(surface: *NshMacSurface) void;
    extern fn macos_discard_multiline(surface: *NshMacSurface) bool;
    extern fn macos_view_set_zoom(surface: *NshMacSurface, id: u32, w: f32, h: f32, view: *const core.zoom.View) void;
    extern fn macos_test_wheel(surface: *NshMacSurface, id: u32, input: u8, x: f32, y: f32, mods: u8) bool;
    extern fn macos_test_zoom(surface: *NshMacSurface, id: u32, phase: u8, factor: f32, x: f32, y: f32, view: *core.zoom.View) bool;
    extern fn macos_test_preferences(surface: *NshMacSurface, flags: u8) bool;
    extern fn macos_finish_transitions(surface: *NshMacSurface) void;
    extern fn macos_test_advance_visual(surface: *NshMacSurface, delta_ns: u64) bool;
    const NshMacSurface = opaque {};
    const NshMacKeyCb = *const fn (?*anyopaque, u32, u8, u8, u8, u8, u8, u8) callconv(.c) u64;
    extern fn macos_set_key_handler(surface: *NshMacSurface, handler: ?NshMacKeyCb) void;
    extern fn macos_capture_keys(surface: *NshMacSurface, id: u32, mode: u8, strokes: [*]const u16, count: usize) void;
    extern fn macos_key_listeners(surface: *NshMacSurface, id: u32, mask: u8) void;
    extern fn macos_test_key(surface: *NshMacSurface, root: u32, key: u8, mods: u8, editing: u8, control: u8, covered: u8, repeat: u8, focused: u32, out: *[2]core.ops.KeyTransition, typed: *u32) u64;
    const NshMacPressCb = *const fn (?*anyopaque, *const ops.Press) callconv(.c) void;
    const NshMacHoverCb = *const fn (?*anyopaque, u32, u8) callconv(.c) void;
    const NshMacFocusCb = *const fn (?*anyopaque, u32, u8) callconv(.c) void;
    const NshMacInputCb = *const fn (?*anyopaque, u32, ?[*]const u8, usize, u8) callconv(.c) void;
    const NshMacScrollCb = *const fn (?*anyopaque, u32, f32, f32, f32, f32) callconv(.c) void;
    const NshMacResizeCb = *const fn (?*anyopaque, f32, f32) callconv(.c) void;
    const NshMacMainFn = *const fn (?*anyopaque) callconv(.c) void;

    extern fn macos_surface_create(
        title: [*:0]const u8,
        width: f32,
        height: f32,
        offscreen: u8,
        container: ?*anyopaque,
        child_close: ?NshMacMainFn,
        userdata: ?*anyopaque,
        on_press: NshMacPressCb,
        on_hover: NshMacHoverCb,
        on_focus: NshMacFocusCb,
        on_input: NshMacInputCb,
        on_scroll: NshMacScrollCb,
        on_resize: NshMacResizeCb,
    ) ?*NshMacSurface;
    extern fn macos_observe_displays(surface: *NshMacSurface, handler: *const fn (?*anyopaque, [*]const u8, usize, u8) callconv(.c) void) void;
    extern fn macos_observe_preferences(surface: *NshMacSurface, handler: *const fn (?*anyopaque, u8, ?[*]const u8, usize) callconv(.c) void) void;
    extern fn macos_observe_accessibility(surface: *NshMacSurface, handler: *const fn (?*anyopaque, u8) callconv(.c) void) u8;
    extern fn macos_surface_disconnect(surface: *NshMacSurface) void;
    extern fn macos_surface_destroy(surface: *NshMacSurface) void;
    extern fn macos_view_create(surface: *NshMacSurface, node_id: u32, tag: u8) void;
    extern fn macos_view_insert(surface: *NshMacSurface, parent_id: u32, child_id: u32, before_id: u32, has_before: u8, portal_root: u32) void;
    extern fn macos_view_remove(surface: *NshMacSurface, node_id: u32) void;
    extern fn macos_render_canvas(bytes: [*]const u8, len: usize, width: u32, height: u32, scale: f32, size: *usize) ?[*]u8;
    extern fn macos_test_drawing(surface: *NshMacSurface, id: u32, size: *usize) ?[*]const u8;
    extern fn macos_canvas(surface: *NshMacSurface, id: u32, replace: bool, data: [*]const u8, size: usize, samples: [*]const f32, len: usize) void;
    extern fn macos_pump_components(surface: *NshMacSurface) void;
    extern fn macos_video_mount(surface: *NshMacSurface, generation: u64, node_id: u32, listen: bool, store: ?*MediaStore, network: ?*const anyopaque) void;
    extern fn macos_video_fit(surface: *NshMacSurface, node_id: u32, fit: u8) void;
    extern fn macos_web_mount(surface: *NshMacSurface, generation: u64, node_id: u32, listen: bool, rules: [*]const u8, len: usize) void;
    extern fn macos_media_property(surface: *NshMacSurface, node_id: u32, bytes: [*]const u8, len: usize) c_int;
    extern fn macos_web_test(surface: *NshMacSurface, node_id: u32, grant: u8) bool;
    extern fn macos_component_set(surface: *NshMacSurface, generation: u64, node_id: u32, kind: u8, token: u32, data: [*]const u8, len: usize) void;
    extern fn macos_capture_exit(surface: *NshMacSurface, id: u32) void;
    extern fn macos_clear_exits(surface: *NshMacSurface) void;
    extern fn macos_appearance(surface: *NshMacSurface, id: u32, leaving: bool, scale: bool, amount: f64, done: bool) void;
    extern fn macos_transform(surface: *NshMacSurface, id: u32, spec: *const core.transform.Spec) void;
    extern fn macos_animation_apply(surface: *NshMacSurface, id: u32, samples: [*]const core.animation.Sample, len: usize, extra: ?*const core.keyframes.Extra) void;
    extern fn macos_animation_read(surface: *NshMacSurface, id: u32, field: u8) f64;
    extern fn macos_perf_configure(surface: *NshMacSurface, enabled: bool, mode: u8) void;
    extern fn macos_perf_request_tick(surface: *NshMacSurface) void;
    extern fn macos_perf_test(surface: *NshMacSurface, command: u8) bool;
    extern fn macos_test_frame_rate(surface: *NshMacSurface, rate: f32) bool;
    extern fn macos_start_animation(surface: *NshMacSurface, rate: f32) void;
    extern fn macos_gpu_reads(surface: *NshMacSurface) bool;
    extern fn macos_gpu_navigation(surface: *NshMacSurface, id: u32, data: [*]const u8, len: usize) void;
    extern fn macos_gpu_transition(surface: *NshMacSurface, id: u32, ms: f32) void;
    extern fn macos_gpu_changed(surface: *NshMacSurface, id: u32) void;
    extern fn macos_gpu_revisit(surface: *NshMacSurface) void;
    extern fn macos_gpu_clear(surface: *NshMacSurface) void;
    extern fn macos_view_delete(surface: *NshMacSurface, node_id: u32) void;
    extern fn macos_splitter(surface: *NshMacSurface, id: u32, vertical: bool, min: f64, max: f64, value: f64) void;
    extern fn macos_test_hover(surface: *NshMacSurface, id: u32, entered: u8) void;
    extern fn macos_test_splitter(surface: *NshMacSurface, id: u32, action: u8) f64;
    extern fn macos_set_slider(surface: *NshMacSurface, id: u32, spec: *const core.slider.Spec) void;
    extern fn macos_test_slide(surface: *NshMacSurface, id: u32, input: *const core.slider.Input, fractions: *[2]f64) u8;
    extern fn macos_view_set_frame(surface: *NshMacSurface, node_id: u32, x: f32, y: f32, w: f32, h: f32, transition_ms: u16) void;
    extern fn macos_view_set_gradients(surface: *NshMacSurface, id: u32, stops: [*]const core.gradient.Stop, count: usize, mask_count: usize) void;
    extern fn macos_view_set_shadows(surface: *NshMacSurface, id: u32, layers: [*]const core.shadow.Layer, count: usize) void;
    extern fn macos_view_set_visual(
        surface: *NshMacSurface,
        node_id: u32,
        has_bg: u8,
        bg_r: f32,
        bg_g: f32,
        bg_b: f32,
        bg_a: f32,
        has_border: u8,
        bc_r: f32,
        bc_g: f32,
        bc_b: f32,
        bc_a: f32,
        border_width: f32,
        corner_radius: f32,
        opacity: f32,
        pointer_events: u8,
        cursor: u8,
        hidden: bool,
        overflow: u8,
        user_select: u8,
        selectable: bool,
        selection_listener: bool,
        sides: *const ops.BorderSides,
        outline: *const ops.Outline,
        backdrop: *const ops.Backdrop,
        blur: f32,
        filters: ?[*]const core.filter.Filter,
        filter_count: usize,
        inset: *const core.clip.Inset,
        spec: *const transition.Spec,
        transition_ms: u16,
    ) void;
    extern fn macos_surface_scale(surface: *NshMacSurface) f32;
    extern fn macos_image_position(surface: *NshMacSurface, id: u32, fit: u8, spec: *const ops.ObjectPosition) void;
    extern fn macos_view_set_image(surface: *NshMacSurface, node_id: u32, src: ?[*]const u8, len: usize, fit: u8, bytes: ?[*]const u8, count: usize, hash: u64, tint: ?*const [4]f32, pixels: ?*[2]f64, fallback: [*]const u8, fallback_len: usize, preview: ?[*]const u8, preview_len: usize, preview_hash: u64, blur: f32, fade: f32) void;
    extern fn macos_view_set_text(
        surface: *NshMacSurface,
        node_id: u32,
        layout: ?*anyopaque,
        rich: bool,
        content: [*]const u8,
        len: usize,
        content_x: f32,
        content_y: f32,
        content_w: f32,
        content_h: f32,
        shadow: ?*const core.shadow.Layer,
        decoration: *const ops.Decoration,
    ) void;
    extern fn macos_test_file_drag(surface: *NshMacSurface, id: u32, json: [*]const u8, len: usize) bool;
    extern fn macos_test_mouse(surface: *NshMacSurface, root: u32, event: core.touch.Event, pending: bool) bool;
    extern fn macos_test_touch(surface: *NshMacSurface, root: u32, event: *core.touch.Event, outside: *u32) u8;
    extern fn macos_test_click(surface: *NshMacSurface, root: u32, x: f32, y: f32, outside: *u32, link: *u32, hint: *u32, press: *ops.Press, duration: u32, hold: *ops.Press) u32;
    extern fn macos_test_show_menu(surface: *NshMacSurface, id: u32) bool;
    extern fn macos_accessibility_data(surface: *NshMacSurface, id: u32, actions: bool, json: [*]const u8, len: usize) void;
    extern fn macos_test_accessibility_data(surface: *NshMacSurface, id: u32, actions: bool, buf: [*]u8, len: usize) usize;
    extern fn macos_test_accessibility_action(surface: *NshMacSurface, id: u32, json: [*]const u8, len: usize) bool;
    extern fn macos_test_accessibility(surface: *NshMacSurface, id: u32, json: [*]const u8, len: usize) bool;
    extern fn macos_test_window_parts(surface: *NshMacSurface, id: u32) i16;
    extern fn macos_test_drag(surface: *NshMacSurface, root: u32, x: f32, y: f32) i8;
    extern fn macos_test_hit(surface: *NshMacSurface, root: u32, x: f32, y: f32) u32;
    extern fn macos_test_covered(surface: *NshMacSurface, node: u32) u8;
    extern fn macos_test_modal_stop(surface: *NshMacSurface, root: u32, from: u32, reverse: u8, initial: u8) u32;
    extern fn macos_test_dialog(surface: *NshMacSurface, root: u32, json: [*]const u8, len: usize) u8;
    extern fn macos_view_set_description(surface: *NshMacSurface, id: u32, text: [*]const u8, len: usize) void;
    extern fn macos_test_select_text(surface: *NshMacSurface, id: u32, offset: u32, text: [*]const u8, len: usize) bool;
    extern fn macos_test_label(surface: *NshMacSurface, id: u32, label: [*]const u8, len: usize) u8;
    extern fn macos_hit_overflow(surface: *NshMacSurface, id: u32, x: f32, y: f32, w: f32, h: f32) void;
    extern fn macos_view_hit_slop(surface: *NshMacSurface, id: u32, sides: *[4]f32, set: bool) bool;
    extern fn macos_view_set_label(surface: *NshMacSurface, id: u32, label: [*]const u8, len: usize) void;
    extern fn macos_test_choice(surface: *NshMacSurface, id: u32, key: u8) u32;
    extern fn macos_view_set_events(
        surface: *NshMacSurface,
        node_id: u32,
        listen_press: u8,
        listen_touch: u8,
        listen_hint: u8,
        listen_context: u8,
        mouse: u8,
        file_drop: u8,
        input_flags: u16,
        listen_input: u8,
        submit: u8,
        keep_focus: u8,
        auto_focus: u8,
        listen_scroll: u8,
        scroll_phases: u8,
        config: *const core.scroll.Settings,
        track_hover: u8,
        track_active: u8,
        tap: bool,
        long_delay: f32,
        track_focus: u8,
        disabled: u8,
        choice: u8,
        window_parts: u8,
        access: *const ops.Accessibility,
        links: *const ops.ChoiceLinks,
    ) void;
    extern fn macos_editor_flush(surface: *NshMacSurface) void;
    extern fn macos_editor_update(surface: *NshMacSurface, id: u32, value: bool, src: [*]const u8, len: usize) void;
    extern fn macos_find_test_editor(surface: *NshMacSurface, text: ?[*]const u8, len: usize, overlay: bool, label: ?[*:0]const u8, showing: ?[*:0]const u8) u32;
    extern fn macos_editor_parts(surface: *NshMacSurface, id: u32, out: *[8]f32) bool;
    extern fn macos_editor_text(surface: *NshMacSurface, id: u32, src: [*]const u8, len: usize, trim: bool, span: bool) bool;
    extern fn macos_test_editor(surface: *NshMacSurface, id: u32, src: [*]const u8, len: usize, focused: bool) bool;
    extern fn macos_view_set_input_value(surface: *NshMacSurface, node_id: u32, text: ?[*]const u8, len: usize) void;
    extern fn macos_view_set_input_placeholder(surface: *NshMacSurface, node_id: u32, text: ?[*]const u8, len: usize) void;
    extern fn macos_test_trackpad(surface: *NshMacSurface, id: u32, rotate: bool, phase: u8, delta: f32, x: f32, y: f32) bool;
    extern fn macos_gestures(surface: *NshMacSurface, id: u32, config: *const core.gesture.Config) void;
    extern fn macos_test_gestures(surface: *NshMacSurface, id: u32, out: *core.gesture.Config) bool;
    extern fn macos_edit_colors(surface: *NshMacSurface, id: u32, colors: *const core.ops.EditColors) void;
    extern fn macos_test_paste_limit(surface: *NshMacSurface, id: u32) i64;
    extern fn macos_input_options(surface: *NshMacSurface, id: u32, flags: u8, start: u32, end: u32) void;
    extern fn macos_view_set_input_max_length(surface: *NshMacSurface, node_id: u32, max_length: u32) void;
    extern fn macos_view_set_input_style(surface: *NshMacSurface, node_id: u32, r: f32, g: f32, b: f32, a: f32, font_size: f32, bold: bool, semibold: bool, mono: bool, family: u32, top: f32, right: f32, bottom: f32, left: f32) void;
    extern fn macos_inline_copy(surface: *NshMacSurface, id: u32, text: [*]const u8, len: usize) void;
    extern fn macos_choice_value(surface: *NshMacSurface, id: u32, text: [*]const u8, len: usize) void;
    extern fn macos_haptic(surface: *NshMacSurface, pattern: u8) void;
    extern fn macos_ref_command(surface: *NshMacSurface, node_id: u32, action: u8) void;
    extern fn macos_request_focus(surface: *NshMacSurface, node_id: u32, focused: bool) void;
    extern fn macos_view_set_scroll_offset(surface: *NshMacSurface, node_id: u32, y: f32) void;
    extern fn macos_sticky(surface: *NshMacSurface, id: u32, range: ?*const core.list.Sticky) void;
    extern fn macos_update_pins(surface: *NshMacSurface, after_mount: bool) void;
    extern fn macos_scroll_policy(surface: *NshMacSurface, id: u32, policy: *const core.scroll.Policy, points: [*]const f32, count: usize) void;
    extern fn macos_view_set_scroll_content_size(surface: *NshMacSurface, node_id: u32, width: f32, height: f32) void;
    extern fn macos_view_set_hidden(surface: *NshMacSurface, node_id: u32, hidden: u8) void;
    extern fn macos_trace_begin(surface: *NshMacSurface, id: u64) void;
    extern fn macos_trace_end(surface: *NshMacSurface) void;
    extern fn macos_request_frame(surface: *NshMacSurface, callback: NshMacMainFn) void;
    extern fn macos_stop_dev() void;
    extern fn macos_embed_stop(surface: *NshMacSurface, stop: NshMacMainFn, ctx: *anyopaque) void;
    extern fn macos_dispatch_main(surface: *NshMacSurface, fn_ptr: NshMacMainFn) void;
    extern fn macos_show_error(surface: *NshMacSurface, title: [*:0]const u8, text: [*]const u8, len: usize) void;
    extern fn macos_gpu_sample(surface: *NshMacSurface, id: u32, frames: u8, idle: bool, result: *[10]u64) u8;
    extern fn macos_gpu_snapshot(surface: *NshMacSurface) bool;
    extern fn macos_finish_test(surface: *NshMacSurface, screenshot_path: ?[*:0]const u8) u8;
    extern fn macos_titlebar_inset(surface: *NshMacSurface) f32;
    extern fn macos_title_matches(surface: *NshMacSurface, title: [*]const u8, len: usize) u8;
    extern fn macos_child_visibility(surface: *NshMacSurface, visible: u8, title: [*:0]const u8, project: u64) void;
    extern fn macos_show_initial_window(surface: *NshMacSurface) void;
    extern fn macos_set_scheme(surface: *NshMacSurface, mode: u8) void;
    extern fn macos_configure_window(surface: *NshMacSurface, title: ?[*]const u8, len: usize, w: f32, h: f32, min_w: f32, min_h: f32, bar_height: f32, activate: u8, project: u64, restore: [*]const u8, restore_len: usize) void;
    extern fn macos_shell_restarting(owner: ?*anyopaque) bool;
    extern fn macos_relaunch() bool;
    extern fn macos_run_loop(surface: *NshMacSurface, before_termination: ?NshMacMainFn, ctx: ?*anyopaque) void;
};

pub const MacosBackend = struct {
    alloc: std.mem.Allocator,
    surface: *macos_c.NshMacSurface,
    engine_ptr: ?*Engine = null,
    offscreen: bool,
    embedded: bool = false,
    status_bar: ?core.status_bar.Config = null,
    threaded_test: bool = false,
    dev_restart: std.atomic.Value(bool) = .init(false),
    sampler: ?*core.perf.Sampler = null,
    perf_test: bool = false,
    test_failure: bool = false,
    first_mount: ?struct { end: u64, items: usize } = null,
    after_mount: ?Hook = null,
    child_close: ?Hook = null,
    desktop: @import("desktop.zig").Service,
    generation: u64 = 0,
    scheme: @FieldType(mount.MountBatch, "scheme") = .system,
    timeline: core.animation.Timeline = .{},
    pan: core.gesture.Pan = .{},
    test_hover: ?u32 = null,
    test_splitter: ?core.resizable.Event = null,
    test_cancel: ?core.touch.Event = null,
    test_surface_events: bool = false,
    test_scripted_images: bool = false,
    test_ready: bool = false,
    test_wait_shader: bool = false,
    keys: []core.keymap.Binding = &.{},
    project_id: u64 = 0,
    pending_mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
    pending_error: ?struct { stage: mount.ErrorStage, text: []u8 } = null,
    pending_batches: std.ArrayList(mount.MountBatch) = .empty,
    drain_scheduled: bool = false,
    input_hint: enum { initial, requested, done } = .initial,
    prepared_input: bool = false,
    closed: bool = false,

    pub const Hook = struct { ptr: *anyopaque, run: *const fn (*anyopaque) void };

    pub fn init(alloc: std.mem.Allocator, title: [*:0]const u8, width: f32, height: f32, offscreen: bool) !*MacosBackend {
        return create(alloc, title, width, height, offscreen, null);
    }

    fn onChildClose(ctx: ?*anyopaque) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(ctx.?));
        if (self.child_close) |hook| hook.run(hook.ptr);
    }

    pub fn setChildVisibility(self: *MacosBackend, visible: bool, title: [:0]const u8) void {
        macos_c.macos_child_visibility(self.surface, @intFromBool(visible), title.ptr, self.project_id);
    }

    pub fn create(alloc: std.mem.Allocator, title: [*:0]const u8, width: f32, height: f32, offscreen: bool, close: ?Hook) !*MacosBackend {
        return createSurface(alloc, title, width, height, offscreen, close, null);
    }

    pub fn embed(alloc: std.mem.Allocator, container: *anyopaque, width: f32, height: f32) !*MacosBackend {
        return createSurface(alloc, "", width, height, false, null, container);
    }

    fn createSurface(alloc: std.mem.Allocator, title: [*:0]const u8, width: f32, height: f32, offscreen: bool, close: ?Hook, container: ?*anyopaque) !*MacosBackend {
        const b = try alloc.create(MacosBackend);
        errdefer alloc.destroy(b);
        b.* = .{
            .alloc = alloc,
            .surface = undefined,
            .offscreen = offscreen,
            .embedded = container != null,
            .child_close = close,
            .desktop = .{ .private = offscreen },
        };
        b.surface = macos_c.macos_surface_create(
            title,
            width,
            height,
            @intFromBool(offscreen),
            container,
            if (close != null) onChildClose else null,
            b,
            onPressCb,
            onHoverCb,
            onFocusCb,
            onInputCb,
            onScrollCb,
            onResizeCb,
        ) orelse return error.SurfaceCreationFailed;
        b.desktop.surface = b.surface;
        return b;
    }

    pub fn stopEmbedded(self: *MacosBackend, stop: macos_c.NshMacMainFn, ctx: *anyopaque) void {
        std.debug.assert(self.embedded);
        macos_c.macos_embed_stop(self.surface, stop, ctx);
    }

    pub fn beginShutdown(self: *MacosBackend) void {
        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        const first = !self.closed;
        self.closed = true;
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);
        if (first) {
            self.engine_ptr = null;
            self.after_mount = null;
            macos_c.macos_surface_disconnect(self.surface);
        }
    }

    pub fn deinit(self: *MacosBackend) void {
        self.beginShutdown();
        var te = AppleTextEngine{};
        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        for (self.pending_batches.items) |*batch| {
            batch.deinit(te.engine());
        }
        self.pending_batches.deinit(self.alloc);
        if (self.pending_error) |e| self.alloc.free(e.text);
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);

        self.desktop.deinit();
        macos_c.macos_surface_destroy(self.surface);
        if (self.sampler) |sampler| self.alloc.destroy(sampler);
        self.pan.candidates.deinit(self.alloc);
        self.timeline.deinit(self.alloc);
        self.alloc.free(self.keys);
        self.alloc.destroy(self);
    }

    pub fn attachEngine(self: *MacosBackend, eng: *Engine) void {
        eng.core.paced_lists = !self.offscreen;
        eng.core.render_canvas = macos_c.macos_render_canvas;
        if (!self.offscreen) eng.core.setPixelRatio(macos_c.macos_surface_scale(self.surface));
        if (!self.embedded) eng.core.titlebar_inset = macos_c.macos_titlebar_inset(self.surface);
        self.engine_ptr = eng;
        macos_c.macos_observe_displays(self.surface, onDisplays);
        if (!self.offscreen) {
            macos_c.macos_observe_preferences(self.surface, onPreferences);
            eng.core.setAccessibility(macos_c.macos_observe_accessibility(self.surface, onAccessibility));
        }
    }

    pub fn sink(self: *MacosBackend) mount.MountSink {
        // An AppView borrows the host's event loop. Process-wide desktop
        // commands must be unavailable before a JS request is queued.
        return .{
            .ptr = self,
            .vtable = if (self.embedded) sinkTable(false) else sinkTable(true),
        };
    }

    fn sinkTable(comptime desktop: bool) *const mount.MountSink.VTable {
        return &.{ .desktop = desktop, .embedded = !desktop, .native_editor = true, .prepare_multiline = prepareMultiline, .submit = submitImpl, .report = reportImpl };
    }

    pub fn runLoop(self: *MacosBackend, before_termination: ?macos_c.NshMacMainFn, ctx: ?*anyopaque) void {
        macos_c.macos_run_loop(self.surface, before_termination, ctx);
        self.beginShutdown();
    }

    pub fn restartDev(self: *MacosBackend) void {
        if (self.offscreen) {
            self.dev_restart.store(true, .release);
        } else macos_c.macos_dispatch_main(self.surface, stopDevOnMain);
    }

    fn stopDevOnMain(ctx: ?*anyopaque) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(ctx.?));
        self.dev_restart.store(true, .release);
        macos_c.macos_stop_dev();
    }

    pub fn restartRequested(self: *MacosBackend) bool {
        return !self.offscreen and macos_c.macos_shell_restarting(self.desktop.shell);
    }

    pub fn relaunch() !void {
        if (!macos_c.macos_relaunch()) return error.RelaunchFailed;
    }

    pub fn titleMatches(self: *MacosBackend, title: []const u8) bool {
        return macos_c.macos_title_matches(self.surface, title.ptr, title.len) != 0;
    }

    pub fn testPreferences(self: *MacosBackend, flags: u8) !void {
        if (!macos_c.macos_test_preferences(self.surface, flags)) return error.OffscreenRequired;
    }

    pub fn advanceVisual(self: *MacosBackend, delta_ns: u64) !void {
        if (delta_ns != 0 and !macos_c.macos_test_advance_visual(self.surface, delta_ns)) return error.OffscreenRequired;
    }

    // Called only on the main thread, before launch or for a published batch.
    // The VM observes the accepted setting, never an uncommitted request.
    pub fn configureMonitor(self: *MacosBackend, request: core.perf.Request, launch: bool) void {
        if (self.offscreen and !self.perf_test) return;
        const enabled = request.enabled orelse (self.sampler != null);
        const changed = enabled != (self.sampler != null);
        if (changed and enabled) {
            const sampler = self.alloc.create(core.perf.Sampler) catch return;
            sampler.* = .{};
            self.sampler = sampler;
        }
        macos_c.macos_perf_configure(self.surface, enabled, if (request.mode) |mode| @backingInt(mode) else 0);
        if (!changed) return;
        if (!enabled) {
            self.alloc.destroy(self.sampler.?);
            self.sampler = null;
        }
        if (launch) {
            self.engine_ptr.?.core.perf.current.enabled = enabled;
        } else self.reportMonitor(.{ .enabled = enabled });
    }

    fn reportMonitor(self: *MacosBackend, state: core.perf.State) void {
        if (self.closed) return;
        if (self.engine_ptr) |eng| eng.postEvent(.{ .performance = state });
        if (self.offscreen) self.test_surface_events = true;
    }

    export fn nsh_macos_perf_tick(userdata: *anyopaque, cost_ms: f64, rate: f64, changed: bool) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata));
        const sampler = self.sampler orelse return;
        sampler.work(cost_ms, changed);
        sampler.vsync(core.perf.ms(core.trace.now()), rate);
    }

    export fn nsh_macos_perf_snapshot(userdata: *anyopaque, out: *core.perf.Snapshot, memory: u64, publish: bool) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata));
        const sampler = self.sampler orelse return;
        sampler.snapshot(core.perf.ms(core.trace.now()), out);
        if (publish) self.reportMonitor(.{ .enabled = true, .reading = .{
            .valid = true,
            .memory = memory,
            .fps = out.fps,
            .refresh = out.refresh,
            .dropped = out.dropped,
        } });
    }

    pub fn testMonitor(self: *MacosBackend, label: []const u8) !void {
        const command = std.meta.stringToEnum(enum(u8) { attach, expanded, collapsed, hidden, sample, click, off }, label) orelse return error.InvalidMonitorStep;
        if (!self.offscreen or (command != .attach and !self.perf_test)) return error.OffscreenRequired;
        if (command == .sample) {
            const sampler = self.sampler orelse return error.MissingMonitor;
            const now = core.perf.ms(core.trace.now());
            for (0..64) |i| {
                sampler.work(if (i == 20) 21 else 2, true);
                sampler.vsync(now - @as(f64, @floatFromInt(63 - i)) * 1000 / 60, 60);
            }
        }
        if (!macos_c.macos_perf_test(self.surface, @backingInt(command))) return error.MonitorMismatch;
        if (command == .attach) self.perf_test = true;
    }

    pub fn testFrameRate(self: *MacosBackend, rate: f32) bool {
        return macos_c.macos_test_frame_rate(self.surface, rate);
    }

    pub fn testLayer(self: *MacosBackend, id: u32, field: []const u8) !f64 {
        for ([_][]const u8{ "opacity", "x", "y", "scaleX", "scaleY", "width", "height", "exits", "outlineWidth", "outlineX", "outlineSize", "outlineRed", "outlineDash", "clipped", "shadows", "insets", "shadowBlur", "shadowX", "shadowY", "shadowRed", "shadowOpacity", "shadowWidth", "shadowMask", "shadowAttached", "insetBlur", "borderParts", "borderTop", "borderRight", "borderBottom", "borderLeft", "contentX", "contentWidth", "backgroundRed", "backgroundAlpha", "radius", "transitioning", "gradients", "gradientStops", "gradientEndX", "gradientEndY", "gradientWidth", "gradientRed", "material", "glass", "glassTintRed", "glassInteractive", "backdropWidth", "backdropRadius", "backdropChanges", "zoomScale", "offsetX", "offsetY", "imageWidth", "materialRole", "materialBehind", "materialState", "blendMode", "imageCentered", "imageBlur", "pull", "spinner", "textShadowRadius", "textShadowAlpha", "borderDash", "cornerFill", "continuous", "pictureX", "pictureY", "pixelated", "hidden", "crosshair", "clipWidth", "maskStops", "radial", "conic", "filterCount", "blur", "dropRadius", "dropAlpha", "dropRed" }, 0..) |name, i| {
            if (std.mem.eql(u8, name, field)) return macos_c.macos_animation_read(self.surface, id, @intCast(i));
        }
        return error.InvalidLayerField;
    }

    fn drawAnimations(self: *MacosBackend, timeline: *core.animation.Timeline, batch: ?*const mount.MountBatch) void {
        macos_c.macos_update_pins(self.surface, batch != null);
        if (!timeline.hasBindings()) return;
        if (batch) |updates| {
            for (updates.items) |item| {
                const id = switch (item) {
                    .delete => |d| {
                        timeline.remove(d.id);
                        continue;
                    },
                    .frame => |f| f.id,
                    .visual_style => |s| s.id,
                    .transform => |s| s.id,
                    else => continue,
                };
                if (timeline.bindings.getPtr(id)) |binding| binding.dirty = true;
            }
        }
        var i = timeline.canvases.count();
        while (i != 0) {
            i -= 1;
            const b = &timeline.canvases.values()[i];
            const replace = b.dirty;
            if (b.refresh(timeline)) macos_c.macos_canvas(self.surface, timeline.canvases.keys()[i], replace, b.drawing.ptr, b.drawing.len, b.samples.ptr, b.samples.len);
            // Quartz owns the recorded drawing now. Charts without animated
            // arguments need neither a retained packet nor per-frame checks.
            if (b.samples.len == 0) {
                b.packet.deinit();
                timeline.canvases.swapRemoveAt(i);
            }
        }
        var uniforms = timeline.uniforms.iterator();
        while (uniforms.next()) |entry| {
            const b = entry.value_ptr;
            if (b.refresh(timeline)) {
                const bytes = std.mem.sliceAsBytes(b.samples);
                macos_c.macos_component_set(self.surface, self.generation, entry.key_ptr.*, 3, 0, bytes.ptr, bytes.len);
            }
        }
        var bindings = timeline.bindings.iterator();
        while (bindings.next()) |entry| {
            const b = entry.value_ptr;
            if (b.refresh(timeline) and !timeline.keyframes.contains(entry.key_ptr.*))
                macos_c.macos_animation_apply(self.surface, entry.key_ptr.*, b.samples.ptr, b.samples.len, null);
        }
        var k = timeline.keyframes.count();
        if (k == 0) return;
        const now = if (self.offscreen) self.engine_ptr.?.core.tasks.now() else core.trace.now();
        while (k != 0) {
            k -= 1;
            const id = timeline.keyframes.keys()[k];
            const run = timeline.keyframes.values()[k];
            const extra = run.spec.at(@as(f64, @floatFromInt(now -| run.start)) / std.time.ns_per_ms);
            const samples: []const core.animation.Sample = if (timeline.bindings.get(id)) |b| b.samples else &.{};
            // Also write the final unmodified frame once when a run ends.
            macos_c.macos_animation_apply(self.surface, id, samples.ptr, samples.len, if (extra) |*e| e else null);
            if (extra == null) {
                timeline.keyframes.swapRemoveAt(k);
                timeline.cached_rate = null;
            }
        }
    }

    fn drawLayout(self: *MacosBackend, timeline: *core.animation.Timeline) void {
        for (timeline.layouts.tracks.values()) |track| {
            if (track.kind == .update) {
                const r = track.frame();
                macos_c.macos_view_set_frame(self.surface, track.node, r.x, r.y, r.w, r.h, 0);
            } else {
                const leaving = track.kind == .delete;
                macos_c.macos_appearance(self.surface, track.node, leaving, track.phase.scale, if (leaving) 1 - track.progress else track.progress, track.done);
            }
        }
    }

    fn animationReplies(self: *MacosBackend) void {
        if (self.engine_ptr) |eng| {
            for (self.timeline.replies.items) |reply|
                eng.postSurfaceEvent(self.generation, .{ .animation_reply = reply });
        }
        self.timeline.replies.clearRetainingCapacity();
    }

    export fn nsh_macos_tick(userdata: ?*anyopaque, rate: *f32) bool {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        self.timeline.tick(core.trace.now());
        self.drawAnimations(&self.timeline, null);
        self.drawLayout(&self.timeline);
        self.animationReplies();
        rate.* = self.timeline.frameRate();
        return self.timeline.active();
    }

    export fn nsh_macos_shader_result(userdata: ?*anyopaque, id: u32, token: u32, refused: bool) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| {
            eng.postSurfaceEvent(self.generation, .{ .shader_result = .{ .id = id, .token = token, .refused = refused } });
            if (self.offscreen) self.test_ready = true;
        }
    }

    export fn nsh_macos_component_size(userdata: ?*anyopaque, generation: u64, id: u32, width: f32, height: f32) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| {
            eng.postSurfaceEvent(generation, .{ .component_size = .{ .id = id, .width = width, .height = height } });
            if (self.offscreen) self.test_surface_events = true;
        }
    }

    export fn nsh_macos_component_event(userdata: ?*anyopaque, generation: u64, id: u32, data: [*]const u8, len: usize) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        self.postComponentEvent(generation, id, data[0..len], false);
    }

    export fn nsh_macos_gpu_event(userdata: ?*anyopaque, id: u32, data: [*]const u8, len: usize) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        self.postComponentEvent(self.generation, id, data[0..len], true);
    }

    fn postComponentEvent(self: *MacosBackend, generation: u64, id: u32, data: []const u8, gpu: bool) void {
        if (self.engine_ptr) |eng| {
            const json = eng.alloc.dupeSentinel(u8, data, 0) catch return;
            eng.postSurfaceEvent(generation, .{ .component_event = .{ .id = id, .json = json } });
            if (self.offscreen) {
                if (gpu) self.test_ready = true else self.test_surface_events = true;
            }
        }
    }

    pub fn testGpuFrame(self: *MacosBackend) !void {
        self.test_wait_shader = false;
        if (!macos_c.macos_gpu_snapshot(self.surface)) return error.OffscreenRenderFailed;
        try self.drainGpuEvents();
    }

    fn drainGpuEvents(self: *MacosBackend) !void {
        // Run callbacks outside the borrowed frame and renderer iteration.
        // They can remove this layer or change its source immediately.
        if (self.test_ready) {
            self.test_ready = false;
            try self.engine_ptr.?.stepPending(core.trace.now() + std.time.ns_per_s);
        }
    }

    pub fn sampleGpu(self: *MacosBackend, id: u32, name: []const u8, frames: u8, idle: bool) !void {
        var values: [10]u64 = undefined;
        switch (macos_c.macos_gpu_sample(self.surface, id, frames, idle, &values)) {
            1 => {},
            2 => return error.AmbiguousGpuTarget,
            3 => return error.GpuFrameTimeout,
            else => return error.MissingGpuFrame,
        }
        try self.drainGpuEvents();
        const changed: i64 = @bitCast(values[7]);
        std.debug.print("[gpu] sample={s} node={d} coverage={d} center_x={d} center_y={d} rgb={d},{d},{d} changed={d} change_x={d} change_y={d}\n", .{
            name, values[0], values[1], values[2], values[3], values[4], values[5], values[6], changed, values[8], values[9],
        });
    }

    pub fn finishTest(self: *MacosBackend, path: ?[:0]const u8) !void {
        if (macos_c.macos_finish_test(self.surface, if (path) |p| p.ptr else null) == 0)
            return error.OffscreenRenderFailed;
    }

    fn reportImpl(ptr: *anyopaque, stage: mount.ErrorStage, text: []const u8) void {
        const self: *MacosBackend = @ptrCast(@alignCast(ptr));
        const owned = self.alloc.dupe(u8, text) catch return;
        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        if (self.closed) {
            _ = std.c.pthread_mutex_unlock(&self.pending_mu);
            self.alloc.free(owned);
            return;
        }
        if (self.pending_error) |old| self.alloc.free(old.text);
        self.pending_error = .{ .stage = stage, .text = owned };
        self.scheduleLocked();
    }

    // TextKit's process-wide initialization is costly. Start building the
    // first real editor while the engine is still evaluating and laying out
    // the tree. Never allocate a speculative editor on the engine thread.
    fn prepareMultiline(ptr: *anyopaque) void {
        const self: *MacosBackend = @ptrCast(@alignCast(ptr));
        if (self.offscreen and !self.threaded_test) return;
        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        if (self.closed or self.input_hint != .initial) {
            _ = std.c.pthread_mutex_unlock(&self.pending_mu);
            return;
        }
        self.input_hint = .requested;
        self.scheduleLocked();
    }

    fn submitImpl(ptr: *anyopaque, batch: mount.MountBatch) void {
        const self: *MacosBackend = @ptrCast(@alignCast(ptr));
        var te = AppleTextEngine{};

        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        if (self.closed) {
            _ = std.c.pthread_mutex_unlock(&self.pending_mu);
            var mutable = batch;
            mutable.deinit(te.engine());
            return;
        }
        self.pending_batches.append(self.alloc, batch) catch {
            _ = std.c.pthread_mutex_unlock(&self.pending_mu);
            var mutable = batch;
            mutable.deinit(te.engine());
            return;
        };
        self.scheduleLocked();
    }

    fn scheduleLocked(self: *MacosBackend) void {
        const should_schedule = !self.drain_scheduled;
        if (should_schedule) {
            self.drain_scheduled = true;
        }
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);

        if (should_schedule and !self.threaded_test) {
            // The synchronous test stepper is already on the AppKit main thread.
            if (self.offscreen) drainOnMainThread(self) else macos_c.macos_dispatch_main(self.surface, drainOnMainThread);
        }
    }

    // Offscreen tests have no NSApplication run loop. Drain only the
    // components of this surface without processing OS input.
    pub fn pumpComponents(self: *MacosBackend) void {
        if (self.offscreen) macos_c.macos_pump_components(self.surface);
    }

    pub fn pumpTest(self: *MacosBackend) void {
        self.pumpComponents();
        std.debug.assert(self.offscreen and self.threaded_test);
        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        const ready = self.drain_scheduled;
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);
        if (ready) drainOnMainThread(self);
    }

    pub const EditorStep = struct {
        // A showing-only step can observe an app with no text editor.
        text: ?[]const u8 = null,
        inputLabel: ?[:0]const u8 = null,
        showing: ?[:0]const u8 = null,
        overlay: bool = false,
        replaced: bool = false,
        edit: ?std.json.Value = null,
    };

    /// Observe AppKit, never the live engine tree on its worker thread.
    /// Match before editing so a delayed mount cannot receive duplicate input.
    pub fn waitForEditor(self: *MacosBackend, steps: []const EditorStep) !void {
        if (!self.offscreen or !self.threaded_test) return error.OffscreenRequired;
        var generation = self.generation;
        for (steps, 1..) |step, index| {
            if (step.text == null and (step.showing == null or step.inputLabel != null or step.edit != null))
                return error.InvalidWatchStep;
            const end = core.trace.now() + 10 * std.time.ns_per_s;
            while (core.trace.now() < end) {
                self.pumpTest();
                if (self.dev_restart.load(.acquire)) return error.DevRestart;
                if ((generation != self.generation) == step.replaced) {
                    const id = macos_c.macos_find_test_editor(self.surface, if (step.text) |t| t.ptr else null, if (step.text) |t| t.len else 0, step.overlay, if (step.inputLabel) |s| s.ptr else null, if (step.showing) |s| s.ptr else null);
                    if (id != 0) {
                        try self.finishTest(null);
                        if (step.edit) |edit| {
                            const cmd = try std.json.Stringify.valueAlloc(self.alloc, edit, .{});
                            defer self.alloc.free(cmd);
                            if (!self.testEditor(id, cmd, false)) return error.EditorMismatch;
                        }
                        generation = self.generation;
                        std.debug.print("[offscreen] watch_editor={d} generation={d} overlay={}\n", .{ index, generation, step.overlay });
                        break;
                    }
                }
                var pause = std.c.timespec{ .sec = 0, .nsec = 5 * std.time.ns_per_ms };
                _ = std.c.nanosleep(&pause, null);
            } else {
                std.debug.print("[offscreen] watch_editor_timeout={d} generation={d}\n", .{ index, self.generation });
                return error.EditorTimeout;
            }
        }
    }

    /// Exercise the actual engine thread with offscreen AppKit and no OS
    /// event loop. Track the first nonempty mount before later batches drain.
    pub fn waitForMount(self: *MacosBackend, start: u64, ms: u32) !void {
        if (!self.offscreen or !self.threaded_test) return error.OffscreenRequired;
        const end = start + @as(u64, ms) * std.time.ns_per_ms;
        while (core.trace.now() < end) {
            self.pumpTest();
            if (self.test_failure) return error.JsCallbackFailed;
            if (self.first_mount) |first| {
                if (first.end > end) break;
                try self.finishTest(null);
                std.debug.print("[offscreen] threaded_first_mount_us={d} initial_items={d}\n", .{
                    (first.end -| start) / 1000, first.items,
                });
                return;
            }
            var delay = std.c.timespec{ .sec = 0, .nsec = 250 * std.time.ns_per_us };
            _ = std.c.nanosleep(&delay, null);
        }
        return error.FirstMountTimeout;
    }

    fn drainOnMainThread(ctx: ?*anyopaque) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(ctx.?));

        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        self.drain_scheduled = false;
        if (self.closed) {
            _ = std.c.pthread_mutex_unlock(&self.pending_mu);
            return;
        }
        const pending_error = self.pending_error;
        const prepare = self.input_hint == .requested and self.pending_batches.items.len == 0 and pending_error == null;
        self.input_hint = .done;
        self.pending_error = null;
        var local = self.pending_batches;
        self.pending_batches = .empty;
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);
        defer local.deinit(self.alloc);

        // This dispatch may be a hint only. In particular it must never
        // present the initial window or run the secondary window hook.
        if (prepare) {
            const trace = self.engine_ptr.?.trace != null;
            const start = if (trace) core.trace.now() else 0;
            macos_c.macos_prepare_multiline(self.surface);
            self.prepared_input = true;
            if (trace) std.debug.print("[trace] prepare_multiline_us={d}\n", .{(core.trace.now() -| start) / 1000});
            return;
        }

        var te = AppleTextEngine{};
        for (local.items) |*batch| {
            if (self.scheme != batch.scheme) {
                self.scheme = batch.scheme;
                macos_c.macos_set_scheme(self.surface, switch (batch.scheme) {
                    .light => 0,
                    .dark => 1,
                    .system => 2,
                });
            }
            if (batch.reduce_motion) macos_c.macos_finish_transitions(self.surface);
            if (batch.monitor.pending()) self.configureMonitor(batch.monitor, false);
            const mount_start = if (batch.trace.id != 0 or self.sampler != null) core.trace.now() else 0;
            const trace_draw = batch.trace.id != 0 and (batch.items.len != 0 or batch.window != null or batch.commands.len != 0 or batch.main_tasks.len != 0);
            if (trace_draw) macos_c.macos_trace_begin(self.surface, batch.trace.id);
            if (if (self.embedded) null else batch.window) |config| {
                const size = config.size orelse mount.Size{ .w = 0, .h = 0 };
                macos_c.macos_configure_window(self.surface, if (config.title) |title| title.ptr else null, if (config.title) |title| title.len else 0, size.w, size.h, config.min_size.w, config.min_size.h, config.bar_height, @intFromBool(config.activate), self.project_id, config.restore_id.ptr, config.restore_id.len);
            }
            if (self.generation != batch.generation) {
                self.status_bar = null;
                self.timeline.deinit(self.alloc);
                macos_c.macos_clear_exits(self.surface);
                macos_c.macos_gpu_clear(self.surface);
            }
            const timeline = if (self.offscreen and self.engine_ptr != null) &self.engine_ptr.?.test_timeline else &self.timeline;
            if (!self.offscreen and (batch.animations.len != 0 or timeline.layouts.tracks.count() != 0)) {
                timeline.applyMount(self.alloc, batch.animations, core.trace.now(), batch.items, batch.reduce_motion) catch |err|
                    std.debug.print("[animation] {s}\n", .{@errorName(err)});
            }
            // Deletes are emitted children first. Snapshot the outermost
            // disappearing view before any of its descendants are detached.
            if (timeline.layouts.tracks.count() != 0) {
                var i = batch.items.len;
                while (i > 0) {
                    i -= 1;
                    if (batch.items[i] != .delete) continue;
                    const id = batch.items[i].delete.id;
                    if (timeline.layouts.tracks.get(id)) |track| {
                        if (track.kind == .delete) macos_c.macos_capture_exit(self.surface, id);
                    }
                }
            }
            var work: MountWork = undefined;
            if (trace_draw) work = MountWork.begin(mount_start);
            var has_refs = false;
            if (batch.status_bar) |config| self.status_bar = config;
            if (batch.shader_starts) {
                for (batch.items) |*item| {
                    if (item.* != .component) continue;
                    const cmd = item.component;
                    switch (cmd.kind) {
                        .shader_transition => macos_c.macos_gpu_transition(self.surface, cmd.id, std.fmt.parseFloat(f32, cmd.data) catch continue),
                        .navigation_shader => macos_c.macos_gpu_navigation(self.surface, cmd.id, cmd.data.ptr, cmd.data.len),
                        else => {},
                    }
                }
            }
            const reading = batch.items.len != 0 and macos_c.macos_gpu_reads(self.surface);
            for (batch.items) |*item| {
                if (reading) switch (item.*) {
                    .insert, .create, .key_capture, .key_listeners, .hit_slop, .hit_overflow, .gesture, .accessibility_data, .events, .request_focus, .ref_command, .haptic => {},
                    inline else => |v| macos_c.macos_gpu_changed(self.surface, v.id),
                };
                switch (item.*) {
                    .create => |c| macos_c.macos_view_create(self.surface, c.id, @backingInt(c.tag)),
                    .insert => |ins| macos_c.macos_view_insert(
                        self.surface,
                        ins.parent,
                        ins.child,
                        ins.before orelse 0,
                        @intFromBool(ins.before != null),
                        ins.portal_root,
                    ),
                    .remove => |rem| macos_c.macos_view_remove(self.surface, rem.id),
                    .transform => |tr| macos_c.macos_transform(self.surface, tr.id, &tr.spec),
                    .keyframes => |v| {
                        const now = if (self.offscreen) self.engine_ptr.?.core.tasks.now() else core.trace.now();
                        timeline.setKeyframes(self.alloc, v.id, v.spec, now) catch |err|
                            std.debug.print("[keyframes] {s}\n", .{@errorName(err)});
                    },
                    .image_position => |*v| macos_c.macos_image_position(self.surface, v.id, @backingInt(v.fit), &v.spec),
                    .video_fit => |v| macos_c.macos_video_fit(self.surface, v.id, @backingInt(v.fit)),
                    .component => |g| {
                        if (g.kind == .shader_transition or g.kind == .navigation_shader) continue;
                        if (self.offscreen and g.ready_token != 0 and g.kind != .native) self.test_wait_shader = true;
                        if (g.kind == .native and std.mem.eql(u8, g.data, "nsh/WebView")) {
                            const rules: []const u8 = if (batch.assets) |a| a.desktop_bytes else "";
                            macos_c.macos_web_mount(self.surface, batch.generation, g.id, g.ready_token != 0, rules.ptr, rules.len);
                        } else if (g.kind == .native and std.mem.eql(u8, g.data, "nsh/Video")) {
                            const store = if (batch.assets) |a| a.retain() else null;
                            const network = if (store) |a| if (a.desktop != null or a.network_config != null) &a.network else null else null;
                            macos_c.macos_video_mount(self.surface, batch.generation, g.id, g.ready_token != 0, store, network);
                        } else macos_c.macos_component_set(self.surface, batch.generation, g.id, @backingInt(g.kind), g.ready_token, g.data.ptr, g.data.len);
                    },
                    .delete => |del| macos_c.macos_view_delete(self.surface, del.id),
                    .frame => |f| macos_c.macos_view_set_frame(self.surface, f.id, f.rect.x, f.rect.y, f.rect.w, f.rect.h, f.transition_ms),
                    .visual_style => |vs| {
                        const bg = vs.style.bg orelse ops.Color.transparent;
                        const bc = vs.style.border_color orelse ops.Color.black;
                        macos_c.macos_view_set_visual(
                            self.surface,
                            vs.id,
                            @intFromBool(vs.style.bg != null),
                            bg.r,
                            bg.g,
                            bg.b,
                            bg.a,
                            @intFromBool(vs.style.border_color != null or vs.style.border_width > 0),
                            bc.r,
                            bc.g,
                            bc.b,
                            bc.a,
                            vs.style.border_width,
                            vs.style.corner_radius,
                            vs.style.opacity,
                            @backingInt(vs.style.pointer_events),
                            @backingInt(vs.style.cursor),
                            vs.style.visibility == .hidden,
                            @backingInt(vs.style.overflow),
                            @backingInt(vs.style.user_select),
                            vs.style.selectable,
                            vs.style.selection_listener,
                            &vs.style.sides,
                            &vs.style.outline,
                            &vs.style.backdrop,
                            vs.blur,
                            if (vs.filters) |filters| filters.ptr else null,
                            if (vs.filters) |filters| filters.len else 0,
                            &vs.inset,
                            &vs.style.transition,
                            vs.style.transition_ms,
                        );
                        if (vs.gradients) |stops| macos_c.macos_view_set_gradients(self.surface, vs.id, stops.ptr, stops.len - vs.mask_count, vs.mask_count);
                        if (vs.shadows) |layers| macos_c.macos_view_set_shadows(self.surface, vs.id, layers.ptr, layers.len);
                    },
                    .text => |*t| {
                        // Transfer the retained CTFrame or attributed string to NshHostView.
                        const frame_ptr = t.layout;
                        t.layout = null;
                        macos_c.macos_view_set_text(
                            self.surface,
                            t.id,
                            frame_ptr,
                            t.rich,
                            t.content.ptr,
                            t.content.len,
                            t.content_rect.x,
                            t.content_rect.y,
                            t.content_rect.w,
                            t.content_rect.h,
                            if (t.shadow) |*layer| layer else null,
                            &t.decoration,
                        );
                    },
                    .key_capture => |cmd| macos_c.macos_capture_keys(self.surface, cmd.id, @backingInt(cmd.mode), cmd.strokes.ptr, cmd.strokes.len),
                    .key_listeners => |cmd| macos_c.macos_key_listeners(self.surface, cmd.id, cmd.mask),
                    .hit_overflow => |area| macos_c.macos_hit_overflow(self.surface, area.id, area.rect.x, area.rect.y, area.rect.w, area.rect.h),
                    .hit_slop => |slop| {
                        var sides = slop.sides;
                        _ = macos_c.macos_view_hit_slop(self.surface, slop.id, &sides, true);
                    },
                    .events => |ev| {
                        if (ev.description) |text| macos_c.macos_view_set_description(self.surface, ev.id, text.ptr, text.len);
                        if (ev.label) |label| macos_c.macos_view_set_label(self.surface, ev.id, label.ptr, label.len);
                        macos_c.macos_view_set_events(
                            self.surface,
                            ev.id,
                            @intFromBool(ev.mask.press),
                            @intFromBool(ev.mask.touch),
                            @intFromBool(ev.mask.hint),
                            @intFromBool(ev.mask.context_menu),
                            @as(u4, @bitCast(ev.mask.mouse)),
                            @intFromBool(ev.mask.file_drop),
                            @as(u8, @bitCast(ev.mask.input)) | (@as(u16, @as(u8, @bitCast(ev.input_observers))) << 8),
                            @intFromBool(ev.mask.input_change),
                            @intFromBool(ev.mask.submit),
                            @intFromBool(ev.mask.keep_focus),
                            @intFromBool(ev.mask.auto_focus),
                            @as(u8, @intFromBool(ev.mask.scroll or ev.scroll_flags.observed or ev.scroll_flags.dependents)) |
                                (@as(u8, @intFromBool(ev.scroll_flags.horizontal)) << 1) |
                                (@as(u8, @intFromBool(ev.scroll_flags.hide_bar)) << 2),
                            ev.scroll_flags.phases,
                            &ev.scroll_config,
                            @intFromBool(ev.track_hover),
                            @intFromBool(ev.track_active),
                            ev.tap,
                            ev.long_delay,
                            @intFromBool(ev.track_focus),
                            @intFromBool(ev.disabled),
                            @backingInt(ev.choice),
                            @bitCast(ev.mask.window),
                            &ev.access,
                            &ev.links,
                        );
                    },
                    .image => |im| {
                        const p: ?[*]const u8 = if (im.src.len > 0) im.src.ptr else null;
                        const asset = if (im.cached) |entry| entry.asset else if (batch.assets) |store| store.files.get(im.src) else null;
                        const preview = if (im.preview) |entry| entry.asset else if (im.placeholder.len > 0 and batch.assets != null) batch.assets.?.files.get(im.placeholder) else null;
                        const tint: ?[4]f32 = if (im.tint) |t| .{ t.r, t.g, t.b, t.a } else null;
                        var pixels = [2]f64{ 0, 0 };
                        const observe = im.request != 0 and self.engine_ptr != null and !(self.offscreen and self.test_scripted_images);
                        if (observe and self.offscreen) self.test_surface_events = true;
                        if (observe and !im.settled) {
                            self.engine_ptr.?.postSurfaceEvent(self.generation, .{ .image_load = .{
                                .id = im.id,
                                .revision = im.request,
                                .phase = .start,
                            } });
                        }
                        macos_c.macos_view_set_image(self.surface, im.id, p, im.src.len, @backingInt(im.fit), if (asset) |a| a.bytes.ptr else null, if (asset) |a| a.bytes.len else 0, if (asset) |a| a.hash else 0, if (tint) |*rgba| rgba else null, if (observe) &pixels else null, im.placeholder.ptr, im.placeholder.len, if (preview) |a| a.bytes.ptr else null, if (preview) |a| a.bytes.len else 0, if (preview) |a| a.hash else 0, im.blur, im.fade);
                        if (observe and !im.loading) {
                            self.engine_ptr.?.postSurfaceEvent(self.generation, .{ .image_load = .{
                                .id = im.id,
                                .revision = im.request,
                                .phase = if (pixels[0] > 0 and pixels[1] > 0) .loaded else if (im.denied) .denied else .failed,
                                .width = pixels[0],
                                .height = pixels[1],
                            } });
                        }
                    },
                    .accessibility_data => |v| macos_c.macos_accessibility_data(self.surface, v.id, v.actions, v.json.ptr, v.json.len),
                    .inline_copy => |v| macos_c.macos_inline_copy(self.surface, v.id, v.text.ptr, v.text.len),
                    .choice_value => |v| macos_c.macos_choice_value(self.surface, v.id, v.text.ptr, v.text.len),
                    .haptic => |h| macos_c.macos_haptic(self.surface, switch (h) {
                        .selection => 1,
                        .success => 2,
                        else => 0,
                    }),
                    .ref_command => has_refs = true,
                    .request_focus => |req| macos_c.macos_request_focus(self.surface, req.id, req.focused),
                    .editor => |ed| macos_c.macos_editor_update(self.surface, ed.id, ed.value, ed.data.ptr, ed.data.len),
                    .gesture => |*g| macos_c.macos_gestures(self.surface, g.id, &g.config),
                    .edit_colors => |*v| macos_c.macos_edit_colors(self.surface, v.id, &v.colors),
                    .input_options => |v| macos_c.macos_input_options(self.surface, v.id, v.flags, v.start, v.end),
                    .input_value => |iv| {
                        const p: ?[*]const u8 = if (iv.value.len > 0) iv.value.ptr else null;
                        macos_c.macos_view_set_input_value(self.surface, iv.id, p, iv.value.len);
                    },
                    .input_placeholder => |ip| {
                        const p: ?[*]const u8 = if (ip.text.len > 0) ip.text.ptr else null;
                        macos_c.macos_view_set_input_placeholder(self.surface, ip.id, p, ip.text.len);
                    },
                    .input_max_length => |ml| macos_c.macos_view_set_input_max_length(self.surface, ml.id, ml.max_length),
                    .input_style => |is| macos_c.macos_view_set_input_style(
                        self.surface,
                        is.id,
                        is.text_color.r,
                        is.text_color.g,
                        is.text_color.b,
                        is.text_color.a,
                        is.font_size,
                        is.bold,
                        is.semibold,
                        is.mono,
                        is.family,
                        is.padding.top + is.border,
                        is.padding.right + is.border,
                        is.padding.bottom + is.border,
                        is.padding.left + is.border,
                    ),
                    .sticky => |*cmd| macos_c.macos_sticky(self.surface, cmd.id, if (cmd.range) |*r| r else null),
                    .scroll_policy => |*cmd| macos_c.macos_scroll_policy(self.surface, cmd.id, &cmd.value, cmd.points.ptr, cmd.points.len),
                    .scroll_offset => |offset| macos_c.macos_view_set_scroll_offset(self.surface, offset.id, offset.y),
                    .scroll_content_size => |scs| if (scs.zoom) |*view| macos_c.macos_view_set_zoom(self.surface, scs.id, scs.size.w, scs.size.h, view) else macos_c.macos_view_set_scroll_content_size(
                        self.surface,
                        scs.id,
                        scs.size.w,
                        scs.size.h,
                    ),
                    .hidden => |h| macos_c.macos_view_set_hidden(self.surface, h.id, @intFromBool(h.hidden)),
                }
                if (reading and item.* == .insert) macos_c.macos_gpu_changed(self.surface, item.insert.child);
                if (trace_draw) work.record(item);
            }

            if (batch.items.len != 0) macos_c.macos_gpu_revisit(self.surface);
            for (batch.splitters) |h| macos_c.macos_splitter(self.surface, h.id, h.vertical, h.min, h.max, h.value);
            for (batch.sliders) |*update| macos_c.macos_set_slider(self.surface, update.id, &update.spec);

            // Release any remaining unconsumed text handles & owned strings.
            if (trace_draw) macos_c.macos_trace_end(self.surface);
            if (batch.keys != null or batch.generation != self.generation) {
                self.alloc.free(self.keys);
                self.keys = batch.keys orelse &.{};
                batch.keys = null;
                macos_c.macos_set_key_handler(self.surface, if (self.keys.len > 0) onKey else null);
            }
            self.generation = batch.generation;
            macos_c.macos_editor_flush(self.surface);
            // Ref callbacks can run before their own first layout. Text,
            // accessibility and the native parent must all be installed.
            if (has_refs) for (batch.items) |item| {
                if (item == .ref_command) {
                    const cmd = item.ref_command;
                    macos_c.macos_ref_command(self.surface, cmd.id, @backingInt(cmd.action));
                }
            };
            self.drawAnimations(timeline, batch);
            self.drawLayout(timeline);
            if (!self.offscreen) {
                self.animationReplies();
                if (self.timeline.active()) macos_c.macos_start_animation(self.surface, self.timeline.frameRate());
            }
            const desktop_start = if (trace_draw) core.trace.now() else 0;
            if (!self.embedded) if (self.engine_ptr) |eng| self.desktop.apply(eng, batch);
            batch.runMainTasks();
            const finish = if (trace_draw) core.trace.now() else 0;
            if (self.threaded_test and self.first_mount == null and batch.items.len != 0)
                self.first_mount = .{ .end = if (trace_draw) finish else core.trace.now(), .items = batch.items.len };
            if (batch.trace.id != 0) batch.trace.mounted(mount_start, self.offscreen);
            if (trace_draw) work.report(batch.trace.id, desktop_start, finish);
            if (self.sampler) |sampler| {
                const changed = batch.items.len != 0 or batch.window != null or batch.commands.len != 0 or batch.animations.len != 0;
                sampler.commit(mount_start, batch.cost, batch.items.len);
                sampler.work(core.perf.ms(core.trace.now() -| mount_start), changed);
                if (changed and !self.offscreen) macos_c.macos_perf_request_tick(self.surface);
            }
            if ((batch.wants_frame or batch.stats.deferred_rows > 0) and !self.offscreen) macos_c.macos_request_frame(self.surface, onFrameCb);
            batch.deinit(te.engine());
        }
        if (self.prepared_input) {
            const unused = macos_c.macos_discard_multiline(self.surface);
            self.prepared_input = false;
            if (self.engine_ptr.?.trace != null) std.debug.print("[trace] prepared_multiline_used={}\n", .{!unused});
        }
        if (pending_error) |e| {
            defer self.alloc.free(e.text);
            if (self.threaded_test and e.stage != .clear) self.test_failure = true;
            const title: [*:0]const u8 = switch (e.stage) {
                .clear => "",
                .compile => "Build failed",
                .load => "App failed to load",
                .runtime => "Runtime error",
                .reload => "Reload failed",
            };
            macos_c.macos_show_error(self.surface, title, e.text.ptr, e.text.len);
        }
        if (self.after_mount) |hook| hook.run(hook.ptr);
        // The first published scene controls activation. Tests never present.
        if (!self.offscreen and !self.embedded) macos_c.macos_show_initial_window(self.surface);
    }

    fn onPressCb(userdata: ?*anyopaque, press: *const ops.Press) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .press = press.* });
    }

    fn onHoverCb(userdata: ?*anyopaque, node_id: u32, entered: u8) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.offscreen) {
            self.test_hover = node_id;
        } else if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .hover = .{ .id = node_id, .entered = entered != 0 } });
    }

    fn onDisplays(userdata: ?*anyopaque, ptr: [*]const u8, len: usize, initial: u8) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const engine = self.engine_ptr orelse return;
        if (initial != 0) {
            // attachEngine runs before the engine thread starts.
            engine.core.setDisplays(ptr[0..len]) catch {};
        } else {
            engine.postEvent(.{ .displays = engine.alloc.dupe(u8, ptr[0..len]) catch return });
        }
    }

    export fn nsh_macos_device(userdata: *anyopaque, tag: u8, a: u32, b: u32, initial: bool) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata));
        const eng = self.engine_ptr orelse return;
        const change: core.device.Change = switch (tag) {
            0 => .{ .accent = if (a <= 0xffffff and b <= 0xffffff) .{ .light = @intCast(a), .dark = @intCast(b) } else null },
            1 => .{ .lifecycle = @fromBackingInt(@intCast(a)) },
            2 => .wake,
            3 => .{ .network = .{ .kind = @fromBackingInt(@intCast(a)), .expensive = b & 1 != 0, .constrained = b & 2 != 0 } },
            else => return,
        };
        // Attach precedes engine startup. Later changes follow the live VM
        // across a reload instead of targeting a retired surface generation.
        if (initial) eng.core.device.apply(change) else eng.postEvent(.{ .device = change });
    }

    fn onPreferences(userdata: ?*anyopaque, dark: u8, tag: ?[*]const u8, len: usize) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const engine = self.engine_ptr orelse return;
        if (tag) |ptr| {
            engine.postEvent(.{ .system_locale = engine.alloc.dupe(u8, ptr[0..len]) catch return });
        } else engine.postEvent(.{ .system_scheme = dark != 0 });
    }

    export fn nsh_macos_modality(userdata: *anyopaque, mode: u8) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata));
        if (self.engine_ptr) |engine| engine.postEvent(.{ .modality = @fromBackingInt(mode) });
    }

    fn onAccessibility(userdata: ?*anyopaque, flags: u8) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |engine| engine.postEvent(.{ .accessibility = flags });
    }

    fn onKey(userdata: ?*anyopaque, root: u32, key: u8, mods: u8, editing: u8, control: u8, covered: u8, repeat: u8) callconv(.c) u64 {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const match = core.keymap.find(self.keys, .{ .key = key, .mods = mods }, .{ .root = root, .editing = editing != 0, .control = control != 0, .covered = covered != 0 }, repeat != 0);
        if (!self.offscreen and match.id != 0) {
            if (self.engine_ptr) |engine| engine.postSurfaceEvent(self.generation, .{ .key_command = .{ .id = match.id, .key = key } });
        }
        return (@as(u64, match.id) << 1) | @as(u64, @intFromBool(match.consume));
    }

    extern fn macos_picker_release(data: *anyopaque) void;

    export fn nsh_macos_transfer(userdata: ?*anyopaque, id: u32, kind: u8, packet: *anyopaque) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const eng = self.engine_ptr orelse return macos_picker_release(packet);
        if (self.offscreen) self.test_surface_events = true;
        eng.postSurfaceEvent(self.generation, .{ .file_transfer = .{
            .id = id,
            .kind = kind,
            .packet = .{ .data = packet, .release = macos_picker_release },
        } });
    }

    export fn nsh_macos_key_matches(key: u8, mods: u8, strokes: ?[*]const u16, count: usize) bool {
        const stroke = core.keymap.Stroke{ .key = key, .mods = mods };
        if (stroke.reserved()) return false;
        const keys = (strokes orelse return true)[0..count];
        return std.sort.binarySearch(u16, keys, @as(u16, @bitCast(stroke)), struct {
            fn order(a: u16, b: u16) std.math.Order {
                return std.math.order(a, b);
            }
        }.order) != null;
    }

    export fn nsh_macos_key_transition(userdata: ?*anyopaque, event: *const core.ops.KeyTransition) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .key_transition = event.* });
    }

    export fn nsh_macos_gesture(userdata: ?*anyopaque, sample: *const core.gesture.Sample) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.offscreen) self.test_surface_events = true;
        if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .gesture = sample.* });
    }

    export fn nsh_pan_candidate(userdata: ?*anyopaque, first: bool, time: f64, x: f32, y: f32, w: f32, h: f32, id: u32, g: *const core.gesture.Config) bool {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (first) self.pan.begin(time, x, y);
        self.pan.add(self.alloc, id, g.*, w, h) catch return false;
        return self.pan.candidates.items.len != 0;
    }

    export fn nsh_pan_step(userdata: ?*anyopaque, time: f64, x: f32, y: f32, phase: core.touch.Phase) bool {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const pan = &self.pan;
        const end = phase == .end or phase == .cancel;
        const started = pan.step(time, x, y, end);
        const g = (pan.active orelse return false).config;
        if (started) {
            pan.base = .{ if (g.x != 0) self.gestureValue(g.x) else 0, if (g.y != 0) self.gestureValue(g.y) else 0 };
            if (g.listeners & core.gesture.Event.onPanStart.mask() != 0) nsh_macos_gesture(userdata, &pan.sample(false, false));
        }
        if (g.x != 0 or g.y != 0) nsh_drive_pair(userdata, g.x, g.y, pan.base[0] + (x - pan.start.x), pan.base[1] + (y - pan.start.y));
        if (end) {
            if (g.listeners & core.gesture.Event.onPanEnd.mask() != 0) nsh_macos_gesture(userdata, &pan.sample(true, phase == .cancel));
            pan.active = null;
        }
        return true;
    }

    export fn nsh_gesture_value(userdata: ?*anyopaque, id: u32) f32 {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        return self.gestureValue(id);
    }

    export fn nsh_drive_pair(userdata: ?*anyopaque, x: u32, y: u32, a: f32, b: f32) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const timeline = if (self.offscreen and self.engine_ptr != null) &self.engine_ptr.?.test_timeline else &self.timeline;
        const changed = x != 0 and std.math.isFinite(a) and timeline.drive(x, a);
        if (!(y != 0 and std.math.isFinite(b) and timeline.drive(y, b)) and !changed) return;
        self.drawAnimations(timeline, null);
        if (!self.offscreen) self.animationReplies();
    }

    export fn nsh_macos_touch(userdata: ?*anyopaque, event: *const core.touch.Event) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.offscreen and @backingInt(event.phase) >= @backingInt(core.touch.Phase.context)) {
            self.test_surface_events = true;
            if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .touch = event.* });
        } else if (self.offscreen) {
            // Removal during a synchronous mount must not reenter the VM.
            std.debug.assert(event.phase == .cancel);
            self.test_cancel = event.*;
        } else if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .touch = event.* });
    }

    pub fn testWheel(self: *MacosBackend, id: u32, input: core.scroll.Input, x: f32, y: f32, mods: u8) !void {
        if (!macos_c.macos_test_wheel(self.surface, id, @backingInt(input), x, y, mods)) return error.InvalidScroll;
    }

    pub fn testZoom(self: *MacosBackend, id: u32, phase: u8, factor: f32, x: f32, y: f32) !core.zoom.View {
        var view: core.zoom.View = undefined;
        if (!macos_c.macos_test_zoom(self.surface, id, phase, factor, x, y, &view)) return error.InvalidZoom;
        return view;
    }

    pub fn testDrawing(self: *MacosBackend, id: u32) ?[]const u8 {
        var size: usize = 0;
        const data = macos_c.macos_test_drawing(self.surface, id, &size) orelse return null;
        return data[0..size];
    }

    pub fn testScroll(self: *MacosBackend, id: u32, offset: f32) void {
        std.debug.assert(self.offscreen);
        macos_c.macos_view_set_scroll_offset(self.surface, id, offset);
    }

    pub fn testFileDrag(self: *MacosBackend, id: u32, json: []const u8) bool {
        return macos_c.macos_test_file_drag(self.surface, id, json.ptr, json.len);
    }

    pub fn testMouse(self: *MacosBackend, root: u32, event: core.touch.Event, pending: bool) !void {
        std.debug.assert(self.offscreen);
        if (!macos_c.macos_test_mouse(self.surface, root, event, pending)) return error.InvalidMouseTarget;
    }

    pub fn testTouch(self: *MacosBackend, root: u32, phase: core.touch.Phase, x: f32, y: f32, mods: u8, now: u64, target: u32, finger: bool, outside: *u32) !core.engine.UiEvent {
        var event = std.mem.zeroes(core.touch.Event);
        event.phase = phase;
        event.page_x = x;
        event.page_y = y;
        event.mods = mods;
        event.timestamp = @as(f64, @floatFromInt(now)) / std.time.ns_per_ms;
        event.target = target;
        // nsh-testing Headless::finger_touch uses slot one for a single
        // finger. Native mouse sequences allocate fresh contact IDs.
        if (finger and phase == .start) {
            event.identifier = 1;
            event.finger = true;
        }
        return switch (macos_c.macos_test_touch(self.surface, root, &event, outside)) {
            1 => .{ .touch = event },
            2 => .{ .press = ops.Press.outside(event.target, x, y) },
            else => error.TouchNotCaptured,
        };
    }

    pub fn testClick(self: *MacosBackend, root: u32, x: f32, y: f32, outside: *u32, link: *u32, hint: *u32, press: *ops.Press, duration: u32, hold: *ops.Press) u32 {
        return macos_c.macos_test_click(self.surface, root, x, y, outside, link, hint, press, duration, hold);
    }

    export fn nsh_macos_splitter(userdata: ?*anyopaque, id: u32, action: u8) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const event = core.resizable.Event{ .id = id, .action = @fromBackingInt(@intCast(action)) };
        if (self.offscreen) {
            self.test_splitter = event;
        } else if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .splitter = event });
    }

    pub fn testHover(self: *MacosBackend, id: u32, entered: bool) !void {
        self.test_hover = null;
        macos_c.macos_test_hover(self.surface, id, @intFromBool(entered));
        if (self.test_hover != id) return error.ExpectedHoverTracking;
    }

    pub fn testSplitter(self: *MacosBackend, id: u32, action: ?core.resizable.Action) !f64 {
        self.test_splitter = null;
        const value = macos_c.macos_test_splitter(self.surface, id, if (action) |a| @backingInt(a) else 255);
        if (!std.math.isFinite(value)) return error.ExpectedAdjustable;
        return value;
    }

    export fn nsh_slider_event(userdata: ?*anyopaque, id: u32, input: *const core.slider.Input) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .slider = .{ .id = id, .input = input.* } });
    }

    export fn nsh_slider_preview(spec: *core.slider.Spec, drag: *core.slider.Drag, input: ?*const core.slider.Input, fractions: *[2]f64) void {
        if (input) |i| _ = drag.apply(spec, i.*);
        fractions.* = .{ spec.fraction(spec.start), spec.fraction(spec.end) };
    }

    pub fn testSlide(self: *MacosBackend, id: u32, input: core.slider.Input, state: core.slider.State) !void {
        var model = state;
        var actual: [2]f64 = undefined;
        var expected: [2]f64 = undefined;
        nsh_slider_preview(&model.shown, &model.drag, &input, &expected);
        if (macos_c.macos_test_slide(self.surface, id, &input, &actual) == 0) return error.NativeSliderMissing;
        for (expected, actual) |want, got| {
            if (!std.math.isFinite(got) or @abs(want - got) > 0.0001) return error.NativeSliderMismatch;
        }
    }

    export fn nsh_choice_key(links: *const ops.ChoiceLinks, id: u32, key: u8, rtl: u8) u32 {
        return links.target(id, key, rtl != 0);
    }

    pub const EditorParts = struct { gutter: core.mount.Rect, inset: core.scroll.Insets };

    pub fn editorParts(self: *MacosBackend, id: u32) !EditorParts {
        var data: [8]f32 = undefined;
        if (!macos_c.macos_editor_parts(self.surface, id, &data)) return error.ExpectedEditor;
        return .{ .gutter = .{ .x = data[0], .y = data[1], .w = data[2], .h = data[3] }, .inset = .{ .top = data[4], .right = data[5], .bottom = data[6], .left = data[7] } };
    }

    pub fn editorText(self: *MacosBackend, id: u32, text: []const u8, trim: bool, span: bool) bool {
        return macos_c.macos_editor_text(self.surface, id, text.ptr, text.len, trim, span);
    }

    pub fn testEditor(self: *MacosBackend, id: u32, data: []const u8, focused: bool) bool {
        return macos_c.macos_test_editor(self.surface, id, data.ptr, data.len, focused);
    }

    pub fn selectText(self: *MacosBackend, id: u32, offset: u32, text: []const u8) bool {
        return macos_c.macos_test_select_text(self.surface, id, offset, text.ptr, text.len);
    }

    pub fn testShowMenu(self: *MacosBackend, id: u32) bool {
        return macos_c.macos_test_show_menu(self.surface, id);
    }

    pub fn mediaProperty(self: *MacosBackend, id: u32, check: []const u8) ?bool {
        return switch (macos_c.macos_media_property(self.surface, id, check.ptr, check.len)) {
            0 => null,
            1 => true,
            else => false,
        };
    }

    pub fn hitSlop(self: *MacosBackend, id: u32) ![4]f32 {
        var sides: [4]f32 = undefined;
        if (!macos_c.macos_view_hit_slop(self.surface, id, &sides, false)) return error.TestTargetMissing;
        return sides;
    }

    pub fn testWebView(self: *MacosBackend, id: u32, grant: u8) bool {
        return macos_c.macos_web_test(self.surface, id, grant);
    }

    pub fn accessibilityData(self: *MacosBackend, id: u32, actions: bool, buf: []u8) ![]const u8 {
        const n = macos_c.macos_test_accessibility_data(self.surface, id, actions, buf.ptr, buf.len);
        if (n > buf.len) return error.InvalidAccessibilityData;
        return buf[0..n];
    }

    pub fn performAccessibilityAction(self: *MacosBackend, id: u32, json: []const u8) bool {
        return macos_c.macos_test_accessibility_action(self.surface, id, json.ptr, json.len);
    }

    pub fn testAccessibility(self: *MacosBackend, id: u32, json: []const u8) bool {
        return macos_c.macos_test_accessibility(self.surface, id, json.ptr, json.len);
    }

    pub fn testWindowParts(self: *MacosBackend, id: u32) !ops.WindowParts {
        const value = macos_c.macos_test_window_parts(self.surface, id);
        if (value < 0) return error.TestTargetMissing;
        return @bitCast(@as(u8, @intCast(value)));
    }

    pub fn testDrag(self: *MacosBackend, root: u32, x: f32, y: f32) ?bool {
        const result = macos_c.macos_test_drag(self.surface, root, x, y);
        return if (result < 0) null else result != 0;
    }

    pub fn testHit(self: *MacosBackend, root: u32, x: f32, y: f32) u32 {
        return macos_c.macos_test_hit(self.surface, root, x, y);
    }

    pub fn testTrackpad(self: *MacosBackend, id: u32, rotate: bool, phase: u8, delta: f32, x: f32, y: f32) !void {
        if (!macos_c.macos_test_trackpad(self.surface, id, rotate, phase, delta, x, y)) return error.GestureNotCaptured;
    }

    pub fn testGestures(self: *MacosBackend, id: u32) core.gesture.Config {
        var result = core.gesture.Config{};
        if (!macos_c.macos_test_gestures(self.surface, id, &result)) return .{};
        return result;
    }

    pub fn gestureValue(self: *MacosBackend, id: u32) f32 {
        const timeline = if (self.offscreen and self.engine_ptr != null) &self.engine_ptr.?.test_timeline else &self.timeline;
        return timeline.valueOf(id);
    }

    pub fn testPasteLimit(self: *MacosBackend, id: u32) ?u64 {
        return std.math.cast(u64, macos_c.macos_test_paste_limit(self.surface, id));
    }

    pub fn focusCovered(self: *MacosBackend, node: u32) bool {
        return macos_c.macos_test_covered(self.surface, node) != 0;
    }

    pub fn modalStop(self: *MacosBackend, root: u32, from: u32, reverse: bool, initial: bool) u32 {
        return macos_c.macos_test_modal_stop(self.surface, root, from, @intFromBool(reverse), @intFromBool(initial));
    }

    pub fn dialogMatches(self: *MacosBackend, root: u32, json: []const u8) bool {
        return macos_c.macos_test_dialog(self.surface, root, json.ptr, json.len) != 0;
    }

    pub fn labelMatches(self: *MacosBackend, id: u32, text: []const u8) bool {
        return macos_c.macos_test_label(self.surface, id, text.ptr, text.len) != 0;
    }

    pub fn testChoice(self: *MacosBackend, id: u32, key: u8, expected: u32) !void {
        if (macos_c.macos_test_choice(self.surface, id, key) != expected) return error.NativeChoiceMismatch;
    }

    pub fn testKey(self: *MacosBackend, stroke: core.keymap.Stroke, focus: core.keymap.Focus, repeat: bool, expected: core.keymap.Match, focused: u32, out: *[2]core.ops.KeyTransition, typed: *u32) !void {
        const result = macos_c.macos_test_key(self.surface, focus.root, stroke.key, stroke.mods, @intFromBool(focus.editing), @intFromBool(focus.control), @intFromBool(focus.covered), @intFromBool(repeat), focused, out, typed);
        if (result >> 1 != expected.id or (result & 1 != 0) != expected.consume) return error.NativeKeyMismatch;
    }

    fn onFocusCb(userdata: ?*anyopaque, node_id: u32, focused: u8) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .focus = .{ .id = node_id, .focused = focused != 0, .pointer = focused == 2 } });
    }

    fn onInputCb(userdata: ?*anyopaque, node_id: u32, text: ?[*]const u8, len: usize, kind: u8) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| {
            const slice: []const u8 = if (text != null and len > 0) text.?[0..len] else "";
            if (self.offscreen) self.test_surface_events = true;
            if (kind == 253 or kind == 254) { // NshKeepCell, NshReleaseCell
                eng.postSurfaceEvent(self.generation, .{ .keep_selection = .{ .cell = node_id, .keep = kind == 253 } });
                return;
            }
            const action: ?ops.InputAction = switch (kind) {
                0 => null,
                1 => .submit,
                else => std.enums.fromInt(ops.InputAction, kind) orelse return,
            };
            eng.postSurfaceEvent(self.generation, .{ .input_change = .{ .id = node_id, .action = action, .text = eng.alloc.dupe(u8, slice) catch return } });
        }
    }

    fn onFrameCb(userdata: ?*anyopaque) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .frame);
    }

    export fn nsh_input_scroll(userdata: ?*anyopaque, id: u32, y: f32, viewport: f32, content: f32) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| {
            eng.postSurfaceEvent(self.generation, .{ .scroll = .{ .id = id, .offset_y = y, .viewport_h = viewport, .content_height = content } });
            if (self.offscreen) self.test_surface_events = true;
        }
    }

    fn onScrollCb(userdata: ?*anyopaque, node_id: u32, offset_y: f32, viewport_h: f32, x: f32, scale: f32) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.offscreen) self.test_surface_events = true;
        if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .scroll = .{ .id = node_id, .offset_y = offset_y, .viewport_h = viewport_h, .offset_x = x, .scale = scale } });
    }

    export fn nsh_pull_drag(pull: *core.scroll.Pull, config: *const core.scroll.Settings, y: f32) f32 {
        return pull.drag(config.*, y);
    }

    export fn nsh_pull_release(pull: *core.scroll.Pull, config: *const core.scroll.Settings) bool {
        return pull.release(config.*);
    }

    export fn nsh_sticky_shift(userdata: ?*anyopaque, range: *const core.list.Sticky, offset: f32) f32 {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const timeline = if (self.offscreen and self.engine_ptr != null) &self.engine_ptr.?.test_timeline else &self.timeline;
        return range.shift(offset, if (range.binding != 0) timeline.valueOf(range.binding) else 0);
    }

    export fn nsh_drive_scroll(userdata: ?*anyopaque, id: u32, value: f32) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const timeline = if (self.offscreen and self.engine_ptr != null) &self.engine_ptr.?.test_timeline else &self.timeline;
        if (!timeline.drive(id, value)) return;
        self.drawAnimations(timeline, null);
        if (!self.offscreen) self.animationReplies();
    }

    export fn nsh_route_wheel(latch: *core.wheel.Latch, input: core.scroll.Input, began: bool, now: f64, alive: bool, x: f32, y: f32, target: u32, config: ?*const core.gesture.Config, control: bool) u32 {
        const horizontal = @abs(x) > @abs(y);
        const along = control or config == null or !config.?.gated or config.?.activation.alongWheel(horizontal);
        return latch.route(input, began, now, alive, x != 0 or y != 0, horizontal, if (along) target else 0);
    }

    export fn nsh_wheel_glide(track: *core.wheel.Track, now: f64, pos: f32, target: f32) void {
        track.glide(now, pos, target);
    }

    export fn nsh_wheel_sample(track: *core.wheel.Track, now: f64) f32 {
        return track.sample(now);
    }

    export fn nsh_wheel_snap(track: *core.wheel.Track, snap: *const core.wheel.Snap, points: ?[*]const f32, len: usize, now: f64, offset: f32, velocity: f32, total: f32, viewport: f32, maximum: f32) void {
        const direction: f32 = if (@abs(total) >= 1) std.math.copysign(@as(f32, 0.6), total) else 0;
        const target = snap.target(if (points) |ptr| ptr[0..len] else &.{}, offset, velocity, direction, viewport, maximum);
        track.snap(now, offset, target, velocity);
    }

    export fn nsh_wheel_update(state: *core.scroll.Wheel, input: core.scroll.Input) u8 {
        return state.transition(input);
    }

    export fn nsh_scroll_phases(userdata: ?*anyopaque, id: u32, mask: u8, x: f32, y: f32) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        const eng = self.engine_ptr orelse return;
        for ([_]ops.ScrollPhase{ .onMomentumEnd, .onScrollDragEnd, .onScrollDragStart, .onMomentumStart, .onRefresh, .onScrollEnd }) |phase| {
            if (mask & phase.mask() != 0) eng.postSurfaceEvent(self.generation, .{ .scroll_signal = .{ .id = id, .phase = phase, .x = x, .y = y } });
        }
        if (self.offscreen) self.test_surface_events = true;
    }

    export fn nsh_macos_backing_scale(userdata: ?*anyopaque, ratio: f32) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (!self.offscreen) if (self.engine_ptr) |eng| eng.postSurfaceEvent(self.generation, .{ .pixel_ratio = ratio });
    }

    fn onResizeCb(userdata: ?*anyopaque, w: f32, h: f32) callconv(.c) void {
        const self: *MacosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postEvent(.{ .resize = .{ .w = w, .h = h } });
    }
};
