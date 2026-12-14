//! iOS UIKit + CoreText backend implementing `TextEngine` and `MountSink`.
//!
//! Reuses 100% of `src/core/`, `src/base/`, `src/js/`, `src/tsx/`, and `apple_text.zig` / `text_coretext.m`.

const std = @import("std");
const mini_nsh = @import("mini_nsh");
const core = mini_nsh.core;
const ops = core.ops;
const mount = core.mount;
const Engine = core.engine.Engine;

pub const AppleTextEngine = @import("apple_text.zig").AppleTextEngine;

const ios_c = struct {
    const NshIosSurface = opaque {};
    const NshIosReadyCb = *const fn (?*anyopaque, *NshIosSurface, f32, f32) callconv(.c) void;
    const NshIosPressCb = *const fn (?*anyopaque, u32) callconv(.c) void;
    const NshIosActiveCb = *const fn (?*anyopaque, u32, u8) callconv(.c) void;
    const NshIosFocusCb = *const fn (?*anyopaque, u32, u8) callconv(.c) void;
    const NshIosInputCb = *const fn (?*anyopaque, u32, ?[*]const u8, usize) callconv(.c) void;
    const NshIosScrollCb = *const fn (?*anyopaque, u32, f32, f32) callconv(.c) void;
    const NshIosResizeCb = *const fn (?*anyopaque, f32, f32) callconv(.c) void;
    const NshIosMainFn = *const fn (?*anyopaque) callconv(.c) void;

    extern fn ios_run_app(
        argc: c_int,
        argv: [*][*:0]u8,
        userdata: ?*anyopaque,
        on_ready: NshIosReadyCb,
        on_press: NshIosPressCb,
        on_active: NshIosActiveCb,
        on_focus: NshIosFocusCb,
        on_input: NshIosInputCb,
        on_scroll: NshIosScrollCb,
        on_resize: NshIosResizeCb,
    ) c_int;
    extern fn ios_view_create(surface: *NshIosSurface, node_id: u32, tag: u8) void;
    extern fn ios_view_insert(surface: *NshIosSurface, parent_id: u32, child_id: u32, before_id: u32, has_before: u8) void;
    extern fn ios_view_remove(surface: *NshIosSurface, node_id: u32) void;
    extern fn ios_view_delete(surface: *NshIosSurface, node_id: u32) void;
    extern fn ios_view_set_frame(surface: *NshIosSurface, node_id: u32, x: f32, y: f32, w: f32, h: f32, transition_ms: u16) void;
    extern fn ios_view_set_visual(
        surface: *NshIosSurface,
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
        transition_ms: u16,
    ) void;
    extern fn ios_view_set_image(surface: *NshIosSurface, node_id: u32, src: ?[*]const u8, len: usize, fit: u8) void;
    extern fn ios_view_set_text(
        surface: *NshIosSurface,
        node_id: u32,
        ct_frame_retained: ?*anyopaque,
        content_x: f32,
        content_y: f32,
        content_w: f32,
        content_h: f32,
    ) void;
    extern fn ios_view_set_events(
        surface: *NshIosSurface,
        node_id: u32,
        listen_press: u8,
        listen_input: u8,
        listen_scroll: u8,
        track_active: u8,
        track_focus: u8,
        disabled: u8,
    ) void;
    extern fn ios_view_set_input_value(surface: *NshIosSurface, node_id: u32, text: ?[*]const u8, len: usize) void;
    extern fn ios_view_set_input_placeholder(surface: *NshIosSurface, node_id: u32, text: ?[*]const u8, len: usize) void;
    extern fn ios_view_set_input_max_length(surface: *NshIosSurface, node_id: u32, max_length: u32) void;
    extern fn ios_view_set_input_style(surface: *NshIosSurface, node_id: u32, r: f32, g: f32, b: f32, a: f32, font_size: f32) void;
    extern fn ios_view_set_scroll_offset(surface: *NshIosSurface, node_id: u32, y: f32) void;
    extern fn ios_view_set_scroll_content_size(surface: *NshIosSurface, node_id: u32, width: f32, height: f32) void;
    extern fn ios_view_set_hidden(surface: *NshIosSurface, node_id: u32, hidden: u8) void;
    extern fn ios_request_frame(surface: *NshIosSurface, callback: NshIosMainFn) void;
    extern fn ios_dispatch_main(fn_ptr: NshIosMainFn, ctx: ?*anyopaque) void;
};

