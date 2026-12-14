//! Platform-independent mount protocol (`MountItem`, `MountBatch`, `MountSink`, `TextEngine`).
//!
//! Mirrors `nsh-core/src/mount.rs`:
//! - `Core::commit()` produces a `MountBatch` containing only the minimal incremental changes.
//! - `TextEngine` runs on the Engine thread (measurement + layout) and hands immutable `TextHandle`s
//!   (e.g. `CTFrameRef` on Apple) to the main thread via `MountItem.text`.
//! - `MountSink` is implemented by each platform backend (AppKit on macOS, UIKit on iOS, or Mock in tests).

const std = @import("std");
const ops = @import("ops.zig");

pub const Rect = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,

    pub fn eql(a: Rect, b: Rect) bool {
        return a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h;
    }

    pub fn sizeEql(a: Rect, b: Rect) bool {
        return a.w == b.w and a.h == b.h;
    }
};

pub const Size = struct {
    w: f32 = 0,
    h: f32 = 0,
};

pub const TextHandle = ?*anyopaque;

pub const TextLine = extern struct {
    start: u32,
    end: u32,
    frame: [4]f32,
    ascent: f32,
    descent: f32,
    cap: f32,
    x_height: f32,
};
pub const LineVisitor = *const fn (*anyopaque, *const TextLine) callconv(.c) bool;
pub const TextEngine = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        measure: *const fn (ptr: *anyopaque, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, max_width: ?f32) Size,
        layout: *const fn (ptr: *anyopaque, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, color: ops.Color, width: f32, height: f32) TextHandle,
        release: *const fn (ptr: *anyopaque, handle: TextHandle) void,
        lines: ?*const fn (TextHandle, bool, f32, f32, *anyopaque, LineVisitor) callconv(.c) bool = null,
    };

    pub fn measure(self: TextEngine, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, max_width: ?f32) Size {
        return self.vtable.measure(self.ptr, text, runs, font_size, bold, paragraph, max_width);
    }

    pub fn layout(self: TextEngine, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, color: ops.Color, width: f32, height: f32) TextHandle {
        return self.vtable.layout(self.ptr, text, runs, font_size, bold, paragraph, color, width, height);
    }

    pub fn release(self: TextEngine, handle: TextHandle) void {
        self.vtable.release(self.ptr, handle);
    }
};

