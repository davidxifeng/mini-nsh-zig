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

pub const ListCell = struct {
    slot_id: u32,
    node_id: ops.NodeId = 0,
    bound_index: ?u32 = null,
    last_bound_index: ?u32 = null,
    dirty: bool = true,
    just_repositioned: bool = false,
    hidden: bool = true,
    last_hidden_emitted: ?bool = null,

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
    const Window = struct { start: u32 = 0, end: u32 = 0 };
    window: Window = .{},
    occupied: std.ArrayList(bool) = .empty,
    item_count: u32 = 0,
    item_height: f32 = 48.0,
    overscan: u32 = 4,
    scroll_offset_y: f32 = 0.0,
    viewport_w: f32 = 0.0,
    viewport_h: f32 = 0.0,
    cells: std.ArrayList(ListCell) = .empty,

    pub fn deinit(self: *ListState, alloc: std.mem.Allocator) void {
        self.occupied.deinit(alloc);
        self.cells.deinit(alloc);
    }

    pub fn computeWindow(self: *const ListState) Window {
        if (self.item_count == 0 or self.item_height <= 0.0 or self.viewport_h <= 0.0) {
            return .{ .start = 0, .end = 0 };
        }
        const limit: f64 = @floatFromInt(self.item_count);
        const offset: f64 = @max(0, self.scroll_offset_y);
        const first: u32 = @intFromFloat(@min(limit, @floor(offset / self.item_height)));
        const end: u32 = @intFromFloat(@min(limit, @ceil((offset + self.viewport_h) / self.item_height)));
        return .{ .start = first -| self.overscan, .end = @min(self.item_count, end +| self.overscan) };
    }

    pub fn windowChanged(self: *const ListState) bool {
        return !std.meta.eql(self.window, self.computeWindow());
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
        if (std.meta.eql(self.window, win)) return false;
        const count = win.end - win.start;
        try self.occupied.resize(alloc, count);
        try self.cells.ensureTotalCapacity(alloc, count);
        try out_binds.ensureUnusedCapacity(alloc, count);
        @memset(self.occupied.items, false);
        for (self.cells.items) |*cell| {
            const idx = cell.last_bound_index orelse continue;
            if (idx >= win.start and idx < win.end) {
                self.occupied.items[idx - win.start] = true;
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
            self.cells.items[spare].bind(list_id, win.start + @as(u32, @intCast(i)), out_binds);
            spare += 1;
        }
        self.window = win;
        return true;
    }

    pub fn attachCellNode(self: *ListState, slot_id: u32, node_id: ops.NodeId) void {
        if (slot_id < self.cells.items.len) {
            self.cells.items[slot_id].node_id = node_id;
            self.cells.items[slot_id].dirty = true;
        }
    }

    pub fn markCellDirtyByNode(self: *ListState, cell_node_id: ops.NodeId) bool {
        for (self.cells.items) |*cell| {
            if (cell.node_id == cell_node_id) {
                cell.dirty = true;
                return true;
            }
        }
        return false;
    }

    pub fn markAllDirty(self: *ListState) void {
        for (self.cells.items) |*cell| cell.dirty = true;
    }

    pub fn contentHeight(self: *const ListState, pad_t: f32, pad_b: f32) f32 {
        return pad_t + pad_b + @as(f32, @floatFromInt(self.item_count)) * self.item_height;
    }
};
