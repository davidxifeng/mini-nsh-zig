//! Zig bridge over QuickJS-NG (`src/js/qjs_shim.{h,c}`).
//!
//! Bridges the `"nsh"` ES module directly to `core.reactive.Graph` and `core.Core`:
//! - JS `signal()` creates a `Signal(u64)` version counter in Zig `Graph`.
//! - JS `effect()` registers an effect in Zig `Graph` that calls back into QuickJS.
//! - JS UI calls (`createView`, `setStyle`, `setText`, `onPress`, ...) decode flat C structs
//!   and push `ops.Op` directly into `Core.pushOp(...)` with ZERO JSON serialization.

const std = @import("std");
const children = @import("children.zig");
const PluginTasks = @import("plugin_tasks.zig");
const files = @import("files.zig");
const project = @import("project.zig");
const core = @import("../core/root.zig");
const ops = core.ops;
const reactive = core.reactive;
const Core = core.Core;
const UiContext = core.ui.UiContext;

pub const Directories = @import("../core/file_access.zig").Directories;
pub const Storage = @import("storage.zig");
extern fn qjs_host_deliver(rt: *NshQjsRuntime, event: [*]const u8, len: usize, json: [*]const u8, size: usize) bool;
extern fn qjs_host_defer(out: *anyopaque) ?*anyopaque;
extern fn qjs_host_finish(promise: *anyopaque, code: ?[*:0]const u8, data: ?[*]const u8, len: usize) void;
extern fn qjs_host_response(out: *anyopaque, json: [*]const u8, len: usize) bool;
extern fn qjs_storage_change(rt: *NshQjsRuntime, through: u32, key: ?[*]const u8, kl: usize, value: ?[*]const u8, vl: usize) void;
extern fn qjs_storage_string(out: *anyopaque, index: c_int, bytes: [*]const u8, len: usize) bool;
extern fn qjs_system_dark() bool;
extern fn qjs_system_locale(rt: *NshQjsRuntime, tag: [*]const u8, len: usize) void;
const NshQjsRuntime = opaque {};
extern fn qjs_native_bind(rt: *NshQjsRuntime, module: [*:0]const u8, name: [*:0]const u8, adapter: *NativeAdapter) bool;

/// The adapter and its context must live through runtime teardown. The
/// arguments are a JSON array. A null slice returns JS undefined.
pub const NativeAdapter = struct {
    ptr: *anyopaque,
    invoke: *const fn (*anyopaque, std.mem.Allocator, []const u8, []const u8) anyerror!?[]const u8,
};

export fn nsh_adapter_invoke(adapter: *NativeAdapter, name: [*:0]const u8, args: [*]const u8, len: usize, out: *anyopaque) ?[*:0]const u8 {
    var arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    defer arena.deinit();
    const result = adapter.invoke(adapter.ptr, arena.allocator(), std.mem.span(name), args[0..len]) catch |err| return @errorName(err).ptr;
    if (result) |json| _ = qjs_host_response(out, json.ptr, json.len);
    return null;
}

export fn nsh_grant_user_file(userdata: ?*anyopaque, path: [*]const u8, len: usize) void {
    const rt = QuickJsRuntime.fromPtr(userdata);
    rt.file_service.grantUserFile(rt.alloc, rt.dirs, path[0..len]);
}

// Pass host boundaries and declarations separately. NSH checks both for each
// file, including after resolving symlinks. Never expose anchors via systemInfo.
const NativeReadRoot = *const fn (*anyopaque, bool, [*]const u8, usize) callconv(.c) bool;
export fn nsh_native_read_roots(userdata: ?*anyopaque, context: *anyopaque, add: NativeReadRoot) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    const assets = rt.core.assets orelse return true;
    const rules = (assets.file_rules orelse return true).value;
    if (rules.read.len == 0) return true;
    for (rt.dirs.boundaries()) |boundary| {
        const root = boundary orelse continue;
        if (!add(context, true, root.ptr, root.len)) return false;
    }
    var arena = std.heap.ArenaAllocator.init(rt.alloc);
    defer arena.deinit();
    for (rules.read) |rule| {
        const root = (rt.dirs.expandRule(arena.allocator(), rule) catch return false) orelse continue;
        if (!add(context, false, root.ptr, root.len)) return false;
    }
    return true;
}

export fn nsh_native_main_task(userdata: ?*anyopaque, ptr: *anyopaque, finish: *const fn (*anyopaque, bool) callconv(.c) void) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    const tree = rt.core;
    if (rt.closing) return false;
    PluginTasks.enqueue(&rt.plugin_tasks, tree.alloc, &tree.main_tasks, .{ .ptr = ptr, .finish = finish }) catch return false;
    return true;
}

export fn nsh_haptic(userdata: ?*anyopaque, kind: u32) bool {
    if (kind >= @typeInfo(ops.Haptic).@"enum".field_names.len) return false;
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .haptic = @fromBackingInt(@intCast(kind)) }) catch return false;
    return true;
}

export fn nsh_native_action(userdata: ?*anyopaque, raw: u32, data: [*]const u8, len: usize, extra: [*]const u8, extra_len: usize) bool {
    return nativeCommand(userdata, raw, data[0..len], extra[0..extra_len], .discard);
}

export fn nsh_native_request(userdata: ?*anyopaque, raw: u32, data: [*]const u8, len: usize, extra: [*]const u8, extra_len: usize, context: *anyopaque, token: u32, answer: @import("desktop.zig").Answer) bool {
    if (raw == 6) {
        const rt = QuickJsRuntime.fromPtr(userdata);
        rt.desktop.closeAlert(rt, context, token) catch return false;
        return true;
    }
    return nativeCommand(userdata, raw, data[0..len], extra[0..extra_len], .{ .native = .{ .context = context, .token = token, .answer = answer } });
}

fn nativeCommand(userdata: ?*anyopaque, raw: u32, data: []const u8, extra: []const u8, recipient: @import("desktop.zig").Recipient) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    const op: core.desktop.Op = switch (raw) {
        0 => .write_text,
        1 => .write_item,
        2 => .write_image,
        3 => .dismiss_keyboard,
        4 => .announce,
        5 => .alert,
        else => return false,
    };
    rt.desktop.start(rt, QuickJsRuntime.next_task.fetchAdd(1, .monotonic), recipient, op, data, extra) catch return false;
    return true;
}

export fn nsh_observe_list(userdata: ?*anyopaque, id: u32, item: f32, area: f32) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .observe_list = .{ .id = id, .item = item, .area = area } }) catch return false;
    return true;
}

export fn nsh_snap_offsets(userdata: ?*anyopaque, id: u32, data: ?[*]const f32, len: usize) bool {
    const offsets = if (data) |ptr| ptr[0..len] else &.{};
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .scroll_config = .{ .id = id, .field = .snapToOffsets, .value = 0, .offsets = offsets } }) catch return false;
    return true;
}

export fn nsh_scroll_vector(userdata: ?*anyopaque, id: u32, field: core.scroll.Field, vector: *const core.scroll.Insets) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .scroll_config = .{ .id = id, .field = field, .value = 0, .vector = vector.* } }) catch return false;
    return true;
}

export fn nsh_scroll_config(userdata: ?*anyopaque, id: u32, field: core.scroll.Field, value: f32, binding: u32) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .scroll_config = .{ .id = id, .field = field, .value = value, .binding = binding } }) catch return false;
    return true;
}

export fn nsh_scroll_zoom(userdata: ?*anyopaque, id: u32, field: u8, scale: f32, x: f32, y: f32, animated: bool) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .zoom = .{
        .id = id,
        .field = switch (field) {
            0 => .minimum,
            1 => .maximum,
            2 => .scale,
            4 => .pinch,
            5 => .bounce,
            6 => .center,
            else => .to,
        },
        .target = .{ .scale = scale, .x = if (std.math.isFinite(x)) x else null, .y = if (std.math.isFinite(y)) y else null },
        .animated = animated,
    } }) catch return false;
    return true;
}

export fn nsh_reveal(userdata: ?*anyopaque, id: u32, vertical: u8, horizontal: u8, animated: bool) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .reveal = .{
        .id = id,
        .vertical = @fromBackingInt(vertical),
        .horizontal = @fromBackingInt(horizontal),
        .animated = animated,
    } }) catch return false;
    return true;
}

export fn nsh_scroll_to(userdata: ?*anyopaque, id: u32, mode: u8, index: u32, position: f32, offset: f32, animated: bool) bool {
    const target: ops.ScrollTarget = switch (mode) {
        1 => .{ .aligned = .{ .index = index, .position = std.math.clamp(position, 0, 1), .offset = offset } },
        3 => .end,
        else => .{ .pixel = offset },
    };
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .scroll_to = .{ .id = id, .target = target, .x = if (mode == 0) position else null, .animated = animated } }) catch return false;
    return true;
}

// Share the host's utility parser and theme dependencies with TextKit.
// Only fields used for editor parts, inline text and badges cross this boundary.
export fn nsh_editor_style(userdata: ?*anyopaque, bytes: [*]const u8, len: usize, colors: *[2]u32, metrics: *[5]f32) u8 {
    const rt = QuickJsRuntime.fromPtr(userdata);
    const parsed = core.tailwind.parseWithTheme(bytes[0..len], &rt.core.theme);
    if (parsed.uses_theme) {
        _ = rt.theme_version.get();
        _ = rt.scheme_version.get();
    }
    const style = parsed.style;
    var mask: u8 = 0;
    const values = [_]?ops.Color{ if (parsed.has_text_color) style.text_color else null, style.bg };
    for (values, 0..) |value, i| {
        const c = value orelse continue;
        var rgba: u32 = 0;
        for ([_]f32{ c.r, c.g, c.b, c.a }) |v| rgba = (rgba << 8) | @as(u32, @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255)));
        colors[i] = rgba;
        mask |= @as(u8, 1) << @intCast(i);
    }
    metrics.* = .{ style.padding.left, style.padding.top, style.corner_radius, @floatFromInt(@intFromBool(style.font_bold)), if (style.width == .px) style.width.px else 0 };
    return mask;
}

export fn nsh_editor_available(userdata: ?*anyopaque) bool {
    const sink = QuickJsRuntime.fromPtr(userdata).sink orelse return false;
    return sink.vtable.native_editor;
}

export fn nsh_editor_update(userdata: ?*anyopaque, id: u32, value: bool, bytes: [*]const u8, len: usize) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .editor = .{
        .id = id,
        .value = value,
        .data = bytes[0..len],
    } }) catch return false;
    return true;
}

export fn nsh_notifications_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("notifications.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_links_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("links.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_address_valid(url: [*]const u8, len: usize) bool {
    core.desktop.checkAddress(url[0..len]) catch return false;
    return true;
}

export fn nsh_image_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("image.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_image_ready(userdata: ?*anyopaque, id: u32, preview: bool, revision: u32, denied: bool, data: ?[*]const u8, count: usize, w: f64, h: f64) void {
    const rt = QuickJsRuntime.fromPtr(userdata);
    rt.core.finishImage(id, preview, revision, denied, if (data) |bytes| bytes[0..count] else &.{}, .{ w, h });
}

// Borrow only resident data. The recorder copies it before returning to JS,
// so an offscreen render never needs a runtime or a live image cache.
export fn nsh_canvas_image_bytes(userdata: ?*anyopaque, src: [*]const u8, len: usize, count: *usize) ?[*]const u8 {
    const app = QuickJsRuntime.fromPtr(userdata).core;
    const url = src[0..len];
    const asset = if (app.images.get(url)) |entry|
        entry.asset
    else if (std.mem.startsWith(u8, url, "asset:/"))
        (app.assets orelse return null).image(url, 1) orelse return null
    else
        return null;
    count.* = asset.bytes.len;
    return asset.bytes.ptr;
}

export fn nsh_image_info(userdata: ?*anyopaque, src: [*]const u8, len: usize, bytes: ?[*]const u8, count: usize, result: *[2]f64) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    const url = src[0..len];
    if (rt.core.images.get(url)) |entry| {
        result.* = entry.size;
        return true;
    }
    const data = (bytes orelse return nsh_document_size(userdata, src, len, result))[0..count];
    const name = std.mem.sliceTo(url, '?');
    const dims = @import("assets.zig").size(name, data) catch return false;
    result.* = .{ dims.width, dims.height };
    if (!std.mem.startsWith(u8, url, "blob:") and !std.mem.startsWith(u8, url, "data:"))
        rt.core.images.put(rt.core.alloc, url, data, result.*) catch {};
    return true;
}

export fn nsh_document_size(userdata: ?*anyopaque, src: [*]const u8, len: usize, result: *[2]f64) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    const size = @import("assets.zig").documentSize(rt.alloc, rt.core.assets, src[0..len]) orelse return false;
    result.* = .{ size.width, size.height };
    return true;
}

export fn nsh_rich_text(userdata: ?*anyopaque, id: u32, ptr: [*]const u8, len: usize, runs: [*]const ops.TextRun, count: usize) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .set_text = .{
        .id = id,
        .text = ptr[0..len],
        .runs = runs[0..count],
    } }) catch return false;
    return true;
}

// A custom inline renderer may return either Text or a regular view.
// Specialize only a fresh text root, before it reaches Taffy or AppKit.
// Never alter the shared template or a previously attached node.
export fn nsh_inline_span(userdata: ?*anyopaque, id: u32) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    const pending = rt.core.pending_ops.items;
    var i = pending.len;
    while (i != 0) {
        i -= 1;
        switch (pending[i]) {
            .insert => |ins| if (ins.child == id) return false,
            .create => |*c| {
                if (c.id != id) continue;
                if (c.tag != .text) return false;
                c.tag = .span;
                return true;
            },
            .create_template => |*t| {
                if (t.id != id) continue;
                if (t.template.nodes.len != 1 or t.template.nodes[0].text == null) return false;
                t.as_span = true;
                return true;
            },
            else => {},
        }
    }
    return false;
}

export fn nsh_markdown(userdata: ?*anyopaque, builder: *anyopaque, text: [*]const u8, len: usize, flags: u32, ext: ?[*]const u8, n: usize) bool {
    if (@import("builtin").os.tag != .macos) return false;
    const rt = QuickJsRuntime.fromPtr(userdata);
    rt.core.markdown_bytes +|= len;
    var arena = std.heap.ArenaAllocator.init(rt.alloc);
    defer arena.deinit();
    @import("markdown.zig").parse(arena.allocator(), builder, text[0..len], flags, if (ext) |p| p[0..n] else "") catch return false;
    return true;
}

export fn nsh_decimal_round(digits: [*]const u8, n: usize, point: i32, min: i32, max: i32, out: [*]u8, capacity: usize) usize {
    const result = @import("decimal.zig").round(out[0..capacity], digits[0..n], point, min, max) orelse return 0;
    if (result.ptr != out) @memmove(out[0..result.len], result);
    return result.len;
}

export fn nsh_intl_source(len: *usize) [*:0]const u8 {
    const source = "(function(){'use strict';\n" ++ @embedFile("intl_date.js") ++ "\nreturn " ++ @embedFile("intl.js") ++ "\n})()";
    len.* = source.len;
    return source.ptr;
}

export fn nsh_i18n_bundle(userdata: ?*anyopaque, len: *usize) ?[*]const u8 {
    const store = QuickJsRuntime.fromPtr(userdata).core.assets orelse return null;
    const bytes = store.i18n orelse return null;
    len.* = bytes.len;
    return bytes.ptr;
}

export fn nsh_test_device(userdata: ?*anyopaque) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    return rt.core.tasks.virtual_ns != null or rt.isolated;
}

const AppInfo = extern struct {
    ptr: [3]?[*]const u8 = @splat(null),
    len: [3]usize = @splat(0),
    build: f64 = -1,
    development: bool = true,
};
export fn nsh_app_info(userdata: ?*anyopaque, out: *AppInfo) void {
    out.* = .{};
    const store = QuickJsRuntime.fromPtr(userdata).core.assets orelse return;
    const meta = store.app_info orelse return;
    inline for (.{ "id", "name", "version" }, 0..) |key, i| {
        if (@field(meta.value, key)) |s| {
            out.ptr[i] = s.ptr;
            out.len[i] = s.len;
        }
    }
    if (meta.value.build) |n| out.build = @floatFromInt(n);
    out.development = meta.value.development;
}

export fn nsh_animation_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("animation.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_sample(userdata: ?*anyopaque, bytes: [*]const u8, len: usize, from: f64, rate: f64, out: [*]f64) c_int {
    const rt = QuickJsRuntime.fromPtr(userdata);
    var arena = std.heap.ArenaAllocator.init(rt.alloc);
    defer arena.deinit();
    const d = std.json.parseFromSliceLeaky(core.curve.Driver, arena.allocator(), bytes[0..len], .{}) catch return -1;
    if (!std.math.isFinite(rate) or !std.math.isFinite(from)) return -1;
    if (d.kind != .timing) return @intCast(core.curve.sample(d, from, rate, out[0..core.curve.max_samples]));
    const n: usize = @intFromFloat(std.math.clamp(rate, 0, core.curve.max_samples));
    for (0..n) |i| {
        out[i] = if (n == 1) d.easing.at(0) else d.easing.at(@as(f64, @floatFromInt(i)) / (rate - 1));
    }
    return @intCast(n);
}

export fn nsh_glass_parse(spec: *ops.Backdrop, str: [*]const u8, len: usize) void {
    spec.parseGlass(str[0..len]);
}

export fn nsh_keyframes_parse(spec: *core.keyframes.Spec, field: u8, str: [*]const u8, len: usize) void {
    spec.parse(field, str[0..len]);
}

export fn nsh_parse_clip(spec: *core.clip.Inset, raw: [*]const u8, len: usize) void {
    spec.* = core.clip.Inset.parse(raw[0..len]) orelse .{};
}

export fn nsh_transition_parse(spec: *core.transition.Spec, field: u8, str: [*]const u8, len: usize) void {
    spec.parse(field, str[0..len]);
}

export fn nsh_parse_font_arg(src: [*]const u8, len: usize, variant: bool) i32 {
    if (variant) return core.font_features.variant(src[0..len]) orelse return -1;
    return core.font_features.parse(src[0..len]) orelse return -1;
}

export fn nsh_vertical_align(out: *core.inline_box.Align, src: ?[*]const u8, len: usize, number: f32) void {
    if (src) |bytes| {
        out.* = core.inline_box.Align.parse(bytes[0..len], 16) orelse return;
    } else if (std.math.isFinite(number)) out.* = .{ .kind = .points, .value = number };
}

export fn nsh_font_no_kern(key: u16) bool {
    return core.font_features.noKern(key);
}
export fn nsh_font_settings(key: u16, mask: u8, out: [*]core.font_features.Entry) usize {
    return core.font_features.effective(key, mask, out);
}

export fn nsh_parse_filters(src: [*]const u8, len: usize, out: [*]core.filter.Filter, cap: usize) usize {
    return core.filter.parse(src[0..len], out[0..cap]) orelse 0;
}
export fn nsh_parse_gradients(src: [*]const u8, len: usize, out: [*]core.gradient.Stop, cap: usize) usize {
    return core.gradient.parse(src[0..len], out[0..cap]) orelse 0;
}

export fn nsh_cursor_key(src: [*]const u8, len: usize) u8 {
    return @backingInt(ops.Cursor.parse(src[0..len]));
}

export fn nsh_object_position(p: *ops.ObjectPosition, src: [*]const u8, len: usize) void {
    p.merge(ops.ObjectPosition.parse(src[0..len]) orelse return);
}

export fn nsh_parse_shadows(src: [*]const u8, len: usize, out: [*]core.shadow.Layer, cap: usize) usize {
    return core.shadow.parse(src[0..len], out[0..cap]) orelse 0;
}

