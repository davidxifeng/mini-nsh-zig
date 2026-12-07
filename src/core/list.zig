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
};

pub const ListState = struct {
    item_count: u32 = 0,
    item_height: f32 = 48.0,
    overscan: u32 = 4,
    scroll_offset_y: f32 = 0.0,
    viewport_w: f32 = 0.0,
    viewport_h: f32 = 0.0,
    cells: std.ArrayList(ListCell) = .empty,

    pub fn deinit(self: *ListState, alloc: std.mem.Allocator) void {
        self.cells.deinit(alloc);
    }

    pub fn computeWindow(self: *const ListState) struct { start: u32, end: u32 } {
        if (self.item_count == 0 or self.item_height <= 0.0 or self.viewport_h <= 0.0) {
            return .{ .start = 0, .end = 0 };
        }
        const raw_start: i64 = @as(i64, @intFromFloat(@floor(self.scroll_offset_y / self.item_height))) - @as(i64, self.overscan);
        const raw_end: i64 = @as(i64, @intFromFloat(@ceil((self.scroll_offset_y + self.viewport_h) / self.item_height))) + @as(i64, self.overscan);
        const total_i: i64 = @intCast(self.item_count);
        const s_clamped: i64 = @min(total_i, @max(@as(i64, 0), raw_start));
        const e_clamped: i64 = @max(s_clamped, @min(total_i, @max(@as(i64, 0), raw_end)));
        return .{
            .start = @intCast(s_clamped),
            .end = @intCast(e_clamped),
        };
    }

    pub fn updateWindow(
        self: *ListState,
        alloc: std.mem.Allocator,
        list_id: ops.NodeId,
        out_binds: *std.ArrayList(CellBind),
    ) !bool {
        if (self.viewport_h <= 0.0) return false;
        const win = self.computeWindow();
        var changed = false;

        // Pass 1: unbind cells outside [start, end) and park them as spare (hidden).
        for (self.cells.items) |*cell| {
            if (cell.bound_index) |idx| {
                if (idx < win.start or idx >= win.end) {
                    cell.bound_index = null;
                    if (!cell.hidden) {
                        cell.hidden = true;
                        changed = true;
                    }
                }
            }
        }

        // Pass 2: ensure every index in [start, end) has a bound cell, recycling spares first.
        var idx: u32 = win.start;
        while (idx < win.end) : (idx += 1) {
            var already_bound = false;
            for (self.cells.items) |*cell| {
                if (cell.bound_index == idx) {
                    if (cell.hidden) {
                        cell.hidden = false;
                        changed = true;
                    }
                    already_bound = true;
                    break;
                }
            }
            if (already_bound) continue;

            // Prefer a spare cell that previously held this exact index (instant re-show).
            var chosen: ?*ListCell = null;
            for (self.cells.items) |*cell| {
                if (cell.bound_index == null and cell.last_bound_index == idx) {
                    chosen = cell;
                    break;
                }
            }
            if (chosen == null) {
                for (self.cells.items) |*cell| {
                    if (cell.bound_index == null) {
                        chosen = cell;
                        break;
                    }
                }
            }

            if (chosen) |cell| {
                cell.bound_index = idx;
                cell.last_bound_index = idx;
                cell.hidden = false;
                cell.dirty = true;
                cell.just_repositioned = true;
                changed = true;
                try out_binds.append(alloc, .{
                    .list_id = list_id,
                    .slot_id = cell.slot_id,
                    .index = idx,
                });
            } else {
                const slot_id: u32 = @intCast(self.cells.items.len);
                try self.cells.append(alloc, .{
                    .slot_id = slot_id,
                    .bound_index = idx,
                    .last_bound_index = idx,
                    .dirty = true,
                    .just_repositioned = true,
                    .hidden = false,
                });
                changed = true;
                try out_binds.append(alloc, .{
                    .list_id = list_id,
                    .slot_id = slot_id,
                    .index = idx,
                });
            }
        }

        return changed;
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

    pub fn markAllActiveDirty(self: *ListState) void {
        for (self.cells.items) |*cell| {
            if (cell.bound_index != null) {
                cell.dirty = true;
            }
        }
    }

    pub fn contentHeight(self: *const ListState, pad_t: f32, pad_b: f32) f32 {
        return pad_t + pad_b + @as(f32, @floatFromInt(self.item_count)) * self.item_height;
    }
};
