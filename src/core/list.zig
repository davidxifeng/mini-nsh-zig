//! Native Core-owned virtualized list state & cell recycling pool.
//!
//! Mirrors `nsh-core/src/core/list.rs`:
//! - Core computes the visible window `[start, end)` from `(scroll_offset_y, viewport_h, item_height, overscan, item_count)`.
//! - Out-of-window cells are NOT destroyed; they are parked as spare cells (`hidden = true`, `bound_index = null`)
//!   and recycled to newly entering indices without re-creating nodes or re-running outer Taffy layout.

const std = @import("std");
const ops = @import("ops.zig");

pub const CellBind = struct {
    list_id: ops.NodeId,
    slot_id: u32,
    index: u32,
};

pub const Sticky = extern struct {
    owner: ops.NodeId,
    binding: u32,
    horizontal: u32,
    stacked: u32 = 0,
    base: f32,
    start: f32,
    end: f32,

    pub fn shift(self: Sticky, offset: f32, animated: f32) f32 {
        const travel = self.end - self.start;
        return std.math.clamp(offset + animated - self.start, @min(0, travel), @max(0, travel));
    }
};

pub const ListCell = struct {
    slot_id: u32,
    node_id: ops.NodeId = 0,
    bound_index: ?u32 = null,
    extent: f32 = 0,
    last_bound_index: ?u32 = null,
    dirty: bool = true,
    just_repositioned: bool = false,
    hidden: bool = true,
    selection_holds: u8 = 0,
    last_hidden_emitted: ?bool = null,
    sticky: ?Sticky = null,

    fn bind(self: *ListCell, list_id: ops.NodeId, index: u32, out: *std.ArrayList(CellBind)) void {
        self.bound_index = index;
        self.last_bound_index = index;
        self.hidden = false;
        // A new position alone only changes the wrapper frame. Reactive
        // content or layout changes dirty the cell through Core.
        self.just_repositioned = true;
        out.appendAssumeCapacity(.{ .list_id = list_id, .slot_id = self.slot_id, .index = index });
    }
};