pub const ReadyFn = *const fn (backend: *IosBackend, width: f32, height: f32) void;

pub const IosBackend = struct {
    alloc: std.mem.Allocator,
    surface: ?*ios_c.NshIosSurface = null,
    engine_ptr: ?*Engine = null,
    on_ready: ReadyFn,
    pending_mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
    pending_batches: std.ArrayList(mount.MountBatch) = .empty,
    drain_scheduled: bool = false,
    closed: bool = false,

    pub fn runApp(alloc: std.mem.Allocator, on_ready: ReadyFn) !void {
        const b = try alloc.create(IosBackend);
        b.* = .{
            .alloc = alloc,
            .on_ready = on_ready,
        };
        var arg0 = [_:0]u8{ 'm', 'i', 'n', 'i', '-', 'n', 's', 'h' };
        var argv = [_][*:0]u8{&arg0};
        _ = ios_c.ios_run_app(
            1,
            &argv,
            b,
            onReadyCb,
            onPressCb,
            onActiveCb,
            onFocusCb,
            onInputCb,
            onScrollCb,
            onResizeCb,
        );
    }

    pub fn deinit(self: *IosBackend) void {
        var te = AppleTextEngine{};
        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        self.closed = true;
        for (self.pending_batches.items) |*batch| {
            batch.deinit(te.engine());
        }
        self.pending_batches.deinit(self.alloc);
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);
        self.alloc.destroy(self);
    }

    pub fn attachEngine(self: *IosBackend, eng: *Engine) void {
        eng.core.paced_lists = true;
        self.engine_ptr = eng;
    }

    pub fn sink(self: *IosBackend) mount.MountSink {
        return .{
            .ptr = self,
            .vtable = &.{ .submit = submitImpl },
        };
    }

    fn submitImpl(ptr: *anyopaque, batch: mount.MountBatch) void {
        const self: *IosBackend = @ptrCast(@alignCast(ptr));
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
        const should_schedule = !self.drain_scheduled;
        if (should_schedule) {
            self.drain_scheduled = true;
        }
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);

        if (should_schedule) {
            ios_c.ios_dispatch_main(drainOnMainThread, self);
        }
    }

    fn drainOnMainThread(ctx: ?*anyopaque) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(ctx.?));

        _ = std.c.pthread_mutex_lock(&self.pending_mu);
        self.drain_scheduled = false;
        if (self.closed) {
            _ = std.c.pthread_mutex_unlock(&self.pending_mu);
            return;
        }
        var local = self.pending_batches;
        self.pending_batches = .empty;
        _ = std.c.pthread_mutex_unlock(&self.pending_mu);
        defer local.deinit(self.alloc);

        var te = AppleTextEngine{};
        const surface = self.surface orelse {
            for (local.items) |*batch| {
                batch.deinit(te.engine());
            }
            return;
        };

        for (local.items) |*batch| {
            for (batch.items) |*item| {
                switch (item.*) {
                    .component, .editor, .request_focus, .haptic, .ref_command, .accessibility_data, .inline_copy, .choice_value => {}, // macOS providers only
                    // These mount operations have no UIKit consumer yet.
                    .key_capture, .key_listeners, .hit_slop, .hit_overflow, .gesture => {},
                    .transform, .keyframes, .image_position, .video_fit => {},
                    .edit_colors, .input_options => {},
                    .create => |c| ios_c.ios_view_create(surface, c.id, @backingInt(c.tag)),
                    .insert => |ins| ios_c.ios_view_insert(
                        surface,
                        ins.parent,
                        ins.child,
                        ins.before orelse 0,
                        @intFromBool(ins.before != null),
                    ),
                    .remove => |rem| ios_c.ios_view_remove(surface, rem.id),
                    .delete => |del| ios_c.ios_view_delete(surface, del.id),
                    .frame => |f| ios_c.ios_view_set_frame(surface, f.id, f.rect.x, f.rect.y, f.rect.w, f.rect.h, f.transition_ms),
                    .visual_style => |vs| {
                        const bg = vs.style.bg orelse ops.Color.transparent;
                        const bc = vs.style.border_color orelse ops.Color.transparent;
                        ios_c.ios_view_set_visual(
                            surface,
                            vs.id,
                            @intFromBool(vs.style.bg != null),
                            bg.r,
                            bg.g,
                            bg.b,
                            bg.a,
                            @intFromBool(vs.style.border_color != null),
                            bc.r,
                            bc.g,
                            bc.b,
                            bc.a,
                            vs.style.border_width,
                            vs.style.corner_radius,
                            vs.style.opacity,
                            vs.style.transition_ms,
                        );
                    },
                    .text => |*t| {
                        const frame_ptr = t.layout;
                        t.layout = null;
                        ios_c.ios_view_set_text(
                            surface,
                            t.id,
                            frame_ptr,
                            t.content_rect.x,
                            t.content_rect.y,
                            t.content_rect.w,
                            t.content_rect.h,
                        );
                    },
                    .events => |ev| ios_c.ios_view_set_events(
                        surface,
                        ev.id,
                        @intFromBool(ev.mask.press),
                        @intFromBool(ev.mask.input_change),
                        @intFromBool(ev.mask.scroll),
                        @intFromBool(ev.track_active),
                        @intFromBool(ev.track_focus),
                        @intFromBool(ev.disabled),
                    ),
                    .image => |im| {
                        const p: ?[*]const u8 = if (im.src.len > 0) im.src.ptr else null;
                        ios_c.ios_view_set_image(surface, im.id, p, im.src.len, @backingInt(im.fit));
                    },
                    .input_value => |iv| {
                        const p: ?[*]const u8 = if (iv.value.len > 0) iv.value.ptr else null;
                        ios_c.ios_view_set_input_value(surface, iv.id, p, iv.value.len);
                    },
                    .input_placeholder => |ip| {
                        const p: ?[*]const u8 = if (ip.text.len > 0) ip.text.ptr else null;
                        ios_c.ios_view_set_input_placeholder(surface, ip.id, p, ip.text.len);
                    },
                    .input_max_length => |ml| ios_c.ios_view_set_input_max_length(surface, ml.id, ml.max_length),
                    .input_style => |is| ios_c.ios_view_set_input_style(
                        surface,
                        is.id,
                        is.text_color.r,
                        is.text_color.g,
                        is.text_color.b,
                        is.text_color.a,
                        is.font_size,
                    ),
                    .sticky, .scroll_policy => {},
                    .scroll_offset => |offset| ios_c.ios_view_set_scroll_offset(surface, offset.id, offset.y),
                    .scroll_content_size => |scs| ios_c.ios_view_set_scroll_content_size(
                        surface,
                        scs.id,
                        scs.size.w,
                        scs.size.h,
                    ),
                    .hidden => |h| ios_c.ios_view_set_hidden(surface, h.id, @intFromBool(h.hidden)),
                }
            }

            if (batch.stats.deferred_rows > 0) ios_c.ios_request_frame(surface, onFrameCb);
            batch.deinit(te.engine());
        }
    }

    fn onReadyCb(userdata: ?*anyopaque, surface: *ios_c.NshIosSurface, w: f32, h: f32) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        self.surface = surface;
        self.on_ready(self, w, h);
    }

    fn onPressCb(userdata: ?*anyopaque, node_id: u32) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postEvent(.{ .press = .{ .id = node_id } });
    }

    fn onActiveCb(userdata: ?*anyopaque, node_id: u32, pressed: u8) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postEvent(.{ .press = .{ .id = node_id, .kind = if (pressed != 0) .down else .up } });
    }

    fn onFocusCb(userdata: ?*anyopaque, node_id: u32, focused: u8) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postEvent(.{ .focus = .{ .id = node_id, .focused = focused != 0 } });
    }

    fn onInputCb(userdata: ?*anyopaque, node_id: u32, text: ?[*]const u8, len: usize) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| {
            const slice: []const u8 = if (text != null and len > 0) text.?[0..len] else "";
            eng.postInputChangeCopy(node_id, slice);
        }
    }

    fn onFrameCb(userdata: ?*anyopaque) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postEvent(.frame);
    }

    fn onScrollCb(userdata: ?*anyopaque, node_id: u32, offset_y: f32, viewport_h: f32) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postEvent(.{ .scroll = .{ .id = node_id, .offset_y = offset_y, .viewport_h = viewport_h } });
    }

    fn onResizeCb(userdata: ?*anyopaque, w: f32, h: f32) callconv(.c) void {
        const self: *IosBackend = @ptrCast(@alignCast(userdata.?));
        if (self.engine_ptr) |eng| eng.postEvent(.{ .resize = .{ .w = w, .h = h } });
    }
};