pub const MountItem = union(enum) {
    key_capture: ops.KeyCapture,
    key_listeners: struct { id: ops.NodeId, mask: u8 },
    hit_slop: ops.HitSlop,
    hit_overflow: struct { id: ops.NodeId, rect: Rect },
    editor: ops.EditorUpdate,
    component: ops.ComponentUpdate,
    transform: struct { id: ops.NodeId, spec: @import("transform.zig").Spec },
    keyframes: struct { id: ops.NodeId, spec: @import("keyframes.zig").Spec },
    image_position: struct { id: ops.NodeId, spec: ops.ObjectPosition, fit: ops.ImageFit },
    video_fit: struct { id: ops.NodeId, fit: ops.ImageFit },
    create: struct { id: ops.NodeId, tag: ops.Tag },
    insert: struct { parent: ops.NodeId, child: ops.NodeId, before: ?ops.NodeId, portal_root: ops.NodeId = ops.ROOT_ID },
    remove: struct { id: ops.NodeId, parent: ops.NodeId = 0 },
    delete: struct { id: ops.NodeId },
    frame: struct { id: ops.NodeId, rect: Rect, previous: ?Rect = null, transition_ms: u16 = 0, scope: ops.NodeId = 0 },
    visual_style: struct { id: ops.NodeId, style: ops.VisualStyle, blur: f32 = 0, filters: ?[]const @import("filter.zig").Filter = null, inset: @import("clip.zig").Inset = .{}, shadows: ?[]const @import("shadow.zig").Layer = null, mask_count: u32 = 0, gradients: ?[]const @import("gradient.zig").Stop = null },
    text: struct {
        id: ops.NodeId,
        content: []const u8,
        layout: TextHandle,
        rich: bool = false,
        shadow: ?@import("shadow.zig").Layer = null,
        decoration: ops.Decoration = .{},
        content_rect: Rect,
        font_size: f32,
        bold: bool,
        color: ops.Color,
    },
    events: struct {
        id: ops.NodeId,
        mask: ops.EventMask,
        input_observers: ops.InputObservers = .{},
        scroll_flags: ops.ScrollFlags = .{},
        scroll_config: @import("scroll.zig").Settings = .{},
        track_hover: bool,
        track_active: bool,
        tap: bool = false,
        long_delay: f32 = -1,
        track_focus: bool,
        disabled: bool,
        label: ?[]const u8 = null,
        description: ?[]const u8 = null,
        choice: ops.Choice = .none,
        access: ops.Accessibility = .{},
        links: ops.ChoiceLinks = .{},
    },
    image: struct { id: ops.NodeId, src: []const u8, placeholder: []const u8 = "", blur: f32 = 0, fade: f32 = 0, cached: ?*@import("assets.zig").ImageCache.Entry = null, preview: ?*@import("assets.zig").ImageCache.Entry = null, loading: bool = false, settled: bool = false, denied: bool = false, request: u32 = 0, fit: ops.ImageFit, tint: ?ops.Color = null },
    gesture: struct { id: ops.NodeId, config: @import("gesture.zig").Config },
    edit_colors: struct { id: ops.NodeId, colors: ops.EditColors },
    input_options: struct { id: ops.NodeId, flags: u8, start: u32, end: u32 },
    input_value: struct { id: ops.NodeId, value: []const u8 },
    input_placeholder: struct { id: ops.NodeId, text: []const u8 },
    input_max_length: struct { id: ops.NodeId, max_length: u32 },
    input_style: struct { id: ops.NodeId, text_color: ops.Color, font_size: f32, bold: bool, semibold: bool, mono: bool, family: u32, padding: ops.Edges, border: f32 },
    accessibility_data: struct { id: ops.NodeId, actions: bool, json: []const u8 },
    inline_copy: struct { id: ops.NodeId, text: []const u8 },
    choice_value: struct { id: ops.NodeId, text: []const u8 },
    request_focus: ops.FocusRequest,
    ref_command: ops.RefCommand,
    haptic: ops.Haptic,
    scroll_offset: struct { id: ops.NodeId, y: f32 },
    sticky: struct { id: ops.NodeId, range: ?@import("list.zig").Sticky },
    scroll_policy: struct { id: ops.NodeId, value: @import("scroll.zig").Policy, points: []const f32 },
    scroll_content_size: struct { id: ops.NodeId, size: Size, zoom: ?@import("zoom.zig").View = null },
    hidden: struct { id: ops.NodeId, hidden: bool },
};

pub const CommitStats = struct {
    ops_applied: usize = 0,
    items_emitted: usize = 0,
    layout_ran: bool = false,
    list_cell_layouts: usize = 0,
    text_measures: usize = 0,
    markdown_bytes: usize = 0,
    deferred_rows: usize = 0,
    text_measure_cache_hits: usize = 0,
};

pub const Window = struct {
    title: ?[]const u8 = null,
    restore_id: []const u8 = "",
    size: ?Size = null,
    min_size: Size = .{ .w = 0, .h = 0 },
    bar_height: f32 = 0,
    activate: bool = true,

    pub fn clone(self: Window, alloc: std.mem.Allocator) !Window {
        var owned = self;
        owned.restore_id = try alloc.dupe(u8, self.restore_id);
        errdefer alloc.free(owned.restore_id);
        if (self.title) |title| owned.title = try alloc.dupe(u8, title);
        return owned;
    }

    pub fn deinit(self: Window, alloc: std.mem.Allocator) void {
        if (self.title) |title| alloc.free(title);
        alloc.free(self.restore_id);
    }
};

/// A native Send closure, independent of the JS VM. Ownership moves with
/// the batch. A discarded batch releases its tasks without running them.
pub const MainTask = struct {
    ptr: *anyopaque,
    finish: *const fn (*anyopaque, bool) callconv(.c) void,

    pub fn cancel(self: MainTask) void {
        self.finish(self.ptr, false);
    }
};