pub const ListState = struct {
    pub const Outer = struct {
        spacer: u64,
        length: f32 = -1,
        horizontal: bool = false,
        owner: ops.NodeId = 0,
        start: f32 = 0,
        min: f32 = 0,
        max: f32 = 0,
        inset: f32 = 0,
    };
    pub const Window = struct { start: u32 = 0, end: u32 = 0 };
    // Stable wrappers are laid out independently of the recycled cell pool.
    pub const Extra = enum(u8) { header, footer, empty };
    pub const Accessory = struct { node: ?ops.NodeId = null, height: f32 = 0 };
    const Declarations = struct {
        classes: ops.ListContent = .{},
        style: ops.ListContent = .{},
    };
    scrollbar: ?ops.NodeId = null,
    extras: std.EnumArray(Extra, Accessory) = .initFill(.{}),
    extras_dirty: bool = false,
    declarations: Declarations = .{},
    content: ops.ListContent = .{},

    window: Window = .{},
    reported_size: ?@import("mount.zig").Size = null,
    prefetch: bool = false,
    prefetched: Window = .{},
    viewability: ?struct { item: f32, area: f32, last: Window = .{} } = null,
    paced: bool = false,
    forward: bool = true,
    step: f32 = 0,
    budget: u32 = 0,
    occupied: std.ArrayList(bool) = .empty,
    item_count: u32 = 0,
    // The recycled window and sparse prefix index always operate on the
    // main axis (height / y) and cross axis (width / x). Only layout,
    // mount and scroll delivery convert back to physical dimensions.
    outer: ?*Outer = null,
    horizontal: bool = false,
    initial_offset: ?@import("scroll.zig").Insets = null,
    columns: u32 = 1,
    sticky_indices: std.ArrayList(u32) = .empty,
    sticky_offset: f32 = 0,
    sticky_binding: u32 = 0,
    pinned: ?u32 = null,
    selected_cells: u32 = 0,
    release_cells: bool = false,
    column_anchor: ?u32 = null,
    measured_rows: std.ArrayList(f32) = .empty,
    variable: bool = false,
    fixed_separator: bool = false,
    separator_height: f32 = 0,
    initial: ?ops.ScrollTarget = null,
    commanded: bool = false,
    inset: @import("scroll.zig").Insets = .{},
    bottom: bool = false,
    inverted: bool = false,
    leading: f32 = 0,
    follow_end: ?f32 = null,
    follow_animated: bool = false,
    last_end: ?f32 = null,
    resized: bool = false,
    baseline: f32 = 0,
    reading: ?ops.ScrollAnchor = null,
    start_threshold: ?f32 = null,
    end_threshold: ?f32 = null,
    loaded_start: ?u32 = null,
    loaded_end: ?u32 = null,
    user_scrolled: bool = false,
    deltas: std.AutoHashMapUnmanaged(u32, f64) = .empty,
    item_height: f32 = 48.0,
    overscan: u32 = 4,
    scroll_offset_y: f32 = 0.0,
    viewport_w: f32 = 0.0,
    viewport_h: f32 = 0.0,
    cells: std.ArrayList(ListCell) = .empty,

    fn rowCount(self: *const ListState) u32 {
        if (self.columns == 1) return self.item_count;
        return if (self.item_count == 0) 0 else 1 + (self.item_count - 1) / self.columns;
    }

    pub fn cellWidth(self: *const ListState) f32 {
        if (self.columns == 1) return self.viewport_w;
        const n: f32 = @floatFromInt(self.columns);
        return @max(0, (self.viewport_w - self.content.cross_gap * (n - 1)) / n);
    }

    pub fn columnStart(self: *const ListState, index: u32) f32 {
        if (self.columns == 1) return 0;
        return @as(f32, @floatFromInt(index % self.columns)) * (self.cellWidth() + self.content.cross_gap);
    }

    pub fn setColumns(self: *ListState, count: u32) void {
        const columns = @max(1, count);
        if (columns == self.columns) return;
        if (!self.inverted and self.initial == null) if (self.position()) |pos| {
            var anchor = pos;
            if (self.column_anchor) |kept| {
                if (kept < self.item_count and kept / self.columns == pos.index / self.columns) anchor.index = kept;
            }
            self.column_anchor = anchor.index;
            self.initial = .{ .anchor = anchor };
        };
        self.columns = columns;
        self.prefetched = .{};
        self.deltas.clearRetainingCapacity();
        self.markAllDirty();
    }

    // Aggregate only rows in the recycled pool. Recompute a row maximum
    // even when the old tallest item shrinks. No per-source-item array.
    pub fn measureGrid(self: *ListState, alloc: std.mem.Allocator) !void {
        if (self.window.end <= self.window.start) return;
        const first = self.window.start / self.columns;
        const count = 1 + (self.window.end - 1) / self.columns - first;
        try self.measured_rows.resize(alloc, count);
        @memset(self.measured_rows.items, 0);
        for (self.cells.items) |cell| {
            const row = (cell.bound_index orelse continue) / self.columns;
            const slot = &self.measured_rows.items[row - first];
            slot.* = @max(slot.*, cell.extent);
        }
        for (self.measured_rows.items, first..) |height, row| {
            try self.setMeasured(alloc, @intCast(row), height);
        }
    }

    pub fn orient(self: *const ListState, edges: anytype) @TypeOf(edges) {
        if (!self.horizontal) return edges;
        return .{ .top = edges.left, .bottom = edges.right, .left = edges.top, .right = edges.bottom };
    }

    fn resolveContent(self: *const ListState) ops.ListContent {
        var next = ops.ListContent.resolve(self.declarations.classes, self.declarations.style);
        next.padding = self.orient(next.padding);
        if (self.horizontal) std.mem.swap(f32, &next.gap, &next.cross_gap);
        return next;
    }

    pub fn setHorizontal(self: *ListState, horizontal: bool) void {
        if (horizontal == self.horizontal) return;
        self.horizontal = horizontal;
        self.content = self.resolveContent();
        self.inset = .{ .top = self.inset.left, .bottom = self.inset.right, .left = self.inset.top, .right = self.inset.bottom };
        if (self.initial_offset) |at| self.initial = .{ .pixel = self.orient(at).top };
        self.deltas.clearRetainingCapacity();
        self.separator_height = 0;
        self.markAllDirty();
    }

    pub fn setContent(self: *ListState, classes: bool, value: ops.ListContent) bool {
        const d = &self.declarations;
        if (classes) d.classes = value else d.style = value;
        const next = self.resolveContent();
        if (std.meta.eql(self.content, next)) return false;
        self.keepPosition();
        if (self.content.align_items != next.align_items or self.content.cross_gap != next.cross_gap) {
            self.markAllDirty();
            self.deltas.clearRetainingCapacity();
        }
        self.content = next;
        return true;
    }

    pub fn deinit(self: *ListState, alloc: std.mem.Allocator) void {
        self.deltas.deinit(alloc);
        self.occupied.deinit(alloc);
        self.measured_rows.deinit(alloc);
        if (self.outer) |outer| alloc.destroy(outer);
        self.sticky_indices.deinit(alloc);
        self.cells.deinit(alloc);
    }

    // Sparse Fenwick tree of measured height minus estimated height.
    // An unmeasured million-row list allocates no index storage.
    pub fn rowTop(self: *const ListState, index: u32) f64 {
        var total = @as(f64, @floatFromInt(index)) * self.item_height;
        if (self.fixed_separator) {
            return total + @as(f64, @floatFromInt(@min(index, self.rowCount() -| 1))) * self.separator_height;
        }
        if (!self.variable or self.deltas.count() == 0) return total;
        var i = index;
        while (i != 0) : (i &= i - 1) total += self.deltas.get(i) orelse 0;
        return total;
    }

    pub fn setMeasured(self: *ListState, alloc: std.mem.Allocator, index: u32, height: f32) !void {
        // One uniform divider per gap, including gaps outside the measured
        // window. Appending a row adds a gap after the previous last row.
        if (self.fixed_separator and index + 1 < self.rowCount() and std.math.isFinite(height)) {
            const next = @max(0, height - self.item_height);
            if (self.separator_height != next) self.keepPosition();
            self.separator_height = next;
            return;
        }
        if (!self.variable or index >= self.rowCount() or !std.math.isFinite(height) or height <= 0) return;
        const delta = height - (self.rowTop(index + 1) - self.rowTop(index));
        if (delta == 0) return;
        self.keepPosition();
        var i = index + 1;
        while (i != 0 and i <= self.rowCount()) : (i +%= i & (0 -% i)) {
            const entry = try self.deltas.getOrPut(alloc, i);
            if (!entry.found_existing) entry.value_ptr.* = 0;
            entry.value_ptr.* += delta;
        }
    }

    // Count complete rows at y, or strictly before y at a half-open end.
    fn boundary(self: *const ListState, y: f64, strict: bool) u32 {
        if (self.rowCount() == 0 or y <= 0) return 0;
        const stride = @as(f64, self.item_height) + self.separator_height + self.content.gap;
        if (self.content.gap > 0 or self.fixed_separator) {
            const bottom = self.rowsHeight(self.rowCount());
            if (if (strict) y > bottom else y >= bottom) return self.rowCount();
        }
        if (self.deltas.count() == 0) {
            const n = if (strict) @ceil(y / stride) - 1 else @floor(y / stride);
            return @intFromFloat(@min(@as(f64, @floatFromInt(self.rowCount())), n));
        }
        var i: u32 = 0;
        var sum: f64 = 0;
        var bit: u32 = @as(u32, 1) << @intCast(31 - @clz(self.rowCount()));
        while (bit != 0) : (bit >>= 1) {
            const next = i | bit;
            if (next > self.rowCount()) continue;
            const candidate = sum + @as(f64, @floatFromInt(bit)) * stride + (self.deltas.get(next) orelse 0);
            if (candidate < y or (!strict and candidate == y)) {
                i = next;
                sum = candidate;
            }
        }
        return i;
    }

    // Appending rows only adds Fenwick ancestors of the old end. Carry the
    // measured suffix into each new ancestor without visiting every row.
    fn extend(self: *ListState, alloc: std.mem.Allocator, count: u32) !void {
        if (self.deltas.count() != 0) {
            const rows = if (count == 0) 0 else 1 + (count - 1) / self.columns;
            var parent = self.rowCount();
            var i = parent;
            var carry: f64 = 0;
            while (parent != 0) {
                parent +%= parent & (0 -% parent);
                if (parent == 0 or parent > rows) break;
                const first = parent & (parent - 1);
                while (i > first) : (i &= i - 1) carry += self.deltas.get(i) orelse 0;
                if (carry != 0) try self.deltas.put(alloc, parent, carry);
            }
        }
        self.item_count = count;
    }

    pub fn splice(self: *ListState, alloc: std.mem.Allocator, at: u32, removed: u32, count: u32) !void {
        std.debug.assert(at <= self.item_count and removed <= self.item_count - at and count >= self.item_count - removed);
        self.prefetched = .{};
        if (at == self.item_count and (self.columns == 1 or self.item_count % self.columns == 0)) return self.extend(alloc, count);
        if (self.columns > 1) {
            self.deltas.clearRetainingCapacity();
            self.markAllDirty();
        }
        const inserted = count - (self.item_count - removed);
        const after = at + removed;
        const anchor = if (self.initial) |cmd| switch (cmd) {
            .anchor => |p| p,
            else => null,
        } else if (self.inverted)
            (if (self.start_threshold != null and self.naturalOffset() > 0) self.position() else null)
        else if (self.scroll_offset_y > 0 or self.start_threshold != null or self.bottom or self.follow_end != null) self.position() else null;
        if (anchor) |pos| {
            if (pos.index >= after) {
                self.initial = .{ .anchor = .{ .index = pos.index - removed + inserted, .offset = pos.offset } };
            } else if (pos.index >= at and self.initial != null) self.initial = null;
        }
        // Every measured index has a key at index+1. Only the changed
        // interval loses its cached heights. Unmeasured rows stay implicit.
        if (self.deltas.count() != 0) {
            var next = ListState{ .item_count = count, .item_height = self.item_height, .variable = true };
            errdefer next.deltas.deinit(alloc);
            var it = self.deltas.keyIterator();
            while (it.next()) |key| {
                const index = key.* - 1;
                if (index >= at and index < after) continue;
                const height = self.rowTop(index + 1) - self.rowTop(index);
                try next.setMeasured(alloc, if (index < at) index else index - removed + inserted, @floatCast(height));
            }
            self.deltas.deinit(alloc);
            self.deltas = next.deltas;
        }
        self.item_count = count;
        for (self.cells.items) |*cell| {
            const index = cell.last_bound_index orelse continue;
            if (index < at) continue;
            if (index >= after and removed == inserted) continue;
            if (cell.selection_holds != 0) {
                cell.selection_holds = 0;
                self.selected_cells -= 1;
                self.release_cells = true;
            }
            cell.last_bound_index = if (index < after) null else index - removed + inserted;
            cell.bound_index = null;
            cell.hidden = true;
        }
        self.window = .{};
    }

    // Keep gaps out of the measured height tree. A spacing change never
    // invalidates the sparse measurements and there is no trailing gap.
    fn rowsHeight(self: *const ListState, index: u32) f64 {
        return self.rowTop(index) + @as(f64, @floatFromInt(@min(index, self.rowCount() -| 1))) * self.content.gap;
    }

    fn rowHeight(self: *const ListState, index: u32) f64 {
        return if (self.fixed_separator) self.item_height else self.rowTop(index + 1) - self.rowTop(index);
    }

    pub fn itemTop(self: *const ListState, index: u32) f64 {
        return self.leading + self.content.padding.top + self.extras.get(.header).height + self.rowsHeight(if (index >= self.item_count) self.rowCount() else index / self.columns);
    }

    pub fn footerTop(self: *const ListState) f64 {
        return self.itemTop(self.item_count) + if (self.item_count == 0) self.extras.get(.empty).height else @as(f32, 0);
    }

    fn totalHeight(self: *const ListState) f64 {
        const total = self.footerTop() + self.extras.get(.footer).height + self.content.padding.bottom;
        return if (self.inverted) @max(total, self.viewport_h - self.inset.top - self.inset.bottom) else total;
    }

    // The index, measurements and recycling all stay in source order. Only
    // frame placement and physical scroll commands change coordinates.
    pub fn toContent(self: *const ListState, top: f64, size: f64) f64 {
        return if (self.inverted) self.totalHeight() - top - size else top;
    }

    pub fn cellTop(self: *const ListState, index: u32) f64 {
        const top = self.itemTop(index);
        return if (self.inverted) self.toContent(top, self.rowHeight(index / self.columns)) else top;
    }

    fn naturalOffset(self: *const ListState) f64 {
        return self.toContent(self.scroll_offset_y, self.viewport_h);
    }

    fn fromNatural(self: *const ListState, value: f64) f64 {
        return self.toContent(value, self.viewport_h);
    }

    pub fn loadEdges(self: *ListState) u8 {
        if (self.item_count == 0 or self.viewport_h <= 0) return 0;
        var flags: u8 = 0;
        const at = self.naturalOffset();
        if (self.start_threshold) |threshold| {
            if (at > self.viewport_h * threshold) {
                self.loaded_start = null;
            } else if (self.user_scrolled and self.loaded_start != self.item_count) {
                self.loaded_start = self.item_count;
                flags |= 1;
            }
        }
        if (self.end_threshold) |threshold| {
            if (self.loaded_end != self.item_count and at + self.viewport_h * (1 + threshold) >= self.totalHeight()) {
                self.loaded_end = self.item_count;
                flags |= 2;
            }
        }
        if (self.viewability) |*rule| {
            const next = self.viewable();
            if (!std.meta.eql(next, rule.last)) {
                rule.last = next;
                flags |= 4;
            }
        }
        return flags;
    }

    // Hold the same row through successive measurement passes. The previous
    // committed end and offset are the only stable reference for following.
    pub fn keepPosition(self: *ListState) void {
        const keep = if (self.inverted) self.start_threshold != null else self.bottom or self.follow_end != null;
        if (keep and self.last_end != null and self.initial == null and self.reading == null and self.naturalOffset() > 0)
            self.reading = self.position();
    }

    pub fn finishLayout(self: *ListState) void {
        self.initial_offset = null;
        if (self.viewport_h <= 0) return;
        self.last_end = @floatCast(@max(-self.inset.top, self.totalHeight() - self.viewport_h + self.inset.bottom));
        self.reading = null;
        self.resized = false;
        if (self.item_count > 0) self.initial = null;
    }

    fn shouldFollow(self: *const ListState, limit: f64) bool {
        const old = self.last_end orelse return self.bottom;
        const slack = self.follow_end orelse if (self.bottom) @as(f32, 2) else return false;
        const distance = old - self.baseline;
        return distance <= slack and (limit > old or (self.bottom and distance >= 0 and distance <= 2));
    }

    /// Resolve against the latest measured extent. Only substantial growth
    /// can request an animated follow. Initial positioning and reflow snap.
    pub fn settleOffset(self: *ListState, command: ?ops.ScrollTarget) bool {
        if (self.viewport_h <= 0) return false;
        self.leading = 0;
        if (self.bottom and !self.inverted) self.leading = @floatCast(@max(0, self.viewport_h - self.totalHeight()));
        const limit = @max(-self.inset.top, self.totalHeight() - self.viewport_h + self.inset.bottom);
        const follow = self.outer == null and !self.inverted and command == null and self.shouldFollow(limit);
        const target: f64 = if (command) |start| switch (start) {
            .end => if (self.inverted) -self.inset.top else limit,
            .pixel => |px| px,
            .aligned => |a| blk: {
                if (self.item_count == 0) break :blk 0;
                const index = @min(a.index, self.item_count - 1);
                const top = self.itemTop(index);
                const height = self.rowHeight(index / self.columns);
                break :blk self.fromNatural(top - (self.viewport_h - height) * a.position - a.offset);
            },
            .anchor => |a| self.fromNatural(self.itemTop(@min(a.index, self.item_count)) + a.offset),
            .index => |i| self.fromNatural(self.itemTop(@min(i, self.item_count))),
        } else if (follow) limit else if (self.reading) |a|
            self.fromNatural(self.itemTop(@min(a.index, self.item_count)) + a.offset)
        else if (self.inverted)
            limit - (if (self.last_end) |old| old - self.baseline else 0)
        else
            self.baseline;
        self.scroll_offset_y = if (self.outer) |outer|
            std.math.clamp(if (command != null and command.? == .end) @as(f32, @floatCast(self.totalHeight())) - self.viewport_h else @as(f32, @floatCast(target)), outer.min, outer.max)
        else
            @floatCast(@min(limit, @max(-self.inset.top, target)));
        return follow and self.last_end != null and self.follow_end != null and
            self.follow_animated and !self.resized and limit - self.baseline >= self.viewport_h * 0.25;
    }

    pub fn position(self: *const ListState) ?ops.ScrollAnchor {
        if (self.item_count == 0 or self.viewport_h <= 0) return null;
        const index = @min(self.rowCount() - 1, self.boundary(self.naturalOffset() - self.itemTop(0), false)) * self.columns;
        return .{ .index = index, .offset = @floatCast(self.naturalOffset() - self.itemTop(index)) };
    }

    fn visibleWindow(self: *const ListState) Window {
        if (self.item_count == 0 or self.item_height <= 0.0 or self.viewport_h <= 0.0) {
            return .{ .start = 0, .end = 0 };
        }
        const offset: f64 = self.naturalOffset() - self.itemTop(0);
        if (offset + self.viewport_h <= 0) return .{};
        var first = self.boundary(offset, false);
        if (self.content.gap > 0 and first < self.rowCount() and offset >= self.rowsHeight(first) + self.rowHeight(first)) first += 1;
        const end = self.boundary(offset + self.viewport_h, true) +| 1;
        return self.rowWindow(first, end);
    }

    fn rowWindow(self: *const ListState, first: u32, end: u32) Window {
        return .{ .start = @min(self.item_count, first *| self.columns), .end = @min(self.item_count, end *| self.columns) };
    }

    // Only the two boundary rows can be partially visible. Use the same
    // prefix sums as virtualization, excluding overscan and parked cells.
    fn qualifies(self: *const ListState, index: u32) bool {
        const rule = self.viewability.?;
        const start = self.itemTop(index);
        const stop = start + self.rowHeight(index / self.columns);
        const top = self.naturalOffset();
        const bottom = top + self.viewport_h;
        const px = @min(stop, bottom) - @max(start, top);
        if (px <= 0) return false;
        if (start >= top and stop <= bottom) return true;
        if (rule.area >= 0) return px / self.viewport_h >= rule.area;
        return px / (stop - start) >= rule.item;
    }

    fn viewable(self: *const ListState) Window {
        var visible = self.visibleWindow();
        if (visible.start < visible.end and !self.qualifies(visible.start)) visible.start +|= self.columns;
        if (visible.start < visible.end and !self.qualifies(visible.end - 1)) visible.end = (visible.end - 1) / self.columns * self.columns;
        return if (visible.start < visible.end) visible else .{};
    }

    pub fn viewabilityChanged(self: *const ListState) bool {
        const config = self.viewability orelse return false;
        return !std.meta.eql(config.last, self.viewable());
    }

    // Automatic overscan covers one viewport on either side. At the
    // ends, keep the pool warm by assigning unused space to the other side.
    // Work in document points so measured rows and gaps count exactly.
    fn itemWindow(self: *const ListState) Window {
        if (self.viewport_h <= 0 or self.item_count == 0) return .{};
        const h: f64 = self.viewport_h;
        const body = self.rowsHeight(self.rowCount());
        const y = self.naturalOffset() - self.itemTop(0);
        var start = y - h;
        var end = y + 2 * h;
        if (end < 0 or start > body) return .{};
        // Space before and after a parent list belongs to the page. Do not
        // transfer it to the far side of the list as idle overscan.
        if (self.outer != null) return self.rowWindow(self.boundary(start, false), self.boundary(end, false) +| 1);
        const before = std.math.clamp(-start, 0, 3 * h);
        const after = std.math.clamp(end - body, 0, 3 * h);
        end += before;
        start -= after;
        return self.rowWindow(self.boundary(start, false), self.boundary(end, false) +| 1);
    }

    /// Six rows outside the fully populated window, independent of the
    /// number of cells budgeted for this particular frame.
    fn lookahead(self: *const ListState) Window {
        const full = self.fullWindow();
        if (full.start == full.end) return .{};
        return if (self.forward)
            .{ .start = full.end, .end = @min(self.item_count, full.end +| 6) }
        else
            .{ .start = full.start -| 6, .end = full.start };
    }

    pub fn prefetchChanged(self: *const ListState) bool {
        return self.prefetch and !std.meta.eql(self.prefetched, self.lookahead());
    }

    pub fn takePrefetch(self: *ListState) [2]Window {
        const old = self.prefetched;
        const now = self.lookahead();
        self.prefetched = now;
        if (now.start >= old.end or now.end <= old.start) return .{ now, .{} };
        return .{
            .{ .start = now.start, .end = @max(now.start, old.start) },
            .{ .start = @min(now.end, old.end), .end = now.end },
        };
    }

    fn fullWindow(self: *const ListState) Window {
        return if (self.overscan == std.math.maxInt(u32)) self.itemWindow() else self.padded(self.visibleWindow());
    }

    fn padded(self: *const ListState, visible: Window) Window {
        if (self.overscan == std.math.maxInt(u32)) return self.itemWindow();
        if (self.viewport_h <= 0 or self.item_height <= 0) return .{};
        const extra = self.overscan *| self.columns;
        return .{ .start = visible.start -| extra, .end = @min(self.item_count, visible.end +| extra) };
    }

    pub fn deferredRows(self: *const ListState) u32 {
        if (!self.paced) return 0;
        const target = self.fullWindow();
        return (target.end - target.start) -| (self.window.end - self.window.start);
    }

    pub fn computeWindow(self: *const ListState) Window {
        if (!self.paced) return self.fullWindow();
        const visible = self.visibleWindow();
        const full = self.padded(visible);
        if (self.initial != null or visible.start == visible.end) return full;
        // Keep warm rows across small scrolls. A jump needs only the viewport.
        var win = visible;
        if (self.window.end >= visible.start and self.window.start <= visible.end) {
            win.start = @max(full.start, @min(win.start, self.window.start));
            win.end = @min(full.end, @max(win.end, self.window.end));
        }
        if (self.step > 0 and self.step < self.viewport_h) {
            const ahead: u32 = @intFromFloat(@min(2, @ceil(self.step * 2 / self.item_height)));
            if (self.forward) {
                win.end = @max(win.end, @min(full.end, visible.end +| ahead));
            } else {
                win.start = @min(win.start, @max(full.start, visible.start -| ahead));
            }
        }
        // Fill the leading edge before spending the remaining frame budget behind.
        const lead = @min(self.budget, if (self.forward) full.end - win.end else win.start - full.start);
        const rest = self.budget - lead;
        win.start = @max(full.start, win.start -| (if (self.forward) rest else lead));
        win.end = @min(full.end, win.end +| (if (self.forward) lead else rest));
        if (self.columns > 1 and win.end > win.start) return self.rowWindow(win.start / self.columns, 1 + (win.end - 1) / self.columns);
        return win;
    }

    pub fn setSticky(self: *ListState, alloc: std.mem.Allocator, indices: []const u32) !void {
        const items = &self.sticky_indices;
        try items.ensureTotalCapacity(alloc, indices.len);
        items.clearRetainingCapacity();
        items.appendSliceAssumeCapacity(indices);
        std.mem.sort(u32, items.items, {}, std.sort.asc(u32));
        var count: usize = 0;
        for (items.items) |index| {
            if (count != 0 and items.items[count - 1] == index) continue;
            items.items[count] = index;
            count += 1;
        }
        items.items.len = count;
    }

    fn stickyEnabled(self: *const ListState) bool {
        return self.sticky_indices.items.len != 0 and self.columns == 1 and !self.inverted;
    }

    // At most one pinned row outside the ordinary render window. In
    // particular a far jump must never expand the window back to a header.
    fn outsideHeader(self: *const ListState, win: Window) ?u32 {
        if (!self.stickyEnabled() or win.end <= win.start) return null;
        const at = self.naturalOffset() + self.sticky_offset;
        const items = self.sticky_indices.items;
        var low: usize = 0;
        var high = items.len;
        while (low < high) {
            const mid = low + (high - low) / 2;
            const index = items[mid];
            if (index < self.item_count and self.itemTop(index) <= at) low = mid + 1 else high = mid;
        }
        if (low == 0) return null;
        const index = items[low - 1];
        return if (index >= win.start and index < win.end) null else index;
    }

    pub fn stickyRange(self: *const ListState, owner: u32, index: u32, base: f32) ?Sticky {
        if (!self.stickyEnabled()) return null;
        const items = self.sticky_indices.items;
        var low: usize = 0;
        var high = items.len;
        while (low < high) {
            const mid = low + (high - low) / 2;
            if (items[mid] < index) low = mid + 1 else high = mid;
        }
        if (low == items.len or items[low] != index) return null;
        const origin = if (self.outer) |outer| outer.start - outer.inset else 0;
        const start = origin + base - self.sticky_offset;
        var end = std.math.inf(f32);
        if (low + 1 < items.len and items[low + 1] < self.item_count) {
            const travel = self.itemTop(items[low + 1]) - self.itemTop(index) - self.rowHeight(index);
            end = start + @as(f32, @floatCast(@max(0, travel)));
        } else if (self.outer) |outer| {
            end = @max(start, outer.start + @as(f32, @floatCast(self.totalHeight() - self.rowHeight(index))) - self.content.padding.bottom - self.sticky_offset);
        }
        return .{ .owner = if (self.outer) |outer| outer.owner else owner, .binding = self.sticky_binding, .horizontal = @intFromBool(self.horizontal), .base = base, .start = start, .end = end };
    }

    // An endpoint can belong to a nested list. Count the two ends
    // independently so moving one never recycles the other's parent.
    pub fn keepSelection(self: *ListState, slot: u32, keep: bool) void {
        const cell = &self.cells.items[slot];
        if (keep) {
            if (cell.selection_holds == 0) self.selected_cells += 1;
            cell.selection_holds +|= 1;
        } else if (cell.selection_holds > 0) {
            cell.selection_holds -= 1;
            if (cell.selection_holds == 0) {
                self.selected_cells -= 1;
                self.release_cells = true;
            }
        }
    }

    pub fn windowChanged(self: *const ListState) bool {
        const win = self.computeWindow();
        return self.release_cells or !std.meta.eql(self.window, win) or self.outsideHeader(win) != self.pinned;
    }

    // Reconcile the pool in O(pool + window), independent of the dataset.
    // Reserve returning indices before reusing any spare for a different row.
    pub fn updateWindow(
        self: *ListState,
        alloc: std.mem.Allocator,
        list_id: ops.NodeId,
        out_binds: *std.ArrayList(CellBind),
    ) !bool {
        const win = self.computeWindow();
        const extra = self.outsideHeader(win);
        if (!self.release_cells and std.meta.eql(self.window, win) and extra == self.pinned) return false;
        const count = win.end - win.start + @as(u32, @intFromBool(extra != null));
        try self.occupied.resize(alloc, count);
        try self.cells.ensureTotalCapacity(alloc, count + self.selected_cells);
        try out_binds.ensureUnusedCapacity(alloc, count + self.selected_cells);
        self.release_cells = false;
        @memset(self.occupied.items, false);
        for (self.cells.items) |*cell| {
            const idx = cell.last_bound_index orelse continue;
            if (idx == extra or (idx >= win.start and idx < win.end)) {
                self.occupied.items[if (idx == extra) count - 1 else idx - win.start] = true;
                if (cell.bound_index == null) cell.bind(list_id, idx, out_binds);
            } else if (cell.selection_holds != 0 and idx < self.item_count) {
                if (cell.bound_index == null) cell.bind(list_id, idx, out_binds);
            } else {
                cell.bound_index = null;
                cell.hidden = true;
            }
        }
        var spare: usize = 0;
        for (self.occupied.items, 0..) |used, i| {
            if (used) continue;
            while (spare < self.cells.items.len and !self.cells.items[spare].hidden) spare += 1;
            if (spare == self.cells.items.len) self.cells.appendAssumeCapacity(.{ .slot_id = @intCast(spare) });
            const index = if (i == win.end - win.start) extra.? else win.start + @as(u32, @intCast(i));
            self.cells.items[spare].bind(list_id, index, out_binds);
            spare += 1;
        }
        self.window = win;
        self.pinned = extra;
        return true;
    }

    pub fn attachCellNode(self: *ListState, slot_id: u32, node_id: ops.NodeId) void {
        if (slot_id < self.cells.items.len) {
            self.cells.items[slot_id].node_id = node_id;
            self.cells.items[slot_id].dirty = true;
        }
    }

    pub fn markAllDirty(self: *ListState) void {
        self.extras_dirty = true;
        for (self.cells.items) |*cell| cell.dirty = true;
    }

    pub fn contentHeight(self: *const ListState, pad_t: f32, pad_b: f32) f32 {
        return pad_t + pad_b + @as(f32, @floatCast(self.totalHeight()));
    }
};

