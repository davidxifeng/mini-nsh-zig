//! Shadow Tree, Taffy layout synchronization, and incremental `MountBatch` commit.
//!
//! Mirrors `nsh-core/src/core/mod.rs`:
//! - Dense `NodeId` indexing (`slots`).
//! - `apply(op)` mutates the Shadow Tree and marks fine-grained dirty flags.
//! - `setInteractionState(id, state)` updates `:hover` / `:active` natively without re-running layout.
//! - `commit(text_engine)` runs Taffy ONLY when `layout_dirty`, diffs frames/styles/text/events,
//!   lays out text on the Engine thread, and returns a self-contained `MountBatch`.

const std = @import("std");
const ops = @import("ops.zig");
const tailwind = @import("tailwind.zig");
const mount = @import("mount.zig");
const taffy_mod = @import("taffy.zig");

const Node = struct {
    id: ops.NodeId,
    tag: ops.Tag,
    taffy_id: taffy_mod.TaffyNodeId,
    scroll_content_taffy_id: ?taffy_mod.TaffyNodeId = null,
    parent: ?ops.NodeId = null,
    children: std.ArrayList(ops.NodeId) = .empty,

    style: ops.Style = .{},
    class_parsed: ?tailwind.ParsedClasses = null,
    inline_style: ?ops.Style = null,
    state_overrides: [4]?ops.StateStyle = .{ null, null, null, null },
    interaction: ops.InteractionState = .{},
    text_content: []u8 = &.{},
    image_src: []u8 = &.{},
    image_fit: ops.ImageFit = .contain,
    input_value: []u8 = &.{},
    input_placeholder: []u8 = &.{},
    input_max_length: u32 = 0,
    event_mask: ops.EventMask = .{},

    // Last committed state (for incremental diffing).
    last_frame: ?mount.Rect = null,
    last_scroll_content_size: ?mount.Size = null,
    last_visual: ?ops.VisualStyle = null,
    last_events: ?ops.EventMask = null,
    last_track_hover: bool = false,
    last_track_active: bool = false,
    last_track_focus: bool = false,
    last_disabled: bool = false,

    // Dirty flags.
    children_dirty: bool = false,
    visual_dirty: bool = true,
    text_dirty: bool = false,
    image_dirty: bool = false,
    events_dirty: bool = false,
    input_value_dirty: bool = false,
    input_placeholder_dirty: bool = false,
    input_max_length_dirty: bool = false,
    input_style_dirty: bool = false,

    fn resolveVisual(self: *const Node) ops.VisualStyle {
        var out = ops.VisualStyle{
            .bg = self.style.bg,
            .border_color = self.style.border_color,
            .border_width = self.style.border_width,
            .corner_radius = self.style.corner_radius,
            .opacity = self.style.opacity,
            .transition_ms = self.style.transition_ms,
        };
        const c_states: [4]?ops.StateStyle = if (self.class_parsed) |cp| cp.states else .{ null, null, null, null };
        if (self.interaction.hovered) {
            if (c_states[0]) |cs| cs.applyTo(&out);
            if (self.style.hover_bg) |v| out.bg = v;
            if (self.state_overrides[0] orelse self.style.hover_style) |ss| ss.applyTo(&out);
        }
        if (self.interaction.focused) {
            if (c_states[2]) |cs| cs.applyTo(&out);
            if (self.state_overrides[2] orelse self.style.focus_style) |ss| ss.applyTo(&out);
        }
        if (self.interaction.active) {
            if (c_states[1]) |cs| cs.applyTo(&out);
            if (self.style.active_bg) |v| out.bg = v;
            if (self.state_overrides[1] orelse self.style.active_style) |ss| ss.applyTo(&out);
        }
        if (self.interaction.disabled) {
            if (c_states[3]) |cs| cs.applyTo(&out);
            if (self.state_overrides[3] orelse self.style.disabled_style) |ss| ss.applyTo(&out);
        }
        return out;
    }

    fn deinit(self: *Node, alloc: std.mem.Allocator) void {
        self.children.deinit(alloc);
        if (self.text_content.len > 0) alloc.free(self.text_content);
        if (self.image_src.len > 0) alloc.free(self.image_src);
        if (self.input_value.len > 0) alloc.free(self.input_value);
        if (self.input_placeholder.len > 0) alloc.free(self.input_placeholder);
    }
};