pub const MountBatch = struct {
    main_tasks: []MainTask = &.{},
    animations: []@import("animation.zig").Packet = &.{},

    commands: []const @import("desktop.zig").Request = &.{},
    splitters: []@import("resizable.zig").Handle = &.{},
    sliders: []@import("slider.zig").Update = &.{},
    keys: ?[]@import("keymap.zig").Binding = null,
    window: ?Window = null,
    wants_frame: bool = false,
    scheme: @import("theme.zig").Scheme = .system,
    reduce_motion: bool = false,
    monitor: @import("perf.zig").Request = .{},
    cost: @import("perf.zig").Cost = .{},
    assets: ?*@import("assets.zig").Store = null,
    generation: u64 = 0,
    trace: @import("trace.zig").Stamp = .{},
    alloc: std.mem.Allocator,
    items: []MountItem,
    status_bar: ?@import("status_bar.zig").Config = null,
    shader_starts: bool = false,
    owned_strings: [][]u8,
    stats: CommitStats,

    pub fn runMainTasks(self: *MountBatch) void {
        const tasks = self.main_tasks;
        self.main_tasks = &.{};
        defer self.alloc.free(tasks);
        for (tasks) |task| task.finish(task.ptr, true);
    }

    pub fn replaceTree(self: *MountBatch, slots: anytype) !void {
        const count = slots.count - 1; // Root remains mounted.
        if (count == 0) return;
        const combined = try self.alloc.alloc(MountItem, count + self.items.len);
        var index = count;
        var nodes = slots.iterator();
        while (nodes.next()) |node| {
            if (node.id == ops.ROOT_ID) continue;
            index -= 1;
            combined[index] = .{ .delete = .{ .id = node.id } };
        }
        @memcpy(combined[count..], self.items);
        self.alloc.free(self.items);
        self.items = combined;
        self.stats.items_emitted = combined.len;
    }

    pub fn releaseItems(alloc: std.mem.Allocator, items: []const MountItem, text_engine: ?TextEngine) void {
        for (items) |item| switch (item) {
            .image => |im| {
                if (im.cached) |entry| entry.release(alloc);
                if (im.preview) |entry| entry.release(alloc);
            },
            .text => |t| if (text_engine) |te| {
                if (t.layout != null) te.release(t.layout);
            },
            .key_capture => |cmd| alloc.free(cmd.strokes),
            .scroll_policy => |sc| alloc.free(sc.points),
            .visual_style => |vs| {
                if (vs.filters) |f| alloc.free(f);
                if (vs.shadows) |layers| alloc.free(layers);
                if (vs.gradients) |stops| alloc.free(stops);
            },
            else => {},
        };
    }

    pub fn deinit(self: *MountBatch, text_engine: ?TextEngine) void {
        releaseItems(self.alloc, self.items, text_engine);
        for (self.owned_strings) |s| {
            self.alloc.free(s);
        }
        for (self.main_tasks) |task| task.cancel();
        self.alloc.free(self.main_tasks);
        for (self.animations) |packet| packet.deinit();
        self.alloc.free(self.animations);
        for (self.commands) |req| req.deinit(self.alloc);
        self.alloc.free(self.commands);
        self.alloc.free(self.splitters);
        self.alloc.free(self.sliders);
        if (self.keys) |keys| self.alloc.free(keys);
        if (self.window) |window| window.deinit(self.alloc);
        if (self.assets) |store| store.release();
        self.alloc.free(self.owned_strings);
        self.alloc.free(self.items);
    }
};

test "post-mount tasks run in order once or are cancelled on discard" {
    const Record = struct {
        sequence: *u32,
        digit: u32,
        fn finish(raw: *anyopaque, run: bool) callconv(.c) void {
            const r: *@This() = @ptrCast(@alignCast(raw));
            r.sequence.* = r.sequence.* * 10 + if (run) r.digit else 9;
        }
    };
    const a = std.testing.allocator;
    var sequence: u32 = 0;
    var first = Record{ .sequence = &sequence, .digit = 1 };
    var second = Record{ .sequence = &sequence, .digit = 2 };
    for ([_]bool{ true, false }) |run| {
        var batch = MountBatch{ .alloc = a, .items = &.{}, .owned_strings = &.{}, .stats = .{}, .main_tasks = try a.dupe(MainTask, &.{
            .{ .ptr = &first, .finish = Record.finish },
            .{ .ptr = &second, .finish = Record.finish },
        }) };
        if (run) {
            batch.runMainTasks();
            batch.runMainTasks();
        }
        batch.deinit(null);
    }
    try std.testing.expectEqual(1299, sequence);
}

pub const ErrorStage = enum(u8) { clear, compile, load, runtime, reload };