test "sparse list growth extends all and only the new Fenwick ancestors" {
    const alloc = std.testing.allocator;
    var ls = ListState{ .item_height = 50, .variable = true, .viewport_h = 100 };
    defer ls.deinit(alloc);
    var total: f64 = 0;
    for (0..129) |i| {
        const n: u32 = @intCast(i);
        try ls.splice(alloc, n, 0, n + 1);
        try std.testing.expectEqual(total + 50, ls.rowTop(n + 1));
        const h: f32 = @floatFromInt((i * 29) % 77 + 3);
        try ls.setMeasured(alloc, n, h);
        total += h;
    }
    try ls.splice(alloc, 129, 0, 1_000_000);
    try std.testing.expectEqual(total + (1_000_000 - 129) * 50, ls.rowTop(1_000_000));
    try std.testing.expect(ls.deltas.count() < 160);
    try ls.splice(alloc, 1, 3, 999_999);
    try std.testing.expectEqual(total + (1_000_000 - 129 + 2) * 50 - 32 - 61 - 13, ls.rowTop(999_999));
}

test "automatic overscan transfers idle space and prefetch only reports new items" {
    var list: ListState = .{ .item_count = 100, .item_height = 40, .viewport_h = 200, .overscan = std.math.maxInt(u32), .prefetch = true };
    const Window = ListState.Window;
    const expect = std.testing.expectEqual;
    try expect(Window{ .end = 16 }, list.computeWindow());
    try expect(Window{ .start = 16, .end = 22 }, list.takePrefetch()[0]);
    try std.testing.expect(!list.prefetchChanged());
    list.scroll_offset_y = 300;
    try expect(Window{ .start = 2, .end = 18 }, list.computeWindow());
    try expect(Window{ .start = 22, .end = 24 }, list.takePrefetch()[1]);
    list.forward = false;
    list.scroll_offset_y = 280;
    try expect(Window{ .start = 0, .end = 2 }, list.takePrefetch()[0]);
    list.scroll_offset_y = 3800;
    try expect(Window{ .start = 85, .end = 100 }, list.computeWindow());
    try expect(Window{ .start = 79, .end = 85 }, list.takePrefetch()[0]);
}