const grid = @import("../core/grid.zig");

export fn nsh_transform_arg(t: *core.transform.Spec, group: u8, key: [*:0]const u8, ptr: [*]const u8, len: usize, animated: bool) void {
    t.parse(if (group < 4) @fromBackingInt(group) else .transform, std.mem.span(key), ptr[0..len], animated);
}

export fn nsh_grid_parse(input: *const grid.Input) ?*grid.Spec {
    return grid.Spec.init(std.heap.c_allocator, input) catch null;
}

export fn nsh_grid_release(spec: *grid.Spec) void {
    spec.release();
}

export fn nsh_parse_ratio(src: [*]const u8, len: usize, out: *f32) bool {
    const s = std.mem.trim(u8, src[0..len], " \t\r\n");
    out.* = if (std.mem.eql(u8, s, "auto")) 0 else @import("../core/css_flex.zig").ratio(s) orelse return false;
    return true;
}

export fn nsh_parse_flex(src: [*]const u8, len: usize, grow: *f32, shrink: *f32, kind: *u8, basis: *f32) bool {
    const value = @import("../core/css_flex.zig").parse(src[0..len]) orelse return false;
    grow.* = value.grow;
    shrink.* = value.shrink;
    kind.* = switch (value.basis) {
        .auto => 1,
        .px => 2,
        .percent => 3,
    };
    basis.* = switch (value.basis) {
        .auto => 0,
        .px, .percent => |n| n,
    };
    return true;
}

export fn nsh_parse_spacing(src: [*]const u8, len: usize, out: *f32) u8 {
    const term = core.css_space.parseTerm(src[0..len], false, 16) orelse return 0;
    out.* = term.value;
    return if (term.variable == .none) 1 else 2 + @as(u8, @backingInt(term.variable));
}

export fn nsh_parse_current(src: [*]const u8, len: usize, out: *core.css_color.Current) bool {
    out.* = core.css_color.Current.parseDynamic(src[0..len]) orelse return false;
    return true;
}
export fn nsh_parse_color(src: [*]const u8, len: usize, out: *[4]f32) bool {
    const rgba = core.css_color.parse(src[0..len]) orelse return false;
    const c = ops.Color.fromHex(@intCast(rgba >> 8), @as(f32, @floatFromInt(rgba & 255)) / 255);
    out.* = .{ c.r, c.g, c.b, c.a };
    return true;
}

export fn nsh_settle_ms(k: f64, damping: f64, mass: f64) f64 {
    return core.layout_animation.settleMs(k, damping, mass);
}

export fn nsh_tree_rows(ends: ?[*]const u32, n: usize, prev: ?[*]const u32, m: usize, out: ?[*]u32, len: usize) u32 {
    return core.tree.project(if (ends) |s| s[0..n] else &.{}, if (prev) |p| p[0..m] else &.{}, if (out) |o| o[0..len] else null);
}

export fn nsh_month_dates(page: u32, weekday: u32, data: *[42]u32) u32 {
    return core.calendar.grid(page, weekday, data);
}

export fn nsh_data_flags(ptr: ?*anyopaque, id: u32, flags: u16) void {
    QuickJsRuntime.fromPtr(ptr).core.pushOp(.{ .data_flags = .{ .id = id, .flags = flags } }) catch {};
}

export fn nsh_time_edit(editor: *core.time_field.Editor, action: u32) void {
    editor.edit(action);
}

export fn nsh_table_axis(axis: *core.data_table.Axis, starts: ?[*]const f64, count: usize) void {
    axis.update(if (starts) |s| s[0..count] else &.{});
}

export fn nsh_table_width(userdata: ?*anyopaque, text: [*]const u8, len: usize, font: f32, mono: bool) f32 {
    const metrics = QuickJsRuntime.fromPtr(userdata).core.text_metrics orelse return 0;
    return metrics.measure(text[0..len], &.{}, font, false, .{ .mono = @intFromBool(mono), .lines = 1 }, null).w;
}

export fn nsh_page_slots(data: [*]u32, len: usize, page: u32, total: u32, visible: u32) i32 {
    return @intCast(core.pagination.fill(data[0..len], page, total, visible) orelse return -1);
}

export fn nsh_emoji_count() usize {
    return core.emoji.count();
}

export fn nsh_emoji_record(id: u32, len: *usize) ?[*]const u8 {
    const text = core.emoji.record(id) orelse return null;
    len.* = text.len;
    return text.ptr;
}

export fn nsh_emoji_find(s: [*]const u8, len: usize, max: u32) i32 {
    return core.emoji.find(s[0..len], max) orelse return -1;
}

export fn nsh_emoji_rank(s: [*]const u8, len: usize, ranks: [*]u8, narrow: bool) void {
    core.emoji.rank(s[0..len], ranks[0..core.emoji.count()], narrow);
}

export fn nsh_emoji_collect(ranks: ?[*]const u8, mask: u32, max: u32, out: [*]u16) usize {
    const n = core.emoji.count();
    return core.emoji.collect(if (ranks) |r| r[0..n] else null, mask, max, out[0..n]);
}

export fn nsh_picker_color(model: *core.color_picker.Model, input: ?[*]const u8, len: usize, index: u32, a: f64, b: f64, result: *u32) bool {
    // Reject foreign or non-finite state before it can reach a byte cast.
    const values: *const [13]f64 = @ptrCast(model);
    for (values, [_]f64{ 255, 255, 255, 100, 360, 100, 100, 360, 100, 100, 100, 0.4, 360 }) |n, limit| {
        if (!std.math.isFinite(n) or n < -1e-6 or n > limit + 1e-6) return false;
    }
    const ok = if (input) |s| model.parse(s[0..len]) else if (index == 13) model.area(a, b) else model.edit(index, a);
    if (!ok) return false;
    result.* = model.pack();
    return true;
}

export fn nsh_carousel_layout(userdata: ?*anyopaque, id: u32, looping: bool, items: [*]core.carousel.Slide, len: usize) bool {
    return core.carousel.measure(QuickJsRuntime.fromPtr(userdata).core, id, looping, items[0..len]);
}

export fn nsh_toast_layout(items: [*]core.toast.Item, len: usize, peek: f64, gap: f64, step: f64, visible: u32, expanded: bool, bottom: bool) f64 {
    return core.toast.layout(items[0..len], peek, gap, step, visible, expanded, bottom);
}

export fn nsh_number_delta(step: f64, count: f64) f64 {
    return core.number_input.delta(step, count);
}

export fn nsh_number_text(storage: [*]u8, capacity: usize, src: [*]const u8, len: usize, edit: bool, value: f64, step: f64, clamped: bool) usize {
    const out = storage[0..capacity];
    const result = if (edit) core.number_input.normalize(out, src[0..len]) else core.number_input.format(out, value, src[0..len], step, clamped);
    return if (result) |s| blk: {
        if (s.ptr != storage) std.mem.copyForwards(u8, out[0..s.len], s);
        break :blk s.len;
    } else std.math.maxInt(usize);
}

export fn nsh_otp_edit(before: [*]const u8, n: usize, after: [*]const u8, m: usize, limit: u32, alpha: bool, storage: [*]u8, size: *usize) ?[*]const u8 {
    const result = core.otp.edit(before[0..n], after[0..m], limit, alpha, storage[0 .. n + @min(m, limit)]) orelse return null;
    size.* = result.len;
    return result.ptr;
}

export fn nsh_sheet_settle(data: [*]const f64, count: usize, height: f64, at: f64, velocity: f64, close: bool) i32 {
    return @intCast(core.sheet.settle(data[0..count], height, at, velocity, close) orelse return -1);
}

export fn nsh_resize_panels(data: [*]core.resizable.Panel, count: usize, index: u32, delta: f64) void {
    core.resizable.resize(data[0..count], index, delta);
}

export fn nsh_module_root(userdata: ?*anyopaque, len: *usize) ?[*]const u8 {
    const dirs = QuickJsRuntime.fromPtr(userdata).dirs;
    const root: []const u8 = dirs.plugin orelse dirs.module_root orelse return null;
    len.* = root.len;
    return root.ptr;
}

export fn nsh_base_bytecode(len: *usize) [*]const u8 {
    len.* = project.base_code.len;
    return project.base_code.ptr;
}

export fn nsh_pan_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("pan.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_touch_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("touch.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_canvas_font(text: [*]const u8, len: usize, result: *core.canvas_font.Font) bool {
    result.* = core.canvas_font.Font.parse(text[0..len]) orelse return false;
    return true;
}

const PathEmit = *const fn (*anyopaque, u8, *const [6]f32) callconv(.c) bool;
const PathSink = struct {
    ctx: *anyopaque,
    send: PathEmit,
    pub fn emit(self: @This(), kind: core.svg_path.Kind, args: []const f64) !void {
        var values: [6]f32 = @splat(0);
        for (args, 0..) |n, i| {
            values[i] = @floatCast(n);
            if (!std.math.isFinite(values[i])) return error.InvalidPath;
        }
        if (!self.send(self.ctx, @backingInt(kind), &values)) return error.OutOfMemory;
    }
};

const sankey = core.plot.sankey;
export fn nsh_plot_flows(opt: *const sankey.Options, nodes: [*]sankey.Row, n: usize, links: [*]sankey.Row, count: usize) bool {
    sankey.layout(std.heap.c_allocator, opt.*, nodes[0..n], links[0..count]) catch return false;
    return true;
}

export fn nsh_plot_tiles(ptr: [*]core.plot.Tile, n: usize) void {
    core.plot.squarify(ptr[0], ptr[1..n]);
}

export fn nsh_plot_shades(values: [*]f64, n: usize, stops: ?[*]const u32, count: usize) void {
    core.plot.shades(values[0..n], if (stops) |s| s[0..count] else &.{});
}

export fn nsh_plot_sector(params: *const [10]f64, samples: [*]core.plot.Outline, n: usize) u8 {
    return core.plot.sampleSector(params, samples[0..n]);
}

export fn nsh_plot_trace(ptr: [*]const core.plot.Sample, n: usize, curve: u32, area: bool, scale: f32, context: *anyopaque, write: PathEmit) bool {
    const sink = PathSink{ .ctx = context, .send = write };
    core.plot.trace(sink, ptr[0..n], switch (curve) {
        1 => .linear,
        2 => .step_after,
        else => .natural,
    }, area, scale) catch |err| return err != error.OutOfMemory;
    return true;
}

export fn nsh_svg_path(ptr: [*]const u8, len: usize, context: *anyopaque, write: PathEmit) bool {
    core.svg_path.parse(ptr[0..len], PathSink{ .ctx = context, .send = write }) catch |err| return err != error.OutOfMemory;
    return true;
}

export fn nsh_gpu_source(len: *usize) [*:0]const u8 {
    const source = "(() => {" ++ @embedFile("classes.js") ++ "return (" ++ @embedFile("gpu.js") ++ ")(" ++ @embedFile("canvas.js") ++ ")})()";
    len.* = source.len;
    return source.ptr;
}

const ProcessRules = @import("../core/process.zig").Rules;
fn processRules(rt: *QuickJsRuntime) ProcessRules {
    const store = rt.core.assets orelse return .{};
    return (store.process_rules orelse return .{}).value;
}

export fn nsh_process_start(userdata: ?*anyopaque, req: *children.Request) ?[*:0]const u8 {
    const rt = QuickJsRuntime.fromPtr(userdata);
    req.id = QuickJsRuntime.next_task.fetchAdd(1, .monotonic);
    return rt.children.start(rt, req, processRules(rt));
}

export fn nsh_process_control(userdata: ?*anyopaque, id: u64, op: u32, data: [*]const u8, len: usize) ?[*:0]const u8 {
    return QuickJsRuntime.fromPtr(userdata).children.control(id, op, data[0..len]);
}

export fn nsh_process_env(userdata: ?*anyopaque, name: [*]const u8, len: usize) bool {
    return processRules(QuickJsRuntime.fromPtr(userdata)).environment(name[0..len], false);
}

export fn nsh_process_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("process.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_http_source(len: *usize) [*:0]const u8 {
    const source = "(" ++ @embedFile("standard/http.js") ++ ")(" ++ @embedFile("standard/forms.js") ++ "," ++ @embedFile("standard/socket.js") ++ "," ++ @embedFile("standard/events.js") ++ "," ++ @embedFile("standard/streams.js") ++ ")";
    len.* = source.len;
    return source.ptr;
}

const NetworkRules = @import("../core/network.zig").Rules;
const no_http = NetworkRules{};

// The native session borrows only immutable archive data. It disconnects
// its delegate under lock before this VM and its Store are released.
export fn nsh_http_setup(userdata: ?*anyopaque, id: *u64, test_port: *i32) ?*const NetworkRules {
    const rt = QuickJsRuntime.fromPtr(userdata);
    id.* = QuickJsRuntime.next_task.fetchAdd(1, .monotonic);
    test_port.* = if (rt.isolated or rt.core.tasks.virtual_ns != null) rt.core.test_http_port else -1;
    if (rt.core.native_wake == null or rt.sink == null) return &no_http;
    const store = rt.core.assets orelse return null;
    if (store.desktop == null and store.network_config == null) return null;
    return &store.network;
}

export fn nsh_tcp_granted(rules: ?*const NetworkRules, host: [*:0]const u8, port: u16) bool {
    // NSH requires an explicit socket grant even for legacy workspaces
    // without a capabilities table.
    const policy = rules orelse return false;
    return policy.allowsSocket(std.mem.span(host), port);
}

export fn nsh_http_granted(rules: ?*const NetworkRules, method: [*:0]const u8, scheme: [*:0]const u8, host: [*:0]const u8, port: u16, path: [*:0]const u8) bool {
    const policy = rules orelse return true;
    return policy.allows(.{
        .method = std.mem.span(method),
        .scheme = std.mem.span(scheme),
        .host = std.mem.span(host),
        .port = port,
        .path = std.mem.span(path),
    });
}

export fn nsh_crypto_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("standard/crypto_runtime.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_codec_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("standard/codecs.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_valid_utf8(data: [*]const u8, len: usize) bool {
    return std.unicode.utf8ValidateSlice(data[0..len]);
}

// Called only after validation fails. Consume the longest valid prefix
// of a scalar per replacement, leaving a bad continuation for the next
// iteration. The caller reserves three bytes per input byte.
export fn nsh_repair_utf8(data: [*]const u8, len: usize, dest: [*]u8) usize {
    var i: usize = 0;
    var out: usize = 0;
    while (i < len) {
        const start = i;
        const lead = data[i];
        i += 1;
        const need: usize = switch (lead) {
            0...0x7f => 1,
            0xc2...0xdf => 2,
            0xe0...0xef => 3,
            0xf0...0xf4 => 4,
            else => 0,
        };
        while (i < len and i - start < need) : (i += 1) {
            const byte = data[i];
            if (byte < 0x80 or byte > 0xbf) break;
            if (i == start + 1 and switch (lead) {
                0xe0 => byte < 0xa0,
                0xed => byte > 0x9f,
                0xf0 => byte < 0x90,
                0xf4 => byte > 0x8f,
                else => false,
            }) break;
        }
        const part = if (i - start == need) data[start..i] else "\xef\xbf\xbd";
        @memcpy(dest[out..][0..part.len], part);
        out += part.len;
    }
    return out;
}

comptime {
    _ = @import("digest.zig");
}

extern fn qjs_rt_key(rt: *NshQjsRuntime, id: u32, key: u8) void;

export fn nsh_picker_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("picker.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_audio_wake_id() u64 {
    return QuickJsRuntime.next_task.fetchAdd(1, .monotonic);
}

export fn nsh_font_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("fonts.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_resource_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("resource.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_audio_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("audio.js");
    len.* = source.len;
    return source.ptr;
}

// The archive is installed after VM creation. Check the active store at use time.
export fn nsh_audio_mode(userdata: ?*anyopaque) i32 {
    const rt = QuickJsRuntime.fromPtr(userdata);
    if (rt.core.assets) |store| {
        if (store.desktop != null and !store.audio) return -1;
    }
    if (rt.isolated or rt.core.tasks.virtual_ns != null) return if (rt.core.test_audio) 2 else 0;
    return if (rt.sink != null) 1 else 0;
}

export fn nsh_keys_source(len: *usize) [*:0]const u8 {
    const source = @embedFile("keymap.js");
    len.* = source.len;
    return source.ptr;
}

export fn nsh_gesture_config(userdata: ?*anyopaque, id: u32, field: u8, config: *const core.gesture.Config) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .gesture = .{ .id = id, .field = @fromBackingInt(@intCast(field)), .value = config.* } }) catch return false;
    return true;
}

export fn nsh_font_scale(userdata: ?*anyopaque) f64 {
    return QuickJsRuntime.fromPtr(userdata).font_scale.get();
}

export fn nsh_set_font_scale(userdata: ?*anyopaque, scale: f64) bool {
    const rt = QuickJsRuntime.fromPtr(userdata);
    if (rt.font_scale.getUntracked() == scale) return true;
    rt.core.pushOp(.{ .font_scale = @floatCast(scale) }) catch return false;
    rt.font_scale.set(scale);
    return true;
}

export fn nsh_text_fit(userdata: ?*anyopaque, id: u32, field: u8, value: f32) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .text_fit = .{ .id = id, .field = @fromBackingInt(@intCast(field)), .value = if (std.math.isFinite(value)) value else 0 } }) catch return false;
    return true;
}

export fn nsh_input_config(userdata: ?*anyopaque, id: u32, name: [*:0]const u8, text: ?[*:0]const u8, flag: bool, start: u32, end: u32) bool {
    const field = std.meta.stringToEnum(ops.input.Field, std.mem.span(name)) orelse return true;
    const value = ops.input.Config.parse(field, if (text) |s| std.mem.span(s) else "", flag, start, end);
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .input_config = .{ .id = id, .field = field, .value = value } }) catch return false;
    return true;
}

export fn nsh_key_stroke(text: [*]const u8, len: usize) u16 {
    return @bitCast(core.keymap.Stroke.parse(text[0..len]) catch return 0);
}

export fn nsh_capture_keys(userdata: ?*anyopaque, id: u32, mode: u8, strokes: ?[*]const u16, count: usize) bool {
    QuickJsRuntime.fromPtr(userdata).core.pushOp(.{ .key_capture = .{
        .id = id,
        .mode = if (count != 0) .keys else @fromBackingInt(@intCast(mode)),
        .strokes = if (strokes) |s| s[0..count] else &.{},
    } }) catch return false;
    return true;
}

export fn nsh_keys_label(text: [*]const u8, len: usize, buf: *[24]u8) usize {
    const stroke = core.keymap.Stroke.parse(text[0..len]) catch return 0;
    return stroke.label(buf).len;
}

export fn nsh_keys_canonical(text: [*]const u8, len: usize, buf: *[32]u8) usize {
    const stroke = core.keymap.Stroke.parse(text[0..len]) catch return 0;
    return stroke.canonical(buf).len;
}

export fn nsh_keys_add(userdata: ?*anyopaque, text: [*]const u8, len: usize, flags: u8, root: u32, action: bool) i64 {
    const tree = QuickJsRuntime.fromPtr(userdata).core;
    const stroke = if (flags & 128 != 0) core.keymap.Stroke.typeahead else core.keymap.Stroke.parse(text[0..len]) catch return 0;
    if (action) return tree.keys.addAction(tree.alloc, stroke) catch return -1;
    return tree.keys.add(tree.alloc, stroke, flags, root) catch |err| switch (err) {
        error.ReservedShortcut => return 0,
        else => return -1,
    };
}