const MeasureCtx = struct {
    core: *Core,
    text_engine: mount.TextEngine,
    measure_count: usize = 0,
};

pub const Core = struct {
    alloc: std.mem.Allocator,
    slots: std.ArrayList(?Node) = .empty,
    taffy: taffy_mod.TaffyTree,
    viewport: mount.Size = .{ .w = 720, .h = 560 },
    pending_ops: std.ArrayList(ops.Op) = .empty,
    pending_strings: std.ArrayList([]u8) = .empty,
    layout_dirty: bool = true,

    pub fn init(alloc: std.mem.Allocator, initial_viewport: mount.Size) !Core {
        var core = Core{
            .alloc = alloc,
            .taffy = taffy_mod.TaffyTree.init(),
            .viewport = initial_viewport,
        };
        // Slot 0 unused; Slot 1 is ROOT_ID.
        try core.slots.append(alloc, null);
        const root_style = ops.Style{
            .width = .{ .px = initial_viewport.w },
            .height = .{ .px = initial_viewport.h },
            .flex_direction = .column,
        };
        const taffy_id = core.taffy.newLeaf(root_style, ops.ROOT_ID, false);
        try core.slots.append(alloc, .{
            .id = ops.ROOT_ID,
            .tag = .view,
            .taffy_id = taffy_id,
            .style = root_style,
        });
        return core;
    }

    pub fn deinit(self: *Core) void {
        self.clearPendingOps();
        self.pending_ops.deinit(self.alloc);
        self.pending_strings.deinit(self.alloc);
        for (self.slots.items) |*slot| {
            if (slot.*) |*node| {
                node.deinit(self.alloc);
            }
        }
        self.slots.deinit(self.alloc);
        self.taffy.deinit();
    }

    fn clearPendingOps(self: *Core) void {
        for (self.pending_strings.items) |s| {
            self.alloc.free(s);
        }
        self.pending_strings.clearRetainingCapacity();
        self.pending_ops.clearRetainingCapacity();
    }

    pub fn pushOp(self: *Core, op: ops.Op) !void {
        switch (op) {
            .set_text => |st| {
                const duped = try self.alloc.dupe(u8, st.text);
                try self.pending_strings.append(self.alloc, duped);
                try self.pending_ops.append(self.alloc, .{ .set_text = .{ .id = st.id, .text = duped } });
            },
            .set_image => |si| {
                const duped: ?[]const u8 = if (si.src) |s| blk: {
                    const d = try self.alloc.dupe(u8, s);
                    try self.pending_strings.append(self.alloc, d);
                    break :blk d;
                } else null;
                try self.pending_ops.append(self.alloc, .{ .set_image = .{ .id = si.id, .src = duped, .fit = si.fit } });
            },
            .set_class => |sc| {
                const duped = try self.alloc.dupe(u8, sc.class_name);
                try self.pending_strings.append(self.alloc, duped);
                try self.pending_ops.append(self.alloc, .{ .set_class = .{ .id = sc.id, .class_name = duped } });
            },
            .set_input_value => |sv| {
                const duped = try self.alloc.dupe(u8, sv.value);
                try self.pending_strings.append(self.alloc, duped);
                try self.pending_ops.append(self.alloc, .{ .set_input_value = .{ .id = sv.id, .value = duped } });
            },
            .set_input_placeholder => |sp| {
                const duped = try self.alloc.dupe(u8, sp.text);
                try self.pending_strings.append(self.alloc, duped);
                try self.pending_ops.append(self.alloc, .{ .set_input_placeholder = .{ .id = sp.id, .text = duped } });
            },
            else => try self.pending_ops.append(self.alloc, op),
        }
    }

    pub fn setViewport(self: *Core, size: mount.Size) void {
        if (self.viewport.w == size.w and self.viewport.h == size.h) return;
        self.viewport = size;
        if (self.getNodeMut(ops.ROOT_ID)) |root| {
            root.style.width = .{ .px = size.w };
            root.style.height = .{ .px = size.h };
            self.taffy.setStyle(root.taffy_id, root.style);
            self.taffy.markDirty(root.taffy_id);
        }
        self.layout_dirty = true;
    }

    pub fn clearRootChildren(self: *Core) !void {
        const root = self.getNodeMut(ops.ROOT_ID) orelse return;
        const children_copy = try self.alloc.dupe(ops.NodeId, root.children.items);
        defer self.alloc.free(children_copy);
        for (children_copy) |cid| {
            try self.pushOp(.{ .delete = .{ .id = cid } });
        }
        root.state_overrides = .{ null, null, null, null };
        const default_root_style = ops.Style{
            .width = .{ .px = self.viewport.w },
            .height = .{ .px = self.viewport.h },
            .flex_direction = .column,
        };
        try self.pushOp(.{ .set_style = .{ .id = ops.ROOT_ID, .style = default_root_style } });
    }

    pub fn setInteractionState(self: *Core, id: ops.NodeId, hovered: ?bool, active: ?bool, focused: ?bool) void {
        const node = self.getNodeMut(id) orelse return;
        var changed = false;
        if (hovered) |h| {
            if (node.interaction.hovered != h) {
                node.interaction.hovered = h;
                changed = true;
            }
        }
        if (active) |a| {
            if (node.interaction.active != a) {
                node.interaction.active = a;
                changed = true;
            }
        }
        if (focused) |f| {
            if (node.interaction.focused != f) {
                node.interaction.focused = f;
                changed = true;
            }
        }
        if (changed) {
            node.visual_dirty = true;
        }
    }

    pub fn getNode(self: *const Core, id: ops.NodeId) ?*const Node {
        if (id >= self.slots.items.len) return null;
        return if (self.slots.items[id]) |*n| n else null;
    }

    fn getNodeMut(self: *Core, id: ops.NodeId) ?*Node {
        if (id >= self.slots.items.len) return null;
        return if (self.slots.items[id]) |*n| n else null;
    }

    fn ensureSlot(self: *Core, id: ops.NodeId) !void {
        while (self.slots.items.len <= id) {
            try self.slots.append(self.alloc, null);
        }
    }

    pub fn commit(self: *Core, text_engine: mount.TextEngine) !mount.MountBatch {
        var items: std.ArrayList(mount.MountItem) = .empty;
        errdefer items.deinit(self.alloc);
        var owned_strings: std.ArrayList([]u8) = .empty;
        errdefer {
            for (owned_strings.items) |s| self.alloc.free(s);
            owned_strings.deinit(self.alloc);
        }

        const ops_applied = self.pending_ops.items.len;
        for (self.pending_ops.items) |op| {
            try self.applyOp(op, &items);
        }
        self.clearPendingOps();

        // Sync any dirty children lists to Taffy before computing layout.
        for (self.slots.items) |*slot| {
            if (slot.*) |*node| {
                if (node.children_dirty) {
                    node.children_dirty = false;
                    var taffy_children: std.ArrayList(taffy_mod.TaffyNodeId) = .empty;
                    defer taffy_children.deinit(self.alloc);
                    for (node.children.items) |cid| {
                        if (self.getNode(cid)) |cnode| {
                            if (cnode.tag == .overlay) continue;
                            try taffy_children.append(self.alloc, cnode.taffy_id);
                        }
                    }
                    const target_tid = node.scroll_content_taffy_id orelse node.taffy_id;
                    self.taffy.setChildren(target_tid, taffy_children.items);
                }
            }
        }

        var layout_ran = false;
        var text_measures: usize = 0;
        if (self.layout_dirty) {
            self.layout_dirty = false;
            layout_ran = true;
            if (self.getNode(ops.ROOT_ID)) |root| {
                var mctx = MeasureCtx{
                    .core = self,
                    .text_engine = text_engine,
                };
                self.taffy.computeLayout(root.taffy_id, self.viewport.w, self.viewport.h, &mctx, measureNode);
                for (self.slots.items) |*slot| {
                    if (slot.*) |*onode| {
                        if (onode.tag == .overlay and onode.parent != null) {
                            var ost = onode.style;
                            if (ost.width == .auto or ost.width == .percent) ost.width = .{ .px = self.viewport.w };
                            if (ost.height == .auto or ost.height == .percent) ost.height = .{ .px = self.viewport.h };
                            self.taffy.setStyle(onode.taffy_id, ost);
                            self.taffy.computeLayout(onode.taffy_id, self.viewport.w, self.viewport.h, &mctx, measureNode);
                        }
                    }
                }
                text_measures = mctx.measure_count;
            }
        }

        // Emit incremental frame / visual / text / event updates in tree order.
        try self.emitSubtreeDiffs(ops.ROOT_ID, text_engine, &items, &owned_strings);

        const items_slice = try items.toOwnedSlice(self.alloc);
        const strings_slice = try owned_strings.toOwnedSlice(self.alloc);
        return .{
            .alloc = self.alloc,
            .items = items_slice,
            .owned_strings = strings_slice,
            .stats = .{
                .ops_applied = ops_applied,
                .items_emitted = items_slice.len,
                .layout_ran = layout_ran,
                .text_measures = text_measures,
            },
        };
    }

    fn measureNode(
        ctx_ptr: *anyopaque,
        node_ctx: u64,
        known_w: ?f32,
        known_h: ?f32,
        avail_w: ?f32,
    ) mount.Size {
        _ = known_h;
        const mctx: *MeasureCtx = @ptrCast(@alignCast(ctx_ptr));
        mctx.measure_count += 1;
        const id: ops.NodeId = @intCast(node_ctx);
        const node = mctx.core.getNode(id) orelse return .{};
        if (node.tag == .text) {
            const max_w = known_w orelse avail_w;
            return mctx.text_engine.measure(node.text_content, node.style.font_size, node.style.font_bold, max_w);
        }
        if (node.tag == .input) {
            const h = @max(node.style.font_size * 1.4 + node.style.padding.top + node.style.padding.bottom + node.style.border_width * 2.0, 34.0);
            const w = known_w orelse avail_w orelse 180.0;
            return .{ .w = w, .h = h };
        }
        return .{};
    }

    fn applyOp(self: *Core, op: ops.Op, items: *std.ArrayList(mount.MountItem)) !void {
        switch (op) {
            .create => |c| {
                try self.ensureSlot(c.id);
                if (self.slots.items[c.id] != null) return;
                const default_style = ops.Style{};
                const has_measure = (c.tag == .text or c.tag == .input);
                if (c.tag == .scroll) {
                    const outer_tid = self.taffy.newLeafWithOverflowY(default_style, c.id, false, 2);
                    const inner_style = ops.Style{
                        .width = .{ .percent = 1.0 },
                        .flex_shrink = 0,
                        .flex_direction = .column,
                    };
                    const inner_tid = self.taffy.newLeaf(inner_style, c.id, false);
                    self.taffy.setChildren(outer_tid, &.{inner_tid});
                    self.slots.items[c.id] = .{
                        .id = c.id,
                        .tag = c.tag,
                        .taffy_id = outer_tid,
                        .scroll_content_taffy_id = inner_tid,
                        .style = default_style,
                    };
                } else {
                    const tid = self.taffy.newLeaf(default_style, c.id, has_measure);
                    self.slots.items[c.id] = .{
                        .id = c.id,
                        .tag = c.tag,
                        .taffy_id = tid,
                        .style = default_style,
                        .text_dirty = (c.tag == .text),
                        .input_style_dirty = (c.tag == .input),
                    };
                }
                try items.append(self.alloc, .{ .create = .{ .id = c.id, .tag = c.tag } });
            },
            .insert => |ins| {
                const child = self.getNodeMut(ins.child) orelse return;
                // Detach from old parent if already mounted.
                if (child.parent) |old_pid| {
                    if (self.getNodeMut(old_pid)) |old_p| {
                        removeFromList(&old_p.children, ins.child);
                        old_p.children_dirty = true;
                    }
                }
                child.parent = ins.parent;
                const parent = self.getNodeMut(ins.parent) orelse return;
                if (ins.before) |bid| {
                    var pos: usize = parent.children.items.len;
                    for (parent.children.items, 0..) |existing, idx| {
                        if (existing == bid) {
                            pos = idx;
                            break;
                        }
                    }
                    try parent.children.insert(self.alloc, pos, ins.child);
                } else {
                    try parent.children.append(self.alloc, ins.child);
                }
                parent.children_dirty = true;
                self.layout_dirty = true;
                try items.append(self.alloc, .{ .insert = .{ .parent = ins.parent, .child = ins.child, .before = ins.before } });
            },
            .remove => |rem| {
                const node = self.getNodeMut(rem.id) orelse return;
                if (node.parent) |pid| {
                    if (self.getNodeMut(pid)) |p| {
                        removeFromList(&p.children, rem.id);
                        p.children_dirty = true;
                    }
                    node.parent = null;
                    self.layout_dirty = true;
                    try items.append(self.alloc, .{ .remove = .{ .id = rem.id } });
                }
            },
            .delete => |del| {
                const node = self.getNodeMut(del.id) orelse return;
                // Copy child ids before recursive delete.
                const children_copy = try self.alloc.dupe(ops.NodeId, node.children.items);
                defer self.alloc.free(children_copy);
                for (children_copy) |cid| {
                    try self.applyOp(.{ .delete = .{ .id = cid } }, items);
                }
                if (self.getNodeMut(del.id)) |n| {
                    if (n.parent) |pid| {
                        if (self.getNodeMut(pid)) |p| {
                            removeFromList(&p.children, del.id);
                            p.children_dirty = true;
                        }
                    }
                    if (n.scroll_content_taffy_id) |ctid| {
                        self.taffy.remove(ctid);
                    }
                    self.taffy.remove(n.taffy_id);
                    n.deinit(self.alloc);
                    self.slots.items[del.id] = null;
                    self.layout_dirty = true;
                    try items.append(self.alloc, .{ .delete = .{ .id = del.id } });
                }
            },
            .set_style => |ss| {
                const node = self.getNodeMut(ss.id) orelse return;
                node.inline_style = ss.style;
                try self.applyEffectiveStyle(ss.id);
            },
            .set_class => |sc| {
                const node = self.getNodeMut(sc.id) orelse return;
                node.class_parsed = tailwind.parse(sc.class_name);
                try self.applyEffectiveStyle(sc.id);
            },
            .set_state_style => |st_op| {
                const node = self.getNodeMut(st_op.id) orelse return;
                node.state_overrides[@backingInt(st_op.slot)] = st_op.state_style;
                node.visual_dirty = true;
                node.events_dirty = true;
            },
            .set_text => |st| {
                const node = self.getNodeMut(st.id) orelse return;
                if (std.mem.eql(u8, node.text_content, st.text)) return;
                if (node.text_content.len > 0) self.alloc.free(node.text_content);
                node.text_content = try self.alloc.dupe(u8, st.text);
                node.text_dirty = true;
                self.taffy.markDirty(node.taffy_id);
                self.layout_dirty = true;
            },
            .set_image => |si| {
                const node = self.getNodeMut(si.id) orelse return;
                if (si.src) |src| {
                    if (!std.mem.eql(u8, node.image_src, src)) {
                        if (node.image_src.len > 0) self.alloc.free(node.image_src);
                        node.image_src = try self.alloc.dupe(u8, src);
                        node.image_dirty = true;
                    }
                }
                if (si.fit) |fit| {
                    if (node.image_fit != fit) {
                        node.image_fit = fit;
                        node.image_dirty = true;
                    }
                }
            },
            .set_input_value => |sv| {
                const node = self.getNodeMut(sv.id) orelse return;
                if (std.mem.eql(u8, node.input_value, sv.value)) return;
                if (node.input_value.len > 0) self.alloc.free(node.input_value);
                node.input_value = try self.alloc.dupe(u8, sv.value);
                node.input_value_dirty = true;
            },
            .set_input_placeholder => |sp| {
                const node = self.getNodeMut(sp.id) orelse return;
                if (std.mem.eql(u8, node.input_placeholder, sp.text)) return;
                if (node.input_placeholder.len > 0) self.alloc.free(node.input_placeholder);
                node.input_placeholder = try self.alloc.dupe(u8, sp.text);
                node.input_placeholder_dirty = true;
            },
            .set_input_max_length => |ml| {
                const node = self.getNodeMut(ml.id) orelse return;
                if (node.input_max_length != ml.max_length) {
                    node.input_max_length = ml.max_length;
                    node.input_max_length_dirty = true;
                }
            },
            .set_disabled => |sd| {
                const node = self.getNodeMut(sd.id) orelse return;
                if (node.interaction.disabled != sd.disabled) {
                    node.interaction.disabled = sd.disabled;
                    if (sd.disabled) {
                        node.interaction.hovered = false;
                        node.interaction.active = false;
                    }
                    node.visual_dirty = true;
                    node.events_dirty = true;
                }
            },
            .listen => |li| {
                const node = self.getNodeMut(li.id) orelse return;
                switch (li.event) {
                    .press => node.event_mask.press = li.enabled,
                    .input_change => node.event_mask.input_change = li.enabled,
                    .scroll => node.event_mask.scroll = li.enabled,
                }
                node.events_dirty = true;
            },
        }
    }

    fn emitSubtreeDiffs(
        self: *Core,
        id: ops.NodeId,
        text_engine: mount.TextEngine,
        items: *std.ArrayList(mount.MountItem),
        owned_strings: *std.ArrayList([]u8),
    ) !void {
        const node = self.getNodeMut(id) orelse return;
        const new_frame = self.taffy.getLayout(node.taffy_id);
        const frame_changed = if (node.last_frame) |lf| !lf.eql(new_frame) else true;
        const size_changed = if (node.last_frame) |lf| !lf.sizeEql(new_frame) else true;

        if (frame_changed) {
            node.last_frame = new_frame;
            try items.append(self.alloc, .{ .frame = .{ .id = id, .rect = new_frame, .transition_ms = node.style.transition_ms } });
        }

        if (node.scroll_content_taffy_id) |ctid| {
            const c_rect = self.taffy.getLayout(ctid);
            const c_sz = mount.Size{ .w = c_rect.w, .h = c_rect.h };
            const sz_changed = if (node.last_scroll_content_size) |ls| (ls.w != c_sz.w or ls.h != c_sz.h) else true;
            if (sz_changed) {
                node.last_scroll_content_size = c_sz;
                try items.append(self.alloc, .{ .scroll_content_size = .{ .id = id, .size = c_sz } });
            }
        }

        const resolved_visual = node.resolveVisual();
        const visual_changed = node.visual_dirty or (if (node.last_visual) |lv| !lv.eql(resolved_visual) else true);
        if (visual_changed) {
            node.visual_dirty = false;
            if (node.last_visual == null or !node.last_visual.?.eql(resolved_visual)) {
                node.last_visual = resolved_visual;
                try items.append(self.alloc, .{ .visual_style = .{ .id = id, .style = resolved_visual } });
            }
        }

        if (node.tag == .text and (node.text_dirty or size_changed)) {
            node.text_dirty = false;
            const pad_l = node.style.padding.left + node.style.border_width;
            const pad_t = node.style.padding.top + node.style.border_width;
            const pad_r = node.style.padding.right + node.style.border_width;
            const pad_b = node.style.padding.bottom + node.style.border_width;
            const cw = @max(new_frame.w - pad_l - pad_r, 0);
            const ch = @max(new_frame.h - pad_t - pad_b, 0);
            const handle = text_engine.layout(
                node.text_content,
                node.style.font_size,
                node.style.font_bold,
                node.style.text_color,
                cw,
                ch,
            );
            const text_dup = try self.alloc.dupe(u8, node.text_content);
            try owned_strings.append(self.alloc, text_dup);
            try items.append(self.alloc, .{ .text = .{
                .id = id,
                .content = text_dup,
                .layout = handle,
                .content_rect = .{ .x = pad_l, .y = pad_t, .w = cw, .h = ch },
                .font_size = node.style.font_size,
                .bold = node.style.font_bold,
                .color = node.style.text_color,
            } });
        }

        if (node.tag == .image and node.image_dirty) {
            node.image_dirty = false;
            const src_dup = try self.alloc.dupe(u8, node.image_src);
            try owned_strings.append(self.alloc, src_dup);
            try items.append(self.alloc, .{ .image = .{
                .id = id,
                .src = src_dup,
                .fit = node.image_fit,
            } });
        }

        if (node.tag == .input) {
            if (node.input_value_dirty) {
                node.input_value_dirty = false;
                const val_dup = try self.alloc.dupe(u8, node.input_value);
                try owned_strings.append(self.alloc, val_dup);
                try items.append(self.alloc, .{ .input_value = .{ .id = id, .value = val_dup } });
            }
            if (node.input_placeholder_dirty) {
                node.input_placeholder_dirty = false;
                const ph_dup = try self.alloc.dupe(u8, node.input_placeholder);
                try owned_strings.append(self.alloc, ph_dup);
                try items.append(self.alloc, .{ .input_placeholder = .{ .id = id, .text = ph_dup } });
            }
            if (node.input_max_length_dirty) {
                node.input_max_length_dirty = false;
                try items.append(self.alloc, .{ .input_max_length = .{ .id = id, .max_length = node.input_max_length } });
            }
            if (node.input_style_dirty) {
                node.input_style_dirty = false;
                try items.append(self.alloc, .{ .input_style = .{
                    .id = id,
                    .text_color = node.style.text_color,
                    .font_size = node.style.font_size,
                } });
            }
        }

        const c_states: [4]?ops.StateStyle = if (node.class_parsed) |cp| cp.states else .{ null, null, null, null };
        const track_hover = (node.style.hover_bg != null or node.style.hover_style != null or node.state_overrides[0] != null or c_states[0] != null);
        const track_active = (node.style.active_bg != null or node.style.active_style != null or node.state_overrides[1] != null or c_states[1] != null) or node.event_mask.press;
        const track_focus = (node.style.focus_style != null or node.state_overrides[2] != null or c_states[2] != null) or (node.tag == .input);
        const disabled = node.interaction.disabled;
        const events_changed = node.events_dirty or
            (if (node.last_events) |le| !le.eql(node.event_mask) else false) or
            node.last_track_hover != track_hover or
            node.last_track_active != track_active or
            node.last_track_focus != track_focus or
            node.last_disabled != disabled;
        if (events_changed) {
            node.events_dirty = false;
            node.last_events = node.event_mask;
            node.last_track_hover = track_hover;
            node.last_track_active = track_active;
            node.last_track_focus = track_focus;
            node.last_disabled = disabled;
            try items.append(self.alloc, .{ .events = .{
                .id = id,
                .mask = node.event_mask,
                .track_hover = track_hover,
                .track_active = track_active,
                .track_focus = track_focus,
                .disabled = disabled,
            } });
        }

        const children_len = node.children.items.len;
        var i: usize = 0;
        while (i < children_len) : (i += 1) {
            const cid = self.slots.items[id].?.children.items[i];
            try self.emitSubtreeDiffs(cid, text_engine, items, owned_strings);
        }
    }
    fn applyEffectiveStyle(self: *Core, id: ops.NodeId) !void {
        const node = self.getNodeMut(id) orelse return;
        const old_style = node.style;
        var merged = if (node.class_parsed) |cp| cp.style else ops.Style{};
        if (node.inline_style) |inl| {
            merged = mergeInlineStyle(merged, inl);
        }
        if (id == ops.ROOT_ID) {
            if (merged.width == .auto) merged.width = .{ .px = self.viewport.w };
            if (merged.height == .auto) merged.height = .{ .px = self.viewport.h };
        }
        node.style = merged;
        if (!old_style.layoutEql(merged)) {
            if (node.scroll_content_taffy_id) |ctid| {
                var outer = ops.Style{
                    .display = merged.display,
                    .align_self = merged.align_self,
                    .flex_grow = merged.flex_grow,
                    .flex_shrink = merged.flex_shrink,
                    .width = merged.width,
                    .height = merged.height,
                    .min_width = merged.min_width,
                    .min_height = merged.min_height,
                    .max_width = merged.max_width,
                    .max_height = merged.max_height,
                    .margin = merged.margin,
                    .border_width = merged.border_width,
                };
                if (outer.height == .auto and outer.flex_grow == 0) {
                    outer.flex_shrink = 1;
                }
                const inner = ops.Style{
                    .flex_direction = merged.flex_direction,
                    .justify_content = merged.justify_content,
                    .align_items = merged.align_items,
                    .flex_wrap = merged.flex_wrap,
                    .flex_shrink = 0,
                    .width = .{ .percent = 1.0 },
                    .padding = merged.padding,
                    .gap_w = merged.gap_w,
                    .gap_h = merged.gap_h,
                };
                self.taffy.setStyleWithOverflowY(node.taffy_id, outer, 2);
                self.taffy.setStyle(ctid, inner);
                self.taffy.markDirty(ctid);
                self.taffy.markDirty(node.taffy_id);
            } else {
                self.taffy.setStyle(node.taffy_id, merged);
                self.taffy.markDirty(node.taffy_id);
            }
            self.layout_dirty = true;
        }
        node.visual_dirty = true;
        node.events_dirty = true;
        if (node.tag == .text) {
            if (!old_style.text_color.eql(merged.text_color) or
                old_style.font_size != merged.font_size or
                old_style.font_bold != merged.font_bold)
            {
                node.text_dirty = true;
                if (old_style.font_size != merged.font_size or old_style.font_bold != merged.font_bold) {
                    self.taffy.markDirty(node.taffy_id);
                    self.layout_dirty = true;
                }
            }
        }
        if (node.tag == .input) {
            if (!old_style.text_color.eql(merged.text_color) or old_style.font_size != merged.font_size) {
                node.input_style_dirty = true;
            }
            if (old_style.font_size != merged.font_size) {
                self.taffy.markDirty(node.taffy_id);
                self.layout_dirty = true;
            }
        }
    }
};