pub const MountSink = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        desktop: bool = false,
        embedded: bool = false,
        native_editor: bool = false,
        /// Optional startup hint. The actual input still arrives via the
        /// normal batch, with its final props, frame and owner.
        prepare_multiline: ?*const fn (*anyopaque) void = null,
        submit: *const fn (ptr: *anyopaque, batch: MountBatch) void,
        report: ?*const fn (*anyopaque, ErrorStage, []const u8) void = null,
    };

    /// The message is borrowed for this call only.
    pub fn report(self: MountSink, stage: ErrorStage, message: []const u8) void {
        if (self.vtable.report) |send| send(self.ptr, stage, message);
    }

    pub fn submit(self: MountSink, batch: MountBatch) void {
        self.vtable.submit(self.ptr, batch);
    }
};

/// Native Shell ApproxTextEngine geometry for portable headless scripts.
/// Keep layout handles and release on the real backend. Only measurement
/// changes, before the engine creates its per-session measure cache.
pub fn approximateMeasure(_: *anyopaque, text: []const u8, runs: []const ops.TextRun, font_size: f32, _: bool, paragraph: ops.Paragraph, max_width: ?f32) Size {
    const metrics = @import("inline_box.zig").Metrics.init(runs, font_size, paragraph.line_height);
    if (paragraph.boxes != null) return metrics.flow(text, paragraph, max_width, null);
    const font = metrics.font;
    const height = metrics.line;
    const limit = if ((max_width orelse 0) > 0) max_width.? else std.math.inf(f32);
    var widest: f32 = 0;
    var rows: f32 = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var count: usize = 0;
        for (line) |c| count += @intFromBool(c & 0xc0 != 0x80);
        count -= std.mem.count(u8, line, "\u{2060}");
        const width = paragraph.indent + @as(f32, @floatFromInt(count)) * font * 0.55;
        widest = @max(widest, @min(limit, width));
        rows += @max(1, @ceil(width / limit));
    }
    if (paragraph.lines != 0) rows = @min(rows, @as(f32, @floatFromInt(paragraph.lines)));
    return .{ .w = @ceil(widest), .h = height * rows };
}

test "approximate text measures scalars, breaks and span struts before pixel rounding" {
    var dummy: u8 = 0;
    const size = approximateMeasure(&dummy, "界\u{2060}🍒\nabc", &.{}, 10, false, .{}, 11);
    try std.testing.expectEqual(@as(f32, 11), size.w);
    try std.testing.expectEqual(@as(f32, 36), size.h);
    var run = std.mem.zeroes(ops.TextRun);
    run.size = 20;
    const large = approximateMeasure(&dummy, "A\nB", &.{run}, 10, false, .{ .lines = 1 }, null);
    try std.testing.expectEqual(@as(f32, 24), large.h);
}

/// Deterministic headless TextEngine used in unit tests (monospace ~0.58 * font_size per char).
pub const MockTextEngine = struct {
    measure_calls: usize = 0,
    layout_calls: usize = 0,

    pub fn engine(self: *MockTextEngine) TextEngine {
        return .{
            .ptr = self,
            .vtable = &vtable,
        };
    }

    const vtable = TextEngine.VTable{
        .measure = measureImpl,
        .layout = layoutImpl,
        .release = releaseImpl,
    };

    fn measureImpl(ptr: *anyopaque, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, max_width: ?f32) Size {
        const self: *MockTextEngine = @ptrCast(@alignCast(ptr));
        self.measure_calls += 1;
        _ = runs;
        _ = bold;
        const char_w = font_size * 0.58 + paragraph.tracking;
        const line_h = if (paragraph.line_height > 0) paragraph.line_height else font_size * 1.3;
        const raw_w = @as(f32, @floatFromInt(text.len)) * char_w;
        if (max_width) |mw| {
            if (mw > 0 and raw_w > mw) {
                const lines = @min(@ceil(raw_w / mw), if (paragraph.lines > 0) @as(f32, @floatFromInt(paragraph.lines)) else std.math.inf(f32));
                return .{ .w = mw, .h = lines * line_h };
            }
        }
        return .{ .w = raw_w, .h = line_h };
    }

    fn layoutImpl(ptr: *anyopaque, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, color: ops.Color, width: f32, height: f32) TextHandle {
        const self: *MockTextEngine = @ptrCast(@alignCast(ptr));
        self.layout_calls += 1;
        _ = runs;
        _ = text;
        _ = font_size;
        _ = bold;
        _ = paragraph;
        _ = color;
        _ = width;
        _ = height;
        return null;
    }

    fn releaseImpl(ptr: *anyopaque, handle: TextHandle) void {
        _ = ptr;
        _ = handle;
    }
};