export fn nsh_keys_remove(userdata: ?*anyopaque, id: u32) void {
    QuickJsRuntime.fromPtr(userdata).core.keys.remove(id);
}

const mac_providers = @import("builtin").os.tag == .macos and !@import("builtin").is_test;
extern fn macos_gpu_register(api: *const anyopaque) void;
extern fn macos_gpu_available() bool;

export fn nsh_shaders_available() bool {
    return mac_providers and macos_gpu_available();
}

const PluginLoader = *const fn () callconv(.c) ?*const anyopaque;
extern fn macos_components_prepare(load: PluginLoader) ?*anyopaque;
extern fn macos_components_finish(registry: *anyopaque, publish: bool) void;
extern fn qjs_register_plugin(load: PluginLoader) ?[*:0]const u8;

/// Register before starting any VM. Keep the image mapped until process exit.
/// The native runtime may retain thread-local destructors after a VM closes.
pub fn registerNative(path: [:0]const u8) !void {
    var lib = try std.DynLib.open(path);
    errdefer lib.close();
    const load = lib.lookup(PluginLoader, "mini_nsh_plugin_v7") orelse
        lib.lookup(PluginLoader, "mini_nsh_plugin_v6") orelse
        lib.lookup(PluginLoader, "mini_nsh_plugin_v5") orelse
        lib.lookup(PluginLoader, "mini_nsh_plugin_v4") orelse
        lib.lookup(PluginLoader, "mini_nsh_plugin_v3") orelse
        lib.lookup(PluginLoader, "mini_nsh_plugin_v2") orelse
        lib.lookup(PluginLoader, "mini_nsh_plugin_v1");
    const components = if (mac_providers) lib.lookup(PluginLoader, "mini_nsh_components_v1") else null;
    if (load == null and components == null) return error.MissingNativeEntry;
    const gpu = if (mac_providers) lib.lookup(PluginLoader, "mini_nsh_gpu_v4") else null;
    // All previous GPU adapters exported v1. Diagnose stale build products
    // before publishing any part of a combined module.
    if (mac_providers and gpu == null and lib.lookup(PluginLoader, "mini_nsh_gpu_v1") != null) {
        std.debug.print("[native] {s}: incompatible GPU adapter, rebuild with scripts/build_native.py\n", .{path});
        return error.IncompatibleGpuAdapter;
    }
    // Publish a combined library only once both descriptors are valid.
    const registry = if (components) |provider| macos_components_prepare(provider) orelse return error.InvalidNativeComponent else null;
    errdefer if (registry) |classes| macos_components_finish(classes, false);
    if (load) |plugin| {
        if (qjs_register_plugin(plugin)) |reason| {
            std.debug.print("[native] {s}: {s}\n", .{ path, reason });
            return error.InvalidNativeModule;
        }
    }
    if (registry) |classes| macos_components_finish(classes, true);
    if (gpu) |provider| {
        if (provider()) |api| macos_gpu_register(api);
    }
}

const NshJsStateStyle = extern struct {
    present: u8,
    has_color: u8,
    color_rgba: [4]f32,
    has_bg: u8,
    bg_rgba: [4]f32,
    has_border_color: u8,
    border_rgba: [4]f32,
    has_border_width: u8,
    border_width: f32,
    outline: ops.Outline,
    has_corner_radius: u8,
    corner_radius: f32,
    has_opacity: u8,
    opacity: f32,
    has_transition_ms: u8,
    transition_ms: u16,
};

const NshJsStyle = extern struct {
    logical: ops.Logical,
    grid: ?*grid.Spec,
    transform: core.transform.Spec,
    justify_items: u8,
    justify_self: u8,
    direction: u8,
    has_logical: u8,
    has_display: u8,
    display: u8,
    has_flex_direction: u8,
    flex_direction: u8,
    has_justify_content: u8,
    justify_content: u8,
    has_align_items: u8,
    align_items: u8,

    patch: u8,
    has_flex_grow: u8,
    flex_grow: f32,
    align_content: u8,
    has_flex_shrink: u8,
    flex_shrink: f32,

    pointer_events: u8,
    cursor: u8,
    visibility: u8,
    position: u8,
    sticky_binding: [2]u32,
    basis_kind: u8,
    basis: f32,
    inset_kind: [4]u8,
    inset: [4]f32,
    size_kind: [6]u8,
    sizes: [6]f32,
    environment: u32,
    has_padding: u8,
    percent_padding: u8,
    box_sizing: u8,
    has_ratio: u8,
    padding: [4]f32,
    aspect_ratio: f32,
    align_self: u8,
    flex_wrap: u8,
    overflow: u8,
    user_select: u8,
    has_z_index: u8,
    z_index: i32,
    margin_kind: [4]u8,
    margin: [4]f32,

    has_gap: u8,
    gap_w: f32,
    gap_h: f32,

    has_bg: u8,
    bg_rgba: [4]f32,
    has_hover_bg: u8,
    hover_bg_rgba: [4]f32,
    has_active_bg: u8,
    active_bg_rgba: [4]f32,
    has_border_color: u8,
    border_rgba: [4]f32,

    has_border_width: u8,
    border_width: f32,
    outline: ops.Outline,
    has_corner_radius: u8,
    corner_radius: f32,
    has_opacity: u8,
    opacity: f32,
    has_transition_ms: u8,
    transition_ms: u16,

    backdrop: ops.Backdrop,
    transition: core.transition.Spec,
    inset_clip: core.clip.Inset,
    animation: core.keyframes.Spec,
    has_tint: u8,
    tint_rgba: [4]f32,
    edit_mask: u8,
    edit_colors: [3][4]f32,
    image_position: ops.ObjectPosition,
    object_fit: u8,
    has_text_color: u8,
    text_rgba: [4]f32,
    has_font_size: u8,
    font_size: f32,
    has_font_bold: u8,
    font_bold: u8,
    italic: u8,
    text_transform: ops.TextTransform,
    decoration: ops.Decoration,
    vertical_align: core.inline_box.Align,
    paragraph_mask: u16,
    tracking_em: u8,
    indent_em: u8,
    paragraph: ops.Paragraph,

    hover_style: NshJsStateStyle,
    active_style: NshJsStateStyle,
    focus_style: NshJsStateStyle,
    disabled_style: NshJsStateStyle,
    filters: ?[*]const core.filter.Filter,
    filter_count: usize,
    filter_total: usize,
    has_filters: u8,
    gradients: ?[*]const core.gradient.Stop,
    gradient_count: usize,
    mask_count: usize,
    has_gradients: u8,
    shadows: ?[*]const core.shadow.Layer,
    shadow_count: usize,
    has_shadows: u8,
    text_shadow_state: u8,
    text_shadow: core.shadow.Layer,
    current_bg: core.css_color.Current,
    current_border: core.css_color.Current,
    sides: ops.BorderSides,
};

const TemplateString = extern struct {
    ptr: ?[*]const u8,
    len: usize,

    fn bytes(self: TemplateString) ?[]const u8 {
        return if (self.ptr) |p| p[0..self.len] else null;
    }
};

const TemplateNode = extern struct {
    children: u32,
    text_node: u8,
    disabled: u8,
    parent: u32,
    text: TemplateString,
    classes: TemplateString,
    test_id: TemplateString,
    style: ?*const NshJsStyle,
};

extern fn qjs_task_run(task: *anyopaque, frame_ms: f64) void;
extern fn qjs_native_poll(task: *anyopaque, id: u64) bool;
extern fn qjs_native_background(task: *anyopaque) bool;
extern fn qjs_native_drop(task: *anyopaque) void;
extern fn qjs_task_release(task: *anyopaque) void;

const NshJsHostCallbacks = extern struct {
    schedule: *const fn (?*anyopaque, u8, f64, *anyopaque) callconv(.c) u32,
    cancel: *const fn (?*anyopaque, u32, u8) callconv(.c) void,
    viewport: *const fn (?*anyopaque, [*]f32) callconv(.c) void,
    configure_window: *const fn (?*anyopaque, ?[*]const u8, usize, [*]const u8, usize, [*]const f32, u8) callconv(.c) c_int,
    file_start: *const fn (?*anyopaque, *const files.Request) callconv(.c) ?[*:0]const u8,
    system_info: *const fn (?*anyopaque, u32) callconv(.c) ?[*:0]const u8,
    host_script: [*:0]const u8,
    host_send: *const fn (?*anyopaque, c_int, [*]const u8, usize, [*]const u8, usize, f64, *anyopaque) callconv(.c) c_int,
    storage_script: [*:0]const u8,
    storage_watch: *const fn (?*anyopaque, u32) callconv(.c) bool,
    storage: *const fn (?*anyopaque, c_int, [*]const u8, usize, [*]const u8, usize, *anyopaque) callconv(.c) c_int,
    clock_ms: *const fn (?*anyopaque) callconv(.c) f64,
    native_start: *const fn (?*anyopaque, *anyopaque) callconv(.c) u64,
    native_wake: *const fn (?*anyopaque, u64) callconv(.c) void,
    prepare_template: *const fn (?*anyopaque, [*]const TemplateNode, u32) callconv(.c) ?*ops.Template,
    release_template: *const fn (*ops.Template) callconv(.c) void,
    request_layout: *const fn (?*anyopaque) callconv(.c) void,
    scroll_position: *const fn (?*anyopaque, u32, *u32, *f32) callconv(.c) u8,
    measure: *const fn (?*anyopaque, u32, *[6]f32) callconv(.c) u8,
    create_template: *const fn (?*anyopaque, *ops.Template) callconv(.c) u32,
    create_node: *const fn (?*anyopaque, u8) callconv(.c) u32,
    insert_node: *const fn (?*anyopaque, u32, u32, u32, u8) callconv(.c) void,
    remove_node: *const fn (?*anyopaque, u32) callconv(.c) void,
    delete_node: *const fn (?*anyopaque, u32) callconv(.c) void,
    set_test_id: ?*const fn (?*anyopaque, u32, [*]const u8, usize) callconv(.c) void,
    set_text: *const fn (?*anyopaque, u32, [*]const u8, usize) callconv(.c) void,
    image_effect: *const fn (?*anyopaque, u32, bool, bool, f32) callconv(.c) void,
    set_image: *const fn (?*anyopaque, u32, ?[*]const u8, usize, u8, f32, f32) callconv(.c) void,
    set_input_value: *const fn (?*anyopaque, u32, [*]const u8, usize) callconv(.c) void,
    set_input_placeholder: *const fn (?*anyopaque, u32, [*]const u8, usize) callconv(.c) void,
    set_style: *const fn (?*anyopaque, u32, *const NshJsStyle) callconv(.c) void,
    token: *const fn (?*anyopaque, [*]const u8, usize, *[*]const u8, *usize, *f64) callconv(.c) u8,
    scheme: *const fn (?*anyopaque, i32) callconv(.c) bool,
    set_theme: *const fn (?*anyopaque, ?[*]const u8, usize, [*]u8, usize) callconv(.c) bool,
    set_class: *const fn (?*anyopaque, u32, [*]const u8, usize) callconv(.c) void,
    set_state_style: *const fn (?*anyopaque, u32, u8, *const NshJsStateStyle) callconv(.c) void,
    set_disabled: *const fn (?*anyopaque, u32, u8) callconv(.c) void,
    set_input_max_length: *const fn (?*anyopaque, u32, u32) callconv(.c) void,
    listen: *const fn (?*anyopaque, u32, u8, u8) callconv(.c) void,
    set_list_config: *const fn (?*anyopaque, u32, u32, f32, u32, u8, u8, u32, u32, u32, f32, f32) callconv(.c) void,
    set_list_extra: *const fn (?*anyopaque, u32, u8, u32) callconv(.c) void,
    set_list_cell: *const fn (?*anyopaque, u32, u32, u32) callconv(.c) void,

    signal_create: *const fn (?*anyopaque) callconv(.c) u64,
    signal_track: *const fn (?*anyopaque, u64) callconv(.c) void,
    signal_notify: *const fn (?*anyopaque, u64) callconv(.c) void,
    probe_binding: *const fn (?*anyopaque, *anyopaque) callconv(.c) c_int,
    effect_create: *const fn (?*anyopaque, u32, u64) callconv(.c) c_int,
    set_tracking: *const fn (?*anyopaque, u8) callconv(.c) u8,
    on_cleanup: *const fn (?*anyopaque, *anyopaque) callconv(.c) c_int,
    batch_begin: *const fn (?*anyopaque) callconv(.c) void,
    batch_end: *const fn (?*anyopaque) callconv(.c) void,

    owner_create: *const fn (?*anyopaque) callconv(.c) u64,
    owner_enter: *const fn (?*anyopaque, u64) callconv(.c) u64,
    owner_leave: *const fn (?*anyopaque, u64) callconv(.c) void,
    report_error: *const fn (?*anyopaque, [*:0]const u8, [*:0]const u8) callconv(.c) void,
    owner_dispose: *const fn (?*anyopaque, u64) callconv(.c) void,
};

extern fn qjs_rt_scroll_signal(rt: *NshQjsRuntime, id: u32, phase: u8, x: f32, y: f32) void;
extern fn qjs_rt_list_size(rt: *NshQjsRuntime, id: u32, w: f32, h: f32) void;
extern fn qjs_rt_list_edge(rt: *NshQjsRuntime, id: u32, flags: u8, start: u32, end: u32) void;
const LayoutEvent = extern struct { id: u32, frame: [4]f32 };
const TextEvent = extern struct { id: u32, start: usize, len: usize, text: [*]const u16, units: usize };
extern fn qjs_rt_after_layout(rt: *NshQjsRuntime, events: [*]const LayoutEvent, count: usize, texts: [*]const TextEvent, text_count: usize, lines: [*]const core.mount.TextLine) void;
extern fn qjs_rt_create(cbs: *const NshJsHostCallbacks, userdata: ?*anyopaque, mem_limit_bytes: usize) ?*NshQjsRuntime;
extern fn qjs_rt_take_callback_failure(rt: *NshQjsRuntime) c_int;
extern fn qjs_rt_notification(rt: *NshQjsRuntime, data: [*]const u8, len: usize) void;
extern fn qjs_rt_link(rt: *NshQjsRuntime, data: [*]const u8, len: usize) void;
extern fn qjs_rt_shell(rt: *NshQjsRuntime, data: [*]const u8, len: usize) void;
extern fn qjs_rt_menu(rt: *NshQjsRuntime, popup: bool, tag: u32) void;
extern fn qjs_rt_drain_jobs(rt: *NshQjsRuntime) void;
extern fn qjs_audio_pending(rt: *NshQjsRuntime) bool;
extern fn qjs_audio_poll(rt: *NshQjsRuntime, id: u64) bool;
extern fn qjs_http_pending(rt: *NshQjsRuntime) bool;
extern fn qjs_http_poll(rt: *NshQjsRuntime, id: u64) bool;
extern fn qjs_rt_trace_native(rt: *NshQjsRuntime) void;
extern fn qjs_rt_destroy(rt: *NshQjsRuntime) void;
extern fn qjs_rt_eval_module(
    rt: *NshQjsRuntime,
    filename: [*:0]const u8,
    code: [*]const u8,
    code_len: usize,
    err_buf: [*]u8,
    err_buf_len: usize,
) c_int;
extern fn qjs_rt_compile_module_bytecode(
    rt: *NshQjsRuntime,
    filename: [*:0]const u8,
    code: [*]const u8,
    code_len: usize,
    out_buf: *?[*]u8,
    out_len: *usize,
    err_buf: [*]u8,
    err_buf_len: usize,
) c_int;
extern fn qjs_rt_free_bytecode(buf: ?[*]u8) void;
extern fn qjs_rt_eval_bytecode(
    rt: *NshQjsRuntime,
    bytes: [*]const u8,
    len: usize,
    err_buf: [*]u8,
    err_buf_len: usize,
) c_int;
const NshJsListBind = extern struct {
    list_id: u32,
    slot_id: u32,
    index: u32,
};

extern fn qjs_binding_run(ptr: *anyopaque) void;
extern fn qjs_binding_save(ptr: *anyopaque, handle: *u32) c_int;
extern fn qjs_rt_invoke_effect(rt: *NshQjsRuntime, handle: u32) void;
extern fn qjs_run_cleanup(callback: *anyopaque) void;
extern fn qjs_rt_release_effect(rt: *NshQjsRuntime, handle: u32) void;
extern fn qjs_rt_remove_handlers(rt: *NshQjsRuntime, node_id: u32) void;
extern fn qjs_rt_gesture(rt: *NshQjsRuntime, event: *const core.gesture.Sample) void;
extern fn qjs_rt_dispatch_key(rt: *NshQjsRuntime, id: u32, event: *const ops.KeyTransition) void;
extern fn qjs_rt_dispatch_press(rt: *NshQjsRuntime, event: *const ops.Press) void;
extern fn qjs_rt_animation_reply(rt: *NshQjsRuntime, token: u32, value: f64, finished: bool) void;
extern fn qjs_rt_cancel_image(rt: *NshQjsRuntime, id: u32) void;
extern fn qjs_rt_image_read(rt: *NshQjsRuntime, id: u32, preview: bool, revision: u32, url: [*]const u8, len: usize) void;
extern fn qjs_rt_image_load(rt: *NshQjsRuntime, id: u32, phase: u8, width: f64, height: f64) void;
extern fn qjs_rt_host_field(rt: *NshQjsRuntime, id: u32, key: [*]const u8, n: usize, payload: ?[*]const u8, len: usize, out: ?[*]u8, capacity: usize) c_int;
extern fn qjs_rt_component_event(rt: *NshQjsRuntime, id: u32, json: [*:0]const u8, len: usize) void;
extern fn qjs_rt_shader_result(rt: *NshQjsRuntime, id: u32, token: u32, refused: bool) void;
extern fn qjs_rt_touch(rt: *NshQjsRuntime, event: *const core.touch.Event, history: [*]const core.touch.Event, count: usize, path: [*]const u32, len: usize) void;
extern fn qjs_rt_splitter(rt: *NshQjsRuntime, id: u32, action: u8) void;
extern fn qjs_rt_slider(rt: *NshQjsRuntime, id: u32, value: *const core.slider.Spec, changed: bool, ended: bool) void;
extern fn qjs_rt_transfer(rt: *NshQjsRuntime, id: u32, kind: u8, packet: *anyopaque) void;
extern fn qjs_rt_input_action(rt: *NshQjsRuntime, node_id: u32, kind: u8, text: [*]const u8, len: usize) void;
extern fn qjs_rt_dispatch_input(rt: *NshQjsRuntime, node_id: u32, text: ?[*]const u8, len: usize) void;
extern fn qjs_rt_dispatch_scroll(rt: *NshQjsRuntime, node_id: u32, notify: bool, observed: bool, metrics: *const [7]f32) void;
extern fn qjs_rt_bind_list_cells(rt: *NshQjsRuntime, binds: [*]const NshJsListBind, count: usize) void;

const extensions = @import("extensions.zig");

export fn nsh_extension_data(userdata: ?*anyopaque, name: ?[*:0]const u8, len: *usize) ?[*:0]const u8 {
    const rt = QuickJsRuntime.fromPtr(userdata);
    rt.extensions_started = true;
    const data: [:0]const u8 = if (name) |key| blk: {
        const registry = if (rt.extension_registry) |*r| r else return null;
        break :blk (registry.chunks.get(std.mem.span(key)) orelse return null) orelse return null;
    } else if (rt.extension_registry) |*registry| registry.list else "[]";
    len.* = data.len;
    return data.ptr;
}