fn mergeInlineStyle(base: ops.Style, inl: ops.Style) ops.Style {
    var out = base;
    const def = ops.Style{};
    if (inl.display != def.display) out.display = inl.display;
    if (inl.flex_direction != def.flex_direction) out.flex_direction = inl.flex_direction;
    if (inl.justify_content != def.justify_content) out.justify_content = inl.justify_content;
    if (inl.align_items != def.align_items) out.align_items = inl.align_items;
    if (inl.align_self != def.align_self) out.align_self = inl.align_self;
    if (inl.flex_wrap != def.flex_wrap) out.flex_wrap = inl.flex_wrap;
    if (inl.flex_grow != def.flex_grow) out.flex_grow = inl.flex_grow;
    if (inl.flex_shrink != def.flex_shrink) out.flex_shrink = inl.flex_shrink;
    if (!inl.width.eql(def.width)) out.width = inl.width;
    if (!inl.height.eql(def.height)) out.height = inl.height;
    if (!inl.min_width.eql(def.min_width)) out.min_width = inl.min_width;
    if (!inl.min_height.eql(def.min_height)) out.min_height = inl.min_height;
    if (!inl.max_width.eql(def.max_width)) out.max_width = inl.max_width;
    if (!inl.max_height.eql(def.max_height)) out.max_height = inl.max_height;
    if (!inl.padding.eql(def.padding)) out.padding = inl.padding;
    if (!inl.margin.eql(def.margin)) out.margin = inl.margin;
    if (inl.gap_w != def.gap_w) out.gap_w = inl.gap_w;
    if (inl.gap_h != def.gap_h) out.gap_h = inl.gap_h;
    if (inl.bg) |v| out.bg = v;
    if (inl.hover_bg) |v| out.hover_bg = v;
    if (inl.active_bg) |v| out.active_bg = v;
    if (inl.hover_style) |v| out.hover_style = v;
    if (inl.active_style) |v| out.active_style = v;
    if (inl.focus_style) |v| out.focus_style = v;
    if (inl.disabled_style) |v| out.disabled_style = v;
    if (inl.border_color) |v| out.border_color = v;
    if (inl.border_width != def.border_width) out.border_width = inl.border_width;
    if (inl.corner_radius != def.corner_radius) out.corner_radius = inl.corner_radius;
    if (inl.opacity != def.opacity) out.opacity = inl.opacity;
    if (inl.transition_ms != def.transition_ms) out.transition_ms = inl.transition_ms;
    if (!inl.text_color.eql(def.text_color)) out.text_color = inl.text_color;
    if (inl.font_size != def.font_size) out.font_size = inl.font_size;
    if (inl.font_bold != def.font_bold) out.font_bold = inl.font_bold;
    return out;
}

fn removeFromList(list: *std.ArrayList(ops.NodeId), target: ops.NodeId) void {
    var i: usize = 0;
    while (i < list.items.len) {
        if (list.items[i] == target) {
            _ = list.orderedRemove(i);
            return;
        }
        i += 1;
    }
}