test "sticky handoff retains only one distant row and reuses the bounded pool" {
    const alloc = std.testing.allocator;
    var ls = ListState{ .item_height = 40, .viewport_h = 120, .overscan = 0, .item_count = 1_000_000 };
    defer ls.deinit(alloc);
    var binds: std.ArrayList(CellBind) = .empty;
    defer binds.deinit(alloc);
    try ls.setSticky(alloc, &.{ 10, 0, 10 });
    try std.testing.expectEqualSlices(u32, &.{ 0, 10 }, ls.sticky_indices.items);
    const first = ls.stickyRange(1, 0, 0).?;
    try std.testing.expectEqual(24, first.shift(0, 24));
    try std.testing.expectEqual(360, first.shift(380, 24));
    ls.scroll_offset_y = 240;
    try std.testing.expect(try ls.updateWindow(alloc, 1, &binds));
    try std.testing.expectEqual(0, ls.pinned.?);
    ls.scroll_offset_y = 200000;
    try std.testing.expect(try ls.updateWindow(alloc, 1, &binds));
    try std.testing.expectEqual(10, ls.pinned.?);
    try std.testing.expectEqual(4, ls.cells.items.len);
    try ls.setSticky(alloc, &.{});
    try std.testing.expect(try ls.updateWindow(alloc, 1, &binds));
    try std.testing.expect(ls.pinned == null);
}

test "splice releases both selection endpoints only on deleted or moved cells" {
    const a = std.testing.allocator;
    var ls = ListState{ .item_count = 3, .item_height = 10 };
    defer ls.deinit(a);
    for (0..3) |i| {
        const id: u32 = @intCast(i);
        try ls.cells.append(a, .{ .slot_id = id, .bound_index = id, .last_bound_index = id });
        ls.keepSelection(id, true);
        ls.keepSelection(id, true);
    }
    try ls.splice(a, 1, 1, 2);
    try std.testing.expectEqual(1, ls.selected_cells);
    try std.testing.expectEqual(2, ls.cells.items[0].selection_holds);
    try std.testing.expectEqual(0, ls.cells.items[1].selection_holds);
    try std.testing.expectEqual(0, ls.cells.items[2].selection_holds);
    try std.testing.expect(ls.release_cells);
}