pub const QuickJsRuntime = struct {
    /// Supply verified, self-contained extension modules before loading the app.
    pub fn setExtensions(self: *QuickJsRuntime, packages: []const extensions.Package) !void {
        if (self.extensions_started or self.extension_registry != null) return error.ExtensionsAlreadySet;
        self.extension_registry = try extensions.Registry.init(self.alloc, packages);
    }

    const NativeTask = struct { ptr: *anyopaque, waiting: bool = true };
    extension_registry: ?extensions.Registry = null,
    extensions_started: bool = false,

    alloc: std.mem.Allocator,
    graph: *reactive.Graph,
    core: *Core,
    touch_path: std.ArrayList(u32) = .empty,
    responder: core.touch.Responder = .{},
    focus_events: std.ArrayList(ops.FocusRequest) = .empty,
    layouts: std.ArrayList(LayoutEvent) = .empty,
    text_events: std.ArrayList(TextEvent) = .empty,
    lines: std.ArrayList(core.mount.TextLine) = .empty,
    image_reads: std.ArrayList(struct { id: u32, preview: bool }) = .empty,
    scrolls: std.ArrayList(struct { id: u32, kind: ops.ScrollDelivery }) = .empty,
    edges: std.ArrayList(struct { id: u32, flags: u8 }) = .empty,
    ui: *UiContext,
    qjs: *NshQjsRuntime,
    reloading: bool = false,
    sink: ?core.mount.MountSink = null,
    sources: ?*const core.diagnostic.Sources = null,
    theme_version: reactive.Signal(u64),
    scheme_version: reactive.Signal(u64),
    locale_version: reactive.Signal(u64),
    region_version: reactive.Signal(u64),
    font_scale: reactive.Signal(f64),
    system_dark: bool = false,
    file_service: files.Service = .{},
    renders: @import("render_jobs.zig").Service = .{},
    children: children.Service = .{},
    menu_id: u64 = 0,
    popup_id: u64 = 0,
    desktop: @import("desktop.zig").Pending = .{},
    dirs: Directories = .{},
    // Threaded offscreen runs use real timers but isolate network and audio.
    isolated: bool = false,
    // Borrow expected strings from the headless plan. Unrelated console
    // output is never retained and diagnostics cannot match an assertion.
    logs: std.StringHashMapUnmanaged(bool) = .empty,
    log_fragments: std.StringHashMapUnmanaged(bool) = .empty,

    channel: core.host.Channel = .{},
    child_channel: ?*@import("window_channel.zig") = null,
    host_calls: std.AutoHashMapUnmanaged(u64, *HostCall) = .empty,
    storage: ?*Storage = null,
    local_storage: Storage,
    plugin_tasks: ?*PluginTasks = null,
    closing: bool = false,
    native_tasks: std.AutoHashMapUnmanaged(u64, NativeTask) = .empty,
    native_waiting: usize = 0,

    pub fn init(alloc: std.mem.Allocator, ui: *UiContext) !*QuickJsRuntime {
        const self = try alloc.create(QuickJsRuntime);
        errdefer alloc.destroy(self);
        self.* = .{
            .alloc = alloc,
            .graph = ui.graph,
            .core = ui.core,
            .local_storage = .{ .alloc = alloc },
            .ui = ui,
            .qjs = undefined,
            .theme_version = try ui.graph.createSignal(u64, 0),
            .scheme_version = try ui.graph.createSignal(u64, 0),
            .locale_version = try ui.graph.createSignal(u64, 0),
            .region_version = try ui.graph.createSignal(u64, 0),
            .font_scale = try ui.graph.createSignal(f64, 1),
        };
        const cbs = NshJsHostCallbacks{
            .schedule = cbSchedule,
            .cancel = cbCancel,
            .viewport = cbViewport,
            .configure_window = cbConfigureWindow,
            .file_start = cbFileStart,
            .system_info = cbSystemInfo,
            .host_script = @embedFile("host.js"),
            .host_send = cbHost,
            .storage_script = @embedFile("storage.js"),
            .storage_watch = cbStorageWatch,
            .storage = cbStorage,
            .clock_ms = cbClock,
            .native_start = cbNativeStart,
            .native_wake = cbNativeWake,
            .prepare_template = cbPrepareTemplate,
            .release_template = cbReleaseTemplate,
            .request_layout = cbRequestLayout,
            .scroll_position = cbScrollPosition,
            .measure = cbMeasure,
            .create_template = cbCreateTemplate,
            .create_node = cbCreateNode,
            .insert_node = cbInsertNode,
            .remove_node = cbRemoveNode,
            .delete_node = cbDeleteNode,
            .set_test_id = if (ui.core.test_ids != null) cbSetTestId else null,
            .set_text = cbSetText,
            .image_effect = cbImageEffect,
            .set_image = cbSetImage,
            .set_input_value = cbSetInputValue,
            .set_input_placeholder = cbSetInputPlaceholder,
            .set_style = cbSetStyle,
            .token = cbToken,
            .scheme = cbScheme,
            .set_theme = cbSetTheme,
            .set_class = cbSetClass,
            .set_state_style = cbSetStateStyle,
            .set_disabled = cbSetDisabled,
            .set_input_max_length = cbSetInputMaxLength,
            .listen = cbListen,
            .set_list_config = cbSetListConfig,
            .set_list_extra = cbSetListExtra,
            .set_list_cell = cbSetListCell,
            .signal_create = cbSignalCreate,
            .signal_track = cbSignalTrack,
            .signal_notify = cbSignalNotify,
            .probe_binding = cbProbeBinding,
            .effect_create = cbEffectCreate,
            .set_tracking = cbSetTracking,
            .on_cleanup = cbOnCleanup,
            .batch_begin = cbBatchBegin,
            .batch_end = cbBatchEnd,
            .owner_create = cbOwnerCreate,
            .owner_enter = cbOwnerEnter,
            .owner_leave = cbOwnerLeave,
            .report_error = cbReportError,
            .owner_dispose = cbOwnerDispose,
        };
        // 32 MiB VM memory cap (matches NSH sandbox discipline).
        try self.core.device.attach(self.graph);
        self.core.display_signal = try self.graph.createSignal(u64, 0);
        self.core.modality_signal = try self.graph.createSignal(ops.Modality, self.core.modality);
        self.core.perf.enabled = try self.graph.createSignal(bool, self.core.perf.current.enabled);
        self.core.perf.stats = try self.graph.createSignal(core.perf.Reading, self.core.perf.current.reading);
        self.core.motion_signal = try self.graph.createSignal(bool, self.core.theme.reduce_motion);
        self.core.reader_signal = try self.graph.createSignal(bool, self.core.screen_reader);
        self.core.size_signal = try self.graph.createSignal(u64, 0);
        self.core.class_signals = .{
            try self.graph.createSignal(bool, self.core.viewport.w < 600),
            try self.graph.createSignal(bool, self.core.viewport.h < 600),
        };
        self.core.pixel_signal = try self.graph.createSignal(f32, self.core.pixel_ratio);
        self.system_dark = qjs_system_dark();
        self.core.theme.dark = self.system_dark;
        self.core.tasks.origin = self.core.tasks.now();
        self.qjs = qjs_rt_create(&cbs, self, 32 * 1024 * 1024) orelse return error.OutOfMemory;
        errdefer qjs_rt_destroy(self.qjs);
        if (self.core.tasks.virtual_ns != null) try self.evalModule("nsh:test-clock", @embedFile("virtual_time.js"));
        self.core.storage_change = .{ .ptr = self, .send = storageChanged };
        self.core.host_delivery = .{ .ptr = self, .run = hostDelivery };
        self.core.preferences = .{ .ptr = self, .run = preferencesChanged };
        self.core.desktop_reply = .{ .ptr = self, .run = desktopReply };
        self.core.key_command = .{ .ptr = self, .run = keyCommand };
        self.core.animation_reply = .{ .ptr = self, .run = animationReply };
        self.core.image_read = .{ .ptr = self, .queue = queueImage };
        self.core.image_load = .{ .ptr = self, .run = imageLoad };
        self.core.component_event = .{ .ptr = self, .run = componentEvent };
        self.core.shader_result = .{ .ptr = self, .run = shaderResult };
        self.core.gesture_action = .{ .ptr = self, .run = gestureAction };
        self.core.key_action = .{ .ptr = self, .run = keyAction };
        self.core.touch_action = .{ .ptr = self, .run = touchAction };
        self.core.splitter_action = .{ .ptr = self, .run = splitterAction };
        self.core.slider_action = .{ .ptr = self, .run = sliderAction };
        self.core.file_transfer = .{ .ptr = self, .run = fileTransfer };
        self.core.input_action = .{ .ptr = self, .run = inputAction };
        self.core.after_batch = .{ .ptr = self, .run = drainBatch };
        self.core.native_poll = .{ .ptr = self, .run = pollNative };
        self.core.text_event = .{ .ptr = self, .queue = queueTextLayout };
        self.core.focus_event = .{ .ptr = self, .queue = queueFocus };
        self.core.layout_event = .{ .ptr = self, .queue = queueLayout };
        self.core.scroll_event = .{ .ptr = self, .queue = queueScroll, .send = sendScrollSignal };
        self.core.list_edge = .{ .ptr = self, .queue = queueEdge };
        return self;
    }

    pub fn traceNative(self: *QuickJsRuntime) void {
        qjs_rt_trace_native(self.qjs);
    }

    pub fn deinit(self: *QuickJsRuntime) void {
        self.closing = true;
        if (self.child_channel) |channel| channel.disconnect();
        if (self.plugin_tasks) |tasks| tasks.close();
        self.core.device.signals = null;
        self.core.display_signal = null;
        self.core.modality_signal = null;
        self.core.perf.enabled = null;
        self.core.perf.stats = null;
        self.core.motion_signal = null;
        self.core.reader_signal = null;
        self.core.size_signal = null;
        self.core.class_signals = .{ null, null };
        self.core.pixel_signal = null;
        self.graph.disposeOwner(0);
        if (self.core.after_layout) |hook| {
            if (hook.ptr == @as(*anyopaque, @ptrCast(self))) self.core.after_layout = null;
        }
        if (self.core.list_edge) |hook| {
            if (hook.ptr == @as(*anyopaque, @ptrCast(self))) self.core.list_edge = null;
        }
        (self.storage orelse &self.local_storage).unwatch(self);
        self.core.storage_change = null;
        self.core.host_delivery = null;
        var calls = self.host_calls.valueIterator();
        while (calls.next()) |item| {
            const call = item.*;
            if (call.handler.cancel) |cancel| cancel(call.handler.ptr, call.ticket);
            call.finish(null, null);
        }
        self.host_calls.deinit(self.alloc);
        self.core.preferences = null;
        self.core.desktop_reply = null;
        self.desktop.deinit(self.alloc);
        self.core.key_command = null;
        self.core.animation_reply = null;
        self.core.image_read = null;
        self.image_reads.deinit(self.alloc);
        self.core.image_load = null;
        self.core.component_event = null;
        self.core.shader_result = null;
        self.core.gesture_action = null;
        self.core.key_action = null;
        self.core.touch_action = null;
        self.touch_path.deinit(self.alloc);
        self.core.splitter_action = null;
        self.core.slider_action = null;
        self.core.file_transfer = null;
        self.core.input_action = null;
        self.core.after_batch = null;
        self.core.native_poll = null;
        self.children.shutdown(self.alloc);
        self.renders.shutdown(self.alloc);
        self.file_service.shutdown(self.alloc);
        var tasks = self.native_tasks.valueIterator();
        while (tasks.next()) |task| qjs_native_drop(task.ptr);
        self.native_tasks.deinit(self.alloc);
        self.core.tasks.deinit(self.alloc);
        self.core.text_event = null;
        self.clearLines();
        self.text_events.deinit(self.alloc);
        self.lines.deinit(self.alloc);
        self.core.focus_event = null;
        self.focus_events.deinit(self.alloc);
        self.core.layout_event = null;
        self.layouts.deinit(self.alloc);
        self.edges.deinit(self.alloc);
        self.core.scroll_event = null;
        self.scrolls.deinit(self.alloc);
        qjs_rt_destroy(self.qjs);
        if (self.extension_registry) |*registry| registry.deinit();
        self.local_storage.deinit();
        self.logs.deinit(self.alloc);
        self.log_fragments.deinit(self.alloc);
        self.alloc.destroy(self);
    }

    pub fn evalModule(self: *QuickJsRuntime, filename: [*:0]const u8, code: []const u8) !void {
        var err_buf: [512]u8 = undefined;
        const rc = qjs_rt_eval_module(self.qjs, filename, code.ptr, code.len, &err_buf, err_buf.len);
        if (rc != 0) {
            const msg = std.mem.sliceTo(&err_buf, 0);
            self.report("load", msg);
            return error.JsEvalFailed;
        }
    }

    pub fn compileModuleBytecode(self: *QuickJsRuntime, filename: [*:0]const u8, code: []const u8) ![]u8 {
        var err_buf: [512]u8 = undefined;
        var out_ptr: ?[*]u8 = null;
        var out_len: usize = 0;
        const rc = qjs_rt_compile_module_bytecode(self.qjs, filename, code.ptr, code.len, &out_ptr, &out_len, &err_buf, err_buf.len);
        if (rc != 0 or out_ptr == null) {
            const msg = std.mem.sliceTo(&err_buf, 0);
            std.debug.print("[QuickJS compile error] {s}\n", .{msg});
            return error.JsCompileFailed;
        }
        defer qjs_rt_free_bytecode(out_ptr);
        return self.alloc.dupe(u8, out_ptr.?[0..out_len]);
    }

    fn cbReportError(userdata: ?*anyopaque, kind: [*:0]const u8, msg: [*:0]const u8) callconv(.c) void {
        fromPtr(userdata).report(std.mem.span(kind), std.mem.span(msg));
    }

    fn report(self: *QuickJsRuntime, kind: []const u8, msg: []const u8) void {
        var detail = core.diagnostic.Report{};
        const loading = std.mem.eql(u8, kind, "load");
        if (!loading) detail.append("{s} callback\n", .{kind});
        detail.exception(msg, self.sources);
        if (self.sink) |sink| sink.report(if (loading and self.reloading) .reload else if (loading) .load else .runtime, detail.text());
        std.debug.print("[QuickJS {s} error] {s}\n", .{ kind, detail.text() });
    }

    /// For a trusted NSHB from this QuickJS version. No fallback to disk.
    pub fn evalArchive(self: *QuickJsRuntime, archive: *project.Archive) !void {
        if (!project.isProject(archive.bytes)) return self.evalBytecode(archive.bytes);
        var buf: [4096]u8 = @splat(0);
        archive.evaluate(self.qjs, &buf, self.core) catch |err| {
            self.report("load", if (buf[0] != 0) std.mem.sliceTo(&buf, 0) else @errorName(err));
            return err;
        };
    }

    pub fn evalBytecode(self: *QuickJsRuntime, bytes: []const u8) !void {
        var buf: [4096]u8 = @splat(0);
        return self.evalBytes(bytes, &buf) catch |err| {
            self.report("load", if (buf[0] != 0) std.mem.sliceTo(&buf, 0) else @errorName(err));
            return err;
        };
    }

    fn evalBytes(self: *QuickJsRuntime, bytes: []const u8, buf: *[4096]u8) !void {
        if (project.isProject(bytes)) return project.eval(self.alloc, self.qjs, bytes, buf, self.core);
        if (qjs_rt_eval_bytecode(self.qjs, bytes.ptr, bytes.len, buf, buf.len) != 0) return error.JsEvalFailed;
    }

    pub fn checkCallbacks(self: *QuickJsRuntime) !void {
        if (qjs_rt_take_callback_failure(self.qjs) != 0) return error.JsCallbackFailed;
    }

    pub const HostField = union(enum) { unknown, absent, value: []const u8 };
    pub fn hostField(self: *QuickJsRuntime, id: ops.NodeId, key: []const u8, out: []u8) !HostField {
        const size = qjs_rt_host_field(self.qjs, id, key.ptr, key.len, null, 0, out.ptr, out.len);
        return switch (size) {
            -1 => .unknown,
            -3 => .absent,
            0...std.math.maxInt(c_int) => .{ .value = out[0..@intCast(size)] },
            else => error.InvalidHostField,
        };
    }

    pub fn dispatchHostEvent(self: *QuickJsRuntime, id: ops.NodeId, name: []const u8, json: []const u8) !bool {
        const result = qjs_rt_host_field(self.qjs, id, name.ptr, name.len, json.ptr, json.len, null, 0);
        try self.checkCallbacks();
        if (result == -2) return error.InvalidHostEvent;
        return result == 1;
    }

    pub fn dispatchPress(self: *QuickJsRuntime, event: ops.Press) void {
        qjs_rt_dispatch_press(self.qjs, &event);
    }

    fn keyCommand(ptr: *anyopaque, id: u32, key: u8) void {
        qjs_rt_key(fromPtr(ptr).qjs, id, key);
    }

    const TouchSink = struct {
        delivery: *anyopaque,

        extern fn qjs_touch_invoke(delivery: *anyopaque, id: u32, handler: u8, gesture: ?*const core.touch.Gesture) i8;

        pub fn invoke(sink: TouchSink, id: u32, handler: core.touch.Handler, gesture: ?*const core.touch.Gesture) !?bool {
            return switch (qjs_touch_invoke(sink.delivery, id, @backingInt(handler), gesture)) {
                -1 => error.Handler,
                1 => true,
                2 => false,
                else => null,
            };
        }
    };

    export fn nsh_touch_respond(ptr: ?*anyopaque, delivery: *anyopaque, event: *const core.touch.Event, path: [*]const u32, len: usize) void {
        const self = fromPtr(ptr);
        // The C bridge already reported any user exception.
        self.responder.dispatch(event.*, path[0..len], TouchSink{ .delivery = delivery }) catch {};
    }

    fn gestureAction(ptr: *anyopaque, event: *const core.gesture.Sample) void {
        qjs_rt_gesture(fromPtr(ptr).qjs, event);
    }

    fn keyAction(ptr: *anyopaque, id: ops.NodeId, event: *const ops.KeyTransition) void {
        qjs_rt_dispatch_key(fromPtr(ptr).qjs, id, event);
    }

    fn touchAction(ptr: *anyopaque, event: core.touch.Event, history: []const core.touch.Event) void {
        const self = fromPtr(ptr);
        // The platform found the nearest listener and converted the
        // coordinates. A secondary click cannot redirect a captured drag.
        if (@backingInt(event.phase) >= @backingInt(core.touch.Phase.context)) {
            const node = self.core.getNode(event.target) orelse return;
            const listens = switch (event.phase) {
                .context => node.event_mask.context_menu,
                .mouse_enter => node.event_mask.mouse.enter,
                .mouse_move => node.event_mask.mouse.move,
                .mouse_leave => node.event_mask.mouse.leave,
                .mouse_up => node.event_mask.mouse.up,
                .wheel => node.input_observers.wheel,
                else => unreachable,
            };
            if (listens and !node.interaction.disabled)
                qjs_rt_touch(self.qjs, &event, history.ptr, 0, &.{event.target}, 1);
            return;
        }
        // Capture only interested ancestors on down. Moving outside the view,
        // or attaching a new listener midway, must not redirect this drag.
        const path = &self.touch_path;
        if (event.phase == .start) {
            path.clearRetainingCapacity();
            var id = event.target;
            while (self.core.getNode(id)) |node| {
                if (node.event_mask.touch) path.append(self.alloc, id) catch {
                    path.clearRetainingCapacity();
                    return;
                };
                id = node.parent orelse break;
            }
        }
        if (path.items.len != 0) qjs_rt_touch(self.qjs, &event, history.ptr, history.len, path.items.ptr, path.items.len);
        if (event.phase == .end or event.phase == .cancel) path.clearRetainingCapacity();
    }

    fn splitterAction(ptr: *anyopaque, event: core.resizable.Event) void {
        qjs_rt_splitter(fromPtr(ptr).qjs, event.id, @backingInt(event.action));
    }

    export fn nsh_menu_typeahead(userdata: ?*anyopaque, group: u32, current: u32, text: [*]const u8, len: usize, cycle: bool) u32 {
        return fromPtr(userdata).core.menuTypeahead(group, current, text[0..len], cycle);
    }

    export fn nsh_menu_move(userdata: ?*anyopaque, group: u32, current: u32, action: u32, hover: u32) u32 {
        return fromPtr(userdata).core.menuMove(group, current, action, hover);
    }

    export fn nsh_clears_keyboard(userdata: ?*anyopaque, id: u32, enabled: bool) bool {
        fromPtr(userdata).core.pushOp(.{ .clears_keyboard = .{ .id = id, .enabled = enabled } }) catch return false;
        return true;
    }

    export fn nsh_safe_insets(userdata: ?*anyopaque, id: u32, top: f32, right: f32, bottom: f32, left: f32) bool {
        fromPtr(userdata).core.pushOp(.{ .safe_insets = .{ .id = id, .edges = .{ .top = top, .right = right, .bottom = bottom, .left = left } } }) catch return false;
        return true;
    }

    export fn nsh_status_bar(userdata: ?*anyopaque, id: u32, present: bool, fg: u8, hidden: u8, animated: u8) bool {
        fromPtr(userdata).core.pushOp(.{ .status_bar = .{ .id = id, .value = if (present) .{
            .foreground = if (fg == 0) null else @fromBackingInt(@intCast(fg - 1)),
            .hidden = if (hidden == 0) null else hidden == 1,
            .animated = if (animated == 0) null else animated == 1,
        } else null } }) catch return false;
        return true;
    }

    export fn nsh_title_bar(userdata: ?*anyopaque, id: u32, height: f32, left: f32, right: f32) bool {
        fromPtr(userdata).core.pushOp(.{ .title_bar = .{ .id = id, .area = .{ .top = height, .left = left, .right = right } } }) catch return false;
        return true;
    }

    export fn nsh_snap_margin(userdata: ?*anyopaque, value: f32) bool {
        fromPtr(userdata).core.pushOp(.{ .snap_margin = value }) catch return false;
        return true;
    }
    export fn nsh_popup(userdata: ?*anyopaque, id: u32, trigger: u32, anchor: u32, side: u8, alignment: u8, offset: f32, margin: f32, cover: bool, point: ?*const [4]f32) void {
        const cfg: core.popup.Config = .{
            .id = id,
            .trigger = trigger,
            .anchor = anchor,
            .side = std.enums.fromInt(core.popup.Side, side) orelse .bottom,
            .alignment = std.enums.fromInt(core.popup.Align, alignment) orelse .center,
            .gap = if (std.math.isFinite(offset)) offset else 0,
            .cover = cover,
            .point = if (point) |at| at.* else null,
            .margin = if (std.math.isFinite(margin)) margin else 0,
        };
        fromPtr(userdata).core.pushOp(.{ .popup = cfg }) catch {};
    }

    export fn nsh_popup_info(userdata: ?*anyopaque, id: u32, available: *[2]f32) u8 {
        const entry = fromPtr(userdata).core.popups.get(id) orelse return 255;
        const pos = entry.position orelse return 255;
        available.* = .{ pos.available.w, pos.available.h };
        return @backingInt(pos.side);
    }

    export fn nsh_splitter(userdata: ?*anyopaque, id: u32, vertical: bool, min: f64, max: f64, value: f64) void {
        fromPtr(userdata).core.pushOp(.{ .splitter = .{ .id = id, .vertical = vertical, .min = min, .max = max, .value = value } }) catch {};
    }

    fn sliderAction(ptr: *anyopaque, id: u32, spec: core.slider.Spec, result: core.slider.Result) void {
        qjs_rt_slider(fromPtr(ptr).qjs, id, &spec, result.changed, result.ended);
    }

    // Borrow only through the immediate C call. Neither a mutable JS view
    // nor a response object may keep a pointer into an archive across reload.
    export fn nsh_asset_bytes(userdata: ?*anyopaque, path: [*]const u8, len: usize, size: *usize) ?[*]const u8 {
        const store = fromPtr(userdata).core.assets orelse return null;
        const key = path[0..len];
        if (!std.mem.startsWith(u8, key, "asset:/")) return null;
        const entry = store.files.get(key) orelse return null;
        size.* = entry.bytes.len;
        return entry.bytes.ptr;
    }

    // A platform without a font provider infers only error.Unavailable.
    // Keep the JS mapping common to both kinds of render job.
    fn renderJobError(err: anyerror) [*:0]const u8 {
        return switch (err) {
            error.Quota => "ERR_NSH_QUOTA_EXCEEDED",
            error.Unavailable => "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM",
            error.InvalidSize => "RangeError",
            else => "EIO",
        };
    }

    export fn nsh_register_font(userdata: ?*anyopaque, handle: *anyopaque, bytes: [*]const u8, len: usize) ?[*:0]const u8 {
        const self = fromPtr(userdata);
        self.renders.font(self.alloc, self.core, next_task.fetchAdd(1, .monotonic), handle, bytes[0..len]) catch |err| return renderJobError(err);
        return null;
    }

    export fn nsh_canvas_render(userdata: ?*anyopaque, handle: *anyopaque, data: ?[*]const u8, bytes: usize, w: f32, h: f32, scaled: bool, scale: f32) ?[*:0]const u8 {
        const self = fromPtr(userdata);
        const ops_bytes = if (data) |d| d[0..bytes] else "";
        self.renders.submit(self.alloc, self.core, next_task.fetchAdd(1, .monotonic), handle, ops_bytes, w, h, if (scaled) scale else null) catch |err| return renderJobError(err);
        return null;
    }

    export fn nsh_canvas(userdata: ?*anyopaque, json: [*]const u8, len: usize, data: ?[*]const u8, bytes: usize) bool {
        const self = fromPtr(userdata);
        var packet = core.animation.Packet.parse(self.alloc, json[0..len]) catch return false;
        if (data) |ptr| {
            packet.drawing = packet.data.?.arena.allocator().dupe(u8, ptr[0..bytes]) catch {
                packet.deinit();
                return false;
            };
        }
        self.core.animations.append(self.alloc, packet) catch {
            packet.deinit();
            return false;
        };
        return true;
    }

    export fn nsh_animate(userdata: ?*anyopaque, json: [*]const u8, len: usize) bool {
        const self = fromPtr(userdata);
        const packet = core.animation.Packet.parse(self.alloc, json[0..len]) catch return false;
        self.core.animations.append(self.alloc, packet) catch {
            packet.deinit();
            return false;
        };
        return true;
    }

    fn animationReply(ptr: *anyopaque, reply: core.animation.Reply) void {
        qjs_rt_animation_reply(fromPtr(ptr).qjs, reply.token, reply.value, reply.finished);
    }

    fn imageLoad(ptr: *anyopaque, event: ops.ImageLoad) void {
        qjs_rt_image_load(fromPtr(ptr).qjs, event.id, @backingInt(event.phase), event.width, event.height);
    }

    fn componentEvent(ptr: *anyopaque, id: u32, json: [:0]const u8) void {
        qjs_rt_component_event(fromPtr(ptr).qjs, id, json.ptr, json.len);
    }

    fn shaderResult(ptr: *anyopaque, id: u32, token: u32, refused: bool) void {
        qjs_rt_shader_result(fromPtr(ptr).qjs, id, token, refused);
    }

    export fn nsh_component_update(userdata: ?*anyopaque, id: u32, kind: u8, ready_token: u32, data: [*]const u8, len: usize) bool {
        const tag = std.enums.fromInt(ops.ComponentUpdate.Kind, kind) orelse return false;
        fromPtr(userdata).core.pushOp(.{ .component = .{ .id = id, .kind = tag, .ready_token = ready_token, .data = data[0..len] } }) catch return false;
        return true;
    }

    export fn nsh_slider(userdata: ?*anyopaque, id: u32, spec: *const core.slider.Spec) void {
        fromPtr(userdata).core.pushOp(.{ .slider = .{ .id = id, .spec = spec.* } }) catch {};
    }

    export fn nsh_slider_part(userdata: ?*anyopaque, id: u32, value: u32) void {
        const role = std.enums.fromInt(core.slider.Role, value) orelse return;
        fromPtr(userdata).core.pushOp(.{ .slider_part = .{ .id = id, .role = role } }) catch {};
    }

    fn fileTransfer(ptr: *anyopaque, id: u32, kind: u8, packet: *anyopaque) void {
        qjs_rt_transfer(fromPtr(ptr).qjs, id, kind, packet);
    }

    fn inputAction(ptr: *anyopaque, id: u32, kind: ops.InputAction, text: []const u8) void {
        qjs_rt_input_action(fromPtr(ptr).qjs, id, @backingInt(kind), text.ptr, text.len);
    }

    pub fn dispatchInputChange(self: *QuickJsRuntime, node_id: ops.NodeId, text: []const u8) void {
        const ptr: ?[*]const u8 = if (text.len > 0) text.ptr else null;
        qjs_rt_dispatch_input(self.qjs, node_id, ptr, text.len);
    }

    pub fn dispatchScroll(self: *QuickJsRuntime, node_id: ops.NodeId, offset_y: f32, viewport_h: f32) void {
        self.dispatchScrollMetrics(node_id, offset_y, viewport_h, false);
    }

    fn sendThrottled(ptr: *anyopaque, id: u32, metrics: *const [7]f32) void {
        const rt = fromPtr(ptr);
        const node = rt.core.getNode(id) orelse return;
        if (node.event_mask.scroll) qjs_rt_dispatch_scroll(rt.qjs, id, true, false, metrics);
    }

    fn dispatchScrollMetrics(self: *QuickJsRuntime, node_id: ops.NodeId, offset_y: f32, viewport_h: f32, metrics_only: bool) void {
        const node = self.core.getNode(node_id) orelse return;
        const notify = node.event_mask.scroll and !metrics_only;
        if (!notify and !node.scroll_flags.observed) return;
        const frame = node.last_frame orelse return;
        const size = node.last_scroll_content_size orelse return;
        const view = if (node.zoom_state) |z| z.view else core.zoom.View{};
        const metrics = [7]f32{ view.x, offset_y, frame.w, viewport_h, size.w * view.scale, size.h * view.scale, view.scale };
        const throttle = if (node.scroll_config) |config| config.throttle else null;
        const send = notify and (throttle == null or throttle.?.offer(self.alloc, &self.core.tasks, metrics, self, sendThrottled));
        if (send or node.scroll_flags.observed) qjs_rt_dispatch_scroll(self.qjs, node_id, send, node.scroll_flags.observed, &metrics);
    }

    pub fn bindListCells(self: *QuickJsRuntime, binds: []const core.list.CellBind) void {
        if (binds.len == 0) return;
        var stack_buf: [64]NshJsListBind = undefined;
        var heap_buf: ?[]NshJsListBind = null;
        defer if (heap_buf) |hb| self.alloc.free(hb);

        const slice: []NshJsListBind = if (binds.len <= stack_buf.len)
            stack_buf[0..binds.len]
        else blk: {
            const hb = self.alloc.alloc(NshJsListBind, binds.len) catch return;
            heap_buf = hb;
            break :blk hb;
        };
        for (binds, 0..) |b, i| {
            slice[i] = .{
                .list_id = b.list_id,
                .slot_id = b.slot_id,
                .index = b.index,
            };
        }
        qjs_rt_bind_list_cells(self.qjs, slice.ptr, slice.len);
    }

    export fn nsh_console_log(userdata: ?*anyopaque, msg: [*]const u8, len: usize) void {
        const rt = fromPtr(userdata);
        if (rt.log_fragments.count() != 0) {
            var it = rt.log_fragments.iterator();
            while (it.next()) |entry| {
                if (!entry.value_ptr.* and std.mem.indexOf(u8, msg[0..len], entry.key_ptr.*) != null) entry.value_ptr.* = true;
            }
        }
        if (rt.logs.count() == 0) return;
        if (rt.logs.getPtr(msg[0..len])) |seen| seen.* = true;
    }

    fn fromPtr(userdata: ?*anyopaque) *QuickJsRuntime {
        return @ptrCast(@alignCast(userdata.?));
    }

    fn cbRequestLayout(userdata: ?*anyopaque) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.after_layout = .{ .ptr = self, .run = afterLayout };
    }

    fn appendLine(ptr: *anyopaque, line: *const core.mount.TextLine) callconv(.c) bool {
        const self = fromPtr(ptr);
        self.lines.append(self.alloc, line.*) catch return false;
        return true;
    }

    fn clearLines(self: *QuickJsRuntime) void {
        for (self.text_events.items) |event| self.alloc.free(event.text[0..event.units]);
        self.text_events.clearRetainingCapacity();
        self.lines.clearRetainingCapacity();
    }

    fn queueTextLayout(ptr: *anyopaque, id: u32, engine: core.mount.TextEngine, handle: core.mount.TextHandle, rich: bool, width: f32, height: f32) anyerror!void {
        const self = fromPtr(ptr);
        const start = self.lines.items.len;
        errdefer self.lines.shrinkRetainingCapacity(start);
        if (engine.vtable.lines) |visit| if (!visit(handle, rich, width, height, ptr, appendLine)) return error.OutOfMemory;
        const count = self.lines.items.len - start;
        const text: []const u16 = if (count == 0) &.{} else try std.unicode.utf8ToUtf16LeAlloc(self.alloc, self.core.getNode(id).?.text_content);
        errdefer self.alloc.free(text);
        try self.text_events.append(self.alloc, .{ .id = id, .start = start, .len = count, .text = text.ptr, .units = text.len });
        cbRequestLayout(ptr);
    }

    fn queueFocus(ptr: *anyopaque, event: ops.FocusRequest) anyerror!void {
        const self = fromPtr(ptr);
        try self.focus_events.append(self.alloc, event);
        cbRequestLayout(ptr);
    }

    fn queueLayout(ptr: *anyopaque, id: u32, frame: core.mount.Rect) anyerror!void {
        const self = fromPtr(ptr);
        try self.layouts.append(self.alloc, .{ .id = id, .frame = .{ frame.x, frame.y, frame.w, frame.h } });
        cbRequestLayout(ptr);
    }

    fn queueEdge(ptr: *anyopaque, id: u32, flags: u8) anyerror!void {
        const self = fromPtr(ptr);
        try self.edges.append(self.alloc, .{ .id = id, .flags = flags });
        cbRequestLayout(ptr);
    }

    fn queueImage(ptr: *anyopaque, id: u32, preview: bool) anyerror!void {
        const self = fromPtr(ptr);
        try self.image_reads.append(self.alloc, .{ .id = id, .preview = preview });
        cbRequestLayout(ptr);
    }

    fn sendScrollSignal(ptr: *anyopaque, event: ops.ScrollSignal) void {
        qjs_rt_scroll_signal(fromPtr(ptr).qjs, event.id, @backingInt(event.phase), event.x, event.y);
    }

    fn queueScroll(ptr: *anyopaque, id: u32, kind: ops.ScrollDelivery) anyerror!void {
        const self = fromPtr(ptr);
        try self.scrolls.append(self.alloc, .{ .id = id, .kind = kind });
        cbRequestLayout(ptr);
    }

    fn afterLayout(ptr: *anyopaque) void {
        const self = fromPtr(ptr);
        for (self.focus_events.items) |event| {
            if (self.core.getNode(event.id) != null)
                inputAction(ptr, event.id, if (event.focused) .focus_in else .focus_out, "");
        }
        self.focus_events.clearRetainingCapacity();
        for (self.image_reads.items) |item| {
            const node = self.core.getNode(item.id) orelse continue;
            const image = node.image orelse continue;
            const read = if (item.preview) image.preview else image.source;
            const url = if (read.state != .loading) "" else if (item.preview) image.placeholder else image.src;
            qjs_rt_image_read(self.qjs, item.id, item.preview, read.revision, url.ptr, url.len);
        }
        self.image_reads.clearRetainingCapacity();
        for (self.scrolls.items) |event| {
            const id = event.id;
            const node = self.core.getNode(id) orelse continue;
            if (event.kind == .rest) {
                sendScrollSignal(self, .{ .id = id, .phase = .onScrollEnd, .x = if (node.zoom_state) |z| z.view.x else 0, .y = node.scroll_y });
            } else self.dispatchScrollMetrics(id, node.scroll_y, (node.last_frame orelse continue).h, event.kind == .metrics);
        }
        self.scrolls.clearRetainingCapacity();
        for (self.edges.items) |edge| {
            const node = self.core.getNode(edge.id) orelse continue;
            const list = node.list_state orelse continue;
            const range: core.list.ListState.Window = if (list.viewability) |v| v.last else .{};
            const prefetch = if (edge.flags & 8 != 0 and list.prefetch) list.takePrefetch() else null;
            if (edge.flags & 16 != 0 and node.event_mask.input.size) {
                if (node.last_scroll_content_size) |size| {
                    if (list.reported_size == null or !std.meta.eql(list.reported_size.?, size)) {
                        list.reported_size = size;
                        qjs_rt_list_size(self.qjs, edge.id, size.w, size.h);
                    }
                }
            }
            if (edge.flags & 7 != 0) qjs_rt_list_edge(self.qjs, edge.id, edge.flags & 7, range.start, range.end);
            if (prefetch) |pending| for (pending) |r| {
                if (r.end > r.start) qjs_rt_list_edge(self.qjs, edge.id, 8, r.start, r.end);
            };
        }
        self.edges.clearRetainingCapacity();
        qjs_rt_after_layout(self.qjs, self.layouts.items.ptr, self.layouts.items.len, self.text_events.items.ptr, self.text_events.items.len, self.lines.items.ptr);
        self.clearLines();
        self.layouts.clearRetainingCapacity();
    }

    fn cbScrollPosition(userdata: ?*anyopaque, id: u32, index: *u32, offset: *f32) callconv(.c) u8 {
        const tree = fromPtr(userdata).core;
        const node = tree.getNode(id) orelse return 0;
        const ls = node.list_state orelse return 0;
        var current = node;
        while (current.parent != null) {
            if (current.style.display == .none) return 0;
            current = tree.getNode(current.parent orelse return 0) orelse return 0;
        }
        if (!tree.visibleRoot(current.id)) return 0;
        const pos = ls.position() orelse return 0;
        index.* = pos.index;
        offset.* = pos.offset;
        return 1;
    }

    fn cbMeasure(userdata: ?*anyopaque, id: u32, result: *[6]f32) callconv(.c) u8 {
        return @intFromBool(fromPtr(userdata).core.measureFrame(id, result));
    }

    fn cbPrepareTemplate(userdata: ?*anyopaque, nodes: [*]const TemplateNode, count: u32) callconv(.c) ?*ops.Template {
        return fromPtr(userdata).prepareTemplate(nodes[0..count]) catch null;
    }

    fn prepareTemplate(self: *QuickJsRuntime, nodes: []const TemplateNode) !*ops.Template {
        const tree = try ops.Template.init(self.alloc, nodes.len);
        errdefer tree.release();
        const arena = tree.arena.allocator();
        for (nodes, tree.nodes) |*src, *dst| {
            dst.* = .{
                .parent = if (src.parent == std.math.maxInt(u32)) null else src.parent,
                .children = src.children,
                .disabled = src.disabled != 0,
                .text = if (src.text_node != 0) try arena.dupe(u8, src.text.bytes() orelse "") else null,
                .test_id = if (self.core.test_ids != null and src.test_id.ptr != null) try arena.dupe(u8, src.test_id.bytes().?) else null,
                .style = if (src.style) |raw| blk: {
                    const style = try arena.create(ops.Style);
                    style.* = decodeStyle(.{}, raw);
                    if (style.grid != null) try tree.grids.ensureUnusedCapacity(arena, 1);
                    try style.copyLayers(arena);
                    if (style.grid) |spec| tree.grids.appendAssumeCapacity(spec);
                    break :blk style;
                } else null,
                .classes = if (src.classes.bytes()) |classes| blk: {
                    const parsed = try arena.create(core.tailwind.ParsedClasses);
                    parsed.* = try core.tailwind.parseForNode(arena, classes, &self.core.theme, 0, self.core.viewport.w);
                    break :blk parsed;
                } else null,
            };
            if (dst.classes) |parsed| if (parsed.uses_theme) {
                dst.theme_classes = try arena.dupe(u8, src.classes.bytes().?);
                dst.theme_revision = self.core.theme_revision;
            };
        }
        return tree;
    }

    fn cbReleaseTemplate(tree: *ops.Template) callconv(.c) void {
        tree.release();
    }

    fn cbCreateTemplate(userdata: ?*anyopaque, tree: *ops.Template) callconv(.c) u32 {
        const self = fromPtr(userdata);
        const id = self.ui.next_id;
        const end = std.math.add(u32, id, @intCast(tree.nodes.len)) catch return 0;
        const owner = self.graph.current_owner;
        // Reserve everything before publishing an op or consuming IDs.
        var owned: ?*std.ArrayList(ops.NodeId) = null;
        if (owner != 0) {
            const gop = self.ui.owner_nodes.getOrPut(self.alloc, owner) catch return 0;
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            gop.value_ptr.ensureUnusedCapacity(self.alloc, tree.nodes.len) catch return 0;
            owned = gop.value_ptr;
        }
        self.core.pushOp(.{ .create_template = .{ .id = id, .template = tree } }) catch return 0;
        if (owned) |list| {
            for (id..end) |i| list.appendAssumeCapacity(@intCast(i));
        }
        self.ui.next_id = end;
        return id;
    }

    fn cbCreateNode(userdata: ?*anyopaque, tag_raw: u8) callconv(.c) u32 {
        const self = fromPtr(userdata);
        const id = self.ui.next_id;
        self.ui.next_id += 1;
        const tag: ops.Tag = switch (tag_raw) {
            1 => .text,
            2 => .input,
            3 => .scroll,
            4 => .image,
            5 => .overlay,
            6 => .list,
            7, 14 => .region,
            8 => .dialog,
            9 => .alert_dialog,
            10 => .popup,
            11 => .editor,
            12 => .span,
            13 => .viewport,
            else => .view,
        };
        self.core.pushOp(.{ .create = .{ .id = id, .tag = tag, .slot_holder = tag_raw == 14 } }) catch {};
        const owner = self.graph.current_owner;
        if (owner != 0) {
            const gop = self.ui.owner_nodes.getOrPut(self.alloc, owner) catch return id;
            if (!gop.found_existing) {
                gop.value_ptr.* = .empty;
            }
            gop.value_ptr.append(self.alloc, id) catch {};
        }
        return id;
    }

    fn cbInsertNode(userdata: ?*anyopaque, parent: u32, child: u32, before: u32, has_before: u8) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .insert = .{
            .parent = parent,
            .child = child,
            .before = if (has_before != 0) before else null,
        } }) catch {};
    }

    fn cbRemoveNode(userdata: ?*anyopaque, id: u32) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .remove = .{ .id = id } }) catch {};
    }

    fn cbDeleteNode(userdata: ?*anyopaque, id: u32) callconv(.c) void {
        const self = fromPtr(userdata);
        qjs_rt_remove_handlers(self.qjs, id);
        qjs_rt_cancel_image(self.qjs, id);
        self.core.pushOp(.{ .delete = .{ .id = id } }) catch {};
    }

    fn cbSetTestId(userdata: ?*anyopaque, id: u32, ptr: [*]const u8, len: usize) callconv(.c) void {
        fromPtr(userdata).core.setTestId(id, ptr[0..len]) catch {};
    }

    fn cbSetText(userdata: ?*anyopaque, id: u32, ptr: [*]const u8, len: usize) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_text = .{ .id = id, .text = ptr[0..len] } }) catch {};
    }

    fn cbImageEffect(userdata: ?*anyopaque, id: u32, fade: bool, present: bool, value: f32) callconv(.c) void {
        fromPtr(userdata).core.pushOp(.{ .image_effect = .{ .id = id, .kind = if (fade) .fade else .blur, .value = if (present) value else null } }) catch {};
    }

    fn cbSetImage(userdata: ?*anyopaque, id: u32, src_ptr: ?[*]const u8, src_len: usize, fit_raw: u8, width: f32, height: f32) callconv(.c) void {
        const self = fromPtr(userdata);
        const src: ?[]const u8 = if (src_ptr) |p| p[0..src_len] else null;
        const fit: ?ops.ImageFit = switch (fit_raw) {
            0 => .contain,
            1 => .cover,
            2 => .fill,
            else => null,
        };
        self.core.pushOp(.{ .set_image = .{ .id = id, .src = src, .fit = fit, .width = width, .height = height } }) catch {};
    }

    fn cbSetInputValue(userdata: ?*anyopaque, id: u32, ptr: [*]const u8, len: usize) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_input_value = .{ .id = id, .value = ptr[0..len] } }) catch {};
    }

    fn cbSetInputPlaceholder(userdata: ?*anyopaque, id: u32, ptr: [*]const u8, len: usize) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_input_placeholder = .{ .id = id, .text = ptr[0..len] } }) catch {};
    }

    fn toDim(kind: u8, v: f32) ops.Dim {
        return switch (kind) {
            1 => .{ .px = v },
            2 => .{ .percent = v },
            else => .auto,
        };
    }

    fn toColor(rgba: [4]f32) ops.Color {
        return .{ .r = rgba[0], .g = rgba[1], .b = rgba[2], .a = rgba[3] };
    }

    fn toStateStyle(js_ss: NshJsStateStyle) ?ops.StateStyle {
        if (js_ss.present == 0) return null;
        return .{
            .color = if (js_ss.has_color != 0) toColor(js_ss.color_rgba) else null,
            .bg = if (js_ss.has_bg != 0) toColor(js_ss.bg_rgba) else null,
            .border_color = if (js_ss.has_border_color != 0) toColor(js_ss.border_rgba) else null,
            .outline = js_ss.outline,
            .border_width = if (js_ss.has_border_width != 0) js_ss.border_width else null,
            .corner_radius = if (js_ss.has_corner_radius != 0) js_ss.corner_radius else null,
            .opacity = if (js_ss.has_opacity != 0) js_ss.opacity else null,
        };
    }

    export fn nsh_list_alignment(userdata: ?*anyopaque, id: u32, bottom: bool) void {
        fromPtr(userdata).core.pushOp(.{ .list_alignment = .{ .id = id, .bottom = bottom } }) catch {};
    }

    export fn nsh_list_follow(userdata: ?*anyopaque, id: u32, threshold: f32, animated: bool) void {
        fromPtr(userdata).core.pushOp(.{ .list_follow = .{
            .id = id,
            .threshold = if (threshold >= 0) threshold else null,
            .animated = animated,
        } }) catch {};
    }

    export fn nsh_list_parent(userdata: ?*anyopaque, id: u32, enabled: bool) bool {
        fromPtr(userdata).core.pushOp(.{ .list_parent = .{ .id = id, .enabled = enabled } }) catch return false;
        return true;
    }

    export fn nsh_sticky_indices(userdata: ?*anyopaque, id: u32, data: ?[*]const u32, len: usize) bool {
        const indices = if (data) |ptr| ptr[0..len] else &.{};
        fromPtr(userdata).core.pushOp(.{ .list_sticky = .{ .id = id, .indices = indices } }) catch return false;
        return true;
    }

    export fn nsh_sticky_offset(userdata: ?*anyopaque, id: u32, value: f32, binding: u32) bool {
        fromPtr(userdata).core.pushOp(.{ .list_sticky_offset = .{ .id = id, .value = value, .binding = binding } }) catch return false;
        return true;
    }

    export fn nsh_list_inverted(userdata: ?*anyopaque, id: u32, enabled: bool) void {
        fromPtr(userdata).core.pushOp(.{ .list_inverted = .{ .id = id, .enabled = enabled } }) catch {};
    }

    export fn nsh_list_columns(userdata: ?*anyopaque, id: u32, count: u32) void {
        fromPtr(userdata).core.pushOp(.{ .list_columns = .{ .id = id, .count = count } }) catch {};
    }

    export fn nsh_list_content(userdata: ?*anyopaque, id: u32, decl: ?*const NshJsStyle, ptr: [*]const u8, len: usize) void {
        const self = fromPtr(userdata);
        const style = if (decl) |st| decodeStyle(.{}, st) else core.tailwind.parse(ptr[0..len]).style;
        const mask: u8 = if (decl) |st| st.has_padding | ((st.has_gap & 2) << 3) | ((st.has_gap & 1) << 6) | (st.has_align_items << 5) else 0;
        self.core.pushOp(.{ .set_list_content = .{
            .id = id,
            .classes = decl == null,
            .value = .{ .padding = style.padding, .gap = style.gap_h, .cross_gap = style.gap_w, .align_items = style.align_items, .mask = mask },
        } }) catch {};
    }

    fn cbSetStyle(userdata: ?*anyopaque, id: u32, js_st: *const NshJsStyle) callconv(.c) void {
        const self = fromPtr(userdata);
        // A JSX style binding supplies a complete declaration. Starting
        // from the rendered style would retain removed properties and
        // turn a previous class value into a permanent inline override.
        const base = if (js_st.patch != 0) if (self.core.getNode(id)) |node| node.inline_style orelse ops.Style{} else ops.Style{} else ops.Style{};
        var style = decodeStyle(base, js_st);
        // setStyle patches the two halves independently. JSX never needs
        // to concatenate buffers because its binding replaces both.
        var combined: ?[]core.filter.Filter = null;
        defer if (combined) |list| self.alloc.free(list);
        if (js_st.patch != 0) {
            const front = if (style.has_filters) style.filters[0..style.filter_count] else base.filters[0..base.filter_count];
            const back = if (js_st.backdrop.specified & 1 != 0) style.filters[style.filter_count..] else base.filters[base.filter_count..];
            style.has_filters = style.has_filters or base.has_filters;
            style.filter_count = @intCast(front.len);
            if (back.len == 0) {
                style.filters = front;
            } else if (front.len == 0) {
                style.filters = back;
            } else {
                combined = std.mem.concat(self.alloc, core.filter.Filter, &.{ front, back }) catch return;
                style.filters = combined.?;
            }
        }
        self.core.pushOp(.{ .set_style = .{ .id = id, .style = style } }) catch {};
    }

    fn decodeStyle(base: ops.Style, js_st: *const NshJsStyle) ops.Style {
        var style = base;

        if (js_st.inset_clip.enabled) style.clip_path = &js_st.inset_clip;
        if (!js_st.transform.empty()) style.transform = &js_st.transform;
        if (js_st.grid) |spec| style.grid = spec;
        if (js_st.justify_items != 0) style.justify_items = @fromBackingInt(js_st.justify_items);
        if (js_st.justify_self != 0) style.justify_self = @fromBackingInt(js_st.justify_self);
        if (js_st.direction != 0) style.direction = if (js_st.direction == 1) null else js_st.direction == 3;
        if (js_st.has_logical != 0) style.logical = &js_st.logical;
        if (js_st.has_display != 0) {
            style.explicit_display = true;
            style.display = switch (js_st.display) {
                1 => .block,
                2 => .none,
                3 => .grid,
                else => .flex,
            };
        }
        if (js_st.has_flex_direction != 0) {
            style.flex_direction = @fromBackingInt(js_st.flex_direction);
            style.explicit_direction = true;
        }
        if (js_st.flex_wrap != 0) {
            style.flex_wrap = js_st.flex_wrap != 1;
            style.wrap_reverse = js_st.flex_wrap == 3;
            style.explicit_wrap = true;
        }
        if (js_st.has_justify_content != 0) {
            style.justify_content = @fromBackingInt(js_st.justify_content);
        }
        if (js_st.has_align_items != 0) {
            style.align_items = @fromBackingInt(js_st.align_items);
            style.explicit_align_items = true;
        }
        if (js_st.align_content != 0) style.align_content = @fromBackingInt(js_st.align_content);
        if (js_st.has_flex_grow != 0) {
            style.flex_grow = js_st.flex_grow;
            style.explicit_grow = true;
        }
        if (js_st.has_flex_shrink != 0) {
            style.flex_shrink = js_st.flex_shrink;
            style.explicit_shrink = true;
        }
        style.has_filters = js_st.has_filters != 0;
        style.filter_count = @intCast(js_st.filter_count);
        if (js_st.filters) |ptr| {
            style.filters = ptr[0..js_st.filter_total];
        }
        style.has_gradients = js_st.has_gradients != 0;
        style.mask_count = @intCast(js_st.mask_count);
        style.gradients = if (js_st.gradients) |ptr| ptr[0..js_st.gradient_count] else &.{};
        style.has_text_shadow = js_st.text_shadow_state != 0;
        if (js_st.text_shadow_state == 2) style.text_shadow = js_st.text_shadow;
        style.has_shadows = js_st.has_shadows != 0;
        if (style.has_shadows) style.shadows = if (js_st.shadows) |ptr| ptr[0..js_st.shadow_count] else &.{};
        if (js_st.has_z_index != 0) style.z_index = js_st.z_index;
        if (js_st.user_select != 0) style.user_select = @fromBackingInt(js_st.user_select);
        if (js_st.overflow != 0) style.overflow = @fromBackingInt(js_st.overflow);
        style.cursor = @fromBackingInt(js_st.cursor);
        style.visibility = @fromBackingInt(js_st.visibility);
        style.pointer_events = std.enums.fromInt(ops.PointerEvents, js_st.pointer_events) orelse .inherit;
        if (js_st.position != 0) style.position = @fromBackingInt(js_st.position - 1);
        style.sticky_binding = js_st.sticky_binding;
        if (js_st.basis_kind != 0) style.flex_basis = toDim(js_st.basis_kind - 1, js_st.basis);
        for (js_st.inset_kind, 0..) |kind, i| if (kind != 0) {
            style.inset[i] = toDim(kind - 1, js_st.inset[i]);
        };
        inline for (ops.Style.size_fields, 0..) |key, i| {
            const kind = js_st.size_kind[i];
            if (kind != 0) @field(style, key) = toDim(kind - 1, js_st.sizes[i]);
            if (kind == 1) style.explicit_auto |= 1 << i;
        }
        if (js_st.has_ratio != 0) style.aspect_ratio = js_st.aspect_ratio;
        if (js_st.box_sizing != 0) style.content_box = js_st.box_sizing == 2;
        style.environment.bits = js_st.environment;
        if (js_st.has_padding != 0) {
            style.explicit_padding = js_st.has_padding;
            style.percent_padding = js_st.percent_padding;
            inline for (ops.Style.edges, 0..) |edge, i| @field(style.padding, edge) = js_st.padding[i];
        }
        if (js_st.align_self != 0) {
            style.align_self = @fromBackingInt(@intCast(js_st.align_self - 1));
            style.explicit_align_self = true;
        }
        inline for (ops.Style.edges, 0..) |edge, i| {
            if (js_st.margin_kind[i] != 0) {
                style.margin_kind[i] = @fromBackingInt(@intCast(js_st.margin_kind[i]));
                @field(style.margin, edge) = js_st.margin[i];
            }
        }
        if (js_st.has_gap != 0) {
            style.gap_w = js_st.gap_w;
            style.gap_h = js_st.gap_h;
        }
        if (js_st.has_bg == 2) style.current_bg = js_st.current_bg else if (js_st.has_bg != 0) style.bg = toColor(js_st.bg_rgba);
        if (js_st.has_hover_bg != 0) style.hover_bg = toColor(js_st.hover_bg_rgba);
        if (js_st.has_active_bg != 0) style.active_bg = toColor(js_st.active_bg_rgba);
        if (js_st.has_border_color != 0) {
            if (js_st.has_border_color == 2) style.current_border = js_st.current_border else style.border_color = toColor(js_st.border_rgba);
            style.sides.color_mask = 0;
        }
        style.outline.merge(js_st.outline);
        if (js_st.has_border_width != 0) {
            style.has_border_width = true;
            style.border_width = @max(0, js_st.border_width);
            style.sides.width_mask = 0;
        }
        style.sides.merge(js_st.sides);
        if (js_st.has_corner_radius != 0) {
            style.has_radius = true;
            style.corner_radius = @max(0, js_st.corner_radius);
        }
        if (js_st.has_opacity != 0) {
            style.has_opacity = true;
            style.opacity = js_st.opacity;
        }
        if (js_st.has_transition_ms != 0) style.transition_ms = js_st.transition_ms;
        style.backdrop.merge(js_st.backdrop);
        for (style.filters[style.filter_count..]) |f| if (f.kind == .blur) {
            style.backdrop.blur = @max(style.backdrop.blur, f.value);
        };
        if (js_st.animation.fields != 0) style.keyframes = &js_st.animation;
        if (js_st.transition.specified != 0) style.transition = js_st.transition;
        if (js_st.edit_mask != 0) {
            inline for (0..3) |i| if (js_st.edit_mask & (1 << i) != 0) {
                style.edit_colors.set(@fromBackingInt(@intCast(i)), toColor(js_st.edit_colors[i]));
            };
        }
        if (js_st.has_tint != 0) style.tint_color = toColor(js_st.tint_rgba);
        style.image_position.merge(js_st.image_position);
        if (js_st.object_fit != 0) style.object_fit = @fromBackingInt(@intCast(js_st.object_fit - 1));
        style.text_mask = .{ .color = js_st.has_text_color != 0, .size = js_st.has_font_size != 0, .weight = js_st.has_font_bold != 0 };
        if (js_st.italic != 0) style.italic = js_st.italic == 2;
        if (js_st.vertical_align.kind != .unset) style.vertical_align = js_st.vertical_align;
        if (js_st.text_transform != .inherit) style.text_transform = js_st.text_transform;
        style.decoration.merge(js_st.decoration);
        if (js_st.has_text_color != 0) style.text_color = toColor(js_st.text_rgba);
        if (js_st.has_font_size != 0) style.font_size = js_st.font_size;
        if (js_st.paragraph_mask != 0) {
            style.paragraph.overlay(js_st.paragraph, js_st.paragraph_mask);
            style.paragraph_mask |= js_st.paragraph_mask;
            if (js_st.paragraph_mask & 4 != 0) style.tracking_em = js_st.tracking_em != 0;
            if (js_st.paragraph_mask & ops.Paragraph.indent_bit != 0) style.indent_em = js_st.indent_em != 0;
        }
        if (js_st.has_font_bold != 0) style.font_bold = (js_st.font_bold != 0);
        if (toStateStyle(js_st.hover_style)) |hs| style.hover_style = hs;
        if (toStateStyle(js_st.active_style)) |as| style.active_style = as;
        if (toStateStyle(js_st.focus_style)) |fs| style.focus_style = fs;
        if (toStateStyle(js_st.disabled_style)) |ds| style.disabled_style = ds;

        return style;
    }

    export fn nsh_native_scheme(userdata: ?*anyopaque, system_dark: *bool) u8 {
        const rt = fromPtr(userdata);
        system_dark.* = rt.system_dark;
        return switch (rt.core.scheme) {
            .light => 0,
            .dark => 1,
            .system => 2,
        };
    }

    export fn nsh_region(tag: [*:0]const u8, result: *core.device.Region) void {
        result.* = core.device.Region.of(std.mem.span(tag));
    }

    export fn nsh_region_dependency(userdata: ?*anyopaque, changed: bool) void {
        const version = &fromPtr(userdata).region_version;
        if (changed) version.set(version.getUntracked() +% 1) else _ = version.get();
    }

    export fn nsh_locale_dependency(userdata: ?*anyopaque, tag: ?[*:0]const u8) void {
        const version = &fromPtr(userdata).locale_version;
        if (tag) |value| {
            const bytes = std.mem.span(value);
            _ = nsh_menu_publish(userdata, 4, bytes.ptr, bytes.len);
            version.set(version.getUntracked() +% 1);
        } else _ = version.get();
    }

    fn preferencesChanged(ptr: *anyopaque, dark: ?bool, tag: ?[]const u8) void {
        const self = fromPtr(ptr);
        if (dark) |value| {
            self.system_dark = value;
            if (self.core.scheme == .system) _ = cbScheme(ptr, 2);
        }
        if (tag) |locale| qjs_system_locale(self.qjs, locale.ptr, locale.len);
    }

    fn cbScheme(userdata: ?*anyopaque, mode: i32) callconv(.c) bool {
        const self = fromPtr(userdata);
        const theme = &self.core.theme;
        if (mode < 0) {
            _ = self.scheme_version.get();
        } else {
            self.core.scheme = switch (mode) {
                0 => .light,
                1 => .dark,
                else => .system,
            };
            const dark = if (mode == 2) self.system_dark else mode == 1;
            if (dark != theme.dark) {
                theme.dark = dark;
                self.core.invalidateTheme();
                self.scheme_version.set(self.scheme_version.getUntracked() +% 1);
            }
        }
        return theme.dark;
    }

    fn cbToken(userdata: ?*anyopaque, ptr: [*]const u8, len: usize, str: *[*]const u8, size: *usize, num: *f64) callconv(.c) u8 {
        const self = fromPtr(userdata);
        _ = self.theme_version.get();
        _ = self.scheme_version.get();
        const token = self.core.theme.get(ptr[0..len]) orelse return 0;
        switch (token) {
            .color => |c| {
                num.* = @floatFromInt(c);
                return 1;
            },
            .number => |n| {
                num.* = n;
                return 2;
            },
            .font => |name| {
                str.* = name.ptr;
                size.* = name.len;
                return 3;
            },
        }
    }

    fn cbSetTheme(userdata: ?*anyopaque, ptr: ?[*]const u8, len: usize, err_buf: [*]u8, cap: usize) callconv(.c) bool {
        const self = fromPtr(userdata);
        const built = if (self.core.assets) |s| s.theme else null;
        var bad: []const u8 = "";
        defer self.alloc.free(bad);
        const json = if (ptr) |p| p[0..len] else built;
        self.core.theme.install(self.alloc, json, &bad) catch |err| {
            _ = std.fmt.bufPrint(err_buf[0 .. cap - 1], "{s} {s}", .{ @errorName(err), bad[0..@min(100, bad.len)] }) catch {};
            return false;
        };
        self.core.invalidateTheme();
        self.theme_version.set(self.theme_version.getUntracked() +% 1);
        return true;
    }

    fn cbSetClass(userdata: ?*anyopaque, id: u32, ptr: [*]const u8, len: usize) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_class = .{ .id = id, .class_name = ptr[0..len] } }) catch {};
    }

    fn cbSetStateStyle(userdata: ?*anyopaque, id: u32, slot: u8, js_ss: *const NshJsStateStyle) callconv(.c) void {
        const self = fromPtr(userdata);
        const st_slot = std.enums.fromInt(ops.StateSlot, slot) orelse return;
        self.core.pushOp(.{ .set_state_style = .{
            .id = id,
            .slot = st_slot,
            .state_style = toStateStyle(js_ss.*),
        } }) catch {};
    }

    export fn nsh_described_by(userdata: ?*anyopaque, id: u32, target: u32) void {
        fromPtr(userdata).core.pushOp(.{ .describe_by = .{ .id = id, .target = target } }) catch {};
    }

    export fn nsh_accessibility_label(userdata: ?*anyopaque, id: u32, value: [*]const u8, len: usize, kind: u8) void {
        fromPtr(userdata).core.pushOp(.{ .set_label = .{ .id = id, .text = value[0..len], .kind = std.enums.fromInt(ops.LabelKind, kind) orelse return } }) catch {};
    }

    export fn nsh_ref_command(userdata: ?*anyopaque, id: u32, action: u8) bool {
        const kind = std.enums.fromInt(@FieldType(ops.RefCommand, "action"), action) orelse return false;
        fromPtr(userdata).core.pushOp(.{ .ref_command = .{ .id = id, .action = kind } }) catch return false;
        return true;
    }

    export fn nsh_request_focus(userdata: ?*anyopaque, id: u32) void {
        fromPtr(userdata).core.pushOp(.{ .request_focus = .{ .id = id } }) catch {};
    }

    export fn nsh_request_blur(userdata: ?*anyopaque, id: u32) bool {
        fromPtr(userdata).core.pushOp(.{ .request_focus = .{ .id = id, .focused = false } }) catch return false;
        return true;
    }

    export fn nsh_press_delay(userdata: ?*anyopaque, id: u32, ms: f32) void {
        fromPtr(userdata).core.pushOp(.{ .press_delay = .{ .id = id, .ms = ms } }) catch {};
    }

    export fn nsh_set_hit_slop(userdata: ?*anyopaque, id: u32, sides: *const [4]f32) void {
        fromPtr(userdata).core.pushOp(.{ .set_hit_slop = .{ .id = id, .sides = sides.* } }) catch {};
    }

    export fn nsh_set_accessibility(userdata: ?*anyopaque, id: u32, index: u8, value: u8) void {
        const field = std.enums.fromInt(ops.Accessibility.Field, index) orelse return;
        fromPtr(userdata).core.pushOp(.{ .set_accessibility = .{ .id = id, .field = field, .value = value } }) catch {};
    }

    export fn nsh_selectable(userdata: ?*anyopaque, id: u32, value: bool) void {
        fromPtr(userdata).core.pushOp(.{ .set_selectable = .{ .id = id, .enabled = value } }) catch {};
    }

    export fn nsh_macos_backdrop(userdata: ?*anyopaque, id: u32, material: u8, blending: u8, state: u8) void {
        fromPtr(userdata).core.pushOp(.{ .set_macos_backdrop = .{ .id = id, .spec = .{
            .material = @fromBackingInt(material),
            .blending = @fromBackingInt(blending),
            .state = @fromBackingInt(state),
        } } }) catch {};
    }

    export fn nsh_window_parts(userdata: ?*anyopaque, id: u32, parts: u8) void {
        fromPtr(userdata).core.pushOp(.{ .set_window_parts = .{ .id = id, .parts = @bitCast(parts) } }) catch {};
    }

    export fn nsh_choice(userdata: ?*anyopaque, id: u32, value: c_int) void {
        const role = std.enums.fromInt(core.ops.Choice, value) orelse return;
        fromPtr(userdata).core.pushOp(.{ .set_choice = .{ .id = id, .role = role } }) catch {};
    }

    fn cbSetDisabled(userdata: ?*anyopaque, id: u32, dis: u8) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_disabled = .{ .id = id, .disabled = dis != 0 } }) catch {};
    }

    fn cbSetInputMaxLength(userdata: ?*anyopaque, id: u32, ml: u32) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_input_max_length = .{ .id = id, .max_length = ml } }) catch {};
    }

    fn cbListen(userdata: ?*anyopaque, id: u32, event_kind: u8, enabled: u8) callconv(.c) void {
        const self = fromPtr(userdata);
        const ev = std.enums.fromInt(ops.EventKind, event_kind) orelse return;
        self.core.pushOp(.{ .listen = .{ .id = id, .event = ev, .enabled = enabled != 0 } }) catch return;
        if (ev == .multiline and enabled != 0) {
            if (self.sink) |sink| if (sink.vtable.prepare_multiline) |prepare| prepare(sink.ptr);
        }
    }

    fn invokeTask(task: *anyopaque, frame_ms: ?f64) void {
        qjs_task_run(task, frame_ms orelse -1);
    }

    fn releaseTask(task: *anyopaque) void {
        qjs_task_release(task);
    }

    fn cbSchedule(userdata: ?*anyopaque, kind: u8, ms: f64, task: *anyopaque) callconv(.c) u32 {
        const self = fromPtr(userdata);
        return self.core.tasks.schedule(self.alloc, ms, kind == 1, kind == 2, .{
            .ptr = task,
            .invoke = invokeTask,
            .release = releaseTask,
        }) catch 0;
    }

    fn cbCancel(userdata: ?*anyopaque, id: u32, frame: u8) callconv(.c) void {
        fromPtr(userdata).core.tasks.cancel(id, frame != 0);
    }

    export fn nsh_window_owned(userdata: ?*anyopaque) bool {
        return fromPtr(userdata).graph.current_owner != 0;
    }

    export fn nsh_layout_rtl(userdata: ?*anyopaque, id: u32) bool {
        return fromPtr(userdata).core.layoutRtl(id);
    }

    export fn nsh_can_sample_color(userdata: ?*anyopaque) bool {
        const rt = fromPtr(userdata);
        return @import("builtin").os.tag == .macos and !rt.isolated and rt.core.tasks.virtual_ns == null and
            rt.sink != null and rt.sink.?.vtable.desktop;
    }

    export fn nsh_web_access(userdata: ?*anyopaque) u8 {
        const rt = fromPtr(userdata);
        const headless = rt.isolated or rt.core.tasks.virtual_ns != null or @import("builtin").os.tag != .macos;
        const assets = rt.core.assets orelse return if (headless) 9 else 13;
        return assets.webAccess(headless);
    }

    export fn nsh_notifications_mode(userdata: ?*anyopaque) u8 {
        const tree = fromPtr(userdata).core;
        if (tree.assets) |store| if (store.desktop) |rules| {
            if (!rules.value.notifications) return 0;
        };
        return if (tree.tasks.virtual_ns != null) 1 else 2;
    }

    export fn nsh_close_paired_window(userdata: ?*anyopaque) c_int {
        const self = fromPtr(userdata);
        const channel = self.child_channel orelse return 0;
        if (!self.closing) {
            channel.close() catch return -1;
            self.core.interaction_dirty = true;
        }
        return 1;
    }

    fn embedded(self: *QuickJsRuntime) bool {
        return if (self.sink) |sink| sink.vtable.embedded else false;
    }

    export fn nsh_application_allowed(userdata: ?*anyopaque) bool {
        const rt = fromPtr(userdata);
        if (rt.embedded()) return false;
        const assets = rt.core.assets orelse return true;
        return assets.allowsApplication();
    }

    export fn nsh_window_allowed(userdata: ?*anyopaque, kind: [*:0]const u8, level: [*:0]const u8, pass: bool) bool {
        const rt = fromPtr(userdata);
        if (rt.embedded()) return false;
        const tree = rt.core;
        var grant = core.desktop.WindowGrant{};
        if (tree.assets) |store| if (store.desktop) |rules| {
            grant = rules.value.windows orelse return false;
        };
        return grant.allows(std.mem.span(kind), std.mem.span(level), pass, tree.surfaces.count() + 1);
    }

    export fn nsh_window_surface(userdata: ?*anyopaque, id: u32, w: f32, h: f32, visible: c_int) bool {
        const tree = fromPtr(userdata).core;
        if (visible < 0) return tree.surfaces.swapRemove(id);
        tree.setSurfaceSize(id, .{ .w = w, .h = h }) catch return false;
        tree.surfaces.getPtr(id).?.visible = visible != 0;
        return true;
    }

    export fn nsh_lifecycle(userdata: ?*anyopaque) u8 {
        const d = &fromPtr(userdata).core.device;
        return @backingInt(if (d.signals) |s| s.lifecycle.get() else d.current.lifecycle);
    }

    export fn nsh_wakes(userdata: ?*anyopaque) u32 {
        const d = &fromPtr(userdata).core.device;
        return if (d.signals) |s| s.wakes.get() else d.current.wakes;
    }

    export fn nsh_accent(userdata: ?*anyopaque) u32 {
        const d = &fromPtr(userdata).core.device;
        const shades = (if (d.signals) |s| s.accent.get() else d.current.accent) orelse return 0x1000000;
        return if (cbScheme(userdata, -1)) shades.dark else shades.light;
    }

    export fn nsh_route(userdata: ?*anyopaque) u8 {
        const d = &fromPtr(userdata).core.device;
        return (if (d.signals) |s| s.network.get() else d.current.network).bits();
    }

    export fn nsh_pixel_ratio(userdata: ?*anyopaque) f32 {
        const tree = fromPtr(userdata).core;
        return if (tree.pixel_signal) |signal| signal.get() else tree.pixel_ratio;
    }

    export fn nsh_compact(userdata: ?*anyopaque, vertical: bool) bool {
        const tree = fromPtr(userdata).core;
        if (tree.class_signals[@intFromBool(vertical)]) |signal| return signal.get();
        return (if (vertical) tree.viewport.h else tree.viewport.w) < 600;
    }

    fn cbViewport(userdata: ?*anyopaque, values: [*]f32) callconv(.c) void {
        const tree = fromPtr(userdata).core;
        if (tree.size_signal) |sig| _ = sig.get();
        values[0] = tree.viewport.w;
        values[1] = tree.viewport.h;
        values[2] = tree.titlebar_inset;
    }

    fn cbConfigureWindow(userdata: ?*anyopaque, title: ?[*]const u8, len: usize, restore_id: [*]const u8, id_len: usize, dims: [*]const f32, activate: u8) callconv(.c) c_int {
        const tree = fromPtr(userdata).core;
        if (!nsh_application_allowed(userdata)) return 0;
        var config = core.mount.Window{
            .title = if (title) |s| s[0..len] else null,
            .restore_id = restore_id[0..id_len],
            .min_size = .{ .w = dims[2], .h = dims[3] },
            .bar_height = dims[4],
            .activate = activate != 0,
            .size = tree.window.size,
        };
        if (!tree.fixed_viewport and (dims[0] > 0 or dims[1] > 0)) {
            config.size = .{
                .w = @max(dims[2], if (dims[0] > 0) dims[0] else tree.viewport.w),
                .h = @max(dims[3], if (dims[1] > 0) dims[1] else tree.viewport.h),
            };
        }
        const next = config.clone(tree.alloc) catch return -1;
        tree.window.deinit(tree.alloc);
        tree.window = next;
        tree.window_dirty = true;
        if (next.size) |size| tree.setViewport(size);
        // Offscreen runners receive no native title-bar geometry reports.
        return @intFromBool(tree.tasks.virtual_ns == null and !fromPtr(userdata).isolated);
    }

    // Failed staged reloads can reuse a generation, so IDs never restart per VM.
    var next_task = std.atomic.Value(u64).init(1);

    pub fn hasPendingNative(self: *QuickJsRuntime) bool {
        return self.host_calls.count() != 0 or qjs_http_pending(self.qjs) or qjs_audio_pending(self.qjs) or self.native_waiting != 0 or self.children.pending.count() != 0 or self.renders.pending.count() != 0 or self.file_service.pending.count() != 0 or self.desktop.tasks.count() != 0 or self.popup_id != 0;
    }

    fn desktopReply(ptr: *anyopaque, reply: core.desktop.Reply) void {
        const self = fromPtr(ptr);
        if (reply.id == 0) {
            if (reply.status == 3) {
                if (nsh_notifications_mode(self) == 0) return;
                qjs_rt_notification(self.qjs, reply.value.ptr, reply.value.len);
            } else if (reply.status == 2) {
                const store = self.core.assets orelse return;
                const claims = store.links orelse return;
                if (!claims.value.accepts(reply.value)) return;
                qjs_rt_link(self.qjs, reply.value.ptr, reply.value.len);
            } else if (reply.status > 0) qjs_rt_shell(self.qjs, reply.value.ptr, reply.value.len);
        } else if (reply.menu) |tag| {
            const popup = reply.id == self.popup_id;
            if (!popup and reply.id != self.menu_id) return;
            if (popup) self.popup_id = 0;
            qjs_rt_menu(self.qjs, popup, tag);
        } else self.desktop.resolve(reply);
        qjs_rt_drain_jobs(self.qjs);
    }

    export fn nsh_displays(userdata: ?*anyopaque, len: *usize) [*]const u8 {
        const tree = fromPtr(userdata).core;
        _ = tree.display_signal.?.get();
        const bytes = if (tree.displays.len > 0) tree.displays else "[]";
        len.* = bytes.len;
        return bytes.ptr;
    }

    export fn nsh_insets(userdata: ?*anyopaque, keyboard: bool, out: *[4]f32) void {
        const signals = fromPtr(userdata).core.device.signals.?;
        if (keyboard) {
            const frame = signals.keyboard.get();
            out.* = .{ frame.height, frame.duration, 0, 0 };
        } else {
            const area = signals.safe_area.get();
            out.* = .{ area.top, area.right, area.bottom, area.left };
        }
    }

    export fn nsh_input_modality(userdata: ?*anyopaque) u8 {
        return @backingInt(fromPtr(userdata).core.modality_signal.?.get());
    }

    export fn nsh_fps_query(userdata: ?*anyopaque, stats: ?*core.perf.Reading) bool {
        const monitor = &fromPtr(userdata).core.perf;
        if (stats) |out| {
            out.* = monitor.stats.?.get();
            return out.valid;
        }
        return monitor.enabled.?.get();
    }

    export fn nsh_fps_set(userdata: ?*anyopaque, enabled: bool, mode: u8) void {
        const request = &fromPtr(userdata).core.perf.request;
        if (mode == 0) request.enabled = enabled else request.mode = std.enums.fromInt(core.perf.Mode, mode);
    }

    export fn nsh_accessibility(userdata: ?*anyopaque, reader: u8) bool {
        const tree = fromPtr(userdata).core;
        return if (reader != 0) tree.reader_signal.?.get() else tree.motion_signal.?.get();
    }

    export fn nsh_menu_stroke(text: [*]const u8, len: usize) u32 {
        const stroke = core.keymap.Stroke.parse(text[0..len]) catch return 0;
        const editing: u32 = @intFromBool(stroke.editsText());
        return @as(u16, @bitCast(stroke)) | (editing << 16);
    }

    // A bar lives across many selections. Keep only its latest callback
    // and one immutable description per commit, outside the promise queue.
    export fn nsh_menu_publish(userdata: ?*anyopaque, kind: u8, data: [*]const u8, len: usize) bool {
        const self = fromPtr(userdata);
        if (self.embedded()) return true;
        const tree = self.core;
        // Local popups and locale updates belong to the view. Mixed shell
        // commands are checked after decoding, before native dispatch.
        if ((kind == 0 or kind == 2 or kind == 5) and !nsh_application_allowed(userdata)) return true;
        if (len > 16 * 1024 * 1024) return false;
        const bytes = tree.alloc.dupe(u8, data[0..len]) catch return false;
        const id = if (kind >= 3) 0 else next_task.fetchAdd(1, .monotonic);
        const op: core.desktop.Op = switch (kind) {
            0 => .app_menu,
            1 => .popup_menu,
            2 => .menu_role,
            4 => .menu_locale,
            5 => .tray,
            else => .shell,
        };
        const cmd = core.desktop.Request{ .op = op, .id = id, .value = bytes, .extra = "" };
        // A responder action is an ordering barrier. Coalesce consecutive
        // updates to one menu without moving them across another command.
        if ((op == .app_menu or op == .popup_menu or op == .tray) and tree.commands.items.len != 0 and tree.commands.items[tree.commands.items.len - 1].op == op) {
            const old = tree.commands.pop().?;
            old.deinit(tree.alloc);
        }
        tree.commands.append(tree.alloc, cmd) catch {
            cmd.deinit(tree.alloc);
            return false;
        };
        if (op == .app_menu) self.menu_id = id;
        if (op == .popup_menu) self.popup_id = id;
        return true;
    }

    export fn nsh_desktop_start(userdata: ?*anyopaque, handle: *anyopaque, raw: c_int, value: [*]const u8, len: usize, html: [*]const u8, hlen: usize) ?[*:0]const u8 {
        const self = fromPtr(userdata);
        const op: core.desktop.Op = @fromBackingInt(@intCast(raw));
        self.desktop.start(self, next_task.fetchAdd(1, .monotonic), .{ .js = handle }, op, value[0..len], html[0..hlen]) catch |err| return switch (err) {
            error.InvalidUrl, error.InvalidImage => "ERR_INVALID_ARG_VALUE",
            error.AccessDenied => "ERR_ACCESS_DENIED",
            error.Quota => "ERR_NSH_QUOTA_EXCEEDED",
            error.Unavailable => "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM",
            else => "ENOMEM",
        };
        return null;
    }

    fn cbFileStart(userdata: ?*anyopaque, req: *const files.Request) callconv(.c) ?[*:0]const u8 {
        const self = fromPtr(userdata);
        self.file_service.submit(self, next_task.fetchAdd(1, .monotonic), req) catch |err| return switch (err) {
            error.AccessDenied => "ERR_ACCESS_DENIED",
            error.Quota => "ERR_NSH_QUOTA_EXCEEDED",
            error.TooLarge => "ERR_OUT_OF_RANGE",
            error.InvalidPath => "ERR_INVALID_ARG_VALUE",
            error.Unavailable => "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM",
            else => "ENOMEM",
        };
        return null;
    }

    export fn nsh_native_op(userdata: ?*anyopaque, task: *anyopaque) bool {
        const self = fromPtr(userdata);
        const id = next_task.fetchAdd(1, .monotonic);
        const tree = self.core;
        tree.commands.ensureUnusedCapacity(tree.alloc, 1) catch return false;
        self.native_tasks.put(self.alloc, id, .{ .ptr = task, .waiting = false }) catch return false;
        tree.commands.appendAssumeCapacity(.{ .op = .module_op, .id = id, .value = "", .extra = "" });
        tree.has_module_ops = true;
        // As with measure(), run JS continuations only after publishing.
        cbRequestLayout(userdata);
        return true;
    }

    fn cbNativeStart(userdata: ?*anyopaque, task: *anyopaque) callconv(.c) u64 {
        const self = fromPtr(userdata);
        const wake = self.core.native_wake orelse return 0;
        const id = next_task.fetchAdd(1, .monotonic);
        self.native_tasks.put(self.alloc, id, .{ .ptr = task }) catch return 0;
        self.native_waiting += 1;
        wake.send(wake.ptr, id);
        return id;
    }

    fn cbNativeWake(userdata: ?*anyopaque, id: u64) callconv(.c) void {
        const wake = fromPtr(userdata).core.native_wake orelse return;
        wake.send(wake.ptr, id);
    }

    fn drainBatch(ptr: *anyopaque) void {
        qjs_rt_drain_jobs(fromPtr(ptr).qjs);
    }

    fn pollNative(ptr: *anyopaque, id: u64) void {
        const self = fromPtr(ptr);
        if (qjs_http_poll(self.qjs, id) or qjs_audio_poll(self.qjs, id) or self.children.poll(id) or self.renders.poll(self.alloc, id) or self.file_service.poll(self, id)) {
            qjs_rt_drain_jobs(self.qjs);
            return;
        }
        // Resolving a promise can enqueue more tasks and resize the map.
        const task = self.native_tasks.get(id) orelse return;
        if (qjs_native_poll(task.ptr, id)) {
            _ = self.native_tasks.remove(id);
            if (task.waiting) self.native_waiting -= 1;
            qjs_native_drop(task.ptr);
        } else if (task.waiting and qjs_native_background(task.ptr)) {
            // Wait for the initial poll to subscribe. An idle listener can
            // live for the whole VM without blocking --await-native.
            self.native_tasks.getPtr(id).?.waiting = false;
            self.native_waiting -= 1;
        }
    }

    /// Bind an entire synchronous module export before evaluating the app.
    pub fn bindNative(self: *QuickJsRuntime, module: [:0]const u8, name: [:0]const u8, adapter: *NativeAdapter) !void {
        if (!qjs_native_bind(self.qjs, module, name, adapter)) return error.InvalidNativeBinding;
    }

    pub fn deliverHost(self: *QuickJsRuntime, event: []const u8, json: []const u8) !void {
        if (!qjs_host_deliver(self.qjs, event.ptr, event.len, json.ptr, json.len)) return error.InvalidHostEvent;
        try self.checkCallbacks();
    }

    fn cbSystemInfo(userdata: ?*anyopaque, which: u32) callconv(.c) ?[*:0]const u8 {
        const self = fromPtr(userdata);
        const value: ?[:0]const u8 = switch (which) {
            0 => @tagName(@import("builtin").os.tag),
            1 => @tagName(@import("builtin").cpu.arch),
            2 => self.dirs.data,
            3 => if (self.core.assets != null and self.core.assets.?.home_dir) self.dirs.home else "",
            4 => self.dirs.cwd,
            5 => self.dirs.cache,
            6 => if (processRules(self).exit) "1" else null,
            else => null,
        };
        return if (value) |s| s.ptr else null;
    }

    const HostCall = struct {
        runtime: *QuickJsRuntime,
        handler: core.host.AsyncHandler,
        ticket: u64,
        timer: u32 = 0,
        promise: *anyopaque,
        timeout: f64,
        name: []const u8,

        fn release(_: *anyopaque) void {} // host_calls owns the record
        fn expire(raw: *anyopaque, _: ?f64) void {
            const call: *HostCall = @ptrCast(@alignCast(raw));
            const rt = call.runtime;
            call.timer = 0;
            _ = rt.host_calls.remove(call.ticket);
            if (call.handler.cancel) |cancel| cancel(call.handler.ptr, call.ticket);
            var buf: [256]u8 = undefined;
            const message = std.fmt.bufPrint(&buf, "nsh/host: {s} timed out after {d} ms", .{ call.name, @floor(call.timeout) }) catch "Host request timed out";
            call.finish("ETIMEDOUT", message);
            qjs_rt_drain_jobs(rt.qjs);
        }

        fn finish(call: *HostCall, code: ?[*:0]const u8, data: ?[]const u8) void {
            const rt = call.runtime;
            if (call.timer != 0) rt.core.tasks.cancelInternal(call.timer);
            qjs_host_finish(call.promise, code, if (data) |bytes| bytes.ptr else null, if (data) |bytes| bytes.len else 0);
            rt.alloc.free(call.name);
            rt.alloc.destroy(call);
        }
    };

    fn sendHost(self: *QuickJsRuntime, handler: core.host.AsyncHandler, post: bool, name: []const u8, json: []const u8, timeout: f64, out: *anyopaque) c_int {
        if (post) {
            _ = handler.send(handler.ptr, .{ .id = null, .name = name, .data = json }) catch null;
            return 0;
        }
        if (self.host_calls.count() >= core.host.max_pending) return 6;
        self.host_calls.ensureUnusedCapacity(self.alloc, 1) catch return 5;
        const call = self.alloc.create(HostCall) catch return 5;
        const saved = self.alloc.dupe(u8, name) catch {
            self.alloc.destroy(call);
            return 5;
        };
        const promise = qjs_host_defer(out) orelse {
            self.alloc.free(saved);
            self.alloc.destroy(call);
            return -1;
        };
        const id = next_task.fetchAdd(1, .monotonic);
        call.* = .{ .runtime = self, .handler = handler, .name = saved, .ticket = id, .promise = promise, .timeout = timeout };
        if (timeout > 0) {
            call.timer = self.core.tasks.schedule(self.alloc, timeout, false, false, .{
                .ptr = call,
                .internal = true,
                .invoke = HostCall.expire,
                .release = HostCall.release,
            }) catch {
                call.finish("ERR_NSH_HOST_ERROR", "Cannot schedule host deadline");
                return 0;
            };
        }
        self.host_calls.putAssumeCapacity(id, call);
        const failure = handler.send(handler.ptr, .{ .id = id, .name = name, .data = json }) catch |err| @errorName(err);
        if (failure) |message| {
            _ = self.host_calls.remove(id);
            call.finish("ERR_NSH_HOST_ERROR", message);
        }
        return 0;
    }

    fn hostDelivery(ptr: *anyopaque, message: core.host.Delivery) void {
        const self = fromPtr(ptr);
        if (message.kind == .event) {
            _ = qjs_host_deliver(self.qjs, message.name.ptr, message.name.len, message.data.ptr, message.data.len);
            return;
        }
        const entry = self.host_calls.fetchRemove(message.id) orelse return;
        entry.value.finish(if (message.kind == .reject) "ERR_NSH_HOST_ERROR" else null, message.data);
        qjs_rt_drain_jobs(self.qjs);
    }

    fn cbHost(userdata: ?*anyopaque, op: c_int, k: [*]const u8, kl: usize, v: [*]const u8, vl: usize, timeout: f64, out: *anyopaque) callconv(.c) c_int {
        const self = fromPtr(userdata);
        const channel = self.channel;
        if (op == 0) return if (qjs_host_response(out, channel.params.ptr, channel.params.len)) 0 else -1;
        if (op == 1) return @intFromBool(channel.handler != null or channel.async_handler != null);
        const name = k[0..kl];
        if (!core.host.validName(name)) return 2;
        // A standalone post has no recipient. Calls still check grants first.
        if (op == 4 and channel.handler == null and channel.async_handler == null) return 0;
        const grants = if (self.core.assets) |assets| assets.host_rules orelse "" else "";
        if (!core.host.allows(grants, name)) return 3;
        if (channel.async_handler) |handler| return self.sendHost(handler, op == 4, name, v[0..vl], timeout, out);
        const handler = channel.handler orelse return if (op == 4) 0 else 4;
        var arena = std.heap.ArenaAllocator.init(self.alloc);
        defer arena.deinit();
        const answer = handler.send(handler.ptr, arena.allocator(), op == 4, name, v[0..vl]) catch return if (op == 4) 0 else 5;
        return if (op == 4 or qjs_host_response(out, answer.ptr, answer.len)) 0 else -1;
    }

    fn cbStorageWatch(userdata: ?*anyopaque, through: u32) callconv(.c) bool {
        const self = fromPtr(userdata);
        const store = self.storage orelse &self.local_storage;
        if (through == 0) {
            store.unwatch(self);
        } else if (self.core.storage_wake) |sink| {
            store.watch(self, sink, through) catch return false;
        }
        return true;
    }

    fn storageChanged(ptr: *anyopaque, change: core.StorageChange) void {
        const self = fromPtr(ptr);
        const key: []const u8 = change.key orelse "";
        const value: []const u8 = change.value orelse "";
        qjs_storage_change(self.qjs, change.through, if (change.key != null) key.ptr else null, key.len, if (change.value != null) value.ptr else null, value.len);
    }

    fn cbStorage(userdata: ?*anyopaque, op: c_int, k: [*]const u8, kl: usize, v: [*]const u8, vl: usize, out: *anyopaque) callconv(.c) c_int {
        const self = fromPtr(userdata);
        const store = self.storage orelse &self.local_storage;
        const key = k[0..kl];
        switch (op) {
            0, 3 => {
                store.beginRead() catch return -1;
                defer store.endRead();
                if (op == 0) {
                    const value = store.get(key) orelse return 0;
                    return if (qjs_storage_string(out, -1, value.ptr, value.len)) 0 else -1;
                }
                const keys = store.keys(self.alloc) catch return -1;
                defer self.alloc.free(keys);
                for (keys, 0..) |name, i| {
                    if (!qjs_storage_string(out, @intCast(i), name.ptr, name.len)) return -1;
                }
            },
            else => {
                const change: Storage.Change = switch (op) {
                    1 => .set,
                    2 => .remove,
                    4 => .clear,
                    else => return -1,
                };
                store.update(self, change, key, v[0..vl]) catch |err| return if (err == error.StorageFull) 1 else -1;
            },
        }
        return 0;
    }

    fn cbClock(userdata: ?*anyopaque) callconv(.c) f64 {
        const tasks = &fromPtr(userdata).core.tasks;
        return tasks.millis(tasks.now());
    }

    fn cbSetListConfig(userdata: ?*anyopaque, list_id: u32, item_count: u32, item_height: f32, overscan: u32, height_mode: u8, initial_end: u8, initial_index: u32, at: u32, removed: u32, start: f32, end: f32) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_list_config = .{
            .id = list_id,
            .item_count = item_count,
            .item_height = item_height,
            .overscan = overscan,
            .variable = height_mode == 1,
            .fixed_separator = height_mode == 2,
            .at = at,
            .removed = removed,
            .start_threshold = if (start < 0) null else start,
            .end_threshold = if (end < 0) null else end,
            .initial_end = initial_end != 0,
            .initial_index = if (initial_index == std.math.maxInt(u32)) null else initial_index,
        } }) catch {};
    }

    fn cbSetListExtra(userdata: ?*anyopaque, list_id: u32, role: u8, node_id: u32) callconv(.c) void {
        fromPtr(userdata).core.pushOp(.{ .set_list_extra = .{ .list_id = list_id, .role = role, .node_id = node_id } }) catch {};
    }

    fn cbSetListCell(userdata: ?*anyopaque, list_id: u32, slot_id: u32, cell_node_id: u32) callconv(.c) void {
        const self = fromPtr(userdata);
        self.core.pushOp(.{ .set_list_cell = .{
            .list_id = list_id,
            .slot_id = slot_id,
            .cell_node_id = cell_node_id,
        } }) catch {};
    }

    // QuickJS owns the value. Only dependency edges live in the graph.
    fn cbSignalCreate(userdata: ?*anyopaque) callconv(.c) u64 {
        const sig = fromPtr(userdata).graph.createSignal(void, {}) catch return std.math.maxInt(u64);
        return sig.id;
    }

    fn cbSignalTrack(userdata: ?*anyopaque, sig_id: u64) callconv(.c) void {
        fromPtr(userdata).graph.track(sig_id);
    }

    fn cbSignalNotify(userdata: ?*anyopaque, sig_id: u64) callconv(.c) void {
        fromPtr(userdata).graph.notify(sig_id);
    }

    fn cbSetTracking(userdata: ?*anyopaque, enabled: u8) callconv(.c) u8 {
        return @intFromBool(fromPtr(userdata).graph.setTracking(enabled != 0));
    }

    fn cbOnCleanup(userdata: ?*anyopaque, callback: *anyopaque) callconv(.c) c_int {
        const Cleanup = struct {
            fn run(ptr: *anyopaque, _: std.mem.Allocator) void {
                qjs_run_cleanup(ptr);
            }
        };
        fromPtr(userdata).graph.onCleanup(callback, Cleanup.run) catch return -1;
        return 0;
    }

    fn cbProbeBinding(userdata: ?*anyopaque, binding: *anyopaque) callconv(.c) c_int {
        const State = struct {
            rt: *NshQjsRuntime,
            payload: union(enum) { borrowed: *anyopaque, saved: u32 },
            fn run(ptr: *anyopaque, _: *reactive.Graph) void {
                const s: *@This() = @ptrCast(@alignCast(ptr));
                switch (s.payload) {
                    .borrowed => |p| qjs_binding_run(p),
                    .saved => |h| qjs_rt_invoke_effect(s.rt, h),
                }
            }
            fn destroy(ptr: *anyopaque, a: std.mem.Allocator) void {
                const s: *@This() = @ptrCast(@alignCast(ptr));
                qjs_rt_release_effect(s.rt, s.payload.saved);
                a.destroy(s);
            }
            fn promote(ptr: *anyopaque, a: std.mem.Allocator) error{OutOfMemory}!reactive.Graph.Callback {
                const s: *@This() = @ptrCast(@alignCast(ptr));
                const saved = try a.create(@This());
                errdefer a.destroy(saved);
                var h: u32 = undefined;
                if (qjs_binding_save(s.payload.borrowed, &h) != 0) return error.OutOfMemory;
                saved.* = .{ .rt = s.rt, .payload = .{ .saved = h } };
                return .{ .ctx = saved, .run = run, .destroy = destroy };
            }
        };
        const self = fromPtr(userdata);
        var borrowed = State{ .rt = self.qjs, .payload = .{ .borrowed = binding } };
        self.graph.probeBinding(&borrowed, State.run, State.promote) catch return -1;
        return 0;
    }

    fn cbEffectCreate(userdata: ?*anyopaque, cb_handle: u32, output: u64) callconv(.c) c_int {
        const self = fromPtr(userdata);
        const State = struct {
            rt: *QuickJsRuntime,
            handle: u32,
            fn run(s: *@This(), _: *reactive.Graph) void {
                qjs_rt_invoke_effect(s.rt.qjs, s.handle);
            }
            pub fn deinit(s: *@This()) void {
                qjs_rt_release_effect(s.rt.qjs, s.handle);
            }
        };
        const eid = self.ui.effect(State, .{ .rt = self, .handle = cb_handle }, State.run) catch return -1;
        if (output != std.math.maxInt(u64)) self.graph.linkComputed(output, eid);
        return 0;
    }

    fn cbBatchBegin(userdata: ?*anyopaque) callconv(.c) void {
        const self = fromPtr(userdata);
        self.graph.beginBatch();
    }

    fn cbBatchEnd(userdata: ?*anyopaque) callconv(.c) void {
        const self = fromPtr(userdata);
        self.graph.endBatch();
    }

    fn cbOwnerCreate(userdata: ?*anyopaque) callconv(.c) u64 {
        const self = fromPtr(userdata);
        return self.graph.createOwner(null) catch 0;
    }

    fn cbOwnerEnter(userdata: ?*anyopaque, oid: u64) callconv(.c) u64 {
        const self = fromPtr(userdata);
        return self.graph.enterOwner(oid);
    }

    fn cbOwnerLeave(userdata: ?*anyopaque, prev_oid: u64) callconv(.c) void {
        const self = fromPtr(userdata);
        self.graph.leaveOwner(prev_oid);
    }

    // Core deletes the view subtree recursively. Its JS handlers and detached
    // nodes under nested conditions also belong to the discarded branch.
    fn releaseBranchNodes(self: *QuickJsRuntime, oid: u64) void {
        if (!self.graph.ownerAlive(oid)) return;
        if (self.ui.owner_nodes.fetchRemove(oid)) |kv| {
            var list = kv.value;
            for (list.items) |nid| {
                if (self.core.getNode(nid)) |node| {
                    if (node.image != null) qjs_rt_cancel_image(self.qjs, nid);
                }
                qjs_rt_remove_handlers(self.qjs, nid);
                self.core.pushOp(.{ .delete = .{ .id = nid } }) catch {};
            }
            list.deinit(self.alloc);
        }
        // Removing a list can already have disposed some child owners.
        var child = self.graph.lastChild(oid);
        while (child) |id| {
            self.releaseBranchNodes(id);
            child = self.graph.previousSibling(id);
        }
    }

    fn cbOwnerDispose(userdata: ?*anyopaque, oid: u64) callconv(.c) void {
        const self = fromPtr(userdata);
        self.releaseBranchNodes(oid);
        self.graph.disposeOwner(oid);
    }
};
