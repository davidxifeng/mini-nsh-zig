//! Shadow Tree, Taffy layout synchronization, and incremental `MountBatch` commit.
//!
//! Mirrors `nsh-core/src/core/mod.rs`:
//! - Sparse pages of stable `NodeId` slots.
//! - `apply(op)` mutates the Shadow Tree and marks fine-grained dirty flags.
//! - `setInteractionState(id, state)` updates `:hover` / `:active` natively without re-running layout.
//! - `commit(text_engine)` runs Taffy ONLY when `layout_dirty`, diffs frames/styles/text/events,
//!   lays out text on the Engine thread, and returns a self-contained `MountBatch`.

const std = @import("std");
const trace = @import("trace.zig");
const ops = @import("ops.zig");
const tailwind = @import("tailwind.zig");
const mount = @import("mount.zig");
const taffy_mod = @import("taffy.zig");
const animation = @import("animation.zig");
const text_fit = @import("text_fit.zig");
const Touch = @import("touch.zig").Event;
const popup = @import("popup.zig");
const resizable = @import("resizable.zig");
const scroll = @import("scroll.zig");
const zoom = @import("zoom.zig");
const slider = @import("slider.zig");
const list_mod = @import("list.zig");

const inline_box = @import("inline_box.zig");
const InlineBlock = struct {
    pass: inline_box.Pass,
    width: ?f32 = null,
    dirty: bool = true,
};

const ImageEntry = @import("assets.zig").ImageCache.Entry;

const ImageRead = struct {
    revision: u32 = 0,
    state: enum { idle, loading, loaded, failed, denied } = .idle,
    lease: ?*ImageEntry = null,

    fn clear(self: *ImageRead, alloc: std.mem.Allocator) void {
        if (self.lease) |entry| entry.release(alloc);
        self.* = .{ .revision = self.revision +% 1 };
    }
};

const Node = struct {
    id: ops.NodeId,
    tag: ops.Tag,
    slot_holder: bool = false,
    taffy_id: taffy_mod.TaffyNodeId,
    scroll_content_taffy_id: ?taffy_mod.TaffyNodeId = null,
    // Keep cell pools, height indexes and scroll state off the dense node array.
    list_state: ?*list_mod.ListState = null,
    list_extra: bool = false,
    list_slot: ?u32 = null,
    parent: ?ops.NodeId = null,
    children: std.ArrayList(ops.NodeId) = .empty,
    ranked_children: u32 = 0,

    style: ops.Style = .{},
    class_parsed: ?tailwind.ParsedClasses = null,
    sibling_flags: u8 = 0,
    spaced: bool = false,
    space_dirty: bool = false,
    // Low byte: calendar properties. Bit 8: projected focus (an
    // active listbox option while the trigger owns keyboard focus).
    data_flags: u16 = 0,
    inline_style: ?ops.Style = null,
    last_transform: ?*@import("transform.zig").Spec = null,
    // Dense nodes pay only for the slice. Rank the populated slots by
    // counting lower bits, including when a reactive style is cleared.
    state_mask: u16 = 0,
    state_overrides: []ops.StateStyle = &.{},
    focus_within: bool = false,
    focus_in: bool = false,
    focus_out: bool = false,
    focus_visible: bool = false,
    hit_area: ?*HitArea = null,
    last_percent_insets: ops.Edges = .{},
    last_text_color: ops.Color = .black,
    slider_state: ?*slider.State = null,
    slider_part: slider.Role = .none,
    choice: ops.Choice = .none,
    access: ops.Accessibility = .{},
    choice_seen: bool = false,
    links: ops.ChoiceLinks = .{},
    interaction: ops.InteractionState = .{},
    label: []u8 = &.{},
    label_dirty: bool = false,
    selectable: bool = false,
    input_observers: ops.InputObservers = .{},
    selection_listener: bool = false,
    macos_backdrop: ops.MacBackdrop = .{},
    description_dirty: bool = false,
    text_content: []u8 = &.{},
    untransformed: ?*@import("inline_text.zig").Source = null,
    text_runs: []ops.TextRun = &.{},
    image: ?*Image = null,
    intrinsic_size: mount.Size = .{ .w = 0, .h = 0 },
    input_config: ?*ops.input.Config = null,
    input_config_dirty: bool = false,
    input_has_value: bool = false,
    input_value: []u8 = &.{},
    input_placeholder: []u8 = &.{},
    input_max_length: u32 = 0,
    event_mask: ops.EventMask = .{},
    actions: ops.ActionMask = .{},
    press_delay: f32 = -1,
    scroll_flags: ops.ScrollFlags = .{},

    // Last committed state (for incremental diffing).
    scroll_y: f32 = 0,
    scroll_config: ?*scroll.Config = null,
    zoom_state: ?*zoom.Controller = null,
    requested_y: ?f32 = null,
    pending_y: ?f32 = null,
    pinned: bool = false,
    last_frame: ?mount.Rect = null,
    observed_direction: ?bool = null,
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
    filters_dirty: bool = false,
    clip_dirty: bool = false,
    shadows_dirty: bool = false,
    gradients_dirty: bool = false,
    text_dirty: bool = false,
    has_boxes: bool = false,
    attached_to: ops.NodeId = 0,
    text_listener: bool = false,
    gestures: ?*@import("gesture.zig").Config = null,
    gestures_dirty: bool = false,
    fit: ?*text_fit.Fit = null,
    animation_set: bool = false,
    animation_dirty: bool = false,
    video: bool = false,
    image_dirty: bool = false,
    image_position_dirty: bool = false,
    image_revision: u32 = 0,
    image_pending: bool = false,
    events_dirty: bool = false,
    input_value_dirty: bool = false,
    input_placeholder_dirty: bool = false,
    input_max_length_dirty: bool = false,
    input_style_dirty: bool = false,

    pub const Image = struct {
        src: []u8 = &.{},
        placeholder: []u8 = &.{},
        source: ImageRead = .{},
        preview: ImageRead = .{},
        settled: bool = false,
        fit: ops.ImageFit = .cover,
        blur: f32 = 0,
        fade: ?f32 = null,
    };

    const HitArea = struct {
        slop: [4]f32 = @splat(0),
        extent: mount.Rect = .{},
    };

    fn hitArea(self: *Node, alloc: std.mem.Allocator) !*HitArea {
        if (self.hit_area) |area| return area;
        const area = try alloc.create(HitArea);
        area.* = .{};
        self.hit_area = area;
        return area;
    }

    // Include a descendant's visible overflow in the parent's pick area.
    // This runs in the same bottom-up pass as the final frame diff.
    fn extendBounds(self: *const Node, bounds: *mount.Rect) void {
        const f = self.last_frame orelse return;
        if (self.tag.isOverlay() or self.style.position == .fixed or self.style.display == .none) return;
        var x = f.x;
        var y = f.y;
        var right = x + f.w;
        var bottom = y + f.h;
        if (self.hit_area) |area| {
            const e = area.extent;
            x += @min(-area.slop[3], e.x);
            y += @min(-area.slop[0], e.y);
            right = f.x + @max(f.w + area.slop[1], e.x + e.w);
            bottom = f.y + @max(f.h + area.slop[2], e.y + e.h);
        }
        if (right <= x or bottom <= y) return;
        const x1 = @max(right, bounds.x + bounds.w);
        const y1 = @max(bottom, bounds.y + bounds.h);
        bounds.x = @min(bounds.x, x);
        bounds.y = @min(bounds.y, y);
        bounds.w = x1 - bounds.x;
        bounds.h = y1 - bounds.y;
    }

    fn rank(self: *const Node) i64 {
        if (self.tag.isOverlay() or self.tag == .span) return 0;
        return @as(i64, self.style.z_index orelse 0) * 2 + @as(i64, @intFromBool(self.style.position == .sticky));
    }

    fn unlink(self: *Node, child: *const Node) void {
        removeFromList(&self.children, child.id);
        if (self.list_state) |ls| {
            if (ls.scrollbar == child.id) ls.scrollbar = null;
        }
        self.children_dirty = true;
        if (child.rank() != 0) self.ranked_children -= 1;
    }

    fn stateBit(slot: ops.StateSlot) u16 {
        return @as(u16, 1) << @intCast(@backingInt(slot));
    }

    fn stateStyle(self: *const Node, slot: ops.StateSlot) ?ops.StateStyle {
        const bit = stateBit(slot);
        if (self.state_mask & bit == 0) return null;
        return self.state_overrides[@popCount(self.state_mask & (bit - 1))];
    }

    fn setStateStyle(self: *Node, alloc: std.mem.Allocator, slot: ops.StateSlot, value: ?ops.StateStyle) !void {
        const bit = stateBit(slot);
        const index = @popCount(self.state_mask & (bit - 1));
        const old = self.state_overrides;
        if ((self.state_mask & bit != 0) == (value != null)) {
            if (value) |style| old[index] = style;
            return;
        }
        const next = try alloc.alloc(ops.StateStyle, if (value != null) old.len + 1 else old.len - 1);
        @memcpy(next[0..index], old[0..index]);
        if (value) |style| {
            next[index] = style;
            @memcpy(next[index + 1 ..], old[index..]);
        } else @memcpy(next[index..], old[index + 1 ..]);
        alloc.free(old);
        self.state_overrides = next;
        self.state_mask ^= bit;
    }

    const Shadow = @import("shadow.zig");
    fn setClasses(self: *Node, alloc: std.mem.Allocator, parsed: tailwind.ParsedClasses) void {
        const prior = if (self.class_parsed) |*c| c.style.gradients else &.{};
        if (!self.style.has_gradients and !std.mem.eql(u8, std.mem.sliceAsBytes(prior), std.mem.sliceAsBytes(parsed.style.gradients))) self.gradients_dirty = true;
        alloc.free(prior);
        const old = if (self.class_parsed) |*c| &c.shadows else &Shadow.Classes{};
        if (!self.style.has_shadows and (old.active() or parsed.shadows.active()) and
            !std.meta.eql(old.*, parsed.shadows)) self.shadows_dirty = true;
        const drop = if (self.class_parsed) |*c| c.drop_shadow else Shadow.Preset{};
        if (!self.style.has_filters and !std.meta.eql(drop, parsed.drop_shadow)) self.filters_dirty = true;
        self.class_parsed = parsed;
    }

    const Stop = @import("gradient.zig").Stop;
    pub fn backgroundStops(self: *const Node) []const Stop {
        if (!self.style.has_gradients) if (self.class_parsed) |*c| {
            if (c.style.gradients.len != 0) return c.style.gradients;
        };
        return self.style.gradients[0 .. self.style.gradients.len - self.style.mask_count];
    }

    pub fn maskStops(self: *const Node) []const Stop {
        return self.style.gradients[self.style.gradients.len - self.style.mask_count ..];
    }

    fn copyGradients(self: *const Node, alloc: std.mem.Allocator) ![]Stop {
        const bg = self.backgroundStops();
        const mask = self.maskStops();
        if (mask.len == 0) return alloc.dupe(Stop, bg);
        return std.mem.concat(alloc, Stop, &.{ bg, mask });
    }

    const Filter = @import("filter.zig").Filter;
    pub fn foregroundFilters(self: *const Node, buf: *[2]Filter) []const Filter {
        if (self.style.has_filters) return self.style.filters[0..self.style.filter_count];
        if (self.class_parsed) |*c| return @import("filter.zig").dropShadows(c.drop_shadow, self.last_text_color.rgba(), buf);
        return &.{};
    }

    pub fn textShadow(self: *const Node) ?Shadow.Layer {
        var layer = self.style.text_shadow orelse return null;
        if (layer.current != 0) std.mem.writeInt(u32, &layer.rgba, self.last_text_color.rgba(), .big);
        return layer;
    }

    pub fn shadowLayers(self: *const Node, buf: *Shadow.Classes.Buffer) []const Shadow.Layer {
        if (self.style.has_shadows or self.style.shadows.len != 0) return self.style.shadows;
        if (self.class_parsed) |*c| return c.shadows.layers(self.last_text_color.rgba(), buf);
        return &.{};
    }

    pub fn resolveVisual(self: *const Node, color: *ops.Color) ops.VisualStyle {
        return self.resolveInheritedVisual(color, null);
    }

    fn resolveInheritedVisual(self: *const Node, color: *ops.Color, inherited: ?ops.Color) ops.VisualStyle {
        var out = ops.VisualStyle{
            .backdrop = self.style.backdrop,
            .bg = self.style.bg,
            .border_color = self.style.border_color,
            .border_width = self.style.border_width,
            .has_border_width = self.style.has_border_width or self.style.border_width != 0,
            .sides = self.style.sides,
            .outline = self.style.outline,
            .corner_radius = self.style.corner_radius,
            .opacity = self.style.opacity,
            .has_opacity = self.style.has_opacity or self.style.opacity != 1,
            .pointer_events = self.style.pointer_events,
            .cursor = self.style.cursor,
            .visibility = self.style.visibility,
            .overflow = self.style.overflow,
            .selectable = self.selectable,
            .selection_listener = self.selection_listener,
            .user_select = self.style.user_select,
            .transition_ms = self.style.transition_ms,
            .transition = self.style.transition,
        };
        out.backdrop.macos = self.macos_backdrop;
        color.* = if (self.style.text_mask.color or !self.style.text_color.eql((ops.Style{}).text_color)) self.style.text_color else inherited orelse self.style.text_color;
        const states = Core.variantState(self);
        const bit = tailwind.Variant.bit;
        const parts = [_]ops.StateSlot{ .selected, .checked, .indeterminate, .expanded, .pressed, .hover, .focus_within, .focus, .focus_visible, .active, .disabled };
        const variants = [_]tailwind.Variant{ .selected, .checked, .indeterminate, .expanded, .pressed, .hover, .@"focus-within", .focus, .@"focus-visible", .active, .disabled };
        inline for (parts, variants) |slot, variant| {
            if ((slot == .disabled or !self.interaction.disabled) and states & bit(variant) != 0) {
                const index = @backingInt(slot);
                if (index < 4) {
                    if (self.class_parsed) |*cp| if (cp.states[index]) |style| {
                        style.applyTo(&out);
                        if (style.color) |c| color.* = c;
                    };
                    const bg = switch (slot) {
                        .hover => self.style.hover_bg,
                        .active => self.style.active_bg,
                        else => null,
                    };
                    if (bg) |v| out.bg = v;
                }
                const fallback = switch (slot) {
                    .hover => self.style.hover_style,
                    .active => self.style.active_style,
                    .focus => self.style.focus_style,
                    .disabled => self.style.disabled_style,
                    else => null,
                };
                if (self.stateStyle(slot) orelse fallback) |style| {
                    style.applyTo(&out);
                    if (style.color) |c| color.* = c;
                }
            }
        }
        if (out.sides.suppressed()) {
            out.border_width = 0;
            out.sides.width_mask = 0;
        }
        if (out.bg == null and self.style.current_bg.weight >= 0)
            out.bg = ops.Color.fromRgba(self.style.current_bg.resolve(color.rgba()));
        if (out.border_color == null and self.style.current_border.weight >= 0)
            out.border_color = ops.Color.fromRgba(self.style.current_border.resolve(color.rgba()));
        if (out.border_color == null and (out.border_width > 0 or out.sides.width_mask != 0)) out.border_color = color.*;
        if (out.outline.style == .none) out.outline.width = 0 else if (out.outline.mask & 9 == 8) out.outline.width = 3;
        if (out.outline.width > 0 and out.outline.mask & 4 == 0) out.outline.setColor(color.*);
        return out;
    }

    pub fn accessibility(self: *const Node) ops.Accessibility {
        var result = self.access.effective();
        if (self.choice == .combo or self.choice == .combo_open) {
            result.role = 30;
            result.details |= 2 | 8;
            if (self.choice == .combo_open) result.state |= 2 else result.state &= ~@as(u8, 2);
        }
        return result;
    }

    fn setLinks(self: *Node, links: ops.ChoiceLinks) void {
        if (std.meta.eql(self.links, links)) return;
        self.links = links;
        self.events_dirty = true;
    }

    fn deinit(self: *Node, alloc: std.mem.Allocator) void {
        alloc.free(self.state_overrides);
        if (self.hit_area) |area| alloc.destroy(area);
        if (self.zoom_state) |state| alloc.destroy(state);
        if (self.scroll_config) |config| {
            alloc.free(config.points);
            if (config.throttle) |t| alloc.destroy(t);
            alloc.destroy(config);
        }
        if (self.slider_state) |state| alloc.destroy(state);
        self.children.deinit(alloc);
        if (self.list_state) |ls| {
            ls.deinit(alloc);
            alloc.destroy(ls);
        }
        if (self.last_transform) |spec| alloc.destroy(spec);
        if (self.class_parsed) |*c| alloc.free(c.style.gradients);
        if (self.inline_style) |style| style.freeLayers(alloc);
        alloc.free(self.label);
        @import("inline_text.zig").Source.restore(alloc, self);
        alloc.free(self.text_runs);
        if (self.text_content.len > 0) alloc.free(self.text_content);
        if (self.image) |image| {
            image.source.clear(alloc);
            image.preview.clear(alloc);
            alloc.free(image.src);
            alloc.free(image.placeholder);
            alloc.destroy(image);
        }
        if (self.gestures) |g| alloc.destroy(g);
        if (self.fit) |state| alloc.destroy(state);
        if (self.input_config) |config| alloc.destroy(config);
        if (self.input_value.len > 0) alloc.free(self.input_value);
        if (self.input_placeholder.len > 0) alloc.free(self.input_placeholder);
    }
};

const MeasureCtx = struct {
    core: *Core,
    text_engine: mount.TextEngine,
    measure_count: usize = 0,
    cache_hits: usize = 0,
};

pub const BindListFn = *const fn (ctx: ?*anyopaque, binds: []const list_mod.CellBind) void;

// Match the macOS scroll curve in nsh. Keep the logical target until the
// last frame so an index or the end can move as new rows are measured.
const ScrollMotion = struct {
    target: ops.ScrollTarget,
    zoom_to: ?zoom.Target = null,
    x: ?f32 = null,
    start: u64,
    previous: u64,
    const duration = 300 * std.time.ns_per_ms;

    fn init(target: ops.ScrollTarget, now: u64) ScrollMotion {
        return .{ .target = target, .start = now, .previous = now };
    }

    fn sample(self: ScrollMotion, now: u64, from: f32, to: f32) f32 {
        const elapsed = now -| self.start;
        if (elapsed >= duration) return to;
        // Use the remaining fraction of the cubic curve. A second append
        // in the same tick must not move the last published position.
        const remaining = duration - (self.previous -| self.start);
        const t = @as(f64, @floatFromInt(duration - elapsed)) / @as(f64, @floatFromInt(remaining));
        return @floatCast(to + (@as(f64, from) - to) * t * t * t);
    }
};

// Public NodeIds stay monotonic so delayed platform events cannot target a
// replacement. Like nsh's chunked_slab, free empty pages and keep one spare.
// Use the low six ID bits as a local key and a bitmap to skip empty slots.
// Sorted pages preserve tree scan and reload order, even across long gaps.
const NodeSlots = struct {
    const Block = [64]Node;
    const Page = struct { key: u32, live: u64 = 0, block: *Block };
    pages: std.ArrayList(Page) = .empty,
    spare: ?*Block = null,
    count: usize = 0,

    fn deinit(self: *NodeSlots, alloc: std.mem.Allocator) void {
        for (self.pages.items) |page| alloc.destroy(page.block);
        if (self.spare) |block| alloc.destroy(block);
        self.pages.deinit(alloc);
    }

    // Dense trees hit the direct index. After removals bound the search
    // by the number of occupied pages, independent of historical IDs.
    fn locate(self: *const NodeSlots, key: u32) usize {
        const pages = self.pages.items;
        if (key < pages.len and pages[key].key == key) return key;
        if (pages.len == 0 or pages[pages.len - 1].key < key) return pages.len;
        var lo: usize = 0;
        var hi: usize = @min(key, pages.len);
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (pages[mid].key < key) lo = mid + 1 else hi = mid;
        }
        return lo;
    }

    fn get(self: *const NodeSlots, id: u32) ?*Node {
        const key = id >> 6;
        const i = self.locate(key);
        if (i >= self.pages.items.len) return null;
        const page = self.pages.items[i];
        const bit: u6 = @truncate(id);
        if (page.key != key or page.live & (@as(u64, 1) << bit) == 0) return null;
        return &page.block[bit];
    }

    // The caller initializes the node before any other fallible operation.
    fn insert(self: *NodeSlots, alloc: std.mem.Allocator, id: u32) !?*Node {
        const key = id >> 6;
        const i = self.locate(key);
        if (i == self.pages.items.len or self.pages.items[i].key != key) {
            try self.pages.ensureUnusedCapacity(alloc, 1);
            const block = self.spare orelse try alloc.create(Block);
            self.spare = null;
            self.pages.insertAssumeCapacity(i, .{ .key = key, .block = block });
        }
        const page = &self.pages.items[i];
        const bit: u6 = @truncate(id);
        const mask = @as(u64, 1) << bit;
        if (page.live & mask != 0) return null;
        page.live |= mask;
        self.count += 1;
        return &page.block[bit];
    }

    fn remove(self: *NodeSlots, alloc: std.mem.Allocator, id: u32) void {
        std.debug.assert(self.get(id) != null);
        const i = self.locate(id >> 6);
        const page = &self.pages.items[i];
        page.live &= ~(@as(u64, 1) << @as(u6, @truncate(id)));
        self.count -= 1;
        if (page.live == 0) {
            const block = self.pages.orderedRemove(i).block;
            if (self.spare == null) self.spare = block else alloc.destroy(block);
        }
    }

    const Iterator = struct {
        pages: []const Page,
        remaining: u64 = 0,

        pub fn next(it: *Iterator) ?*Node {
            if (it.pages.len == 0) return null;
            const page = it.pages[0];
            if (it.remaining == 0) it.remaining = page.live;
            const bit = @ctz(it.remaining);
            it.remaining &= it.remaining - 1;
            if (it.remaining == 0) it.pages = it.pages[1..];
            return &page.block[bit];
        }
    };

    pub fn iterator(self: *const NodeSlots) Iterator {
        return .{ .pages = self.pages.items };
    }
};

test "sparse node IDs release empty pages while preserving lookup and reload order" {
    const t = std.testing;
    const a = t.allocator;
    var slots: NodeSlots = .{};
    defer slots.deinit(a);
    const max = std.math.maxInt(u32);
    const ids = [_]u32{ 1, 63, 64, 65, max };
    for ([_]u32{ 64, max, 63, 65, 1 }) |id| {
        const node = (try slots.insert(a, id)).?;
        node.* = .{ .id = id, .tag = .view, .taffy_id = 0 };
    }
    try t.expectEqual(3, slots.pages.items.len);
    var it = slots.iterator();
    for (ids) |id| {
        try t.expectEqual(id, it.next().?.id);
        try t.expect((try slots.insert(a, id)) == null);
    }
    try t.expect(it.next() == null);
    slots.remove(a, 65);
    slots.remove(a, 64);
    try t.expectEqual(2, slots.pages.items.len);
    const spare = slots.spare.?;
    for (2..4096) |k| {
        const id: u32 = @intCast(64 * k + 1);
        const node = (try slots.insert(a, id)).?;
        node.* = .{ .id = id, .tag = .view, .taffy_id = 0 };
        try t.expect(slots.get(id) == &spare[1]);
        try t.expect(slots.get(id - 64) == null);
        slots.remove(a, id);
    }
    try t.expectEqual(3, slots.count);
    try t.expectEqual(max, slots.get(max).?.id);
    try t.expectEqual(2, slots.pages.items.len);
}

pub const Core = struct {
    // Reveal and scroll-to-end need final geometry. Queue later scrolls
    // with them to preserve command order within a single turn.
    const DeferredScroll = union(enum) {
        reveal: scroll.Reveal,
        to: struct { id: ops.NodeId, x: ?f32, y: ?f32, animated: bool },
    };
    // Keep fallback and resolved help only on controls that use descriptions.
    const Description = struct {
        target: ops.NodeId = 0,
        dirty: bool = false,
        own: []u8 = &.{},
        hint: []u8 = &.{},
        resolved: []u8 = &.{},
        description_len: usize = 0,

        fn deinit(self: Description, alloc: std.mem.Allocator) void {
            alloc.free(self.own);
            alloc.free(self.hint);
            alloc.free(self.resolved);
        }
    };
    descriptions: std.array_hash_map.Auto(ops.NodeId, Description) = .empty,
    descriptions_dirty: bool = false,
    scheme: @import("theme.zig").Scheme = .system,
    theme: @import("theme.zig").Theme = .{},
    theme_revision: u64 = 0,
    theme_dirty: bool = false,
    themed: std.AutoHashMapUnmanaged(ops.NodeId, []u8) = .empty,
    window: mount.Window = .{},
    // Secondary roots share node ids, Taffy and the mount queue. They have
    // no parent, so neither a resize nor an insertion changes main flex flow.
    surfaces: std.array_hash_map.Auto(ops.NodeId, struct { size: mount.Size, visible: bool = true }) = .empty,
    window_dirty: bool = false,
    perf: @import("perf.zig").Monitor = .{},
    keys: @import("keymap.zig").Table = .{},
    animations: std.ArrayList(animation.Packet) = .empty,
    animation_reply: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, animation.Reply) void } = null,
    has_module_ops: bool = false,
    main_tasks: std.ArrayList(mount.MainTask) = .empty,
    commands: std.ArrayList(@import("desktop.zig").Request) = .empty,
    storage_wake: ?@import("storage_change.zig").Sink = null,
    storage_change: ?@import("storage_change.zig").Sink = null,
    host_delivery: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, @import("host.zig").Delivery) void } = null,
    preferences: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ?bool, ?[]const u8) void } = null,
    desktop_reply: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, @import("desktop.zig").Reply) void } = null,
    key_command: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, u32, u8) void } = null,
    fixed_viewport: bool = false,
    displays: []const u8 = &.{},
    display_signal: ?@import("reactive.zig").Signal(u64) = null,
    titlebar_inset: f32 = 0,
    motion_signal: ?@import("reactive.zig").Signal(bool) = null,
    reader_signal: ?@import("reactive.zig").Signal(bool) = null,
    screen_reader: bool = false,
    choices_dirty: bool = false,
    members: std.ArrayList(ops.NodeId) = .empty,
    size_signal: ?@import("reactive.zig").Signal(u64) = null,
    class_signals: [2]?@import("reactive.zig").Signal(bool) = .{ null, null },
    pixel_signal: ?@import("reactive.zig").Signal(f32) = null,
    assets: ?*@import("assets.zig").Store = null,
    render_canvas: ?*const fn ([*]const u8, usize, u32, u32, f32, *usize) callconv(.c) ?[*]u8 = null,
    pixel_ratio: f32 = 1,
    device: @import("device.zig").State = .{},
    text_metrics: ?mount.TextEngine = null,

    images: @import("assets.zig").ImageCache = .{},
    inline_blocks: std.array_hash_map.Auto(ops.NodeId, InlineBlock) = .empty,
    fixed_views: std.array_hash_map.Auto(ops.NodeId, ops.NodeId) = .empty,
    fixed_changed: bool = false,
    pins_detached: bool = false,
    sticky_ranges: std.array_hash_map.Auto(ops.NodeId, list_mod.Sticky) = .empty,
    popups: std.array_hash_map.Auto(ops.NodeId, popup.State) = .empty,
    popups_scrolled: bool = false,
    clears_keyboard: std.AutoHashMapUnmanaged(ops.NodeId, void) = .empty,
    keyboard_moved: bool = false,
    safe_roots: std.AutoHashMapUnmanaged(ops.NodeId, ops.Edges) = .empty,
    env_bindings: std.array_hash_map.Auto(ops.NodeId, Environment) = .empty,
    env_dirty: bool = false,
    status_bars: @import("status_bar.zig").Layers = .{},
    title_bars: std.array_hash_map.Auto(ops.NodeId, TitleBar) = .empty,
    snap_margin: f32 = 8,
    splitter_updates: std.ArrayList(resizable.Handle) = .empty,
    splitter_action: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, resizable.Event) void } = null,
    slider_updates: std.ArrayList(slider.Update) = .empty,
    slider_action: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ops.NodeId, slider.Spec, slider.Result) void } = null,
    file_transfer: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ops.NodeId, u8, *anyopaque) void } = null,
    input_action: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ops.NodeId, ops.InputAction, []const u8) void } = null,
    native_wake: ?struct { ptr: *anyopaque, send: *const fn (*anyopaque, u64) void } = null,
    after_batch: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque) void } = null,
    native_poll: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, u64) void } = null,
    tasks: @import("tasks.zig").Scheduler = .{},
    timing: ?*trace.Phases = null,
    image_read: ?struct { ptr: *anyopaque, queue: *const fn (*anyopaque, u32, bool) anyerror!void } = null,
    image_load: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ops.ImageLoad) void } = null,
    component_event: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ops.NodeId, [:0]const u8) void } = null,
    shader_result: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ops.NodeId, u32, bool) void } = null,
    gesture_action: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, *const @import("gesture.zig").Sample) void } = null,
    key_action: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, ops.NodeId, *const ops.KeyTransition) void } = null,
    touch_action: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque, Touch, []const Touch) void } = null,
    text_event: ?struct { ptr: *anyopaque, queue: *const fn (*anyopaque, u32, mount.TextEngine, mount.TextHandle, bool, f32, f32) anyerror!void } = null,
    layout_event: ?struct { ptr: *anyopaque, queue: *const fn (*anyopaque, u32, mount.Rect) anyerror!void } = null,
    scroll_event: ?struct { ptr: *anyopaque, queue: *const fn (*anyopaque, u32, ops.ScrollDelivery) anyerror!void, send: *const fn (*anyopaque, ops.ScrollSignal) void } = null,
    list_edge: ?struct { ptr: *anyopaque, queue: *const fn (*anyopaque, u32, u8) anyerror!void } = null,
    after_layout: ?struct { ptr: *anyopaque, run: *const fn (*anyopaque) void } = null,
    alloc: std.mem.Allocator,
    slots: NodeSlots = .{},
    // Allocated only by the synchronous test runner. No per-node or native
    // mount storage for selectors in interactive apps.
    test_http_port: u16 = 0,
    test_audio: bool = false,
    test_process: []const []const u8 = &.{},
    test_ids: ?std.AutoHashMapUnmanaged(ops.NodeId, []u8) = null,
    taffy: taffy_mod.TaffyTree,
    viewport: mount.Size = .{ .w = 720, .h = 560 },
    pending_ops: std.ArrayList(ops.Op) = .empty,
    has_owned_ops: bool = false,
    markdown_bytes: usize = 0,
    shader_starts: bool = false,
    pending_strings: std.ArrayList([]u8) = .empty,
    parent_lists: std.ArrayList(ops.NodeId) = .empty,
    pending_list_binds: std.ArrayList(list_mod.CellBind) = .empty,
    font_scale: f32 = 1,
    scaled_runs: std.ArrayList(ops.TextRun) = .empty,
    text_measure_cache: std.AutoHashMapUnmanaged(u128, mount.Size) = .empty,
    layout_dirty: bool = true,
    paced_lists: bool = false,
    // nsh-testing's Screen applies ScrollTo and ScrollToEnd on receipt.
    // Offscreen presentation checks keep interpolation enabled by default.
    instant_scroll: bool = false,
    frame_budget: u32 = 0,
    deferred_rows: usize = 0,
    deferred_scrolls: std.ArrayList(DeferredScroll) = .empty,
    scroll_motions: std.array_hash_map.Auto(ops.NodeId, ScrollMotion) = .empty,
    scroll_time: ?u64 = null,
    list_cells_dirty: bool = false,
    // Candidate for a pure window shift. Any other edits invalidate it.
    shifted_list: ?ops.NodeId = null,
    interaction_dirty: bool = false,
    focus_id: ?ops.NodeId = null,
    modality: ops.Modality = .unknown,
    modality_signal: ?@import("reactive.zig").Signal(ops.Modality) = null,
    test_focus_request: ?ops.FocusRequest = null,
    focus_path: std.ArrayList(ops.NodeId) = .empty,
    focus_scratch: std.ArrayList(ops.NodeId) = .empty,
    focus_moved: bool = false,
    blur_held: bool = false,
    focus_event: ?struct { ptr: *anyopaque, queue: *const fn (*anyopaque, ops.FocusRequest) anyerror!void } = null,

    pub fn init(alloc: std.mem.Allocator, initial_viewport: mount.Size) !Core {
        var core = Core{
            .alloc = alloc,
            .taffy = taffy_mod.TaffyTree.init(),
            .viewport = initial_viewport,
        };
        errdefer core.taffy.deinit();
        const root = (try core.slots.insert(alloc, ops.ROOT_ID)).?;
        const root_style = ops.Style{
            .width = .{ .px = initial_viewport.w },
            .height = .{ .px = initial_viewport.h },
            .flex_direction = .column,
        };
        const taffy_id = core.taffy.newLeaf(root_style, ops.ROOT_ID, false);
        root.* = .{
            .id = ops.ROOT_ID,
            .tag = .view,
            .taffy_id = taffy_id,
            .style = root_style,
        };
        return core;
    }

    pub fn accessibilityFlags(self: *const Core) u8 {
        return @as(u8, @intFromBool(self.theme.reduce_motion)) | (@as(u8, @intFromBool(self.screen_reader)) << 1);
    }

    pub fn setDisplays(self: *Core, json: []const u8) !void {
        if (std.mem.eql(u8, self.displays, json)) return;
        const copy = try self.alloc.dupe(u8, json);
        self.alloc.free(self.displays);
        self.displays = copy;
        if (self.display_signal) |sig| sig.set(sig.getUntracked() +% 1);
    }

    pub fn setAccessibility(self: *Core, flags: u8) void {
        const reduced = flags & 1 != 0;
        if (self.theme.reduce_motion != reduced) {
            self.theme.reduce_motion = reduced;
            self.invalidateTheme();
            // Inline animation and transition declarations can be present
            // on a surface without any theme-dependent utility classes.
            self.theme_dirty = true;
            if (self.motion_signal) |sig| sig.set(reduced);
        }
        self.screen_reader = flags & 2 != 0;
        if (self.reader_signal) |sig| sig.set(self.screen_reader);
    }

    /// Registration is infrequent. Visit the live tree only on completion
    /// and invalidate layout only for text that may have used a fallback.
    pub fn fontsChanged(self: *Core, family: u32) void {
        self.text_measure_cache.clearRetainingCapacity();
        var text_nodes = self.slots.iterator();
        while (text_nodes.next()) |node| {
            if (node.tag != .text and node.tag != .input) continue;
            if (node.style.paragraph.family != family) {
                for (node.text_runs) |run| {
                    if (run.family == family) break;
                } else continue;
            }
            if (node.tag == .text) node.text_dirty = true else node.input_style_dirty = true;
            self.taffy.markDirty(node.taffy_id);
            self.markLayoutDirtyForNode(node.id);
        }
    }

    pub fn invalidateTheme(self: *Core) void {
        self.theme_revision +%= 1;
        self.theme_dirty = self.themed.count() != 0;
    }

    fn bindTheme(self: *Core, id: ops.NodeId, source: ?[]const u8) !void {
        if (source) |s| {
            const copy = try self.alloc.dupe(u8, s);
            errdefer self.alloc.free(copy);
            if (try self.themed.fetchPut(self.alloc, id, copy)) |old| self.alloc.free(old.value);
        } else if (self.themed.fetchRemove(id)) |old| self.alloc.free(old.value);
    }

    // The owner of a popup is its logical parent even on a separate
    // surface. Rebuild this short path after moves, before resolving classes.
    fn syncFocus(self: *Core) !void {
        if (!self.focus_moved or self.blur_held) return;
        self.focus_moved = false;
        self.focus_scratch.clearRetainingCapacity();
        var cursor = self.focus_id;
        while (cursor) |id| {
            const node = self.getNode(id) orelse break;
            try self.focus_scratch.append(self.alloc, id);
            cursor = node.parent;
            if (cursor == null and id != ops.ROOT_ID and !self.surfaces.contains(id)) {
                if (self.focus_id) |key| if (self.getNodeMut(key)) |leaf| {
                    leaf.interaction.focused = false;
                    leaf.visual_dirty = true;
                };
                self.focus_id = null;
                self.focus_scratch.clearRetainingCapacity();
            }
        }
        const old = self.focus_path.items;
        const next = self.focus_scratch.items;
        if (std.mem.eql(ops.NodeId, old, next)) return;
        // Leave from the leaf up, then enter from the new leaf up. A
        // retained branch can move between parents without leaving itself.
        var shared: usize = 0;
        while (shared < @min(old.len, next.len) and old[old.len - shared - 1] == next[next.len - shared - 1]) shared += 1;
        for (old[0 .. old.len - shared]) |id| {
            const node = self.getNodeMut(id) orelse continue;
            if (std.mem.indexOfScalar(ops.NodeId, next[0 .. next.len - shared], id) != null) continue;
            node.focus_within = false;
            node.visual_dirty = true;
            if (node.focus_out) if (self.focus_event) |hook| try hook.queue(hook.ptr, .{ .id = id, .focused = false });
        }
        for (next[0 .. next.len - shared]) |id| {
            const node = self.getNodeMut(id).?;
            if (node.focus_within) continue;
            node.focus_within = true;
            node.visual_dirty = true;
            if (node.focus_in) if (self.focus_event) |hook| try hook.queue(hook.ptr, .{ .id = id, .focused = true });
        }
        std.mem.swap(std.ArrayList(ops.NodeId), &self.focus_path, &self.focus_scratch);
    }

    fn variantState(node: *const Node) u64 {
        const bit = tailwind.Variant.bit;
        var flags: u64 = node.sibling_flags | (@as(u64, node.data_flags & 255) * bit(.@"data-range-start"));
        if (node.interaction.disabled or node.access.state & 4 != 0 or node.data_flags & 1024 != 0) flags |= bit(.disabled);
        if (node.interaction.hovered) flags |= bit(.hover);
        if (node.interaction.active) flags |= bit(.active);
        if (node.data_flags & 512 != 0) flags |= bit(.@"data-filled");
        if (node.interaction.focused or node.data_flags & 256 != 0) flags |= bit(.focus);
        if (node.interaction.focused and node.focus_visible) flags |= bit(.@"focus-visible");
        if (node.focus_within) flags |= bit(.@"focus-within");
        if (node.access.state & 1 != 0 or node.choice == .selected_tab or node.choice == .option_selected or node.choice == .checked_radio) flags |= bit(.selected);
        if (node.access.state & 16 != 0 or node.choice == .checked_radio or node.choice == .checked_checkbox) flags |= bit(.checked);
        if (node.access.state & 32 != 0) flags |= bit(.indeterminate);
        if (node.accessibility().state & 2 != 0) flags |= bit(.expanded);
        if (node.access.state & 8 != 0) flags |= bit(.invalid);
        if (node.access.details & 4 != 0 or node.choice == .listbox_busy) flags |= bit(.busy);
        if (node.access.details & 16 != 0) flags |= bit(.pressed);
        return flags;
    }

    fn variantFlags(self: *Core, node: *const Node) u64 {
        const flags = variantState(node);
        if (node.slider_part != .start and node.slider_part != .end) return flags;
        const owner = self.sliderOwner(node.id) orelse return flags;
        const drag = self.getNode(owner).?.slider_state.?.drag;
        return if (drag.active and drag.low == (node.slider_part == .start))
            flags | tailwind.Variant.bit(.@"data-dragging")
        else
            flags;
    }

    // Like nsh-core's EnvEdges, preserve offsets in the declarations,
    // store only resolved numbers in Taffy, and revisit only env() users.
    const Environment = struct {
        area: ops.Edges,
        keyboard: f32,

        fn value(self: Environment, key: @import("css_space.zig").Var) f32 {
            return switch (key) {
                .none => 0,
                .keyboard => self.keyboard,
                inline else => |name| @field(self.area, @tagName(name)),
            };
        }

        fn differs(self: Environment, previous: Environment, vars: @import("css_space.zig").Variables) bool {
            if (std.meta.eql(previous, self)) return false;
            inline for (0..8) |index| {
                const key = vars.get(index);
                if (self.value(key) != previous.value(key)) return true;
            }
            return false;
        }

        fn apply(self: Environment, style: *ops.Style) void {
            inline for (ops.Style.edges, 0..) |edge, i| {
                @field(style.padding, edge) += self.value(style.environment.get(i));
                @field(style.margin, edge) += self.value(style.environment.get(i + 4));
            }
        }
    };

    fn environmentFor(self: *const Core, node: *const Node) Environment {
        var env = Environment{ .area = self.device.current.safe_area, .keyboard = @max(0, self.device.current.keyboard.height) };
        var area = self.safe_roots.count() != 0;
        var keyboard = env.keyboard > 0 and self.clears_keyboard.count() != 0;
        var parent: ?ops.NodeId = node.id;
        while (area or keyboard) {
            const id = parent orelse break;
            if (area) {
                if (self.safe_roots.get(id)) |value| {
                    env.area = value;
                    area = false;
                }
            }
            if (keyboard and self.clears_keyboard.contains(id)) {
                env.keyboard = 0;
                keyboard = false;
            }
            parent = (self.getNode(id) orelse break).parent;
        }
        return env;
    }

    fn refreshEnvironment(self: *Core, items: *std.ArrayList(mount.MountItem)) !void {
        if (!self.env_dirty) return;
        self.env_dirty = false;
        for (self.env_bindings.keys(), self.env_bindings.values()) |id, prev| {
            const node = self.getNodeMut(id) orelse continue;
            const next = self.environmentFor(node);
            if (!next.differs(prev, node.style.environment)) continue;
            if (next.keyboard != prev.keyboard) {
                inline for (0..8) |index| {
                    if (node.style.environment.get(index) == .keyboard) self.keyboard_moved = true;
                }
            }
            try self.applyOneStyle(node, items);
        }
    }

    // Reuse the sparse source table for classes depending on the tree.
    // Ordinary nodes never enter it. Resolve only after all moves and state
    // changes are applied and before measuring the new layout.
    fn refreshVariants(self: *Core, items: *std.ArrayList(mount.MountItem)) !void {
        try self.syncFocus();
        if (self.themed.count() == 0) return;
        var it = self.themed.iterator();
        while (it.next()) |binding| {
            const node = self.getNodeMut(binding.key_ptr.*) orelse continue;
            const parsed = &node.class_parsed.?;
            const mask = parsed.variant_mask;
            if (mask == 0 and !parsed.responsive) continue;
            const width = if (parsed.responsive) self.viewportOf(node).w else 0;
            var value = if (mask == 0) @as(u64, 0) else self.variantFlags(node);
            if (mask >> 32 != 0) {
                var ancestor = node.parent;
                while (ancestor) |id| {
                    const parent = self.getNode(id) orelse break;
                    if (parent.class_parsed != null and parent.class_parsed.?.group) {
                        value |= self.variantFlags(parent) << 32;
                        break;
                    }
                    ancestor = parent.parent;
                }
            }
            if (value & mask == parsed.variant_value and width >= parsed.min_width and width < parsed.max_width) continue;
            const old_space = parsed.space;
            node.setClasses(self.alloc, try tailwind.parseForNode(self.alloc, binding.value_ptr.*, &self.theme, value, width));
            try self.applyEffectiveStyle(node.id, items);
            if (!std.meta.eql(old_space, node.class_parsed.?.space)) {
                try self.spaceChildren(node, node.class_parsed.?.space.set != 0, true, items);
            }
        }
    }

    fn refreshTheme(self: *Core, items: *std.ArrayList(mount.MountItem)) !void {
        if (!self.theme_dirty) return;
        var it = self.themed.iterator();
        while (it.next()) |binding| {
            const id = binding.key_ptr.*;
            const node = self.getNodeMut(id) orelse continue;
            const old_space = node.class_parsed.?.space;
            node.setClasses(self.alloc, try tailwind.parseForNode(self.alloc, binding.value_ptr.*, &self.theme, 0, self.viewportOf(node).w));
            if (!std.meta.eql(old_space, node.class_parsed.?.space)) {
                node.children_dirty = true;
                node.space_dirty = true;
            }
            try self.applyEffectiveStyle(id, items);
        }
        self.theme_dirty = false;
    }

    pub fn setTestId(self: *Core, id: ops.NodeId, value: []const u8) !void {
        if (self.test_ids) |*ids| {
            if (value.len == 0) {
                if (ids.fetchRemove(id)) |old| self.alloc.free(old.value);
                return;
            }
            const next = try self.alloc.dupe(u8, value);
            errdefer self.alloc.free(next);
            if (try ids.fetchPut(self.alloc, id, next)) |old| self.alloc.free(old.value);
        }
    }

    pub fn deinit(self: *Core) void {
        for (self.descriptions.values()) |desc| desc.deinit(self.alloc);
        self.descriptions.deinit(self.alloc);
        self.alloc.free(self.displays);
        self.scroll_motions.deinit(self.alloc);
        self.deferred_scrolls.deinit(self.alloc);
        for (self.inline_blocks.values()) |block| self.alloc.free(block.pass.items());
        self.inline_blocks.deinit(self.alloc);
        self.fixed_views.deinit(self.alloc);
        self.sticky_ranges.deinit(self.alloc);
        self.clears_keyboard.deinit(self.alloc);
        self.safe_roots.deinit(self.alloc);
        self.env_bindings.deinit(self.alloc);
        self.status_bars.nodes.deinit(self.alloc);
        self.title_bars.deinit(self.alloc);
        self.popups.deinit(self.alloc);
        self.splitter_updates.deinit(self.alloc);
        self.slider_updates.deinit(self.alloc);
        self.members.deinit(self.alloc);
        self.theme.deinit();
        var names = self.themed.valueIterator();
        while (names.next()) |name| self.alloc.free(name.*);
        self.themed.deinit(self.alloc);
        for (self.animations.items) |packet| packet.deinit();
        self.animations.deinit(self.alloc);
        for (self.commands.items) |req| req.deinit(self.alloc);
        self.commands.deinit(self.alloc);
        for (self.main_tasks.items) |task| task.cancel();
        self.main_tasks.deinit(self.alloc);
        self.keys.entries.deinit(self.alloc);
        self.surfaces.deinit(self.alloc);
        self.window.deinit(self.alloc);
        self.tasks.deinit(self.alloc);
        self.images.deinit(self.alloc);
        if (self.assets) |store| store.release();
        if (self.test_ids) |*ids| {
            var it = ids.valueIterator();
            while (it.next()) |value| self.alloc.free(value.*);
            ids.deinit(self.alloc);
        }
        self.clearPendingOps();
        self.pending_ops.deinit(self.alloc);
        self.pending_strings.deinit(self.alloc);
        self.parent_lists.deinit(self.alloc);
        self.pending_list_binds.deinit(self.alloc);
        self.scaled_runs.deinit(self.alloc);
        self.text_measure_cache.deinit(self.alloc);
        var live_nodes = self.slots.iterator();
        while (live_nodes.next()) |node| node.deinit(self.alloc);
        self.focus_path.deinit(self.alloc);
        self.focus_scratch.deinit(self.alloc);
        self.slots.deinit(self.alloc);
        self.taffy.deinit();
    }

    fn clearPendingOps(self: *Core) void {
        for (self.pending_strings.items) |s| {
            self.alloc.free(s);
        }
        self.pending_strings.clearRetainingCapacity();
        if (self.has_owned_ops) {
            for (self.pending_ops.items) |op| switch (op) {
                .create_template => |t| t.template.release(),
                .set_style => |st| st.style.freeLayers(self.alloc),
                .key_capture => |cmd| self.alloc.free(cmd.strokes),
                .list_sticky => |cmd| self.alloc.free(cmd.indices),
                .scroll_config => |sc| self.alloc.free(sc.offsets),
                .set_text => |st| self.alloc.free(st.runs),
                else => {},
            };
            self.has_owned_ops = false;
        }
        self.pending_ops.clearRetainingCapacity();
    }

    pub fn pushOp(self: *Core, op: ops.Op) !void {
        switch (op) {
            .key_capture => |cmd| {
                var copy = cmd;
                copy.strokes = try self.alloc.dupe(u16, cmd.strokes);
                errdefer self.alloc.free(copy.strokes);
                std.mem.sort(u16, @constCast(copy.strokes), {}, std.sort.asc(u16));
                try self.pending_ops.append(self.alloc, .{ .key_capture = copy });
                self.has_owned_ops = true;
            },
            .list_sticky => |cmd| {
                const indices = try self.alloc.dupe(u32, cmd.indices);
                errdefer self.alloc.free(indices);
                try self.pending_ops.append(self.alloc, .{ .list_sticky = .{ .id = cmd.id, .indices = indices } });
                self.has_owned_ops = true;
            },
            .scroll_config => |sc| {
                var cmd = sc;
                if (sc.offsets.len != 0) {
                    cmd.offsets = try self.alloc.dupe(f32, sc.offsets);
                    self.has_owned_ops = true;
                }
                errdefer self.alloc.free(cmd.offsets);
                try self.pending_ops.append(self.alloc, .{ .scroll_config = cmd });
            },
            .create_template => |t| {
                try self.pending_ops.append(self.alloc, op);
                t.template.refs += 1;
                self.has_owned_ops = true;
            },
            .editor => |update| {
                const copy = try self.alloc.dupe(u8, update.data);
                self.pending_strings.append(self.alloc, copy) catch |err| {
                    self.alloc.free(copy);
                    return err;
                };
                try self.pending_ops.append(self.alloc, .{ .editor = .{ .id = update.id, .value = update.value, .data = copy } });
            },
            .component => |update| {
                const copy = try self.alloc.dupe(u8, update.data);
                self.pending_strings.append(self.alloc, copy) catch |err| {
                    self.alloc.free(copy);
                    return err;
                };
                try self.pending_ops.append(self.alloc, .{ .component = .{ .id = update.id, .kind = update.kind, .ready_token = update.ready_token, .data = copy } });
            },
            .set_label => |st| {
                const copy = try self.alloc.dupe(u8, st.text);
                self.pending_strings.append(self.alloc, copy) catch |err| {
                    self.alloc.free(copy);
                    return err;
                };
                try self.pending_ops.append(self.alloc, .{ .set_label = .{ .id = st.id, .text = copy, .kind = st.kind } });
            },
            .set_style => |st| {
                var copy = st;
                if (st.style.filters.len != 0 or st.style.shadows.len != 0 or st.style.gradients.len != 0 or st.style.keyframes != null or st.style.logical != null or st.style.clip_path != null or st.style.transform != null or st.style.grid != null) {
                    try copy.style.copyLayers(self.alloc);
                    self.has_owned_ops = true;
                }
                errdefer copy.style.freeLayers(self.alloc);
                try self.pending_ops.append(self.alloc, .{ .set_style = copy });
            },
            .set_text => |st| {
                const duped = try self.alloc.dupe(u8, st.text);
                self.pending_strings.append(self.alloc, duped) catch |err| {
                    self.alloc.free(duped);
                    return err;
                };
                const runs = try self.alloc.dupe(ops.TextRun, st.runs);
                errdefer self.alloc.free(runs);
                try self.pending_ops.append(self.alloc, .{ .set_text = .{ .id = st.id, .text = duped, .runs = runs } });
                if (runs.len > 0) self.has_owned_ops = true;
            },
            .set_image => |si| {
                const duped: ?[]const u8 = if (si.src) |s| blk: {
                    const d = try self.alloc.dupe(u8, s);
                    try self.pending_strings.append(self.alloc, d);
                    break :blk d;
                } else null;
                var image = si;
                image.src = duped;
                try self.pending_ops.append(self.alloc, .{ .set_image = image });
            },
            .set_class => |sc| {
                const duped = try self.alloc.dupe(u8, sc.class_name);
                self.pending_strings.append(self.alloc, duped) catch |err| {
                    self.alloc.free(duped);
                    return err;
                };
                try self.pending_ops.append(self.alloc, .{ .set_class = .{ .id = sc.id, .class_name = duped } });
            },
            .set_input_value => |sv| {
                const duped = try self.alloc.dupe(u8, sv.value);
                self.pending_strings.append(self.alloc, duped) catch |err| {
                    self.alloc.free(duped);
                    return err;
                };
                try self.pending_ops.append(self.alloc, .{ .set_input_value = .{ .id = sv.id, .value = duped } });
            },
            .set_input_placeholder => |sp| {
                const duped = try self.alloc.dupe(u8, sp.text);
                self.pending_strings.append(self.alloc, duped) catch |err| {
                    self.alloc.free(duped);
                    return err;
                };
                try self.pending_ops.append(self.alloc, .{ .set_input_placeholder = .{ .id = sp.id, .text = duped } });
            },
            else => try self.pending_ops.append(self.alloc, op),
        }
    }

    pub fn setViewport(self: *Core, size: mount.Size) void {
        if (self.viewport.w == size.w and self.viewport.h == size.h) return;
        self.viewport = size;
        if (self.class_signals[0]) |sig| sig.set(size.w < 600);
        if (self.class_signals[1]) |sig| sig.set(size.h < 600);
        if (self.size_signal) |sig| sig.set(sig.getUntracked() +% 1);
        if (self.getNodeMut(ops.ROOT_ID)) |root| {
            root.style.width = .{ .px = size.w };
            root.style.height = .{ .px = size.h };
            self.taffy.setStyle(root.taffy_id, root.style);
            self.taffy.markDirty(root.taffy_id);
        }
        self.layout_dirty = true;
    }

    pub fn setSurfaceSize(self: *Core, id: ops.NodeId, size: mount.Size) !void {
        if (id <= ops.ROOT_ID or !std.math.isFinite(size.w) or !std.math.isFinite(size.h) or
            size.w <= 0 or size.h <= 0 or size.w > 65535 or size.h > 65535) return error.InvalidWindowSize;
        const entry = try self.surfaces.getOrPut(self.alloc, id);
        errdefer if (!entry.found_existing) {
            _ = self.surfaces.swapRemove(id);
        };
        if (entry.found_existing and std.meta.eql(entry.value_ptr.size, size)) return;
        try self.pushOp(.{ .set_style = .{ .id = id, .style = .{
            .width = .{ .px = size.w },
            .height = .{ .px = size.h },
            .flex_direction = .column,
        } } });
        if (entry.found_existing) entry.value_ptr.size = size else entry.value_ptr.* = .{ .size = size };
        self.layout_dirty = true;
    }

    pub fn visibleRoot(self: *const Core, id: ops.NodeId) bool {
        if (id == ops.ROOT_ID) return true;
        return if (self.surfaces.get(id)) |s| s.visible else false;
    }

    pub fn windowRoot(self: *const Core, node: *const Node) ops.NodeId {
        if (self.surfaces.count() == 0) return ops.ROOT_ID;
        var current = node;
        while (current.parent) |parent| current = self.getNode(parent) orelse break;
        return current.id;
    }

    fn viewportOf(self: *const Core, node: *const Node) mount.Size {
        if (self.surfaces.count() == 0) return self.viewport;
        return if (self.surfaces.get(self.windowRoot(node))) |s| s.size else self.viewport;
    }

    pub fn clearRootChildren(self: *Core) !void {
        const root = self.getNodeMut(ops.ROOT_ID) orelse return;
        for (self.surfaces.keys()) |id| try self.pushOp(.{ .delete = .{ .id = id } });
        const children_copy = try self.alloc.dupe(ops.NodeId, root.children.items);
        defer self.alloc.free(children_copy);
        for (children_copy) |cid| {
            try self.pushOp(.{ .delete = .{ .id = cid } });
        }
        self.alloc.free(root.state_overrides);
        root.state_overrides = &.{};
        root.state_mask = 0;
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
                if (node.choice.isBarItem()) self.choices_dirty = true;
                node.focus_visible = f and (self.modality != .pointer or
                    (node.tag == .input and !node.event_mask.input.read_only) or node.tag == .editor);
                if (f) {
                    self.focus_id = id;
                    self.focus_moved = true;
                    self.blur_held = false;
                } else if (self.focus_id == id) {
                    self.focus_id = null;
                    self.focus_moved = true;
                    // AppKit reports resign and become in separate messages.
                    // Keep the common ancestors focused through that transfer.
                    self.blur_held = self.focus_path.items.len != 0;
                }
                changed = true;
            }
        }
        if (changed) {
            self.interaction_dirty = true;
            node.visual_dirty = true;
        }
    }

    pub fn setModality(self: *Core, value: ops.Modality) void {
        if (self.modality == value) return;
        self.modality = value;
        // Keyboard input reveals the current focus. Pointer input only
        // affects the next move, leaving a visible focus ring intact.
        if (value == .keyboard) {
            if (self.focus_id) |id| self.setFocusVisible(id, true);
        }
        if (self.modality_signal) |sig| sig.set(value);
    }

    pub fn setFocusVisible(self: *Core, id: ops.NodeId, visible: bool) void {
        const node = self.getNodeMut(id) orelse return;
        if (!node.interaction.focused) return;
        const show = visible or (node.tag == .input and !node.event_mask.input.read_only) or node.tag == .editor;
        if (show == node.focus_visible) return;
        node.focus_visible = show;
        node.visual_dirty = true;
        self.interaction_dirty = true;
    }

    pub fn keepSelection(self: *Core, cell_id: u32, keep: bool) void {
        var id = cell_id;
        while (self.getNode(id)) |node| {
            const parent = node.parent orelse break;
            if (node.list_slot) |slot| {
                const owner = self.getNode(parent) orelse break;
                if (owner.list_state) |ls| {
                    if (slot < ls.cells.items.len and ls.cells.items[slot].node_id == id) {
                        ls.keepSelection(slot, keep);
                        if (ls.release_cells) self.list_cells_dirty = true;
                    }
                }
            }
            id = parent;
        }
    }

    pub fn getNode(self: *const Core, id: ops.NodeId) ?*const Node {
        return self.slots.get(id);
    }

    // A layout listener that reads the resolved direction needs one
    // fresh layout report on a mirror, even with unchanged bounds.
    pub fn layoutRtl(self: *Core, id: u32) bool {
        const node = self.getNodeMut(id) orelse return false;
        node.observed_direction = node.style.rtl;
        return node.style.rtl;
    }

    fn getNodeMut(self: *Core, id: ops.NodeId) ?*Node {
        return self.slots.get(id);
    }

    fn advanceScrolls(self: *Core) void {
        if (self.scroll_motions.count() == 0) return;
        self.interaction_dirty = true;
        for (self.scroll_motions.keys()) |id| {
            const node = self.getNode(id) orelse continue;
            if (node.tag == .list or node.scroll_flags.dependents) {
                self.list_cells_dirty = true;
                break;
            }
        }
    }

    fn scrollTime(self: *Core) u64 {
        if (self.scroll_time == null) self.scroll_time = self.tasks.now();
        return self.scroll_time.?;
    }

    fn settleList(self: *Core, id: ops.NodeId, ls: *list_mod.ListState) !void {
        if (self.scroll_motions.get(id)) |motion| {
            _ = ls.settleOffset(motion.target);
            if (!self.theme.reduce_motion) {
                const now = self.scrollTime();
                const y = motion.sample(now, ls.baseline, ls.scroll_offset_y);
                ls.scroll_offset_y = if (ls.outer) |outer| std.math.clamp(y, outer.min, outer.max) else std.math.clamp(y, -ls.inset.top, ls.inset.end(ls.contentHeight(0, 0), ls.viewport_h));
            }
        } else if (ls.settleOffset(ls.initial) and !self.instant_scroll and !self.theme.reduce_motion) {
            try self.scroll_motions.put(self.alloc, id, ScrollMotion.init(.end, self.scrollTime()));
            ls.scroll_offset_y = ls.baseline;
        }
        if (ls.outer) |outer| {
            if (ls.initial == null and !self.scroll_motions.contains(id)) return;
            const owner = self.getNodeMut(outer.owner) orelse return;
            const at = ls.scroll_offset_y + outer.start;
            if (owner.list_state) |page| {
                if (page.scroll_offset_y != at) {
                    page.initial = .{ .pixel = at };
                    page.commanded = true;
                    self.list_cells_dirty = true;
                }
            } else if (ls.horizontal) {
                if (owner.zoom_state) |z| z.pending_x = at;
            } else owner.pending_y = at;
        }
    }

    pub fn advanceFrame(self: *Core) void {
        if (self.blur_held) {
            self.blur_held = false;
            self.interaction_dirty = true;
        }
        if (self.deferred_rows == 0) return;
        self.frame_budget = 4;
        self.list_cells_dirty = true;
    }

    pub fn onZoom(self: *Core, id: ops.NodeId, x: f32, y: f32, scale: f32) void {
        const node = self.getNodeMut(id) orelse return;
        const state = node.zoom_state orelse return;
        if (self.popups.count() != 0) self.popups_scrolled = true;
        state.view.scale = state.view.limit(scale);
        state.view.x = x;
        state.view.y = y;
        if (node.last_frame) |frame| if (node.last_scroll_content_size) |size| {
            state.view.clamp(.{ .w = frame.w, .h = frame.h, .cw = size.w, .ch = size.h });
        };
    }

    // Reads are scheduled after the mount so no VM callback can invalidate
    // slots during commit. A source and its placeholder have separate leases.
    fn beginImage(self: *Core, node: *Node, preview: bool) !void {
        const image = node.image.?;
        const url = if (preview) image.placeholder else image.src;
        const read = if (preview) &image.preview else &image.source;
        const cancel = read.state == .loading;
        read.clear(self.alloc);
        if (self.images.get(url)) |cached| {
            read.lease = cached.retain();
        } else if (url.len != 0 and !std.mem.startsWith(u8, url, "asset:/") and !std.mem.startsWith(u8, url, "data:") and !std.mem.startsWith(u8, url, "sf:")) {
            if (self.image_read != null) read.state = .loading;
        }
        if (cancel or read.state == .loading) {
            if (self.image_read) |hook| try hook.queue(hook.ptr, node.id, preview);
        }
    }

    pub fn finishImage(self: *Core, id: u32, preview: bool, revision: u32, denied: bool, data: []const u8, size: [2]f64) void {
        const node = self.getNodeMut(id) orelse return;
        const image = node.image orelse return;
        const read = if (preview) &image.preview else &image.source;
        if (read.state != .loading or read.revision != revision) return;
        const url = if (preview) image.placeholder else image.src;
        if (data.len != 0) {
            read.lease = if (self.images.get(url)) |entry| entry.retain() else ImageEntry.copy(self.alloc, data, size) catch null;
        }
        read.state = if (read.lease != null) .loaded else if (denied) .denied else .failed;
        if (!preview) image.settled = true;
        node.image_dirty = true;
        self.interaction_dirty = true;
    }

    pub fn imageName(self: *const Core, url: []const u8) []const u8 {
        return if (self.assets) |store| store.imageName(url, self.pixel_ratio) else url;
    }

    pub fn setPixelRatio(self: *Core, ratio: f32) void {
        if (self.pixel_ratio == ratio or !(ratio > 0) or !std.math.isFinite(ratio)) return;
        const old = self.pixel_ratio;
        self.pixel_ratio = ratio;
        self.taffy.pixel_ratio = ratio;
        self.layout_dirty = true;
        if (self.pixel_signal) |sig| sig.set(ratio);
        const store = self.assets orelse return;
        var image_nodes = self.slots.iterator();
        while (image_nodes.next()) |node| {
            const image = node.image orelse continue;
            const changed = !std.mem.eql(u8, store.imageName(image.src, old), self.imageName(image.src));
            if (!changed and std.mem.eql(u8, store.imageName(image.placeholder, old), self.imageName(image.placeholder))) continue;
            node.image_dirty = true;
            self.interaction_dirty = true;
            if (changed) {
                node.image_revision +%= 1;
                if (node.image_revision == 0) node.image_revision = 1;
                node.image_pending = true;
            }
        }
    }

    pub fn onInputScrollSize(self: *Core, id: ops.NodeId, height: f32) void {
        const node = self.getNodeMut(id) orelse return;
        if (node.tag == .input and node.event_mask.input.multiline) {
            node.last_scroll_content_size = .{ .w = (node.last_frame orelse return).w, .h = height };
        }
    }

    pub fn onScroll(self: *Core, id: ops.NodeId, offset_y: f32, viewport_h: f32) void {
        self.shifted_list = null;
        const node = self.getNodeMut(id) orelse return;
        _ = self.scroll_motions.swapRemove(id);
        node.requested_y = null;
        if (node.scroll_y != offset_y and self.popups.count() != 0) self.popups_scrolled = true;
        node.scroll_y = offset_y;
        if (node.scroll_flags.dependents) {
            for (self.parent_lists.items) |key| {
                const child = self.getNode(key) orelse continue;
                const ls = child.list_state orelse continue;
                const outer = ls.outer orelse continue;
                if (outer.owner != id) continue;
                _ = self.scroll_motions.swapRemove(key);
                const at = if (ls.horizontal) node.zoom_state.?.view.x else offset_y;
                const next = at - outer.start;
                if (ls.scroll_offset_y == next) continue;
                ls.user_scrolled = true;
                ls.forward = next > ls.scroll_offset_y;
                ls.step = @abs(next - ls.scroll_offset_y);
                ls.scroll_offset_y = next;
                if (ls.windowChanged() or ls.deferredRows() != 0 or ls.start_threshold != null or ls.end_threshold != null)
                    self.list_cells_dirty = true
                else if (ls.viewabilityChanged() or ls.prefetchChanged()) self.interaction_dirty = true;
            }
        }
        if (node.tag == .list) {
            if (node.list_state) |ls| {
                const offset = if (ls.horizontal) node.zoom_state.?.view.x else offset_y;
                ls.step = @abs(offset - ls.scroll_offset_y);
                if (ls.step > 0) {
                    ls.user_scrolled = true;
                    ls.forward = (offset > ls.scroll_offset_y) != ls.inverted;
                }
                ls.scroll_offset_y = @max(offset, -ls.inset.top);
                if (!ls.horizontal and viewport_h > 0.0) {
                    if (ls.viewport_h != viewport_h) ls.resized = true;
                    ls.viewport_h = viewport_h;
                }
                if (ls.windowChanged() or ls.deferredRows() != 0 or ls.start_threshold != null or ls.end_threshold != null) {
                    if (!self.list_cells_dirty and !ls.resized and !ls.variable and ls.outer == null and
                        self.parent_lists.items.len == 0 and self.scroll_motions.count() == 0)
                        self.shifted_list = id;
                    self.list_cells_dirty = true;
                } else if (ls.viewabilityChanged() or ls.prefetchChanged()) {
                    // A threshold may be crossed inside an unchanged pool.
                    self.interaction_dirty = true;
                }
            }
        }
    }

    fn markLayoutDirtyForNode(self: *Core, id: ops.NodeId) void {
        var cur_id: ?ops.NodeId = id;
        while (cur_id) |nid| {
            if (nid == ops.ROOT_ID) {
                self.layout_dirty = true;
                return;
            }
            const node = self.getNode(nid) orelse return;
            if (nid != id and node.has_boxes) self.inline_blocks.getPtr(nid).?.dirty = true;
            if (node.parent == null and self.surfaces.contains(nid)) {
                self.layout_dirty = true;
                return;
            }
            if (node.tag == .viewport) {
                // The bar is an independent Taffy root. Thumb motion must not
                // measure the document or reconsider the visible list window.
                self.getNodeMut(nid).?.visual_dirty = true;
                return;
            }
            if (node.tag == .list) {
                self.list_cells_dirty = true;
                return;
            }
            if (node.list_extra) {
                const p = self.getNodeMut(node.parent orelse return) orelse return;
                if (p.list_state) |ls| ls.extras_dirty = true;
                self.list_cells_dirty = true;
                return;
            }
            if (node.list_slot) |slot| {
                if (node.parent) |pid| {
                    if (self.getNodeMut(pid)) |pnode| {
                        if (pnode.list_state) |ls| {
                            if (slot >= ls.cells.items.len or ls.cells.items[slot].node_id != nid) return;
                            ls.cells.items[slot].dirty = true;
                            self.list_cells_dirty = true;
                            return;
                        }
                    }
                }
            }
            cur_id = node.parent;
        }
    }

    // Keep the logical parent for keyed moves, disposal and mount ordering.
    // A standalone If or Each contributes its children to the nearest real
    // flex container. In particular it adds no gap or containing block.
    fn layoutChildren(self: *Core, node: *Node, out: *std.ArrayList(taffy_mod.TaffyNodeId), last: *?ops.NodeId) !void {
        for (node.children.items) |cid| {
            const child = self.getNodeMut(cid) orelse continue;
            if (child.tag == .region) {
                child.children_dirty = false;
                try self.layoutChildren(child, out, last);
            } else if (child.tag != .viewport and !child.tag.isOverlay() and child.choice != .indicator and child.slider_part == .none) {
                const bit = tailwind.Variant.bit;
                child.sibling_flags = @intCast(if (out.items.len == 0) bit(.first) | bit(.odd) else if (out.items.len % 2 == 0) bit(.odd) else bit(.even));
                last.* = child.id;
                try out.append(self.alloc, child.taffy_id);
            }
        }
    }

    // A span has no Taffy box. Coalesce all changes into the paragraph's
    // existing dirty bit, including changes made during a List rebind.
    fn dirtyParagraph(self: *Core, id: ops.NodeId) void {
        var node = self.getNodeMut(id) orelse return;
        while (node.tag == .span) node = self.getNodeMut(node.parent orelse return) orelse return;
        if (node.tag == .text) node.children_dirty = true;
    }

    // Structural changes already compute :last-child on the flattened
    // children. Share that definition with space-x/space-y. Never create a
    // native spacer, which would affect selectors, focus order and recycling.
    fn spaceChildren(self: *Core, node: *Node, enabled: bool, force: bool, items: *std.ArrayList(mount.MountItem)) !void {
        for (node.children.items) |id| {
            const child = self.getNodeMut(id) orelse continue;
            if (child.tag == .region) {
                try self.spaceChildren(child, enabled, force, items);
                continue;
            }
            const next = enabled and child.sibling_flags != 0 and (child.sibling_flags & tailwind.Variant.bit(.last)) == 0;
            if (next == child.spaced and (!force or !next)) continue;
            child.spaced = next;
            try self.applyOneStyle(child, items);
        }
    }

    fn freeBoxes(self: *Core, node: *Node) void {
        const old = self.inline_blocks.fetchSwapRemove(node.id).?;
        self.alloc.free(old.value.pass.items());
        node.has_boxes = false;
    }

    // The logical tree retains the owning spans. AppKit mounts each box
    // directly under the label, including spans built before their parent.
    fn syncBoxes(self: *Core, node: *Node, boxes: []inline_box.Box, items: *std.ArrayList(mount.MountItem)) !bool {
        const old = self.inline_blocks.get(node.id);
        const prev: []inline_box.Box = if (old) |block| block.pass.items() else &.{};
        if (prev.len == boxes.len) {
            for (prev, boxes) |a, b| {
                if (a.id != b.id or a.index != b.index or a.shift != b.shift or a.edge != b.edge) break;
            } else return false;
        }
        // Clear and re-mark for a linear membership diff, even if the
        // application swaps spans or moves children between paragraphs.
        for (prev) |box| if (self.getNodeMut(box.id)) |c| {
            if (c.attached_to == node.id) c.attached_to = 0;
        };
        for (boxes, 0..) |box, i| {
            const child = self.getNodeMut(box.id) orelse continue;
            if (i >= prev.len or prev[i].id != box.id) {
                try items.append(self.alloc, .{ .insert = .{ .parent = node.id, .child = box.id, .before = null } });
            }
            child.attached_to = node.id;
        }
        for (prev) |box| {
            const child = self.getNode(box.id) orelse continue;
            if (child.attached_to != 0) continue;
            if (child.parent) |pid| if (self.getNode(pid)) |parent| {
                if (parent.tag != .span and parent.tag != .text) continue;
            };
            try items.append(self.alloc, .{ .remove = .{ .id = box.id, .parent = node.id } });
        }
        if (boxes.len == 0) {
            self.freeBoxes(node);
        } else {
            const list = try self.alloc.dupe(inline_box.Box, boxes);
            errdefer self.alloc.free(list);
            try self.inline_blocks.put(self.alloc, node.id, .{
                .pass = .{ .ptr = list.ptr, .len = list.len },
                .width = if (old) |block| block.width else null,
            });
            self.alloc.free(prev);
            node.has_boxes = true;
        }
        node.text_dirty = true;
        return true;
    }

    pub fn fontMultiplier(self: *const Core, node: *const Node) f32 {
        return if (node.fit) |fit| fit.multiplier(self.font_scale) else self.font_scale;
    }

    fn invalidateTextMetrics(self: *Core, node: *Node) void {
        if (node.tag == .text) node.text_dirty = true else node.input_style_dirty = true;
        self.taffy.markDirty(node.taffy_id);
        self.markLayoutDirtyForNode(node.id);
    }

    // Scale resolved styles only. Raw spans remain reusable on reset and
    // font fitting sees the same sizes as measurement and baseline layout.
    fn measuredText(self: *Core, node: *const Node) !text_fit.Text {
        var text = text_fit.Text{ .bytes = node.text_content, .runs = node.text_runs, .size = node.style.font_size, .bold = node.style.font_bold, .paragraph = self.paragraphOf(node) };
        const scale = self.fontMultiplier(node);
        if (scale == 1) return text;
        text.size *= scale;
        text.paragraph.line_height *= scale;
        if (text.runs.len > 0) {
            try self.scaled_runs.resize(self.alloc, text.runs.len);
            for (text.runs, self.scaled_runs.items) |run, *dest| {
                dest.* = run;
                dest.size *= scale;
                dest.line_height *= scale;
            }
            text.runs = self.scaled_runs.items;
        }
        return text;
    }

    fn paragraphOf(self: *Core, node: *const Node) ops.Paragraph {
        var p = node.style.paragraph.directed();
        if (node.has_boxes) p.boxes = &self.inline_blocks.getPtr(node.id).?.pass;
        return p;
    }

    fn firstBaseline(self: *Core, node: *const Node, engine: mount.TextEngine) ?f32 {
        const frame = self.taffy.getLayout(node.taffy_id);
        if (node.tag == .text) {
            const text = self.measuredText(node) catch return null;
            const p = text.paragraph;
            const insets = self.resolvedInsets(node);
            if (engine.vtable.measure == &mount.approximateMeasure) {
                return insets.top + inline_box.Metrics.init(text.runs, text.size, p.line_height).baseline;
            }
            const lines = engine.vtable.lines orelse return null;
            const w = @max(0, frame.w - insets.left - insets.right);
            const h = @max(0, frame.h - insets.top - insets.bottom);
            const handle = engine.layout(text.bytes, text.runs, text.size, text.bold, p, .black, w, h) orelse return null;
            defer engine.release(handle);
            var baseline: ?f32 = null;
            const First = struct {
                fn read(context: *anyopaque, line: *const mount.TextLine) callconv(.c) bool {
                    const out: *?f32 = @ptrCast(@alignCast(context));
                    out.* = line.frame[1] + line.ascent;
                    return false;
                }
            };
            _ = lines(handle, node.text_runs.len != 0, w, h, &baseline, First.read);
            return insets.top + (baseline orelse return null);
        }
        for (node.children.items) |id| {
            const child = self.getNode(id) orelse continue;
            if (child.tag.isOverlay() or child.tag == .span or child.style.display == .none or child.style.position == .absolute or child.style.position == .fixed) continue;
            if (self.firstBaseline(child, engine)) |base| return self.taffy.getLayout(child.taffy_id).y + base;
        }
        return null;
    }

    fn layoutBoxes(self: *Core, node: *Node, block: *InlineBlock, ctx: *MeasureCtx) bool {
        block.dirty = false;
        const intrinsic = std.math.inf(f32);
        var changed = false;
        for (block.pass.items()) |*box| {
            const child = self.getNode(box.id) orelse continue;
            const auto = child.style.width == .auto;
            self.taffy.computeLayout(child.taffy_id, if (auto) intrinsic else block.width orelse intrinsic, intrinsic, ctx, measureNode);
            var frame = self.taffy.getLayout(child.taffy_id);
            if (auto and block.width != null and frame.w > block.width.?) {
                self.taffy.computeLayout(child.taffy_id, block.width.?, intrinsic, ctx, measureNode);
                frame = self.taffy.getLayout(child.taffy_id);
            }
            const baseline = switch (box.edge) {
                .middle, .top, .bottom => -1,
                else => self.firstBaseline(child, ctx.text_engine) orelse -1,
            };
            if (frame.w == box.width and frame.h == box.height and baseline == box.baseline) continue;
            box.width = frame.w;
            box.height = frame.h;
            box.baseline = baseline;
            changed = true;
        }
        if (changed) {
            node.text_dirty = true;
            self.taffy.markDirty(node.taffy_id);
            self.markLayoutDirtyForNode(node.id);
        }
        return changed;
    }

    // Descendant changes can invalidate an enclosing box. The sparse
    // table is empty for text-only workloads. Never walk the whole tree.
    fn updateBoxes(self: *Core, ctx: *MeasureCtx) void {
        var rounds = self.inline_blocks.count();
        while (rounds != 0) : (rounds -= 1) {
            var changed = false;
            var i = self.inline_blocks.count();
            while (i > 0) {
                i -= 1;
                const block = &self.inline_blocks.values()[i];
                if (!block.dirty) continue;
                const node = self.getNodeMut(self.inline_blocks.keys()[i]).?;
                if (self.layoutBoxes(node, block, ctx)) changed = true;
            }
            if (!changed) break;
        }
    }

    fn fitBoxes(self: *Core, ctx: *MeasureCtx) bool {
        var changed = false;
        for (self.inline_blocks.keys(), self.inline_blocks.values()) |id, *block| {
            const node = self.getNodeMut(id).?;
            const frame = self.taffy.getLayout(node.taffy_id);
            const pad = self.resolvedInsets(node);
            const width = @max(0, frame.w - pad.left - pad.right);
            if (block.width == width) continue;
            block.width = width;
            if (self.layoutBoxes(node, block, ctx)) changed = true;
        }
        if (changed) self.updateBoxes(ctx);
        return changed;
    }

    fn syncChildrenToTaffy(self: *Core, items: *std.ArrayList(mount.MountItem)) !void {
        var paragraph = @import("inline_text.zig").Builder{};
        defer paragraph.deinit(self.alloc);
        var children: std.ArrayList(taffy_mod.TaffyNodeId) = .empty;
        defer children.deinit(self.alloc);
        var dirty_nodes = self.slots.iterator();
        while (dirty_nodes.next()) |start_node| {
            var node = start_node;
            if (!node.children_dirty) continue;
            if (node.tag == .span or node.tag == .text) {
                if (node.tag == .text) {
                    const reflow = try paragraph.update(self, node);
                    const changed = if (node.has_boxes or paragraph.boxes.items.len != 0)
                        try self.syncBoxes(node, paragraph.boxes.items, items)
                    else
                        false;
                    if (reflow or changed) {
                        self.taffy.markDirty(node.taffy_id);
                        self.markLayoutDirtyForNode(node.id);
                    }
                }
                node.children_dirty = false;
                continue;
            }
            while (node.tag == .region) {
                node.children_dirty = false;
                node = self.getNodeMut(node.parent orelse break) orelse break;
            }
            if (node.tag == .region or node.tag == .list) continue;
            node.children_dirty = false;
            children.clearRetainingCapacity();
            var last: ?ops.NodeId = null;
            try self.layoutChildren(node, &children, &last);
            if (last) |id| {
                const bit = tailwind.Variant.bit;
                self.getNodeMut(id).?.sibling_flags |= @intCast(if (children.items.len == 1) bit(.last) | bit(.only) else bit(.last));
            }
            const space = node.class_parsed != null and node.class_parsed.?.space.set != 0;
            if (space or node.space_dirty) try self.spaceChildren(node, space, node.space_dirty, items);
            node.space_dirty = false;
            self.taffy.setChildren(node.scroll_content_taffy_id orelse node.taffy_id, children.items);
        }
    }

    // The margin reduces the *available space*, as in the NSH overlay
    // wrapper. A definite length (e.g. a list matching its trigger) stays
    // definite. Auto and percentage widths resolve inside that space.
    fn popupRoom(viewport: mount.Size, margin: f32) mount.Size {
        return .{ .w = @max(0, viewport.w - 2 * margin), .h = @max(0, viewport.h - 2 * margin) };
    }

    fn layoutMenu(self: *Core, node: *const Node, entry: *popup.State, anchor: mount.Rect, viewport: mount.Size, ctx: *MeasureCtx, dirty: bool) bool {
        // A viewport-sized probe chooses the larger side. Short menus
        // still prefer the requested side after intrinsic measurement.
        const room = popup.place(entry.config, anchor, viewport, viewport, false).available.h;
        var style = node.style;
        const limit = switch (style.max_height) {
            .auto => room,
            .px => |h| h,
            .percent => |h| h * viewport.h,
        };
        const cap = @min(room, limit);
        if (!dirty) {
            if (entry.menu_room) |previous| {
                if (previous == cap) return false;
                // A moving anchor can change the available height without
                // changing the size of a menu that already fit completely.
                if (node.last_frame) |rect| {
                    if (rect.h < previous and rect.h <= cap) return false;
                }
            }
        }
        const available = popupRoom(viewport, entry.config.margin);
        if (style.width == .auto and style.max_width == .auto) style.max_width = .{ .px = available.w };
        style.max_height = .{ .px = cap };
        // Keep popup padding and border stationary. Gaps move with the
        // items, including gaps supplied by popupClass.
        if (node.children.items.len != 0) {
            const port = self.getNode(node.children.items[0]).?;
            if (port.scroll_content_taffy_id) |inner| {
                self.taffy.setStyle(inner, .{
                    .flex_grow = 1,
                    .flex_shrink = 0,
                    .width = .{ .percent = 1 },
                    .gap_h = style.gap_h,
                    .gap_w = style.gap_w,
                });
            }
        }
        self.taffy.setStyle(node.taffy_id, style);
        self.taffy.computeLayout(node.taffy_id, available.w, available.h, ctx, measureNode);
        entry.menu_room = cap;
        return true;
    }

    fn detachParentList(self: *Core, id: ops.NodeId, ls: *list_mod.ListState) void {
        const outer = ls.outer orelse return;
        removeFromList(&self.parent_lists, id);
        self.setListOwner(outer, 0);
        self.taffy.remove(outer.spacer);
        self.alloc.destroy(outer);
        ls.outer = null;
    }

    fn setListOwner(self: *Core, outer: *list_mod.ListState.Outer, next: ops.NodeId) void {
        const prev = outer.owner;
        if (prev == next) return;
        outer.owner = next;
        if (self.getNodeMut(next)) |node| {
            node.scroll_flags.dependents = true;
            node.events_dirty = true;
        }
        if (self.getNodeMut(prev)) |node| {
            for (self.parent_lists.items) |id| {
                if (self.getNode(id).?.list_state.?.outer.?.owner == prev) return;
            }
            node.scroll_flags.dependents = false;
            node.events_dirty = true;
        }
    }

    // A single layout-only spacer lets Taffy apply the surrounding document's
    // constraints. Recompute roots only if measuring rows changed its extent.
    fn syncListSpacers(self: *Core) bool {
        var changed = false;
        for (self.parent_lists.items) |id| {
            const ls = self.getNode(id).?.list_state.?;
            const outer = ls.outer.?;
            ls.inverted = false;
            ls.bottom = false;
            ls.follow_end = null;
            ls.inset = .{};
            const len = ls.contentHeight(0, 0);
            if (outer.length == len and outer.horizontal == ls.horizontal) continue;
            outer.length = len;
            outer.horizontal = ls.horizontal;
            self.taffy.setStyle(outer.spacer, if (ls.horizontal) .{ .width = .{ .px = len } } else .{ .height = .{ .px = len } });
            changed = true;
        }
        return changed;
    }

    // Percentages use the containing block, even for a fixed-width leaf.
    // Read Taffy's final edges only on the percentage path.
    fn resolvedInsets(self: *const Core, node: *const Node) ops.Edges {
        if (node.style.percent_padding == 0) return node.style.contentInsets();
        var insets = node.style.borders();
        const padding = self.taffy.getPadding(node.scroll_content_taffy_id orelse node.taffy_id);
        inline for (ops.Style.edges, 0..) |edge, i| @field(insets, edge) += padding[i];
        return insets;
    }

    // See nsh-core parent_viewport::outer_input. Coordinates include all
    // intervening layout frames but exclude the page's own origin.
    fn readOuter(self: *Core, child: *const Node, ls: *list_mod.ListState, outer: *list_mod.ListState.Outer) void {
        const x = ls.horizontal;
        outer.inset = ls.orient(self.resolvedInsets(child)).top;
        var start = outer.inset;
        var node = child;
        var owner: ops.NodeId = 0;
        var at: f32 = 0;
        var low: f32 = 0;
        var high: f32 = 0;
        var extent: f32 = 0;
        while (true) {
            const f = self.taffy.getLayout(node.taffy_id);
            if (node.parent == null or node.tag.isOverlay()) {
                extent = if (x) f.w else f.h;
                break;
            }
            if (node.id != child.id and node.scroll_flags.horizontal == x) {
                if (node.scroll_content_taffy_id) |inner| {
                    const size = self.taffy.getLayout(inner);
                    const inset = if (node.scroll_config) |cfg| ls.orient(cfg.policy.inset) else scroll.Insets{};
                    extent = if (x) f.w else f.h;
                    low = -inset.top;
                    high = inset.end(if (x) size.w else size.h, extent);
                    at = if (x) node.zoom_state.?.pending_x orelse node.zoom_state.?.view.x else node.pending_y orelse node.scroll_y;
                    if (self.scroll_motions.get(node.id)) |motion| {
                        const target = if (x) motion.x orelse at else motion.target.pixel;
                        at = motion.sample(self.scrollTime(), at, std.math.clamp(target, low, high));
                    }
                    owner = node.id;
                    break;
                }
                if (node.list_state) |page| if (page.outer == null) {
                    extent = page.viewport_h;
                    low = -page.inset.top;
                    high = page.inset.end(page.contentHeight(0, 0), extent);
                    at = page.scroll_offset_y;
                    owner = node.id;
                    break;
                };
            }
            start += if (x) f.x else f.y;
            const parent = self.getNode(node.parent.?) orelse break;
            if (parent.list_state) |page| {
                for (page.cells.items) |cell| {
                    if (cell.node_id != node.id) continue;
                    if (cell.bound_index) |index| {
                        const pad = page.orient(self.resolvedInsets(parent));
                        start += if (x == page.horizontal) pad.top + @as(f32, @floatCast(page.cellTop(index))) else pad.left + page.content.padding.left + page.columnStart(index);
                    }
                    break;
                }
            }
            node = parent;
        }
        self.setListOwner(outer, owner);
        outer.start = start;
        outer.min = low - start;
        outer.max = high - start;
        ls.viewport_h = extent;
        ls.scroll_offset_y = std.math.clamp(at, low, high) - start;
    }

    const TitleBar = struct {
        area: ops.Edges = .{},
        left: f32 = 0,
        right: f32 = 0,

        fn inset(area: ops.Edges, frame: mount.Rect, width: f32) [2]f32 {
            if (frame.y >= area.top or frame.y + frame.h <= 0) return .{ 0, 0 };
            return .{ @max(0, area.left - frame.x), @max(0, area.right - (width - frame.x - frame.w)) };
        }

        fn style(bar: TitleBar, base: ops.Style) ops.Style {
            var result = base;
            // An explicit percentage remains relative to the containing
            // block. Never add a point value to a fraction.
            if (base.percent_padding & 8 == 0) result.padding.left += bar.left;
            if (base.percent_padding & 2 == 0) result.padding.right += bar.right;
            return result;
        }
    };

    // Like watch_measure in nsh-base/title_bar.rs, resolve the physical
    // overlap from this layout, before publishing any frames. Walk only
    // registered rows, including when just an ancestor changed position.
    fn fitTitleBars(self: *Core) bool {
        var changed = false;
        for (self.title_bars.keys(), self.title_bars.values()) |id, *bar| {
            const node = self.getNode(id) orelse continue;
            var frame = self.taffy.getLayout(node.taffy_id);
            var current = node;
            while (current.style.position != .fixed and !current.tag.isOverlay()) {
                const absolute = current.style.position == .absolute;
                current = self.getNode(current.parent orelse break) orelse break;
                if (current.tag == .region) continue;
                if (absolute and current.style.position == .static and current.parent != null) {
                    while (current.style.position == .static and current.parent != null)
                        current = self.getNode(current.parent.?) orelse break;
                }
                const parent = self.taffy.getLayout(current.taffy_id);
                frame.x += parent.x;
                frame.y += parent.y - current.scroll_y;
            }
            const pad = TitleBar.inset(bar.area, frame, self.viewportOf(node).w);
            if (pad[0] == bar.left and pad[1] == bar.right) continue;
            bar.left = pad[0];
            bar.right = pad[1];
            self.taffy.setStyle(node.taffy_id, bar.style(node.style));
            changed = true;
        }
        return changed;
    }

    fn layoutRoots(self: *Core, mctx: *MeasureCtx) void {
        self.layoutRootPass(mctx);
        // Bound shrink-to-fit feedback. A percentage inside an auto-width
        // label uses the first definite content width once in this commit.
        if (self.inline_blocks.count() != 0 and self.fitBoxes(mctx)) self.layoutRootPass(mctx);
        if (self.title_bars.count() != 0 and self.fitTitleBars()) self.layoutRootPass(mctx);
    }

    fn layoutRootPass(self: *Core, mctx: *MeasureCtx) void {
        self.layout_dirty = false;
        if (self.getNode(ops.ROOT_ID)) |root| {
            self.taffy.computeLayout(root.taffy_id, self.viewport.w, self.viewport.h, mctx, measureNode);
            for (self.surfaces.keys(), self.surfaces.values()) |id, surface| {
                const secondary = self.getNode(id) orelse continue;
                self.taffy.computeLayout(secondary.taffy_id, surface.size.w, surface.size.h, mctx, measureNode);
            }
            var overlays = self.slots.iterator();
            while (overlays.next()) |onode| {
                if (onode.tag.isOverlay() and onode.parent != null) {
                    // Menu height depends on the final anchor, which can
                    // itself be inside another popup. Lay it out below.
                    if (onode.choice == .menu and self.popups.contains(onode.id)) continue;
                    var viewport = self.viewportOf(onode);
                    var ost = onode.style;
                    if (self.popups.getPtr(onode.id)) |entry| {
                        viewport = popupRoom(viewport, entry.config.margin);
                        if (ost.width == .auto and ost.max_width == .auto) ost.max_width = .{ .px = viewport.w };
                        if (ost.height == .auto and ost.max_height == .auto) ost.max_height = .{ .px = viewport.h };
                    } else {
                        if (ost.width == .auto or ost.width == .percent) ost.width = .{ .px = viewport.w };
                        if (ost.height == .auto or ost.height == .percent) ost.height = .{ .px = viewport.h };
                    }
                    self.taffy.setStyle(onode.taffy_id, ost);
                    self.taffy.computeLayout(onode.taffy_id, viewport.w, viewport.h, mctx, measureNode);
                }
            }
        }

        // Update list viewports from their laid-out outer frame.
        var viewport_nodes = self.slots.iterator();
        while (viewport_nodes.next()) |lnode| {
            if (lnode.tag == .list) {
                if (lnode.list_state) |ls| {
                    const f = self.taffy.getLayout(lnode.taffy_id);
                    const insets = ls.orient(self.resolvedInsets(lnode));
                    const pad_l = insets.left + ls.content.padding.left;
                    const pad_r = insets.right + ls.content.padding.right;
                    const pad_t = insets.top;
                    const pad_b = insets.bottom;
                    const avail_w = @max((if (ls.horizontal) f.h else f.w) - pad_l - pad_r, 0.0);
                    const avail_h = if (ls.outer != null) ls.viewport_h else @max((if (ls.horizontal) f.w else f.h) - pad_t - pad_b, 0.0);
                    if (ls.viewport_w != avail_w or ls.viewport_h != avail_h) ls.resized = true;
                    if (ls.viewport_w != avail_w) {
                        ls.keepPosition();
                        ls.markAllDirty();
                        ls.deltas.clearRetainingCapacity();
                    }
                    ls.viewport_w = avail_w;
                    ls.viewport_h = avail_h;
                    self.list_cells_dirty = true;
                }
            }
        }
    }

    pub fn commit(self: *Core, text_engine: mount.TextEngine) !mount.MountBatch {
        return self.commitWithBinder(text_engine, null, null);
    }

    pub fn commitWithBinder(
        self: *Core,
        text_engine: mount.TextEngine,
        bind_ctx: ?*anyopaque,
        bind_fn: ?BindListFn,
    ) !mount.MountBatch {
        // Scrolling within one window is handled by the native transform.
        // Still publish the empty batch for trace and synchronous callers.
        self.scroll_time = null;
        defer self.deferred_scrolls.clearRetainingCapacity();
        self.advanceScrolls();
        defer self.shifted_list = null;
        if (self.layout_dirty or self.interaction_dirty or self.theme_dirty or self.env_dirty or
            self.choices_dirty or self.descriptions_dirty or self.popups.count() != 0)
            self.shifted_list = null;
        const unchanged = self.pending_ops.items.len == 0 and !self.layout_dirty and !self.list_cells_dirty and !self.interaction_dirty and !self.theme_dirty and !self.env_dirty and !self.status_bars.dirty;
        if (unchanged and !self.popups_scrolled) {
            return .{ .alloc = self.alloc, .items = &.{}, .owned_strings = &.{}, .stats = .{ .deferred_rows = self.deferred_rows } };
        }
        self.interaction_dirty = false;
        var items: std.ArrayList(mount.MountItem) = .empty;
        errdefer {
            mount.MountBatch.releaseItems(self.alloc, items.items, text_engine);
            items.deinit(self.alloc);
        }
        var owned_strings: std.ArrayList([]u8) = .empty;
        errdefer {
            for (owned_strings.items) |s| self.alloc.free(s);
            owned_strings.deinit(self.alloc);
        }

        self.shader_starts = false;
        // A binder can enqueue another round after the first was consumed.
        // Never replay a partially transferred op on the next commit.
        defer self.clearPendingOps();
        try self.refreshTheme(&items);
        var ops_applied = self.pending_ops.items.len;
        for (self.pending_ops.items) |*op| {
            try self.applyOp(op, &items, &owned_strings);
        }
        self.clearPendingOps();
        try self.syncChildrenToTaffy(&items);
        try self.refreshVariants(&items);
        try self.refreshEnvironment(&items);

        if (self.timing) |t| t.apply = t.lap();
        var mctx = MeasureCtx{
            .core = self,
            .text_engine = text_engine,
        };

        self.updateBoxes(&mctx);
        var layout_ran = false;
        if (self.syncListSpacers() or self.layout_dirty) {
            self.layoutRoots(&mctx);
            layout_ran = true;
        }

        if (self.timing) |t| t.layout = t.lap();
        // Bind-and-recycle rounds merged into this single MountBatch (matches real nsh).
        var round: usize = 0;
        var list_cell_layouts: usize = 0;
        defer self.frame_budget = 0;
        while (self.list_cells_dirty) : (round += 1) {
            if (round == 128) return error.ListLayoutDidNotConverge;
            self.list_cells_dirty = false;
            self.pending_list_binds.clearRetainingCapacity();
            var binding_nodes = self.slots.iterator();
            while (binding_nodes.next()) |lnode| {
                if (lnode.tag == .list) {
                    if (lnode.list_state) |ls| {
                        if (ls.outer) |outer| self.readOuter(lnode, ls, outer);
                        if (round == 0 or ls.outer != null) ls.baseline = ls.scroll_offset_y;
                        if (ls.extras_dirty) {
                            ls.keepPosition();
                            ls.extras_dirty = false;
                            for (&ls.extras.values) |*extra| {
                                const wrapper = self.getNodeMut(extra.node orelse continue) orelse continue;
                                extra.height = self.layoutListItem(wrapper, ls, ls.viewport_w, ls.viewport_h, &mctx);
                            }
                        }
                        try self.settleList(lnode.id, ls);
                        const first = self.pending_list_binds.items.len;
                        ls.paced = self.paced_lists;
                        ls.budget = self.frame_budget;
                        _ = try ls.updateWindow(self.alloc, lnode.id, &self.pending_list_binds);
                        ls.budget = 0;
                        self.frame_budget -|= @intCast(self.pending_list_binds.items.len - first);
                        if (ls.variable) {
                            for (self.pending_list_binds.items[first..]) |bind| ls.cells.items[bind.slot_id].dirty = true;
                        }
                    }
                }
            }
            if (self.pending_list_binds.items.len > 0) {
                if (bind_fn) |bf| {
                    const bind_start = if (self.timing != null) trace.now() else 0;
                    if (self.timing) |t| t.binds += self.pending_list_binds.items.len;
                    bf(bind_ctx, self.pending_list_binds.items);
                    if (self.timing) |t| t.bind += trace.now() -| bind_start;
                    self.pending_list_binds.clearRetainingCapacity();
                    try self.refreshTheme(&items);
                    ops_applied += self.pending_ops.items.len;
                    for (self.pending_ops.items) |*op| {
                        try self.applyOp(op, &items, &owned_strings);
                    }
                    self.clearPendingOps();
                    try self.syncChildrenToTaffy(&items);
                    try self.refreshVariants(&items);
                    try self.refreshEnvironment(&items);
                    self.updateBoxes(&mctx);
                }
            }
            self.pending_list_binds.clearRetainingCapacity();
            if (self.timing) |t| t.lists += t.lap();
            self.list_cells_dirty = false;
            self.deferred_rows = 0;
            var measured_nodes = self.slots.iterator();
            while (measured_nodes.next()) |lnode| {
                if (lnode.tag == .list) {
                    if (lnode.list_state) |ls| {
                        const avail_w = ls.cellWidth();
                        var measure_grid = false;
                        for (ls.cells.items) |*cell| {
                            if (cell.bound_index != null and cell.node_id != 0 and cell.dirty) {
                                cell.dirty = false;
                                if (self.getNodeMut(cell.node_id)) |cnode| {
                                    const height = self.layoutListItem(cnode, ls, avail_w, ls.item_height, &mctx);
                                    if (ls.variable or ls.fixed_separator) {
                                        if (ls.columns > 1) {
                                            cell.extent = height;
                                            measure_grid = true;
                                        } else try ls.setMeasured(self.alloc, cell.bound_index.?, height);
                                    }
                                    list_cell_layouts += 1;
                                }
                            }
                        }
                        if (measure_grid) try ls.measureGrid(self.alloc);
                        // Measured heights may expose another row in this batch.
                        try self.settleList(lnode.id, ls);
                        self.deferred_rows += ls.deferredRows();
                        if (ls.windowChanged()) self.list_cells_dirty = true;
                    }
                }
            }
            if (self.syncListSpacers()) {
                self.layoutRoots(&mctx);
                layout_ran = true;
            }
            if (self.timing) |t| t.cells += t.lap();
        }

        // Resolve after structural edits and list cell bindings, before mount.
        if (self.descriptions_dirty) try self.syncDescriptions();

        // The binder may have updated a descendant even if the cell
        // retained its position. Only skip stable cells after a clean bind.
        if (ops_applied != 0 or layout_ran or list_cell_layouts != 0) self.shifted_list = null;

        // Emit incremental frame / visual / text / event updates in tree order.
        if (!unchanged) {
            try self.emitSubtreeDiffs(ops.ROOT_ID, text_engine, &items, &owned_strings, null, false);
            for (self.surfaces.keys()) |id| try self.emitSubtreeDiffs(id, text_engine, &items, &owned_strings, null, false);
        }
        for (self.deferred_scrolls.items) |cmd| switch (cmd) {
            .reveal => |request| try self.revealScrolls(request, &items),
            .to => |to| {
                const node = self.getNodeMut(to.id) orelse continue;
                if (node.tag != .scroll) continue;
                if (to.y) |y| {
                    try self.scrollAfterLayout(node, to.x, y, to.animated, &items);
                } else {
                    const port = node.last_frame orelse continue;
                    const size = node.last_scroll_content_size orelse continue;
                    const inset = if (node.scroll_config) |config| config.policy.inset else scroll.Insets{};
                    var view = if (node.zoom_state) |z| z.view else zoom.View{ .inset = inset };
                    view.y = node.scroll_y;
                    if (node.scroll_flags.horizontal) {
                        view.x = size.w * view.scale - port.w + inset.right;
                    } else view.y = inset.end(size.h * view.scale, port.h);
                    view.clamp(.{ .w = port.w, .h = port.h, .cw = size.w, .ch = size.h });
                    try self.scrollAfterLayout(node, view.x, view.y, to.animated, &items);
                }
            },
        };
        // Resolve after the anchor's frame is final, including anchors
        // declared later in the tree. Parents register before nested popups.
        self.popups_scrolled = false;
        const tree_layout = layout_ran;
        for (self.popups.values()) |*entry| {
            const id = entry.config.id;
            const node = self.getNode(id) orelse continue;
            var frame: [6]f32 = undefined;
            const fixed = entry.config.point != null and entry.config.anchor == 0;
            const hidden = node.parent == null or (!fixed and (!self.measureFrame(entry.config.anchor, &frame) or
                self.windowRoot(self.getNode(entry.config.anchor).?) != self.windowRoot(node)));
            if (hidden != entry.hidden) {
                entry.hidden = hidden;
                try items.append(self.alloc, .{ .hidden = .{ .id = id, .hidden = hidden } });
            }
            if (hidden) {
                entry.menu_room = null;
                continue;
            }
            const anchor: mount.Rect = if (entry.config.point) |at|
                .{ .x = at[0], .y = at[1], .w = at[2], .h = at[3] }
            else
                .{ .x = frame[4], .y = frame[5], .w = frame[2], .h = frame[3] };
            const viewport = self.viewportOf(node);
            const menu_layout = node.choice == .menu and self.layoutMenu(node, entry, anchor, viewport, &mctx, tree_layout);
            if (menu_layout) layout_ran = true;
            const rect = self.taffy.getLayout(node.taffy_id);
            var result = popup.place(entry.config, anchor, .{ .w = rect.w, .h = rect.h }, viewport, node.style.rtl);
            if (entry.config.cover) {
                // Keep the opening alignment stable as the user scrolls or
                // filters the menu. The selected row is a mounted child.
                if (entry.cover_center == null) entry.cover_center = self.selectedCenter(node);
                if (entry.cover_center) |center| {
                    const edge = @max(0, entry.config.margin);
                    result.y = @max(edge, @min(frame[5] + frame[3] / 2 - center, self.viewportOf(node).h - rect.h - edge));
                }
            }
            const changed = entry.position == null or !std.meta.eql(result, entry.position.?);
            if (unchanged and !changed and !menu_layout) continue;
            entry.position = result;
            try self.emitSubtreeDiffs(id, text_engine, &items, &owned_strings, .{ .x = result.x, .y = result.y, .notify = changed }, true);
        }

        if (self.fixed_changed) try self.syncFixed(&items);
        if (self.pins_detached) {
            // Conditional regions can remain alive off-tree. Check only
            // mounted pins once after all moves, including keyed reorders.
            var index = self.sticky_ranges.count();
            while (index > 0) {
                index -= 1;
                const id = self.sticky_ranges.keys()[index];
                const node = self.getNodeMut(id) orelse continue;
                var root = node;
                while (root.parent) |pid| root = self.getNodeMut(pid) orelse break;
                if (root.id == ops.ROOT_ID or self.surfaces.contains(root.id)) continue;
                try items.append(self.alloc, .{ .sticky = .{ .id = id, .range = null } });
                node.pinned = false;
                _ = self.sticky_ranges.swapRemove(id);
            }
            self.pins_detached = false;
        }

        // Portal inserts may precede insertion of their own logical parents.
        // Resolve their window only once the application tree is complete.
        if (self.surfaces.count() != 0) for (items.items) |*item| {
            if (item.* != .insert) continue;
            const child = self.getNode(item.insert.child) orelse continue;
            if (!child.tag.isOverlay()) continue;
            item.insert.portal_root = self.windowRoot(child);
        };
        // Complete after the whole measurement batch, including the last
        // frame of a moving index. Hidden or detached targets also expire.
        var remaining = self.scroll_motions.count();
        while (remaining != 0) {
            remaining -= 1;
            const motion = &self.scroll_motions.values()[remaining];
            if (self.theme.reduce_motion or self.scrollTime() -| motion.start >= ScrollMotion.duration) {
                self.scroll_motions.swapRemoveAt(remaining);
            } else motion.previous = self.scrollTime();
        }
        self.choices_dirty = false;
        if (self.timing) |t| t.diff = t.lap();
        const splitters = try self.splitter_updates.toOwnedSlice(self.alloc);
        errdefer self.alloc.free(splitters);
        const slider_updates = try self.slider_updates.toOwnedSlice(self.alloc);
        errdefer self.alloc.free(slider_updates);
        const items_slice = try items.toOwnedSlice(self.alloc);
        errdefer items = .fromOwnedSlice(items_slice);
        const strings_slice = try owned_strings.toOwnedSlice(self.alloc);
        defer self.markdown_bytes = 0;
        return .{
            .alloc = self.alloc,
            .items = items_slice,
            .status_bar = self.status_bars.changed(self),
            .shader_starts = self.shader_starts,
            .splitters = splitters,
            .sliders = slider_updates,
            .assets = if (self.assets) |store| store.retain() else null,
            .owned_strings = strings_slice,
            .stats = .{
                .deferred_rows = self.deferred_rows,
                .ops_applied = ops_applied,
                .items_emitted = items_slice.len,
                .layout_ran = layout_ran,
                .list_cell_layouts = list_cell_layouts,
                .text_measures = mctx.measure_count,
                .markdown_bytes = self.markdown_bytes,
                .text_measure_cache_hits = mctx.cache_hits,
            },
        };
    }

    fn textMeasureCacheKey(text: []const u8, runs: []const ops.TextRun, font_size: f32, font_bold: bool, paragraph: ops.Paragraph, max_w: ?f32) u128 {
        const fs_bits: u32 = @bitCast(font_size);
        const has_mw: u8 = @intFromBool(max_w != null);
        const q_mw_bits: u32 = if (max_w) |mw| @bitCast(@as(f32, @floor(mw * 4.0) * 0.25)) else 0;
        const bold_byte: u8 = @intFromBool(font_bold);
        const len_u64: u64 = @intCast(text.len);

        var h0 = std.hash.Wyhash.init(0);
        h0.update(text);
        // Tokens, selection and paint do not affect line breaking.
        for (runs) |run| {
            h0.update(std.mem.asBytes(&run.end));
            h0.update(std.mem.asBytes(&@as(u32, run.flags & (11 | 512))));
            h0.update(std.mem.asBytes(&run.features));
            h0.update(&.{run.variant});
            h0.update(std.mem.asBytes(&run.family));
            h0.update(std.mem.asBytes(&run.size));
            h0.update(std.mem.asBytes(&run.line_height));
            h0.update(std.mem.asBytes(&run.tracking));
            h0.update(std.mem.asBytes(&run.baseline_shift));
        }
        if (paragraph.boxes) |pass| for (pass.items()) |*box| box.hash(&h0);
        if (paragraph.hasLayout()) {
            h0.update(std.mem.asBytes(&paragraph.family));
            h0.update(std.mem.asBytes(&paragraph.lines));
            h0.update(std.mem.asBytes(&paragraph.line_height));
            h0.update(std.mem.asBytes(&paragraph.tracking));
            h0.update(std.mem.asBytes(&paragraph.indent));
            h0.update(std.mem.asBytes(&paragraph.features));
            h0.update(&.{ paragraph.mono, @backingInt(paragraph.overflow), paragraph.variant, paragraph.italic, @intFromBool(paragraph.semibold), @backingInt(paragraph.writing) });
        }
        h0.update(std.mem.asBytes(&fs_bits));
        h0.update(&.{ bold_byte, has_mw });
        h0.update(std.mem.asBytes(&q_mw_bits));
        h0.update(std.mem.asBytes(&len_u64));

        var h1 = std.hash.Wyhash.init(0x9e3779b97f4a7c15);
        h1.update(std.mem.asBytes(&len_u64));
        h1.update(std.mem.asBytes(&q_mw_bits));
        h1.update(&.{ has_mw, bold_byte });
        h1.update(std.mem.asBytes(&fs_bits));
        h1.update(text);

        return (@as(u128, h1.final()) << 64) | @as(u128, h0.final());
    }

    pub fn measureFrame(tree: *const Core, id: ops.NodeId, result: *[6]f32) bool {
        var node = tree.getNode(id) orelse return false;
        const f = node.last_frame orelse return false;
        result.* = .{ f.x, f.y, f.w, f.h, f.x, f.y };
        while (true) {
            if (node.style.display == .none) return false;
            // Portals are native children of the window. Their logical
            // owners may be scrolled or offset from the window origin.
            if (node.parent == null) return tree.visibleRoot(node.id);
            if (node.tag.isOverlay() or node.style.position == .fixed) return true;
            const child = node.id;
            const fixed = node.tag == .viewport;
            node = tree.getNode(node.parent orelse return false) orelse return false;
            if (node.tag == .span) continue;
            if (fixed) {
                const bounds = node.last_frame orelse return false;
                result[4] += bounds.x;
                result[5] += bounds.y;
                continue;
            }
            if (node.list_state) |list| {
                for (list.cells.items) |cell| if (cell.node_id == child and cell.hidden) return false;
            }
            const parent = node.last_frame orelse return false;
            if (node.zoom_state) |z| {
                result[4] = result[4] * z.view.scale - z.view.x + z.view.pad_x;
                result[5] = result[5] * z.view.scale + z.view.pad_y;
            } else if (node.scroll_config) |config| result[4] += config.policy.inset.left;
            result[4] += parent.x;
            result[5] += parent.y - node.scroll_y;
        }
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
        const id: ops.NodeId = @intCast(node_ctx);
        const node = mctx.core.getNode(id) orelse return .{};
        if (node.tag == .text or node.tag == .input) {
            const field = node.tag == .input;
            // NSH's FIELD_SAMPLE fixes the intrinsic width at twenty
            // digits. One entry per font, independent of the edit stream.
            const text = if (field) "00000000000000000000" else node.text_content;
            // compute_leaf_layout already subtracts resolved border and
            // padding from definite space, including when width is known.
            const max_w = if (field) null else avail_w;
            const styled = mctx.core.measuredText(node) catch return .{};
            const key = textMeasureCacheKey(text, styled.runs, styled.size, styled.bold, styled.paragraph, max_w);
            if (mctx.core.text_measure_cache.get(key)) |cached| {
                mctx.cache_hits += 1;
                return if (field) fieldSize(cached, known_w, avail_w) else cached;
            }
            mctx.measure_count += 1;
            const measure_start = if (mctx.core.timing != null) trace.now() else 0;
            const sz = mctx.text_engine.measure(text, styled.runs, styled.size, styled.bold, styled.paragraph, max_w);
            if (mctx.core.timing) |t| t.measure += trace.now() -| measure_start;
            if (mctx.core.text_measure_cache.count() >= 4096) {
                mctx.core.text_measure_cache.clearRetainingCapacity();
            }
            mctx.core.text_measure_cache.put(mctx.core.alloc, key, sz) catch {};
            return if (field) fieldSize(sz, known_w, avail_w) else sz;
        }
        return .{};
    }

    fn fieldSize(sample: mount.Size, known: ?f32, available: ?f32) mount.Size {
        return .{ .w = known orelse @min(sample.w, available orelse sample.w), .h = sample.h };
    }

    // IDs are consecutive in preorder. Build each Taffy leaf with its final
    // style, then emit inserts in postorder, just like ordinary JSX. Only the
    // eventual attachment of the root needs to invalidate outer layout.
    fn createTemplate(self: *Core, base: ops.NodeId, nodes: []const ops.Template.Node, as_span: bool, items: *std.ArrayList(mount.MountItem)) !void {
        if (base <= ops.ROOT_ID or nodes.len == 0 or nodes.len > std.math.maxInt(u32) - base)
            return error.InvalidTemplateRange;
        const end = base + nodes.len;
        for (base..end) |id| if (self.getNode(@intCast(id)) != null) return error.TemplateIdCollision;
        try items.ensureUnusedCapacity(self.alloc, nodes.len * 2 - 1);

        for (nodes, 0..) |*src, i| {
            const id = base + @as(u32, @intCast(i));
            const node = (try self.slots.insert(self.alloc, id)).?;
            var initialized = false;
            errdefer if (!initialized) self.slots.remove(self.alloc, id);
            const tag: ops.Tag = if (as_span) .span else if (src.text != null) .text else .view;
            var classes = if (src.classes) |cp| cp.* else null;
            if (src.theme_classes) |source| try self.bindTheme(id, source);
            if (src.theme_classes != null and src.theme_revision != self.theme_revision) {
                classes = try tailwind.parseForNode(self.alloc, src.theme_classes.?, &self.theme, 0, self.viewport.w);
            } else if (classes) |*cp| {
                if (cp.style.gradients.len != 0) cp.style.gradients = try self.alloc.dupe(Node.Stop, cp.style.gradients);
            }
            var inl = if (src.style) |style| style.* else null;
            if (inl) |*decl| {
                errdefer if (classes) |*c| self.alloc.free(c.style.gradients);
                try decl.copyLayers(self.alloc);
            }
            const style = effectiveStyle(classes, inl, if (src.parent) |p| self.getNode(base + p) else null);
            node.* = .{
                .id = id,
                .tag = tag,
                .parent = if (src.parent) |p| base + p else null,
                .taffy_id = if (as_span) 0 else self.taffy.newLeaf(style, id, tag == .text),
                .style = style,
                .inline_style = inl,
                .shadows_dirty = style.shadows.len != 0 or (!style.has_shadows and classes != null and classes.?.shadows.active()),
                .filters_dirty = style.filter_count != 0 or (classes != null and classes.?.drop_shadow.size != .none),
                .gradients_dirty = style.gradients.len != 0 or (classes != null and classes.?.style.gradients.len != 0),
                .class_parsed = classes,
                .interaction = .{ .disabled = src.disabled },
                .events_dirty = inl != null or classes != null or src.disabled,
                .text_dirty = tag == .text,
                .children_dirty = src.children != 0,
            };
            initialized = true;
            if (!as_span and style.environment.bits != 0) {
                try self.env_bindings.put(self.alloc, id, .{ .area = .{}, .keyboard = 0 });
                self.env_dirty = true;
            }
            if (!as_span and style.position == .fixed) try self.addFixed(id);
            if (src.text) |text| {
                node.text_content = try self.alloc.dupe(u8, text);
                if (tag == .text and style.text_transform.active()) try @import("inline_text.zig").Source.apply(self.alloc, node);
            }
            if (src.test_id) |name| try self.setTestId(id, name);
            if (as_span) continue;
            try node.children.ensureTotalCapacityPrecise(self.alloc, src.children);
            items.appendAssumeCapacity(.{ .create = .{ .id = id, .tag = tag } });

            // Finish the path up to the next node's parent.
            const next_parent = if (i + 1 < nodes.len) nodes[i + 1].parent else null;
            var cursor: u32 = @intCast(i);
            while (cursor != next_parent) {
                const parent = nodes[cursor].parent orelse break;
                if (parent >= cursor) return error.InvalidTemplateParent;
                const owner = self.getNodeMut(base + parent).?;
                const child = self.getNodeMut(base + cursor).?;
                try owner.children.append(self.alloc, child.id);
                if (child.rank() != 0) owner.ranked_children += 1;
                items.appendAssumeCapacity(.{ .insert = .{ .parent = owner.id, .child = child.id, .before = if (owner.ranked_children == 0) null else self.stackBefore(owner, child, null) } });
                cursor = parent;
            }
        }
    }

    fn descriptionFor(self: *Core, id: ops.NodeId) !*Description {
        const entry = try self.descriptions.getOrPut(self.alloc, id);
        if (!entry.found_existing) entry.value_ptr.* = .{};
        self.descriptions_dirty = true;
        entry.value_ptr.dirty = true;
        return entry.value_ptr;
    }

    fn appendDescription(self: *const Core, node: *const Node, in_text: bool, include_hidden: bool, out: *std.ArrayList(u8)) !void {
        if (node.tag.isOverlay() or (!include_hidden and node.access.effective().hidden != 0)) return;
        const labelled = node.label.len != 0;
        if (!in_text and (labelled or node.tag == .text) and out.items.len != 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1]))
            try out.append(self.alloc, ' ');
        if (labelled) return out.appendSlice(self.alloc, node.label);
        if (node.children.items.len == 0) {
            if (node.tag == .text) try out.appendSlice(self.alloc, node.text_content);
            if (node.tag == .span) try @import("inline_text.zig").appendCase(out, self.alloc, node.text_content, node.style.text_transform);
        }
        for (node.children.items) |id| {
            const child = self.getNode(id) orelse continue;
            try self.appendDescription(child, in_text or node.tag == .text, include_hidden, out);
        }
    }

    // Native Shell joins the description and activation hint in AXHelp.
    fn helpSeparator(text: []const u8) []const u8 {
        const ends = std.mem.endsWith;
        if (ends(u8, text, "。") or ends(u8, text, "！") or ends(u8, text, "？")) return "";
        if (ends(u8, text, "…")) return " ";
        return switch (text[text.len - 1]) {
            '.', '!', '?' => " ",
            else => ". ",
        };
    }

    fn syncDescriptions(self: *Core) !void {
        var scratch: std.ArrayList(u8) = .empty;
        defer scratch.deinit(self.alloc);
        for (self.descriptions.keys(), self.descriptions.values()) |id, *desc| {
            // Only references can change when unrelated text or the tree changes.
            if (desc.target == 0 and !desc.dirty) continue;
            const node = self.getNodeMut(id) orelse continue;
            scratch.clearRetainingCapacity();
            if (self.getNode(desc.target)) |target| {
                // Detached regions can outlive their presence in the tree.
                var root = target;
                while (root.parent) |pid| root = self.getNode(pid) orelse break;
                if (root.id == ops.ROOT_ID or self.surfaces.contains(root.id))
                    try self.appendDescription(target, false, target.access.effective().hidden != 0, &scratch);
            }
            const text = std.mem.trimEnd(u8, scratch.items, &std.ascii.whitespace);
            const body = if (text.len > 0) text else desc.own;
            // AXHelp joins the two strings. Keep the split point for
            // consumers of the individual semantic properties.
            const body_len = body.len;
            const next = if (desc.hint.len == 0) body else if (body.len == 0) desc.hint else combined: {
                const separator = helpSeparator(body);
                scratch.items.len = text.len;
                if (text.len == 0) try scratch.appendSlice(self.alloc, desc.own);
                try scratch.appendSlice(self.alloc, separator);
                try scratch.appendSlice(self.alloc, desc.hint);
                break :combined scratch.items;
            };
            if (std.mem.eql(u8, desc.resolved, next)) {
                desc.description_len = body_len;
                desc.dirty = false;
                continue;
            }
            const copy = try self.alloc.dupe(u8, next);
            desc.description_len = body_len;
            self.alloc.free(desc.resolved);
            desc.resolved = copy;
            desc.dirty = false;
            node.description_dirty = true;
            node.events_dirty = true;
        }
        self.descriptions_dirty = false;
    }

    // Taffy, focus and accessibility retain logical child order. Only the
    // mount stream sees the stable ordering by (zIndex, logical position).
    // The common case needs no sibling scan, allocation or sort.
    fn addFixed(self: *Core, id: ops.NodeId) !void {
        try self.fixed_views.put(self.alloc, id, 0);
        self.fixed_changed = true;
    }

    // Like nsh-core overlay::sync_fixed, attach fixed boxes to the window
    // after structural changes. Keep their logical parents and disposal
    // scopes. Taffy still owns their static position and viewport sizing.
    fn syncFixed(self: *Core, items: *std.ArrayList(mount.MountItem)) !void {
        for (self.fixed_views.keys(), self.fixed_views.values()) |id, *mounted| {
            var root = self.getNode(id) orelse continue;
            while (root.parent) |pid| root = self.getNode(pid) orelse break;
            const target = if (root.id != id and (root.id == ops.ROOT_ID or self.surfaces.contains(root.id))) root.id else 0;
            if (target == 0) {
                if (mounted.* != 0) try items.append(self.alloc, .{ .remove = .{ .parent = mounted.*, .id = id } });
            } else if (mounted.* != target) {
                try items.append(self.alloc, .{ .insert = .{ .parent = target, .child = id, .before = null } });
            }
            mounted.* = target;
        }
        self.fixed_changed = false;
    }

    fn stackBefore(self: *const Core, parent: *const Node, child: *const Node, before: ?ops.NodeId) ?ops.NodeId {
        if (child.tag.isOverlay()) return before;
        const z = child.rank();
        var candidate: ?ops.NodeId = null;
        var best: i64 = std.math.maxInt(i64);
        var after = false;
        for (parent.children.items) |id| {
            if (id == child.id) {
                after = true;
                continue;
            }
            const sibling = self.getNode(id) orelse continue;
            if (sibling.tag.isOverlay()) continue;
            const rank = sibling.rank();
            if (rank == z and after) return id;
            if (rank > z and (candidate == null or rank < best)) {
                candidate = id;
                best = rank;
            }
        }
        return candidate;
    }

    fn applyOp(self: *Core, op: *ops.Op, items: *std.ArrayList(mount.MountItem), owned_strings: *std.ArrayList([]u8)) !void {
        if (self.descriptions.count() != 0) switch (op.*) {
            .insert, .remove, .delete, .set_text, .set_label => self.descriptions_dirty = true,
            .set_accessibility => |a| if (a.field == .hidden or a.field == .importance) {
                self.descriptions_dirty = true;
            },
            else => {},
        };
        switch (op.*) {
            .editor => |update| {
                const node = self.getNode(update.id) orelse return;
                // TextKit clients share ordered commands. Only editors accept replacement text.
                if (node.tag != .editor and (update.value or (node.tag != .text and node.tag != .input))) return;
                const copy = try self.alloc.dupe(u8, update.data);
                owned_strings.append(self.alloc, copy) catch |err| {
                    self.alloc.free(copy);
                    return err;
                };
                try items.append(self.alloc, .{ .editor = .{ .id = update.id, .value = update.value, .data = copy } });
            },
            .component => |update| {
                const node = self.getNodeMut(update.id) orelse return;
                if (update.kind == .shader_transition or update.kind == .navigation_shader) self.shader_starts = true;
                if (update.kind == .native and std.mem.eql(u8, update.data, "nsh/Video")) {
                    node.video = true;
                    node.image_dirty = true;
                }
                // Keep changes ordered with create/delete, including a staged
                // reload that reuses the same node IDs. No layout invalidation.
                const copy = try self.alloc.dupe(u8, update.data);
                owned_strings.append(self.alloc, copy) catch |err| {
                    self.alloc.free(copy);
                    return err;
                };
                try items.append(self.alloc, .{ .component = .{ .id = update.id, .kind = update.kind, .ready_token = update.ready_token, .data = copy } });
            },
            .create_template => |t| try self.createTemplate(t.id, t.template.nodes, t.as_span, items),
            .create => |c| {
                const created = try self.slots.insert(self.alloc, c.id) orelse return;
                if (c.tag == .span) {
                    created.* = .{ .id = c.id, .tag = .span, .taffy_id = 0 };
                    return;
                }
                const default_style = ops.Style{};
                const has_measure = (c.tag == .text or c.tag == .input);
                if (c.tag == .scroll) {
                    const outer_tid = self.taffy.newLeafWithOverflowY(default_style, c.id, false, 2);
                    const inner_style = ops.Style{
                        .flex_grow = 1,
                        .width = .{ .percent = 1.0 },
                        .flex_shrink = 0,
                        .flex_direction = .column,
                    };
                    const inner_tid = self.taffy.newLeaf(inner_style, c.id, false);
                    self.taffy.setChildren(outer_tid, &.{inner_tid});
                    created.* = .{
                        .id = c.id,
                        .tag = c.tag,
                        .taffy_id = outer_tid,
                        .scroll_content_taffy_id = inner_tid,
                        .style = default_style,
                    };
                } else if (c.tag == .list) {
                    const list = self.alloc.create(list_mod.ListState) catch |err| {
                        self.slots.remove(self.alloc, c.id);
                        return err;
                    };
                    list.* = .{};
                    const outer_tid = self.taffy.newLeafWithOverflowY(default_style, c.id, false, 2);
                    created.* = .{
                        .id = c.id,
                        .tag = c.tag,
                        .taffy_id = outer_tid,
                        .list_state = list,
                        .style = default_style,
                    };
                } else {
                    const tid = self.taffy.newLeaf(default_style, c.id, has_measure);
                    created.* = .{
                        .id = c.id,
                        .tag = c.tag,
                        .taffy_id = tid,
                        .slot_holder = c.slot_holder,
                        .style = default_style,
                        .text_dirty = (c.tag == .text),
                        .input_style_dirty = (c.tag == .input),
                    };
                }
                if (c.tag == .image) {
                    const image = try self.alloc.create(Node.Image);
                    image.* = .{};
                    created.image = image;
                }
                try items.append(self.alloc, .{ .create = .{ .id = c.id, .tag = c.tag } });
            },
            .insert => |ins| {
                if (self.env_bindings.count() != 0 and (self.safe_roots.count() != 0 or self.clears_keyboard.count() != 0)) self.env_dirty = true;
                if (self.status_bars.nodes.count() != 0) self.status_bars.dirty = true;
                self.choices_dirty = true;
                const child = self.getNodeMut(ins.child) orelse return;
                const parent = self.getNodeMut(ins.parent) orelse return;
                const in_text = parent.tag == .text or parent.tag == .span;
                if (child.tag == .span and !in_text) return;
                if (in_text and child.tag != .span and child.tag != .view and child.tag != .image) return;
                if (child.focus_within) self.focus_moved = true;
                // Detach from old parent if already mounted.
                if (child.parent) |old_pid| {
                    if (self.getNodeMut(old_pid)) |old_p| {
                        old_p.unlink(child);
                        if (old_p.tag == .span or old_p.tag == .text) self.dirtyParagraph(old_pid);
                    }
                }
                if (child.parent != ins.parent and (child.spaced or child.tag == .region)) {
                    var owner = parent;
                    while (owner.tag == .region) owner = self.getNodeMut(owner.parent orelse break) orelse break;
                    owner.space_dirty = true;
                }
                child.parent = ins.parent;
                if (self.fixed_views.count() != 0) {
                    self.fixed_changed = true;
                    if (self.fixed_views.getPtr(child.id)) |root| root.* = 0;
                    if (ins.parent == ops.ROOT_ID or self.surfaces.contains(ins.parent)) {
                        for (self.fixed_views.values()) |*root| if (root.* == ins.parent) {
                            root.* = 0;
                        };
                    }
                }
                if (inheritsChange(child, parent))
                    try self.applyEffectiveStyle(ins.child, items);
                if (parent.list_state) |ls| {
                    if (child.tag == .viewport) ls.scrollbar = child.id;
                }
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
                if (in_text) {
                    if (child.rank() != 0) parent.ranked_children += 1;
                    return self.dirtyParagraph(ins.parent);
                }
                child.attached_to = 0;
                parent.children_dirty = true;
                self.markLayoutDirtyForNode(ins.parent);
                if (child.rank() != 0) parent.ranked_children += 1;
                try items.append(self.alloc, .{ .insert = .{ .parent = ins.parent, .child = ins.child, .before = if (parent.ranked_children == 0) ins.before else self.stackBefore(parent, child, ins.before) } });
            },
            .remove => |rem| {
                if (self.env_bindings.count() != 0 and (self.safe_roots.count() != 0 or self.clears_keyboard.count() != 0)) self.env_dirty = true;
                if (self.status_bars.nodes.count() != 0) self.status_bars.dirty = true;
                self.choices_dirty = true;
                const node = self.getNodeMut(rem.id) orelse return;
                if (node.focus_within) self.focus_moved = true;
                if (node.parent) |pid| {
                    if (self.getNodeMut(pid)) |p| {
                        p.unlink(node);
                    }
                    node.parent = null;
                    if (self.fixed_views.count() != 0) self.fixed_changed = true;
                    if (self.sticky_ranges.count() != 0) self.pins_detached = true;
                    if (inheritsChange(node, null)) try self.applyEffectiveStyle(rem.id, items);
                    if (self.getNode(pid)) |parent| {
                        if (parent.tag == .text or parent.tag == .span) return self.dirtyParagraph(pid);
                    }
                    self.markLayoutDirtyForNode(pid);
                    try items.append(self.alloc, .{ .remove = .{ .id = rem.id, .parent = pid } });
                }
            },
            .delete => |del| {
                self.choices_dirty = true;
                const node = self.getNodeMut(del.id) orelse return;
                if (node.pinned) _ = self.sticky_ranges.swapRemove(del.id);
                if (node.style.position == .fixed) _ = self.fixed_views.swapRemove(del.id);
                if (self.focus_id == del.id) {
                    self.focus_id = null;
                    self.focus_moved = true;
                }
                if (self.descriptions.fetchSwapRemove(del.id)) |entry| entry.value.deinit(self.alloc);
                if (node.parent == null) _ = self.surfaces.swapRemove(del.id);
                if (self.test_ids != null) try self.setTestId(del.id, "");
                if (self.themed.count() != 0) try self.bindTheme(del.id, null);
                // Copy child ids before recursive delete.
                const children_copy = try self.alloc.dupe(ops.NodeId, node.children.items);
                defer self.alloc.free(children_copy);
                for (children_copy) |cid| {
                    var remove = ops.Op{ .delete = .{ .id = cid } };
                    try self.applyOp(&remove, items, owned_strings);
                }
                if (self.getNodeMut(del.id)) |n| {
                    const parent_id_opt = n.parent;
                    if (parent_id_opt) |pid| {
                        if (self.getNodeMut(pid)) |p| {
                            p.unlink(n);
                        }
                    }
                    if (n.scroll_content_taffy_id) |ctid| {
                        self.taffy.remove(ctid);
                    }
                    if (n.tag == .span) {
                        n.deinit(self.alloc);
                        self.slots.remove(self.alloc, del.id);
                        if (parent_id_opt) |pid| self.dirtyParagraph(pid);
                        return;
                    }
                    if (n.has_boxes) self.freeBoxes(n);
                    if (parent_id_opt) |pid| if (self.getNode(pid)) |parent| {
                        if (parent.tag == .span or parent.tag == .text) self.dirtyParagraph(pid);
                    };
                    if (n.list_state) |ls| self.detachParentList(del.id, ls);
                    self.taffy.remove(n.taffy_id);
                    if (n.tag == .list) self.list_cells_dirty = true;
                    if (n.scroll_config) |config| config.cancel(&self.tasks);
                    _ = self.scroll_motions.swapRemove(del.id);
                    if (self.clears_keyboard.count() != 0 and self.clears_keyboard.remove(del.id)) self.env_dirty = true;
                    if (self.safe_roots.count() != 0 and self.safe_roots.remove(del.id)) self.env_dirty = true;
                    if (n.style.environment.bits != 0) _ = self.env_bindings.swapRemove(del.id);
                    if (self.status_bars.nodes.count() != 0) try self.status_bars.set(self.alloc, del.id, null);
                    if (self.title_bars.count() != 0) _ = self.title_bars.swapRemove(del.id);
                    if (n.tag == .popup or n.tag == .overlay) _ = self.popups.orderedRemove(del.id);
                    n.deinit(self.alloc);
                    self.slots.remove(self.alloc, del.id);
                    if (parent_id_opt) |pid| {
                        self.markLayoutDirtyForNode(pid);
                    } else {
                        self.layout_dirty = true;
                    }
                    try items.append(self.alloc, .{ .delete = .{ .id = del.id } });
                }
            },
            .set_style => |*ss| {
                const node = self.getNodeMut(ss.id) orelse return;
                // pushOp already took an owned copy of the borrowed JS style.
                // Move its sparse data into the node once. Keep the previous
                // declaration alive until the effective diff has read it.
                const prior = node.inline_style;
                defer if (prior) |old| old.freeLayers(self.alloc);
                const clip = if (prior) |old| old.clip_path else null;
                if (clip != ss.style.clip_path and (clip == null or ss.style.clip_path == null or !std.meta.eql(clip.?.*, ss.style.clip_path.?.*))) node.clip_dirty = true;
                if (node.style.has_filters != ss.style.has_filters or node.style.filter_count != ss.style.filter_count or
                    !std.mem.eql(u8, std.mem.sliceAsBytes(node.style.filters[0..node.style.filter_count]), std.mem.sliceAsBytes(ss.style.filters[0..ss.style.filter_count]))) node.filters_dirty = true;
                const layers = if (prior) |old| old.shadows else &.{};
                const stops = if (prior) |old| old.gradients else &.{};
                if (node.style.has_shadows != ss.style.has_shadows or !std.mem.eql(u8, std.mem.sliceAsBytes(layers), std.mem.sliceAsBytes(ss.style.shadows)))
                    node.shadows_dirty = true;
                if (node.style.mask_count != ss.style.mask_count or node.style.has_gradients != ss.style.has_gradients or !std.mem.eql(u8, std.mem.sliceAsBytes(stops), std.mem.sliceAsBytes(ss.style.gradients)))
                    node.gradients_dirty = true;
                node.inline_style = ss.style;
                ss.style = .{};
                try self.applyEffectiveStyle(ss.id, items);
            },
            .set_class => |sc| {
                const node = self.getNodeMut(sc.id) orelse return;
                const parsed = try tailwind.parseForNode(self.alloc, sc.class_name, &self.theme, 0, self.viewport.w);
                if (parsed.uses_theme or self.themed.count() != 0) {
                    errdefer self.alloc.free(parsed.style.gradients);
                    try self.bindTheme(sc.id, if (parsed.uses_theme) sc.class_name else null);
                }
                const old_space = if (node.class_parsed) |*c| c.space else tailwind.Space{};
                if (!std.meta.eql(old_space, parsed.space)) {
                    node.children_dirty = true;
                    node.space_dirty = true;
                }
                node.setClasses(self.alloc, parsed);
                try self.applyEffectiveStyle(sc.id, items);
            },
            .set_state_style => |st_op| {
                const node = self.getNodeMut(st_op.id) orelse return;
                try node.setStateStyle(self.alloc, st_op.slot, st_op.state_style);
                node.visual_dirty = true;
                node.events_dirty = true;
            },
            .set_text => |st| {
                const node = self.getNodeMut(st.id) orelse return;
                const raw = node.untransformed;
                const changed = !std.mem.eql(u8, if (raw) |s| s.bytes else node.text_content, st.text);
                if (!changed and std.mem.eql(u8, std.mem.sliceAsBytes(if (raw) |s| s.runs else node.text_runs), std.mem.sliceAsBytes(st.runs))) return;
                if (raw != null) @import("inline_text.zig").Source.restore(self.alloc, node);
                const runs = try self.alloc.dupe(ops.TextRun, st.runs);
                if (changed) {
                    errdefer self.alloc.free(runs);
                    const content = try self.alloc.dupe(u8, st.text);
                    self.alloc.free(node.text_content);
                    node.text_content = content;
                }
                self.alloc.free(node.text_runs);
                node.text_runs = runs;
                if (node.tag == .span) return self.dirtyParagraph(st.id);
                if (node.style.text_transform.active()) try @import("inline_text.zig").Source.apply(self.alloc, node);
                node.text_dirty = true;
                self.taffy.markDirty(node.taffy_id);
                self.markLayoutDirtyForNode(st.id);
            },
            .component_size => |size| {
                const node = self.getNodeMut(size.id) orelse return;
                if (node.tag != .view or !std.math.isFinite(size.width) or !std.math.isFinite(size.height)) return;
                const next = mount.Size{ .w = @max(0, size.width), .h = @max(0, size.height) };
                if (std.meta.eql(node.intrinsic_size, next)) return;
                node.intrinsic_size = next;
                try self.applyEffectiveStyle(size.id, items);
            },
            .image_effect => |effect| {
                const node = self.getNodeMut(effect.id) orelse return;
                const image = node.image orelse return;
                const value = if (effect.value) |v| if (std.math.isFinite(v)) @max(0, v) else null else null;
                switch (effect.kind) {
                    .blur => {
                        if (image.blur == (value orelse 0)) return;
                        image.blur = value orelse 0;
                    },
                    .fade => {
                        if (image.fade == value) return;
                        image.fade = value;
                    },
                }
                node.image_dirty = true;
            },
            .set_image => |si| {
                const node = self.getNodeMut(si.id) orelse return;
                const image = node.image orelse return;
                if (si.src) |src| {
                    const w = if (std.math.isFinite(si.width)) @max(0, si.width) else 0;
                    const h = if (std.math.isFinite(si.height)) @max(0, si.height) else 0;
                    if (w != node.intrinsic_size.w or h != node.intrinsic_size.h) {
                        node.intrinsic_size = .{ .w = w, .h = h };
                        try self.applyEffectiveStyle(si.id, items);
                    }
                    if (!std.mem.eql(u8, image.src, src)) {
                        const next = try self.alloc.dupe(u8, src);
                        self.alloc.free(image.src);
                        image.src = next;
                        image.settled = false;
                        try self.beginImage(node, false);
                        node.image_revision +%= 1;
                        if (node.image_revision == 0) node.image_revision = 1;
                        node.image_pending = src.len != 0;
                        node.image_dirty = true;
                    }
                }
                if (si.fit) |fit| {
                    if (image.fit != fit) {
                        image.fit = fit;
                        node.image_position_dirty = true;
                    }
                }
            },
            .set_input_value => |sv| {
                const node = self.getNodeMut(sv.id) orelse return;
                if (std.mem.eql(u8, node.input_value, sv.value)) {
                    node.input_has_value = true;
                    return;
                }
                const next = try self.alloc.dupe(u8, sv.value);
                node.input_has_value = true;
                if (node.input_value.len > 0) self.alloc.free(node.input_value);
                node.input_value = next;
                node.input_value_dirty = true;
            },
            .set_input_placeholder => |sp| {
                const node = self.getNodeMut(sp.id) orelse return;
                if (node.image) |image| {
                    if (std.mem.eql(u8, image.placeholder, sp.text)) return;
                    const next = try self.alloc.dupe(u8, sp.text);
                    self.alloc.free(image.placeholder);
                    image.placeholder = next;
                    try self.beginImage(node, true);
                    node.image_dirty = true;
                    return;
                }
                if (std.mem.eql(u8, node.input_placeholder, sp.text)) return;
                const next = try self.alloc.dupe(u8, sp.text);
                self.alloc.free(node.input_placeholder);
                node.input_placeholder = next;
                node.input_placeholder_dirty = true;
            },
            .gesture => |change| {
                const node = self.getNodeMut(change.id) orelse return;
                if (node.gestures == null) {
                    node.gestures = try self.alloc.create(@import("gesture.zig").Config);
                    node.gestures.?.* = .{};
                }
                if (node.gestures.?.update(change)) node.gestures_dirty = true;
            },
            .font_scale => |scale| {
                if (scale == self.font_scale) return;
                const before = self.font_scale;
                self.font_scale = scale;
                var scaled_nodes = self.slots.iterator();
                while (scaled_nodes.next()) |node| {
                    if (node.tag != .text and node.tag != .input) continue;
                    if (node.fit) |fit| if (fit.multiplier(before) == fit.multiplier(scale)) continue;
                    self.invalidateTextMetrics(node);
                }
            },
            .text_fit => |setting| {
                const node = self.getNodeMut(setting.id) orelse return;
                if (node.tag != .text and node.tag != .input) return;
                if (node.fit == null) {
                    if (setting.value <= 0) return;
                    node.fit = try self.alloc.create(text_fit.Fit);
                    node.fit.?.* = .{};
                }
                const fit = node.fit.?;
                const prev = fit.*;
                switch (setting.field) {
                    .minimum => fit.minimum = std.math.clamp(setting.value, 0, 1),
                    .enabled => fit.enabled = setting.value != 0,
                    .fixed => fit.fixed = setting.value != 0,
                    .maximum => fit.maximum = @max(0, setting.value),
                }
                if (fit.multiplier(self.font_scale) != prev.multiplier(self.font_scale)) self.invalidateTextMetrics(node);
                if (fit.enabled != prev.enabled or (fit.enabled and fit.minimum != prev.minimum)) node.text_dirty = true;
            },
            .input_config => |update| {
                const node = self.getNodeMut(update.id) orelse return;
                if (node.tag != .input) return;
                if (node.input_config == null) {
                    if (std.meta.eql(update.value, ops.input.Config{})) return;
                    node.input_config = try self.alloc.create(ops.input.Config);
                    node.input_config.?.* = .{};
                }
                if (node.input_config.?.set(update)) switch (update.field) {
                    .masked, .caret, .selectTextOnFocus, .selectedRange => node.input_config_dirty = true,
                    else => {},
                };
            },
            .set_input_max_length => |ml| {
                const node = self.getNodeMut(ml.id) orelse return;
                if (node.input_max_length != ml.max_length) {
                    node.input_max_length = ml.max_length;
                    node.input_max_length_dirty = true;
                }
            },
            .clears_keyboard => |cmd| {
                if (self.getNode(cmd.id) == null) return;
                if (cmd.enabled) {
                    const entry = try self.clears_keyboard.getOrPut(self.alloc, cmd.id);
                    if (!entry.found_existing) self.env_dirty = true;
                } else if (self.clears_keyboard.remove(cmd.id)) self.env_dirty = true;
            },
            .safe_insets => |update| {
                if (self.getNode(update.id) == null) return;
                const entry = try self.safe_roots.getOrPut(self.alloc, update.id);
                if (!entry.found_existing or !std.meta.eql(entry.value_ptr.*, update.edges)) {
                    entry.value_ptr.* = update.edges;
                    self.env_dirty = true;
                }
            },
            .status_bar => |update| {
                if (self.getNode(update.id) != null) try self.status_bars.set(self.alloc, update.id, update.value);
            },
            .title_bar => |update| {
                const node = self.getNode(update.id) orelse return;
                if (update.area.left == 0 and update.area.right == 0) {
                    if (!self.title_bars.swapRemove(update.id)) return;
                    self.taffy.setStyle(node.taffy_id, node.style);
                } else {
                    const slot = try self.title_bars.getOrPut(self.alloc, update.id);
                    if (!slot.found_existing) slot.value_ptr.* = .{};
                    slot.value_ptr.area = update.area;
                }
                self.layout_dirty = true;
            },
            .snap_margin => |value| {
                if (self.snap_margin == value) return;
                self.snap_margin = value;
                for (self.popups.values()) |*entry| if (entry.default_margin) {
                    entry.config.margin = value;
                    self.layout_dirty = true;
                };
            },
            .popup => |config| {
                const node = self.getNode(config.id) orelse return;
                if (node.tag != .popup and node.tag != .overlay) return;
                if (node.tag == .overlay and config.anchor == 0 and config.point == null) {
                    if (self.popups.fetchOrderedRemove(config.id)) |old| {
                        if (old.value.hidden) try items.append(self.alloc, .{ .hidden = .{ .id = config.id, .hidden = false } });
                        self.layout_dirty = true;
                    }
                    return;
                }
                const slot = try self.popups.getOrPut(self.alloc, config.id);
                const margin = if (config.margin < 0) self.snap_margin else config.margin;
                if (!slot.found_existing or slot.value_ptr.config.margin != margin) self.layout_dirty = true;
                if (slot.found_existing) slot.value_ptr.config = config else slot.value_ptr.* = .{ .config = config };
                slot.value_ptr.default_margin = config.margin < 0;
                slot.value_ptr.config.margin = margin;
            },
            .splitter => |handle| try self.splitter_updates.append(self.alloc, handle),
            .slider => |update| {
                const node = self.getNodeMut(update.id) orelse return;
                if (node.slider_state) |state| {
                    state.configure(update.spec);
                } else {
                    const state = try self.alloc.create(slider.State);
                    state.* = slider.State.init(update.spec);
                    node.slider_state = state;
                }
            },
            .data_flags => |update| {
                const node = self.getNodeMut(update.id) orelse return;
                if (node.data_flags == update.flags) return;
                node.data_flags = update.flags;
                node.visual_dirty = true;
            },
            .slider_part => |part| {
                const node = self.getNodeMut(part.id) orelse return;
                node.slider_part = part.role;
                if (node.parent) |pid| {
                    if (self.getNodeMut(pid)) |parent| parent.children_dirty = true;
                    self.markLayoutDirtyForNode(pid);
                }
            },
            .describe_by => |link| {
                if (self.getNode(link.id) == null or (link.target == 0 and !self.descriptions.contains(link.id))) return;
                (try self.descriptionFor(link.id)).target = link.target;
            },
            .set_label => |op_label| {
                const node = self.getNodeMut(op_label.id) orelse return;
                if (op_label.kind == .inline_copy or op_label.kind == .choice_value or op_label.kind == .ax_actions or op_label.kind == .ax_value) {
                    const value = try self.alloc.dupe(u8, op_label.text);
                    owned_strings.append(self.alloc, value) catch |err| {
                        self.alloc.free(value);
                        return err;
                    };
                    try items.append(self.alloc, if (op_label.kind == .inline_copy)
                        .{ .inline_copy = .{ .id = op_label.id, .text = value } }
                    else if (op_label.kind == .choice_value)
                        .{ .choice_value = .{ .id = op_label.id, .text = value } }
                    else
                        .{ .accessibility_data = .{ .id = op_label.id, .actions = op_label.kind == .ax_actions, .json = value } });
                    return;
                }
                if (op_label.kind == .description or op_label.kind == .hint) {
                    const desc = try self.descriptionFor(op_label.id);
                    const field = if (op_label.kind == .hint) &desc.hint else &desc.own;
                    if (std.mem.eql(u8, field.*, op_label.text)) return;
                    const next = try self.alloc.dupe(u8, op_label.text);
                    self.alloc.free(field.*);
                    field.* = next;
                    return;
                }
                if (std.mem.eql(u8, node.label, op_label.text)) return;
                const copy = try self.alloc.dupe(u8, op_label.text);
                self.alloc.free(node.label);
                node.label = copy;
                node.events_dirty = true;
                node.label_dirty = true;
            },
            .haptic => |h| try items.append(self.alloc, .{ .haptic = h }),
            .key_capture => |cmd| {
                if (self.getNode(cmd.id) == null) return;
                try items.append(self.alloc, .{ .key_capture = cmd });
                op.key_capture.strokes = &.{};
            },
            .ref_command => |cmd| {
                if (self.getNode(cmd.id) != null) try items.append(self.alloc, .{ .ref_command = cmd });
            },
            .request_focus => |req| {
                if (self.getNode(req.id) == null) return;
                if (self.test_ids != null) {
                    if (!req.focused) {
                        const focused = if (self.test_focus_request) |pending| pending.id else self.focus_id orelse return;
                        if (req.id != ops.ROOT_ID and req.id != focused) return;
                        if (req.id == ops.ROOT_ID and (self.getNode(focused) orelse return).tag != .input) return;
                    }
                    self.test_focus_request = req;
                } else try items.append(self.alloc, .{ .request_focus = req });
            },
            .press_delay => |delay| {
                const node = self.getNodeMut(delay.id) orelse return;
                node.press_delay = delay.ms;
                node.events_dirty = true;
            },
            .set_hit_slop => |slop| {
                const node = self.getNodeMut(slop.id) orelse return;
                (try node.hitArea(self.alloc)).slop = slop.sides;
                try items.append(self.alloc, .{ .hit_slop = slop });
            },
            .set_accessibility => |opt| {
                const node = self.getNodeMut(opt.id) orelse return;
                const value = switch (opt.field) {
                    inline else => |field| &@field(node.access, @tagName(field)),
                };
                if (value.* == opt.value) return;
                value.* = opt.value;
                node.events_dirty = true;
            },
            .set_selectable => |opt| {
                const node = self.getNodeMut(opt.id) orelse return;
                if (node.selectable == opt.enabled) return;
                node.selectable = opt.enabled;
                node.visual_dirty = true;
            },
            .set_macos_backdrop => |opt| {
                const node = self.getNodeMut(opt.id) orelse return;
                if (std.meta.eql(node.macos_backdrop, opt.spec)) return;
                node.macos_backdrop = opt.spec;
                node.visual_dirty = true;
            },
            .set_window_parts => |opt| {
                const node = self.getNodeMut(opt.id) orelse return;
                if (node.event_mask.window == opt.parts) return;
                node.event_mask.window = opt.parts;
                node.events_dirty = true;
            },
            .set_choice => |opt| {
                const node = self.getNodeMut(opt.id) orelse return;
                if (node.choice == opt.role) return;
                if ((node.choice == .indicator) != (opt.role == .indicator)) {
                    if (node.parent) |pid| {
                        if (self.getNodeMut(pid)) |parent| parent.children_dirty = true;
                        self.markLayoutDirtyForNode(pid);
                    }
                }
                if (opt.role.focusable() or node.choice.focusable()) node.setLinks(.{ .entry = @intFromBool(opt.role.focusable()) });
                node.choice = opt.role;
                self.choices_dirty = true;
                node.events_dirty = true;
            },
            .set_disabled => |sd| {
                const node = self.getNodeMut(sd.id) orelse return;
                if (node.interaction.disabled != sd.disabled) {
                    node.interaction.disabled = sd.disabled;
                    if (sd.disabled) if (node.slider_state) |state| {
                        state.drag = .{};
                        state.shown = state.base;
                        state.dirty = true;
                    };
                    self.choices_dirty = true;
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
                    inline .key_down, .key_up => |kind| {
                        const flag = &node.actions;
                        if (@field(flag.*, @tagName(kind)) == li.enabled) return;
                        @field(flag.*, @tagName(kind)) = li.enabled;
                        const mask = @as(u8, @intFromBool(flag.key_down)) | (@as(u8, @intFromBool(flag.key_up)) << 1);
                        try items.append(self.alloc, .{ .key_listeners = .{ .id = li.id, .mask = mask } });
                        return;
                    },
                    .selection_change => {
                        if (node.selection_listener == li.enabled) return;
                        node.selection_listener = li.enabled;
                        node.visual_dirty = true;
                        return;
                    },
                    .drag_start, .drag_end, .momentum_start, .momentum_end, .scroll_end, .refresh => {
                        const phase: ops.ScrollPhase = @fromBackingInt(@intCast(@backingInt(li.event) - @backingInt(ops.EventKind.drag_start)));
                        if (li.enabled) node.scroll_flags.phases |= phase.mask() else node.scroll_flags.phases &= ~phase.mask();
                    },
                    .prefetch => if (node.list_state) |ls| {
                        ls.prefetch = li.enabled;
                        ls.prefetched = .{};
                    },
                    inline .press_down, .press_up, .focus, .blur, .ax_action, .long_press => |kind| @field(node.actions, @tagName(kind)) = li.enabled,
                    .input_change => node.event_mask.input_change = li.enabled,
                    .scroll => {
                        node.event_mask.scroll = li.enabled;
                        if (!li.enabled) if (node.scroll_config) |config| config.cancel(&self.tasks);
                    },
                    .observe_scroll => {
                        node.scroll_flags.observed = li.enabled;
                        if (li.enabled and node.last_frame != null) try self.queueMetrics(node);
                    },
                    .hide_bar => node.scroll_flags.hide_bar = li.enabled,
                    .horizontal => {
                        if (node.scroll_content_taffy_id == null and node.list_state == null) return;
                        if (node.scroll_flags.horizontal == li.enabled) return;
                        node.scroll_flags.horizontal = li.enabled;
                        if (node.zoom_state == null) {
                            node.zoom_state = try self.alloc.create(zoom.Controller);
                            node.zoom_state.?.* = .{ .view = .{ .y = node.scroll_y } };
                        }
                        node.zoom_state.?.dirty = true;
                        if (node.list_state) |ls| {
                            ls.setHorizontal(li.enabled);
                            self.layout_dirty = true;
                        } else {
                            self.styleScroll(node, node.scroll_content_taffy_id.?, node.style);
                            self.markLayoutDirtyForNode(node.id);
                        }
                    },
                    .submit => node.event_mask.submit = li.enabled,
                    .keep_focus => node.event_mask.keep_focus = li.enabled,
                    .auto_focus => node.event_mask.auto_focus = li.enabled,
                    .touch => node.event_mask.touch = li.enabled,
                    .hint => node.event_mask.hint = li.enabled,
                    .context_menu => node.event_mask.context_menu = li.enabled,
                    .mouse_enter => node.event_mask.mouse.enter = li.enabled,
                    .mouse_move => node.event_mask.mouse.move = li.enabled,
                    .mouse_leave => node.event_mask.mouse.leave = li.enabled,
                    .mouse_up => node.event_mask.mouse.up = li.enabled,
                    .image_load => node.event_mask.image_load = li.enabled,
                    .file_drop => node.event_mask.file_drop = li.enabled,
                    inline .focus_in, .focus_out => |kind| @field(node, @tagName(kind)) = li.enabled,
                    inline .key_press, .caret_move, .wheel => |kind| @field(node.input_observers, @tagName(kind)) = li.enabled,
                    .composition => node.event_mask.input.composition = li.enabled,
                    .read_only => node.event_mask.input.read_only = li.enabled,
                    .paste => node.event_mask.input.paste = li.enabled,
                    .report_paste => node.event_mask.input.report_paste = li.enabled,
                    .multiline => node.event_mask.input.multiline = li.enabled,
                    .input_size => {
                        node.event_mask.input.size = li.enabled;
                        if (!li.enabled) {
                            if (node.list_state) |ls| ls.reported_size = null;
                        }
                    },
                    .no_correct => node.event_mask.input.no_correct = li.enabled,
                    .blur_submit => node.event_mask.input.blur_submit = li.enabled,
                    .text_layout => {
                        if (node.text_listener != li.enabled) {
                            node.text_listener = li.enabled;
                            if (li.enabled) node.text_dirty = true;
                        }
                        return;
                    },
                    .layout => node.event_mask.layout = li.enabled,
                }
                node.events_dirty = true;
            },
            .scroll_config => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                if (node.tag != .scroll and node.tag != .list) return;
                if (node.scroll_config == null) {
                    node.scroll_config = try self.alloc.create(scroll.Config);
                    node.scroll_config.?.* = .{};
                }
                const config = node.scroll_config.?;
                if (cmd.field == .contentOffset) {
                    if (config.initial) return;
                    config.initial = true;
                    if (node.list_state) |ls| {
                        ls.initial_offset = cmd.vector;
                        ls.initial = .{ .pixel = ls.orient(cmd.vector).top };
                        self.list_cells_dirty = true;
                    } else {
                        if (node.zoom_state == null and cmd.vector.left != 0) {
                            node.zoom_state = try self.alloc.create(zoom.Controller);
                            node.zoom_state.?.* = .{ .view = .{ .y = node.scroll_y } };
                        }
                        if (node.zoom_state) |z| z.pending_x = cmd.vector.left;
                        node.pending_y = cmd.vector.top;
                    }
                    return;
                }
                try config.set(self.alloc, &self.tasks, cmd);
                if (cmd.field == .contentInset) {
                    if (node.list_state) |ls| {
                        ls.inset = ls.orient(config.policy.inset);
                        if (node.last_frame == null and ls.initial == null) ls.scroll_offset_y = -ls.inset.top;
                        self.list_cells_dirty = true;
                    } else if (node.last_frame == null and node.pending_y == null) node.scroll_y = -config.policy.inset.top;
                    if (node.zoom_state) |z| z.dirty = true;
                }
                if (@backingInt(cmd.field) < @backingInt(scroll.Field.throttle)) node.events_dirty = true;
            },
            .zoom => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                if (node.tag != .scroll) return;
                if (node.zoom_state == null) {
                    node.zoom_state = try self.alloc.create(zoom.Controller);
                    node.zoom_state.?.* = .{ .view = .{ .y = node.scroll_y } };
                }
                const state = node.zoom_state.?;
                state.configure(cmd);
                if (cmd.field == .to or state.pending != null) {
                    _ = self.scroll_motions.swapRemove(cmd.id);
                    if (cmd.animated and !self.instant_scroll and !self.theme.reduce_motion and node.last_frame != null) {
                        var motion = ScrollMotion.init(.{ .pixel = node.scroll_y }, self.scrollTime());
                        motion.zoom_to = state.pending;
                        state.pending = null;
                        try self.scroll_motions.put(self.alloc, cmd.id, motion);
                    }
                }
            },
            .reveal => |request| try self.deferred_scrolls.append(self.alloc, .{ .reveal = request }),
            .scroll_to => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                if (node.tag == .input and node.event_mask.input.multiline and cmd.target == .pixel) {
                    try items.append(self.alloc, .{ .scroll_offset = .{ .id = cmd.id, .y = cmd.target.pixel } });
                    return;
                }
                if (node.tag != .list and (node.tag != .scroll or cmd.target == .aligned)) return;
                if (node.tag == .scroll and (cmd.target == .end or self.deferred_scrolls.items.len > 0)) {
                    try self.deferred_scrolls.append(self.alloc, .{ .to = .{ .id = cmd.id, .x = cmd.x, .y = if (cmd.target == .end) null else cmd.target.pixel, .animated = cmd.animated } });
                    return;
                }
                const target: ops.ScrollTarget = if (node.list_state != null and node.scroll_flags.horizontal and cmd.x != null)
                    .{ .pixel = cmd.x.? }
                else
                    cmd.target;
                if (node.scroll_flags.dependents) self.list_cells_dirty = true;
                if (cmd.animated and !self.instant_scroll and !self.theme.reduce_motion) {
                    var motion = ScrollMotion.init(target, self.scrollTime());
                    motion.x = cmd.x;
                    try self.scroll_motions.put(self.alloc, cmd.id, motion);
                } else _ = self.scroll_motions.swapRemove(cmd.id);
                if (node.list_state) |ls| {
                    // Re-evaluate at each measurement pass, even for a ref called
                    // during mount, without invalidating the outer Taffy tree.
                    ls.initial_offset = null;
                    ls.initial = target;
                    ls.commanded = true;
                    ls.user_scrolled = true;
                    self.list_cells_dirty = true;
                } else if (node.tag == .scroll and cmd.target == .pixel) {
                    if (node.zoom_state) |z| z.pending_x = cmd.x;
                    node.pending_y = cmd.target.pixel;
                }
            },
            .list_alignment => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                const ls = node.list_state orelse return;
                if (ls.bottom != cmd.bottom) {
                    ls.bottom = cmd.bottom;
                    ls.last_end = null;
                    self.list_cells_dirty = true;
                }
            },
            .list_follow => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                const ls = node.list_state orelse return;
                if (!cmd.animated or cmd.threshold == null) {
                    if (self.scroll_motions.get(cmd.id)) |motion| {
                        if (motion.target == .end) {
                            if (cmd.threshold != null) ls.initial = .end;
                            _ = self.scroll_motions.swapRemove(cmd.id);
                        }
                    }
                }
                ls.follow_animated = cmd.animated;
                if (ls.follow_end != cmd.threshold) {
                    ls.follow_end = cmd.threshold;
                    self.list_cells_dirty = true;
                }
            },
            .observe_list => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                if (node.list_state) |ls| ls.viewability = .{ .item = cmd.item, .area = cmd.area };
            },
            .set_list_content => |prop| {
                const node = self.getNodeMut(prop.id) orelse return;
                const ls = node.list_state orelse return;
                const old = ls.content.padding;
                if (ls.setContent(prop.classes, prop.value)) {
                    const pad = ls.content.padding;
                    if (old.left + old.right != pad.left + pad.right) self.layout_dirty = true;
                    self.list_cells_dirty = true;
                }
            },
            .list_parent => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                const ls = node.list_state orelse return;
                if ((ls.outer != null) == cmd.enabled) return;
                // The native role is immutable once the creation batch ships.
                for (items.items) |*item| {
                    if (item.* != .create or item.create.id != cmd.id) continue;
                    if (cmd.enabled) {
                        try self.parent_lists.ensureUnusedCapacity(self.alloc, 1);
                        const outer = try self.alloc.create(list_mod.ListState.Outer);
                        outer.* = .{ .spacer = self.taffy.newLeaf(.{}, 0, false) };
                        ls.outer = outer;
                        self.taffy.setChildren(node.taffy_id, &.{outer.spacer});
                        self.parent_lists.appendAssumeCapacity(cmd.id);
                        item.create.tag = .view;
                    } else {
                        self.detachParentList(cmd.id, ls);
                        item.create.tag = .list;
                    }
                    self.layout_dirty = true;
                    break;
                }
            },
            .list_sticky => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                const ls = node.list_state orelse return;
                try ls.setSticky(self.alloc, cmd.indices);
                self.list_cells_dirty = true;
            },
            .list_sticky_offset => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                const ls = node.list_state orelse return;
                ls.sticky_offset = cmd.value;
                ls.sticky_binding = cmd.binding;
                self.list_cells_dirty = true;
            },
            .list_inverted => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                const ls = node.list_state orelse return;
                if (ls.inverted == cmd.enabled) return;
                ls.inverted = cmd.enabled;
                ls.last_end = null;
                ls.reading = null;
                ls.prefetched = .{};
                self.list_cells_dirty = true;
            },
            .list_columns => |cmd| {
                const node = self.getNodeMut(cmd.id) orelse return;
                const ls = node.list_state orelse return;
                ls.setColumns(cmd.count);
                self.list_cells_dirty = true;
            },
            .set_list_config => |lc| {
                const node = self.getNodeMut(lc.id) orelse return;
                if (node.list_state) |ls| {
                    ls.start_threshold = lc.start_threshold;
                    ls.end_threshold = lc.end_threshold;
                    if (ls.item_count != lc.item_count) ls.loaded_end = null;
                    if (lc.removed) |removed| {
                        try ls.splice(self.alloc, lc.at, removed, lc.item_count);
                    }
                    if (ls.item_count != lc.item_count or ls.variable != lc.variable or ls.item_height != lc.item_height) {
                        ls.deltas.clearRetainingCapacity();
                        if (lc.variable) ls.markAllDirty();
                    }
                    if (ls.initial == null) {
                        if (lc.initial_end) ls.initial = .end else if (lc.initial_index) |i| ls.initial = .{ .index = i };
                    }
                    ls.variable = lc.variable;
                    ls.fixed_separator = lc.fixed_separator;
                    ls.item_count = lc.item_count;
                    if (lc.item_height > 0.0 and lc.item_height != ls.item_height) {
                        ls.item_height = lc.item_height;
                        ls.markAllDirty();
                    }
                    ls.overscan = lc.overscan;
                    self.list_cells_dirty = true;
                }
            },
            .set_list_extra => |ex| {
                const lnode = self.getNodeMut(ex.list_id) orelse return;
                const wrapper = self.getNodeMut(ex.node_id) orelse return;
                if (lnode.list_state) |ls| {
                    const role = std.enums.fromInt(list_mod.ListState.Extra, ex.role) orelse return;
                    wrapper.list_extra = true;
                    ls.extras.getPtr(role).node = ex.node_id;
                    ls.extras_dirty = true;
                    self.list_cells_dirty = true;
                }
            },
            .set_list_cell => |sc| {
                if (self.getNodeMut(sc.cell_node_id)) |cnode| {
                    cnode.list_slot = sc.slot_id;
                }
                const lnode = self.getNodeMut(sc.list_id) orelse return;
                if (lnode.list_state) |ls| {
                    ls.attachCellNode(sc.slot_id, sc.cell_node_id);
                    self.list_cells_dirty = true;
                }
            },
        }
    }

    pub fn sliderOwner(tree: *const Core, id: ops.NodeId) ?ops.NodeId {
        var n = tree.getNode(id) orelse return null;
        while (n.slider_state == null) n = tree.getNode(n.parent orelse return null) orelse return null;
        return n.id;
    }

    pub fn sliderInput(self: *Core, event: slider.Event) void {
        const node = self.getNode(event.id) orelse return;
        const state = node.slider_state orelse return;
        if (node.interaction.disabled) return;
        const was_dragging = state.drag.active;
        const request = state.apply(event.input);
        if (state.dirty or was_dragging != state.drag.active) self.interaction_dirty = true;
        if (request) |r| if (self.slider_action) |hook| hook.run(hook.ptr, event.id, r.value, r.result);
    }

    fn sliderFrame(self: *const Core, node: *const Node) mount.Rect {
        const rail = self.getNode(node.parent orelse return .{}) orelse return .{};
        const track = self.getNode(rail.parent orelse return .{}) orelse return .{};
        const root = self.getNode(track.parent orelse return .{}) orelse return .{};
        const spec = (root.slider_state orelse return .{}).shown;
        const bounds = rail.last_frame orelse return .{};
        const upright = spec.flags & slider.vertical != 0;
        const start: f32 = @floatCast(spec.fraction(spec.start));
        const end: f32 = @floatCast(spec.fraction(spec.end));
        if (node.slider_part == .fill) return if (upright)
            .{ .y = (1 - end) * bounds.h, .w = bounds.w, .h = (end - start) * bounds.h }
        else
            .{ .x = start * bounds.w, .w = (end - start) * bounds.w, .h = bounds.h };
        if (node.slider_part == .start and spec.flags & slider.range == 0) return .{};
        const f = if (node.slider_part == .start) start else end;
        const w = if (node.style.width == .px) node.style.width.px else 0;
        const h = if (node.style.height == .px) node.style.height.px else 0;
        return .{
            .x = (if (upright) @as(f32, 0.5) else f) * bounds.w - w / 2,
            .y = (if (upright) 1 - f else @as(f32, 0.5)) * bounds.h - h / 2,
            .w = w,
            .h = h,
        };
    }

    fn collectMembers(self: *Core, node: *const Node, group: ops.Choice, enabled: bool, selected: *?ops.NodeId, displaced: *?usize) !void {
        for (node.children.items) |id| {
            const child = self.getNodeMut(id) orelse continue;
            if (child.choice.isGroup() or child.tag.isOverlay()) continue;
            const active = enabled and child.style.display != .none and !child.interaction.disabled;
            const matches = if (group == .menu)
                child.choice.isMenuItem()
            else if (group.isBar())
                child.choice.isBarItem()
            else if (group.isTabs())
                child.choice == .tab or child.choice == .selected_tab
            else
                child.choice == .radio or child.choice == .checked_radio;
            if (matches) {
                child.choice_seen = true;
                if (!active) {
                    if (group.isToolbar() and child.interaction.focused) displaced.* = self.members.items.len;
                    child.setLinks(.{});
                    continue;
                }
                if (group.isBar() and child.interaction.focused) {
                    selected.* = id;
                } else if (selected.* == null and (child.choice == .selected_tab or child.choice == .checked_radio or
                    (child.choice == .pressed_toggle and !group.isToolbar()))) selected.* = id;
                try self.members.append(self.alloc, id);
            } else try self.collectMembers(child, group, active, selected, displaced);
        }
    }

    fn linkMembers(self: *Core, group: *const Node, items: *std.ArrayList(mount.MountItem)) !void {
        self.members.clearRetainingCapacity();
        var selected: ?ops.NodeId = null;
        const ends = group.choice.isTabs() or group.choice.isBar();
        const menu = group.choice == .menu;
        var displaced: ?usize = null;
        try self.collectMembers(group, group.choice, !group.interaction.disabled, &selected, &displaced);
        const ids = self.members.items;
        if (group.choice.isToolbar()) {
            // Disabling the current stop moves focus, never the action.
            // Prefer the following enabled item, falling back to the last.
            if (displaced) |at| if (ids.len > 0) {
                const next = ids[@min(at, ids.len - 1)];
                selected = next;
                if (self.test_ids != null) {
                    self.test_focus_request = .{ .id = next };
                } else try items.append(self.alloc, .{ .request_focus = .{ .id = next } });
            };
            // A toolbar has no own keyboard target. Reuse its first link
            // to remember the last focused stop, checking live membership.
            if (selected) |id| {
                self.getNodeMut(group.id).?.links.first = id;
            } else if (group.links.first != 0 and std.mem.indexOfScalar(ops.NodeId, ids, group.links.first) != null) {
                selected = group.links.first;
            }
        }
        if (menu) {
            const g = self.getNodeMut(group.id).?;
            g.setLinks(if (ids.len == 0) .{} else .{ .first = ids[0], .last = ids[ids.len - 1] });
        }
        for (ids, 0..) |id, i| {
            self.getNodeMut(id).?.setLinks(.{
                .previous = ids[if (i == 0) ids.len - 1 else i - 1],
                .next = ids[if (i + 1 == ids.len) 0 else i + 1],
                .first = if (menu or ends) ids[0] else 0,
                .last = if (menu or ends) ids[ids.len - 1] else 0,
                .axes = switch (group.choice) {
                    .menu => 0,
                    .tabs_horizontal, .radios_horizontal, .toolbar_horizontal, .toggles_horizontal => 1,
                    .tabs_vertical, .radios_vertical, .toolbar_vertical, .toggles_vertical => 2,
                    else => 3,
                },
                .entry = @intFromBool(!menu and id == (selected orelse ids[0])),
            });
        }
    }

    // Compare only as far as the typed prefix. Read the committed nodes in
    // place, including split text runs, without building a string per item.
    const MenuPrefix = struct {
        bytes: []const u8,
        at: usize = 0,

        fn consume(self: *MenuPrefix, text: []const u8) bool {
            const part = if (self.at == 0) std.mem.trimStart(u8, text, &std.ascii.whitespace) else text;
            const count = @min(part.len, self.bytes.len - self.at);
            if (!std.ascii.eqlIgnoreCase(part[0..count], self.bytes[self.at..][0..count])) return false;
            self.at += count;
            return true;
        }

        fn visit(self: *MenuPrefix, tree: *const Core, node: *const Node) bool {
            if (node.style.display == .none or node.tag.isOverlay()) return true;
            if ((node.tag == .text or node.tag == .span) and node.children.items.len == 0)
                return self.consume(node.text_content);
            for (node.children.items) |id| {
                if (self.at == self.bytes.len) break;
                if (tree.getNode(id)) |child| if (!self.visit(tree, child)) return false;
            }
            return true;
        }
    };

    pub fn menuTypeahead(self: *Core, group: ops.NodeId, current: ops.NodeId, prefix: []const u8, cycle: bool) ops.NodeId {
        const menu = self.getNode(group) orelse return 0;
        if (menu.choice != .menu or menu.links.first == 0 or prefix.len == 0) return self.menuMove(group, current, 0, 0);
        var start = menu.links.first;
        if (self.getNode(current)) |old| {
            if (old.links.first == start) start = if (cycle) old.links.next else current;
        }
        var id = start;
        while (self.getNode(id)) |item| {
            var match = MenuPrefix{ .bytes = prefix };
            const ok = if (item.label.len != 0) match.consume(item.label) else match.visit(self, item);
            if (ok and match.at == prefix.len) return self.menuMove(group, current, 8, id);
            id = item.links.next;
            if (id == start or id == 0) break;
        }
        return self.menuMove(group, current, 0, 0);
    }

    const MenuSpan = struct { port: ops.NodeId, top: f32, bottom: f32, height: f32, offset: f32 };

    fn menuSpan(self: *const Core, id: ops.NodeId) ?MenuSpan {
        var node = self.getNode(id) orelse return null;
        const item = node.last_frame orelse return null;
        var top = item.y;
        while (node.parent) |parent| {
            node = self.getNode(parent) orelse return null;
            if (node.tag.isOverlay()) break;
            const frame = node.last_frame orelse return null;
            if (node.tag == .scroll) return .{
                .port = parent,
                .top = top,
                .bottom = top + item.h,
                .height = frame.h,
                .offset = node.pending_y orelse node.scroll_y,
            };
            top += frame.y;
        }
        return null;
    }

    // Follow enabled siblings only as far as the measured page edge.
    // A page starts at the next row if it is already outside the port.
    fn menuPage(self: *const Core, menu: *const Node, current: ops.NodeId, down: bool) ops.NodeId {
        const edge = if (down) menu.links.last else menu.links.first;
        if (current == edge) return current;
        var target = if (down) menu.links.first else menu.links.last;
        if (self.getNode(current)) |item| target = if (down) item.links.next else item.links.previous;
        const start = self.menuSpan(target) orelse return target;
        const visible = start.top >= start.offset - 0.5 and start.bottom <= start.offset + start.height + 0.5;
        const origin = if (visible) start.offset else if (down) start.top else start.bottom - start.height;
        while (target != edge) {
            const item = self.getNode(target) orelse break;
            const next = if (down) item.links.next else item.links.previous;
            const span = self.menuSpan(next) orelse break;
            if (span.port != start.port or span.top < origin - 0.5 or span.bottom > origin + start.height + 0.5) break;
            target = next;
        }
        return target;
    }

    fn revealMenuItem(self: *Core, id: ops.NodeId) void {
        const span = self.menuSpan(id) orelse return;
        const y = if (span.top < span.offset) span.top else if (span.bottom > span.offset + span.height)
            @min(span.top, span.bottom - span.height)
        else
            return;
        if (y == span.offset) return;
        self.getNodeMut(span.port).?.pending_y = y;
        self.interaction_dirty = true;
    }

    // Menu navigation follows the committed order. Moving the highlight
    // dirties only the old and new visuals, with no flex work.
    // base.js passes 0 to validate, 1..4 for down/up/home/end, 5 for
    // pointer hover and 6..7 for page up/down. 8 is a prefix match.
    pub fn menuMove(self: *Core, group: ops.NodeId, current: ops.NodeId, action: u32, hover: ops.NodeId) ops.NodeId {
        const menu = self.getNode(group) orelse return 0;
        if (menu.choice != .menu) return 0;
        const first = menu.links.first;
        const last = menu.links.last;
        const old = self.getNode(current);
        const valid = first != 0 and old != null and old.?.links.first == first;
        const target: ops.NodeId = switch (action) {
            1 => if (valid) old.?.links.next else first,
            2 => if (valid) old.?.links.previous else last,
            3 => first,
            4 => last,
            6, 7 => self.menuPage(menu, if (valid) current else 0, action == 7),
            5, 8 => if (self.getNode(hover)) |v| (if (first != 0 and v.links.first == first) hover else 0) else 0,
            else => if (valid) current else 0,
        };
        if (target != 0 and action != 0 and action != 5) self.revealMenuItem(target);
        if (target != current) {
            if (current != 0) self.setInteractionState(current, null, null, false);
            if (target != 0) self.setInteractionState(target, null, null, true);
        }
        return target;
    }

    fn selectedCenter(self: *const Core, parent: *const Node) ?f32 {
        if (parent.list_state) |list| {
            // Recycled cells are independent layout roots. Their taffy
            // origin is zero even when they are far down the document.
            const top = self.resolvedInsets(parent).top;
            for (list.cells.items) |cell| {
                const i = cell.bound_index orelse continue;
                const wrapper = self.getNode(cell.node_id) orelse continue;
                if (self.selectedCenter(wrapper)) |y| return top + @as(f32, @floatCast(list.cellTop(i))) + y;
            }
            return null;
        }
        for (parent.children.items) |id| {
            const child = self.getNode(id) orelse continue;
            if (child.style.display == .none or child.tag.isOverlay()) continue;
            const frame = self.taffy.getLayout(child.taffy_id);
            if (child.choice == .option_selected) return frame.y + frame.h / 2;
            if (!child.choice.isOption()) {
                if (self.selectedCenter(child)) |offset| return frame.y + offset - child.scroll_y;
            }
        }
        return null;
    }

    // Use this commit's layout, including wrappers. A nested tab list
    // owns its own selection and a missing selection has no indicator.
    fn indicatorTarget(self: *const Core, parent: *const Node, pages: bool) ?mount.Rect {
        for (parent.children.items) |id| {
            const child = self.getNode(id) orelse continue;
            if (child.choice.isTabs() or child.choice == .pagination or child.choice == .indicator or child.style.display == .none) continue;
            if (child.choice == .pagination_item) {
                if (pages and child.access.state & 1 != 0) return self.taffy.getLayout(child.taffy_id);
                continue;
            }
            if (!pages and child.choice == .selected_tab) return self.taffy.getLayout(child.taffy_id);
            if (child.choice == .tab or child.choice == .selected_tab) continue;
            if (self.indicatorTarget(child, pages)) |nested| {
                const frame = self.taffy.getLayout(child.taffy_id);
                return .{ .x = frame.x + nested.x, .y = frame.y + nested.y, .w = nested.w, .h = nested.h };
            }
        }
        return null;
    }

    fn indicatorFrame(self: *const Core, node: *const Node) mount.Rect {
        const group = self.getNode(node.parent orelse return .{}) orelse return .{};
        const pages = group.choice == .pagination;
        if (!pages and !group.choice.isTabs()) return .{};
        const tab = self.indicatorTarget(group, pages) orelse return .{};
        if (pages) return tab;
        const bounds = group.last_frame orelse return .{};
        const m = node.style.margin;
        const vertical = group.choice == .tabs_vertical or (group.choice == .tabs and (group.style.flex_direction == .column or group.style.flex_direction == .column_reverse));
        const size = if (vertical) node.style.width else node.style.height;
        const available = if (vertical) bounds.w - m.left - m.right else bounds.h - m.top - m.bottom;
        const cross = switch (size) {
            .auto => available,
            .px => |n| n,
            .percent => |n| n * available,
        };
        return .{
            .x = m.left + if (vertical) @as(f32, 0) else tab.x,
            .y = m.top + if (vertical) tab.y else @as(f32, 0),
            .w = @max(0, if (vertical) cross else tab.w - m.left - m.right),
            .h = @max(0, if (vertical) tab.h - m.top - m.bottom else cross),
        };
    }

    fn layoutListItem(self: *Core, node: *Node, ls: *const list_mod.ListState, cross: f32, main: f32, ctx: *MeasureCtx) f32 {
        var style = node.style;
        if (ls.horizontal) {
            style.height = .{ .px = cross };
            style.flex_direction = .row;
        } else style.width = .{ .px = cross };
        style.align_items = ls.content.align_items;
        self.taffy.setStyle(node.taffy_id, style);
        self.taffy.markDirty(node.taffy_id);
        self.taffy.computeLayout(node.taffy_id, if (ls.horizontal) main else cross, if (ls.horizontal) cross else main, ctx, measureNode);
        const frame = self.taffy.getLayout(node.taffy_id);
        return if (ls.horizontal) frame.w else frame.h;
    }

    fn listOrigin(ls: *const list_mod.ListState, cross: f32, main: f32) OriginOverride {
        return if (ls.horizontal) .{ .x = main, .y = cross } else .{ .x = cross, .y = main };
    }

    const OriginOverride = struct { x: f32, y: f32, notify: bool = false };

    fn queueMetrics(self: *Core, node: *Node) !void {
        if (!node.scroll_flags.observed) return;
        if (self.scroll_event) |hook| try hook.queue(hook.ptr, node.id, .metrics);
    }

    // Expand a ref against this turn's layout, inner scrolls first.
    // A projected destination is also the baseline of the next reveal
    // in this turn, including while the first animation is still running.
    fn revealScrolls(self: *Core, request: scroll.Reveal, items: *std.ArrayList(mount.MountItem)) !void {
        var measured: [6]f32 = undefined;
        if (!self.measureFrame(request.id, &measured)) return;
        var rect = mount.Rect{ .x = 0, .y = 0, .w = measured[2], .h = measured[3] };
        var node = self.getNodeMut(request.id) orelse return;
        while (!node.tag.isOverlay() and node.style.position != .fixed) {
            const frame = node.last_frame orelse return;
            rect.x += frame.x;
            rect.y += frame.y;
            const fixed = node.tag == .viewport;
            node = self.getNodeMut(node.parent orelse break) orelse break;
            if (fixed or (node.tag != .scroll and node.tag != .list)) continue;
            const port = node.last_frame orelse return;
            const size = node.last_scroll_content_size orelse return;
            const inset = if (node.scroll_config) |config| config.policy.inset else scroll.Insets{};
            var view = if (node.zoom_state) |z| z.view else zoom.View{ .x = -inset.left, .inset = inset };
            view.y = node.scroll_y;
            rect.x = rect.x * view.scale + view.pad_x;
            rect.y = rect.y * view.scale + view.pad_y;
            rect.w *= view.scale;
            rect.h *= view.scale;
            // Lists have their own indexed window. Translate through a
            // visible cell without moving the List itself.
            if (node.tag == .scroll) {
                const box = zoom.Box{ .w = port.w, .h = port.h, .cw = size.w, .ch = size.h };
                if (self.scroll_motions.get(node.id)) |motion| {
                    if (motion.zoom_to == null and motion.target == .pixel) {
                        view.x = motion.x orelse view.x;
                        view.y = motion.target.pixel;
                        view.clamp(box);
                    }
                }
                const x = view.x;
                const y = view.y;
                if (node.scroll_flags.horizontal) {
                    view.x = request.horizontal.aligned(rect.x, rect.w, port.w, x);
                } else {
                    view.y = request.vertical.aligned(rect.y, rect.h, port.h, y);
                }
                view.clamp(box);
                if (view.x != x or view.y != y) try self.scrollAfterLayout(node, view.x, view.y, request.animated, items);
            }
            rect.x -= view.x;
            rect.y -= view.y;
        }
    }

    fn scrollAfterLayout(self: *Core, node: *Node, x: ?f32, y: f32, animated: bool, items: *std.ArrayList(mount.MountItem)) !void {
        const port = node.last_frame orelse return;
        const size = node.last_scroll_content_size orelse return;
        if (animated and !self.instant_scroll and !self.theme.reduce_motion) {
            var motion = ScrollMotion.init(.{ .pixel = y }, self.scrollTime());
            motion.x = x;
            try self.scroll_motions.put(self.alloc, node.id, motion);
            return;
        }
        _ = self.scroll_motions.swapRemove(node.id);
        if (node.zoom_state) |z| {
            node.pending_y = y;
            z.pending_x = x;
            try self.emitZoom(node, z, port, size, false, items);
        } else {
            const inset = if (node.scroll_config) |config| config.policy.inset else scroll.Insets{};
            try self.commitScroll(node, std.math.clamp(y, -inset.top, inset.end(size.h, port.h)), items, true);
        }
        if (node.scroll_flags.dependents) self.list_cells_dirty = true;
        try self.scrollSettled(node);
    }

    fn scrollSettled(self: *Core, node: *Node) !void {
        if (node.scroll_flags.phases & ops.ScrollPhase.onScrollEnd.mask() == 0) return;
        if (self.scroll_motions.get(node.id)) |motion| {
            if (!self.theme.reduce_motion and self.scrollTime() -| motion.start < ScrollMotion.duration) return;
        }
        if (self.scroll_event) |hook| try hook.queue(hook.ptr, node.id, .rest);
    }

    fn commitScroll(self: *Core, node: *Node, y: f32, items: *std.ArrayList(mount.MountItem), notify: bool) !void {
        if (node.scroll_y == y) return;
        if (self.popups.count() != 0) self.popups_scrolled = true;
        node.requested_y = y;
        node.scroll_y = y;
        try items.append(self.alloc, .{ .scroll_offset = .{ .id = node.id, .y = y } });
        if (notify and (node.event_mask.scroll or node.scroll_flags.observed)) {
            if (self.scroll_event) |hook| try hook.queue(hook.ptr, node.id, .offset);
        }
    }

    fn emitZoom(self: *Core, node: *Node, z: *zoom.Controller, frame: mount.Rect, size: mount.Size, resize: bool, items: *std.ArrayList(mount.MountItem)) !void {
        const motion = self.scroll_motions.get(node.id);
        if (!resize and !z.dirty and motion == null and node.pending_y == null) return;
        const box = zoom.Box{ .w = frame.w, .h = frame.h, .cw = size.w, .ch = size.h };
        const s = &z.view;
        const previous = s.*;
        if (node.scroll_config) |config| {
            const inset = config.policy.inset;
            if (!z.initialized and z.pending_x == null) s.x = -inset.left;
            s.inset = inset;
        }
        z.initialized = true;
        s.y = node.scroll_y;
        const now = self.scrollTime();
        const animate = motion != null and !self.theme.reduce_motion;
        const at = box.center();
        const request = if (motion) |m| m.zoom_to else z.pending;
        if (if (s.max > s.min) request else null) |target| {
            const center = s.content(at);
            var destination = zoom.Point{ .x = target.x orelse center.x, .y = target.y orelse center.y };
            var scale = s.limit(target.scale);
            if (animate) {
                scale = motion.?.sample(now, s.scale, scale);
                destination.x = motion.?.sample(now, center.x, destination.x);
                destination.y = motion.?.sample(now, center.y, destination.y);
            }
            s.focus(box, scale, destination, at);
        } else if (s.scale != s.limit(s.scale)) s.focus(box, s.scale, s.content(at), at);
        if (motion) |m| {
            if (m.zoom_to == null) {
                const y = std.math.clamp(m.target.pixel, -s.inset.top, s.inset.end(size.h * s.scale, frame.h));
                s.y = if (animate) m.sample(now, s.y, y) else y;
                if (m.x) |x| s.x = if (animate) m.sample(now, s.x, x) else x;
            }
        } else {
            if (node.pending_y) |y| s.y = y;
            if (z.pending_x) |x| s.x = x;
        }
        s.clamp(box);
        node.pending_y = null;
        z.pending_x = null;
        z.pending = null;
        const moved = previous.x != s.x or previous.scale != s.scale or node.scroll_y != s.y;
        if (resize or z.dirty or moved) {
            try items.append(self.alloc, .{ .scroll_content_size = .{ .id = node.id, .size = size, .zoom = s.* } });
        }
        z.dirty = false;
        if (moved) {
            node.requested_y = s.y;
            node.scroll_y = s.y;
            if (self.popups.count() != 0) self.popups_scrolled = true;
            if ((node.event_mask.scroll or node.scroll_flags.observed)) {
                if (self.scroll_event) |hook| try hook.queue(hook.ptr, node.id, .offset);
            }
        }
    }

    // See nsh-core/core/sticky.rs. Only natural frames enter layout. Send
    // the bounded travel to the native scroller, never per-pixel offsets.
    fn pinRange(self: *const Core, node: *const Node, rect: mount.Rect) ?list_mod.Sticky {
        if (node.style.position != .sticky or node.style.display == .none) return null;
        var parent = self.getNode(node.parent orelse return null) orelse return null;
        while (parent.tag == .region) parent = self.getNode(parent.parent orelse return null) orelse return null;
        var owner = parent;
        var origin = mount.Rect{ .x = 0, .y = 0, .w = 0, .h = 0 };
        while (owner.tag != .scroll and !(owner.list_state != null and owner.list_state.?.outer == null)) {
            if (owner.tag.isOverlay() or owner.style.display == .none) return null;
            const frame = owner.last_frame orelse return null;
            origin.x += frame.x;
            origin.y += frame.y;
            owner = self.getNode(owner.parent orelse return null) orelse return null;
        }
        if (owner.zoom_state) |z| if (z.view.max > z.view.min) return null;
        const port = owner.last_frame orelse return null;
        const horizontal = if (owner.list_state) |ls| ls.horizontal else owner.scroll_flags.horizontal;
        const viewport = if (horizontal) port.w else port.h;
        const lead = node.style.inset[if (horizontal) @as(usize, 3) else 0] orelse .auto;
        const binding = node.style.sticky_binding[@intFromBool(horizontal)];
        const from_end = lead == .auto and binding == 0;
        const edge = if (from_end) node.style.inset[if (horizontal) @as(usize, 1) else 2] orelse return null else lead;
        const inset: f32 = switch (edge) {
            .px => |v| v,
            .percent => |v| v * viewport,
            .auto => if (binding != 0) 0 else return null,
        };
        const base = if (horizontal) rect.x else rect.y;
        const extent = if (horizontal) rect.w else rect.h;
        const block = if (horizontal) origin.x else origin.y;
        const at = base + block;
        var low: f32 = 0;
        var high: f32 = undefined;
        if (parent == owner) {
            const content = owner.last_scroll_content_size orelse return null;
            high = if (horizontal) content.w else content.h;
        } else {
            const box = parent.last_frame orelse return null;
            const pad = self.resolvedInsets(parent);
            low = block + if (horizontal) pad.left else pad.top;
            high = block + if (horizontal) box.w - pad.right else box.h - pad.bottom;
        }
        const start = if (from_end) at + extent + inset - viewport else at - inset;
        return .{
            .owner = owner.id,
            .binding = binding,
            .horizontal = @intFromBool(horizontal),
            .stacked = 1,
            .base = base,
            .start = start,
            .end = if (from_end) start + @min(0, low - at) else start + @max(0, high - at - extent),
        };
    }

    fn updatePin(self: *Core, node: *Node, rect: mount.Rect, items: *std.ArrayList(mount.MountItem)) !void {
        const next = self.pinRange(node, rect);
        const old = if (node.pinned) self.sticky_ranges.get(node.id) else null;
        if (std.meta.eql(next, old)) return;
        try items.ensureUnusedCapacity(self.alloc, 1);
        if (next) |range| {
            try self.sticky_ranges.put(self.alloc, node.id, range);
        } else _ = self.sticky_ranges.swapRemove(node.id);
        node.pinned = next != null;
        items.appendAssumeCapacity(.{ .sticky = .{ .id = node.id, .range = next } });
    }

    fn emitSubtreeDiffs(
        self: *Core,
        id: ops.NodeId,
        text_engine: mount.TextEngine,
        items: *std.ArrayList(mount.MountItem),
        owned_strings: *std.ArrayList([]u8),
        origin_override: ?OriginOverride,
        force_no_transition: bool,
    ) !void {
        const node = self.getNodeMut(id) orelse return;
        if (origin_override == null and (node.tag == .popup or (node.tag == .overlay and self.popups.contains(id)))) return;
        if (self.choices_dirty and node.choice != .none) {
            if (node.choice.isGroup()) try self.linkMembers(node, items);
            if (node.choice.isMember() and !node.choice_seen) node.setLinks(.{ .entry = @intFromBool(!node.interaction.disabled) });
            node.choice_seen = false;
        }
        if (node.scroll_config) |config| if (config.dirty) {
            const points = try self.alloc.dupe(f32, config.points);
            errdefer self.alloc.free(points);
            try items.append(self.alloc, .{ .scroll_policy = .{ .id = id, .value = config.policy, .points = points } });
            config.dirty = false;
        };
        if (node.slider_state) |state| if (state.dirty) {
            try self.slider_updates.append(self.alloc, .{ .id = id, .spec = state.shown });
            state.dirty = false;
        };
        if ((node.slider_part == .start or node.slider_part == .end) and node.children.items.len != 0) {
            // Thumbs do not participate in rail layout. Measure their content
            // independently. Taffy caches the subtree across pointer moves.
            const rect = self.sliderFrame(node);
            var ctx = MeasureCtx{ .core = self, .text_engine = text_engine };
            self.taffy.computeLayout(node.taffy_id, rect.w, rect.h, &ctx, measureNode);
        }
        if (node.tag == .viewport) {
            const parent = self.getNode(node.parent orelse return) orelse return;
            const rect = parent.last_frame orelse return;
            const resized = if (node.last_frame) |old| !rect.sizeEql(old) else true;
            if (node.visual_dirty or resized) {
                if (resized) {
                    var style = node.style;
                    style.width = .{ .px = rect.w };
                    style.height = .{ .px = rect.h };
                    self.taffy.setStyle(node.taffy_id, style);
                }
                var ctx = MeasureCtx{ .core = self, .text_engine = text_engine };
                self.taffy.computeLayout(node.taffy_id, rect.w, rect.h, &ctx, measureNode);
            }
        }
        // Taffy lays an app's slot child out in its parent's flex/grid.
        // The native holder owns that box and the child starts at (0,0).
        // Conditional regions still span their entire containing block.
        const slot_child = if (node.slot_holder and node.children.items.len == 1) self.getNode(node.children.items[0]) else null;
        const through = if (slot_child) |child| child.tag != .region and !child.tag.isOverlay() and child.tag != .viewport else false;
        const positioned = if (through) slot_child.? else node;
        var new_frame = if (node.slider_part != .none) self.sliderFrame(node) else if (node.choice == .indicator) self.indicatorFrame(node) else self.taffy.getLayout(positioned.taffy_id);
        if (node.tag == .region and !through) {
            // Native child coordinates are already relative to the containing
            // block. Mirror its bounds, including a Scroll's full document.
            const parent = self.getNode(node.parent orelse return) orelse return;
            const frame = parent.last_frame orelse return;
            const size = parent.last_scroll_content_size orelse mount.Size{ .w = frame.w, .h = frame.h };
            new_frame = .{ .x = 0, .y = 0, .w = size.w, .h = size.h };
        }
        if (positioned.style.position == .absolute) {
            // Taffy reports absolute positions relative to the containing
            // block. AppKit still places the view in its immediate parent.
            var ancestor = node.parent;
            while (ancestor) |pid| {
                const parent = self.getNode(pid) orelse break;
                ancestor = parent.parent;
                if (parent.tag == .region) continue;
                if (parent.style.position != .static or ancestor == null) break;
                const f = self.taffy.getLayout(parent.taffy_id);
                new_frame.x -= f.x;
                new_frame.y -= f.y;
            }
        }
        if (origin_override) |ov| {
            new_frame.x = ov.x;
            new_frame.y = ov.y;
        }
        if (node.style.position == .sticky or node.pinned) try self.updatePin(node, new_frame, items);
        const frame_changed = if (node.last_frame) |lf| !lf.eql(new_frame) else true;
        const size_changed = if (node.last_frame) |lf| !lf.sizeEql(new_frame) else true;

        // Notify only after publication. The diff is already walking the
        // final frames, including recycled cells and translated positions.
        const mirrored = if (node.observed_direction) |rtl| rtl != node.style.rtl else false;
        if (mirrored) node.observed_direction = null;
        if (node.event_mask.layout and (frame_changed or mirrored or (origin_override != null and origin_override.?.notify) or node.last_events == null or !node.last_events.?.layout)) {
            if (self.layout_event) |hook| try hook.queue(hook.ptr, id, new_frame);
        }
        if (frame_changed) {
            const follow = node.choice == .indicator and new_frame.w > 0 and new_frame.h > 0 and
                node.last_frame != null and node.last_frame.?.w > 0 and node.last_frame.?.h > 0;
            const previous = node.last_frame;
            node.last_frame = new_frame;
            try items.append(self.alloc, .{ .frame = .{
                .id = id,
                .rect = new_frame,
                .previous = previous,
                .transition_ms = if (force_no_transition or self.theme.reduce_motion or node.slider_part != .none) 0 else if (follow) 280 else node.style.transition_ms,
            } });
        }

        if (node.scroll_content_taffy_id) |ctid| {
            const c_rect = self.taffy.getLayout(ctid);
            const c_sz = mount.Size{ .w = c_rect.w, .h = c_rect.h };
            const sz_changed = if (node.last_scroll_content_size) |ls| (ls.w != c_sz.w or ls.h != c_sz.h) else true;
            if (sz_changed or size_changed) try self.queueMetrics(node);
            // Removing the last slide may leave every other frame intact.
            if (sz_changed and !frame_changed and node.choice == .carousel_content and node.event_mask.layout) {
                if (self.layout_event) |hook| try hook.queue(hook.ptr, id, new_frame);
            }
            const commanded = node.pending_y != null or self.scroll_motions.contains(id);
            if (node.zoom_state) |z| {
                node.last_scroll_content_size = c_sz;
                try self.emitZoom(node, z, new_frame, c_sz, sz_changed or size_changed, items);
            } else {
                if (sz_changed) {
                    node.last_scroll_content_size = c_sz;
                    try items.append(self.alloc, .{ .scroll_content_size = .{ .id = id, .size = c_sz } });
                }
                const inset = if (node.scroll_config) |config| config.policy.inset else scroll.Insets{};
                const limit = inset.end(c_sz.h, new_frame.h);
                var y = std.math.clamp(node.pending_y orelse node.scroll_y, -inset.top, limit);
                if (self.scroll_motions.get(id)) |motion| {
                    const to = std.math.clamp(motion.target.pixel, -inset.top, limit);
                    y = if (self.theme.reduce_motion) to else @min(limit, motion.sample(self.scrollTime(), node.scroll_y, to));
                }
                node.pending_y = null;
                try self.commitScroll(node, y, items, true);
            }
            if (commanded) try self.scrollSettled(node);
        }

        var color: ops.Color = undefined;
        const inherited_color = if (node.parent) |pid| self.getNode(pid).?.last_text_color else null;
        var resolved_visual = node.resolveInheritedVisual(&color, inherited_color);
        if (node.list_state) |ls| {
            if (ls.outer != null) resolved_visual.overflow = .hidden;
        }
        if (!node.last_text_color.eql(color)) {
            if (node.style.shadows.len != 0) {
                for (node.style.shadows) |layer| if (layer.current != 0) {
                    node.shadows_dirty = true;
                    break;
                };
            } else if (!node.style.has_shadows and node.class_parsed != null and node.class_parsed.?.shadows.active()) node.shadows_dirty = true;
            for ([_][]const Node.Stop{ node.backgroundStops(), node.maskStops() }) |stops| for (stops) |stop| if (stop.current != 0) {
                node.gradients_dirty = true;
                break;
            };
            if (node.style.has_filters) {
                for (node.style.filters[0..node.style.filter_count]) |f| if (f.current) {
                    node.filters_dirty = true;
                    break;
                };
            } else if (node.class_parsed != null and node.class_parsed.?.drop_shadow.tint.mode == .current) node.filters_dirty = true;
            node.last_text_color = color;
            if (node.tag == .text) node.text_dirty = true;
            if (node.tag == .input) node.input_style_dirty = true;
        }
        if (self.theme.reduce_motion) {
            resolved_visual.transition_ms = 0;
            resolved_visual.transition = .{};
        }
        if (node.style.transform != null or node.last_transform != null or (node.class_parsed != null and node.class_parsed.?.transforms.used)) {
            const transform = @import("transform.zig");
            const Spec = transform.Spec;
            var spec = if (node.class_parsed) |*c| c.transforms.compose(node.style.transform) else if (node.style.transform) |t| t.* else Spec{};
            spec.resolve(new_frame.w, new_frame.h);
            if (node.parent) |pid| if (self.getNode(pid)) |parent| if (parent.class_parsed) |*cl| if (parent.last_frame) |f| {
                transform.addPerspective(&spec, cl.transforms.perspective, f, new_frame);
            };
            if (if (node.last_transform) |old| size_changed or !std.meta.eql(old.*, spec) else !spec.empty()) {
                try items.append(self.alloc, .{ .transform = .{ .id = id, .spec = spec } });
                if (spec.empty()) {
                    if (node.last_transform) |old| self.alloc.destroy(old);
                    node.last_transform = null;
                } else {
                    if (node.last_transform == null) node.last_transform = try self.alloc.create(Spec);
                    node.last_transform.?.* = spec;
                }
            }
        }
        if (node.animation_set or node.animation_dirty or node.style.keyframes != null or node.style.animation_preset != .none) {
            const spec = if (self.theme.reduce_motion) @import("keyframes.zig").Spec{} else node.style.animation();
            const play = spec.name != .none;
            if (node.animation_set != play or (play and node.animation_dirty))
                try items.append(self.alloc, .{ .keyframes = .{ .id = id, .spec = spec } });
            node.animation_set = play;
            node.animation_dirty = false;
        }
        const visual_changed = node.filters_dirty or node.gradients_dirty or node.shadows_dirty or node.visual_dirty or (if (node.last_visual) |lv| !lv.eql(resolved_visual) else true);
        if (visual_changed) {
            node.visual_dirty = false;
            if (node.filters_dirty or node.clip_dirty or node.gradients_dirty or node.shadows_dirty or node.last_visual == null or !node.last_visual.?.eql(resolved_visual)) {
                // The mount batch crosses threads. Copy layers only on a
                // changed declaration, independent of hover and opacity.
                try items.ensureUnusedCapacity(self.alloc, 1);
                var drops: [2]Node.Filter = undefined;
                const chain = node.foregroundFilters(&drops);
                const blur: f32 = if (chain.len == 0) 0 else if (chain.len == 1 and chain[0].kind == .blur) chain[0].value else -1;
                const filters = if (node.filters_dirty and blur < 0) try self.alloc.dupe(Node.Filter, chain) else null;
                errdefer if (filters) |f| self.alloc.free(f);
                if (filters) |list| for (list) |*f| {
                    if (f.current) f.rgba = color.rgba();
                };
                var buffer: @import("shadow.zig").Classes.Buffer = undefined;
                const layers = if (node.shadows_dirty) try self.alloc.dupe(@import("shadow.zig").Layer, node.shadowLayers(&buffer)) else null;
                errdefer if (layers) |list| self.alloc.free(list);
                const stops = if (node.gradients_dirty) try node.copyGradients(self.alloc) else null;
                if (stops != null or layers != null) {
                    const c = color;
                    var rgba: [4]u8 = undefined;
                    for (&rgba, [_]f32{ c.r, c.g, c.b, c.a }) |*dst, channel|
                        dst.* = @intFromFloat(@round(std.math.clamp(channel, 0, 1) * 255));
                    if (layers) |list| for (list) |*layer| {
                        if (layer.current != 0) layer.rgba = rgba;
                    };
                    if (stops) |list| @import("gradient.zig").resolve(list, rgba);
                }
                node.gradients_dirty = false;
                node.shadows_dirty = false;
                node.filters_dirty = false;
                node.clip_dirty = false;
                node.last_visual = resolved_visual;
                items.appendAssumeCapacity(.{ .visual_style = .{ .id = id, .style = resolved_visual, .filters = filters, .blur = blur, .inset = if (node.style.clip_path) |d| d.* else .{}, .shadows = layers, .mask_count = node.style.mask_count, .gradients = stops } });
            }
        }

        if ((node.tag == .text or node.tag == .input) and node.style.percent_padding != 0) {
            const insets = self.resolvedInsets(node);
            if (!insets.eql(node.last_percent_insets)) {
                node.last_percent_insets = insets;
                if (node.tag == .text) node.text_dirty = true else node.input_style_dirty = true;
            }
        }
        if (node.tag == .text and (node.text_dirty or size_changed)) {
            node.text_dirty = false;
            const insets = if (node.style.percent_padding == 0) node.style.contentInsets() else node.last_percent_insets;
            const pad_l = insets.left;
            const pad_t = insets.top;
            const pad_r = insets.right;
            const pad_b = insets.bottom;
            const cw = @max(new_frame.w - pad_l - pad_r, 0);
            const ch = @max(new_frame.h - pad_t - pad_b, 0);
            const text_start = if (self.timing != null) trace.now() else 0;
            var text = try self.measuredText(node);
            var scratch: []ops.TextRun = &.{};
            defer if (scratch.len != 0) self.alloc.free(scratch);
            if (node.fit) |fit| text = try text.fit(self.alloc, text_engine, cw, ch, fit, &scratch);
            const handle = text_engine.layout(
                text.bytes,
                text.runs,
                text.size,
                text.bold,
                text.paragraph,
                color,
                cw,
                ch,
            );
            if (node.has_boxes and text_engine.vtable.measure == &mount.approximateMeasure) {
                const metrics = inline_box.Metrics.init(text.runs, text.size, text.paragraph.line_height);
                _ = metrics.flow(text.bytes, text.paragraph, cw, ch);
            }
            if (self.timing) |t| t.text += trace.now() -| text_start;
            errdefer if (handle != null) text_engine.release(handle);
            if (node.text_listener) if (self.text_event) |hook| try hook.queue(hook.ptr, id, text_engine, handle, node.text_runs.len != 0, cw, ch);
            const text_dup = try self.alloc.dupe(u8, node.text_content);
            owned_strings.append(self.alloc, text_dup) catch |err| {
                self.alloc.free(text_dup);
                return err;
            };
            try items.append(self.alloc, .{ .text = .{
                .id = id,
                .content = text_dup,
                .shadow = node.textShadow(),
                .decoration = blk: {
                    var d = node.style.decoration;
                    if (d.fields & ops.Decoration.ink == 0) std.mem.writeInt(u32, &d.rgba, color.rgba(), .big);
                    break :blk d;
                },
                .layout = handle,
                .rich = node.text_runs.len > 0,
                .content_rect = .{ .x = pad_l, .y = pad_t + if (text.paragraph.boxes) |pass| pass.offset else 0, .w = cw, .h = ch },
                .font_size = text.size,
                .bold = text.bold,
                .color = color,
            } });
        }

        if (node.gestures_dirty) {
            node.gestures_dirty = false;
            try items.append(self.alloc, .{ .gesture = .{ .id = id, .config = node.gestures.?.* } });
        }

        if (node.video and node.image_dirty) {
            node.image_dirty = false;
            try items.append(self.alloc, .{ .video_fit = .{ .id = id, .fit = node.style.object_fit orelse .contain } });
        }
        if (node.tag == .image and node.image_position_dirty) {
            node.image_position_dirty = false;
            try items.append(self.alloc, .{ .image_position = .{ .id = id, .spec = node.style.image_position, .fit = node.style.object_fit orelse node.image.?.fit } });
        }
        if (node.tag == .image and node.image_dirty) {
            node.image_dirty = false;
            const image = node.image.?;
            const src_dup = try self.alloc.dupe(u8, self.imageName(image.src));
            try owned_strings.append(self.alloc, src_dup);
            const fallback = try self.alloc.dupe(u8, self.imageName(image.placeholder));
            try owned_strings.append(self.alloc, fallback);
            try items.ensureUnusedCapacity(self.alloc, 1);
            items.appendAssumeCapacity(.{ .image = .{
                .cached = if (image.source.lease) |entry| entry.retain() else null,
                .preview = if (image.preview.lease) |entry| entry.retain() else null,
                .loading = image.source.state == .loading,
                .settled = image.settled,
                .denied = image.source.state == .denied,
                .id = id,
                .src = src_dup,
                .placeholder = fallback,
                .blur = image.blur,
                .fade = if (self.theme.reduce_motion or (!node.image_pending and !image.settled)) 0 else image.fade orelse 0,
                .request = if ((node.image_pending or image.settled) and node.event_mask.image_load) node.image_revision else 0,
                .fit = node.style.object_fit orelse image.fit,
                .tint = node.style.tint_color,
            } });
            node.image_pending = false;
            image.settled = false;
        }

        if (node.tag == .input) {
            if (node.input_config_dirty) {
                node.input_config_dirty = false;
                const cfg = node.input_config.?.*;
                try items.append(self.alloc, .{ .input_options = .{ .id = id, .flags = cfg.options(), .start = if (cfg.selectedRange) |r| r.start else 0, .end = if (cfg.selectedRange) |r| r.end else 0 } });
            }
            if (node.input_value_dirty) {
                node.input_value_dirty = false;
                const val_dup = try self.alloc.dupe(u8, node.input_value);
                owned_strings.append(self.alloc, val_dup) catch |err| {
                    self.alloc.free(val_dup);
                    return err;
                };
                try items.append(self.alloc, .{ .input_value = .{ .id = id, .value = val_dup } });
            }
            if (node.input_placeholder_dirty) {
                node.input_placeholder_dirty = false;
                const ph_dup = try self.alloc.dupe(u8, node.input_placeholder);
                owned_strings.append(self.alloc, ph_dup) catch |err| {
                    self.alloc.free(ph_dup);
                    return err;
                };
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
                    .text_color = color,
                    .font_size = node.style.font_size * self.fontMultiplier(node),
                    .bold = node.style.font_bold,
                    .semibold = node.style.paragraph.semibold,
                    .mono = node.style.paragraph.mono != 0,
                    .family = node.style.paragraph.family,
                    .padding = if (node.style.percent_padding == 0) node.style.contentInsets() else node.last_percent_insets,
                    .border = 0,
                } });
            }
        }

        const c_states: [4]?ops.StateStyle = if (node.class_parsed) |cp| cp.states else .{ null, null, null, null };
        const track_hover = node.event_mask.hint or node.choice.isMenuItem() or node.choice.isOption() or (node.style.hover_bg != null or node.style.hover_style != null or node.state_mask & Node.stateBit(.hover) != 0 or c_states[0] != null);
        const track_active = node.actions.long_press or node.actions.press_down or node.actions.press_up or (node.style.active_bg != null or node.style.active_style != null or node.state_mask & Node.stateBit(.active) != 0 or c_states[1] != null) or node.event_mask.press;
        const class_focus = if (node.class_parsed) |*cp| cp.variant_mask &
            (tailwind.Variant.bit(.focus) | tailwind.Variant.bit(.@"focus-visible")) != 0 else false;
        const track_focus = class_focus or node.actions.focus or node.actions.blur or (node.style.focus_style != null or node.state_mask & (Node.stateBit(.focus) | Node.stateBit(.focus_visible) | Node.stateBit(.focus_within)) != 0 or c_states[2] != null) or (node.tag == .input);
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
            const label = if (node.label_dirty) label: {
                const bytes = try self.alloc.dupe(u8, node.label);
                errdefer self.alloc.free(bytes);
                try owned_strings.append(self.alloc, bytes);
                node.label_dirty = false;
                break :label bytes;
            } else null;
            const description = if (node.description_dirty) description: {
                const bytes = try self.alloc.dupe(u8, self.descriptions.get(id).?.resolved);
                errdefer self.alloc.free(bytes);
                try owned_strings.append(self.alloc, bytes);
                node.description_dirty = false;
                break :description bytes;
            } else null;
            try items.append(self.alloc, .{ .events = .{
                .id = id,
                .mask = node.event_mask,
                .input_observers = node.input_observers,
                .scroll_flags = node.scroll_flags,
                .scroll_config = if (node.scroll_config) |config| config.ui else .{},
                .track_hover = track_hover,
                .track_active = track_active,
                .tap = node.event_mask.press or node.actions.press_down or node.actions.press_up,
                .long_delay = if (node.actions.long_press) (if (node.press_delay < 0) 500 else node.press_delay) else -1,
                .track_focus = track_focus,
                .disabled = disabled,
                .label = label,
                .description = description,
                .choice = node.choice.native(),
                .access = node.accessibility(),
                .links = node.links,
            } });
        }

        if (node.tag == .list) {
            if (node.list_state) |ls| {
                const insets = ls.orient(self.resolvedInsets(node));
                const pad_l = insets.left + ls.content.padding.left;
                const pad_t = insets.top;
                const pad_b = insets.bottom;
                const cross = ls.viewport_w + ls.content.padding.left + ls.content.padding.right;
                const main = ls.contentHeight(pad_t, pad_b);
                const c_sz = if (ls.horizontal) mount.Size{ .w = main, .h = cross } else mount.Size{ .w = cross, .h = main };
                const sz_changed = if (node.last_scroll_content_size) |lcs| (lcs.w != c_sz.w or lcs.h != c_sz.h) else true;
                if (ls.outer == null and (sz_changed or size_changed)) try self.queueMetrics(node);
                const commanded = ls.commanded or self.scroll_motions.contains(id);
                ls.commanded = false;
                ls.finishLayout();
                node.last_scroll_content_size = c_sz;
                if (ls.outer != null) {
                    // The page owns scrolling and publishes the only offset.
                } else if (ls.horizontal) {
                    const z = node.zoom_state.?;
                    const moved = z.view.x != ls.scroll_offset_y;
                    z.view.x = ls.scroll_offset_y;
                    z.view.y = 0;
                    node.scroll_y = 0;
                    z.view.inset = if (node.scroll_config) |config| config.policy.inset else .{};
                    if (moved or sz_changed or z.dirty) {
                        z.dirty = false;
                        try items.append(self.alloc, .{ .scroll_content_size = .{ .id = id, .size = c_sz, .zoom = z.view } });
                    }
                    if (moved and self.popups.count() != 0) self.popups_scrolled = true;
                    if (moved and commanded and (node.event_mask.scroll or node.scroll_flags.observed)) {
                        if (self.scroll_event) |hook| try hook.queue(hook.ptr, id, .offset);
                    }
                } else {
                    if (node.zoom_state) |z| {
                        self.alloc.destroy(z);
                        node.zoom_state = null;
                        try items.append(self.alloc, .{ .scroll_content_size = .{ .id = id, .size = c_sz, .zoom = .{} } });
                    } else if (sz_changed) try items.append(self.alloc, .{ .scroll_content_size = .{ .id = id, .size = c_sz } });
                    try self.commitScroll(node, ls.scroll_offset_y, items, commanded);
                }
                if (commanded and ls.outer == null) try self.scrollSettled(node);
                if (self.list_edge) |hook| {
                    var flags = ls.loadEdges() | @as(u8, if (ls.prefetchChanged()) 8 else 0);
                    // Unlike a deferred JS binder, commitWithBinder settles
                    // all visible rows and parent spacers before this diff.
                    if (node.event_mask.input.size and std.math.isFinite(c_sz.w) and std.math.isFinite(c_sz.h) and
                        (ls.reported_size == null or !std.meta.eql(ls.reported_size.?, c_sz)))
                        flags |= 16;
                    if (flags != 0) try hook.queue(hook.ptr, id, flags);
                }
                inline for ([_]list_mod.ListState.Extra{ .header, .empty, .footer }) |role| {
                    if (ls.extras.get(role).node) |wrapper| {
                        const top: f64 = switch (role) {
                            .header => ls.leading + ls.content.padding.top,
                            .empty => ls.itemTop(0),
                            .footer => ls.footerTop(),
                        };
                        const y = ls.toContent(top, ls.extras.get(role).height);
                        try self.emitSubtreeDiffs(wrapper, text_engine, items, owned_strings, listOrigin(ls, pad_l, pad_t + @as(f32, @floatCast(y))), false);
                    }
                }
                if (ls.scrollbar) |bar| try self.emitSubtreeDiffs(bar, text_engine, items, owned_strings, null, false);
                const cells_len = ls.cells.items.len;
                const shift_only = self.shifted_list == id;
                var ci: usize = 0;
                while (ci < cells_len) : (ci += 1) {
                    const cell = &ls.cells.items[ci];
                    if (cell.node_id == 0) continue;
                    if (shift_only and !cell.just_repositioned and cell.last_hidden_emitted == cell.hidden) continue;
                    if (cell.last_hidden_emitted == null or cell.last_hidden_emitted.? != cell.hidden) {
                        cell.last_hidden_emitted = cell.hidden;
                        try items.append(self.alloc, .{ .hidden = .{ .id = cell.node_id, .hidden = cell.hidden } });
                    }
                    if (cell.hidden) {
                        if (cell.sticky != null) {
                            try items.append(self.alloc, .{ .sticky = .{ .id = cell.node_id, .range = null } });
                            cell.sticky = null;
                        }
                        continue;
                    }
                    if (cell.bound_index) |bidx| {
                        const placed_y = pad_t + @as(f32, @floatCast(ls.cellTop(bidx)));
                        const range = ls.stickyRange(id, bidx, placed_y);
                        if (!std.meta.eql(range, cell.sticky)) {
                            try items.append(self.alloc, .{ .sticky = .{ .id = cell.node_id, .range = range } });
                            cell.sticky = range;
                        }
                        const no_trans = cell.just_repositioned;
                        cell.just_repositioned = false;
                        try self.emitSubtreeDiffs(
                            cell.node_id,
                            text_engine,
                            items,
                            owned_strings,
                            listOrigin(ls, pad_l + ls.columnStart(bidx), placed_y),
                            no_trans,
                        );
                    }
                }
            }
            return;
        }

        if (node.tag == .text and !node.has_boxes) return;
        const children_len = if (node.has_boxes) 0 else node.children.items.len;
        const visible = node.parent != null and node.tag != .scroll and node.style.overflow != .hidden;
        var extent = mount.Rect{ .w = new_frame.w, .h = new_frame.h };
        if (node.has_boxes) {
            const pass = self.inline_blocks.getPtr(id).?.pass;
            const pad = self.resolvedInsets(node);
            for (pass.items()) |box| {
                const shown = box.x != inline_box.Box.hidden;
                const origin = if (shown) OriginOverride{ .x = pad.left + box.x, .y = pad.top + pass.offset + box.y } else OriginOverride{ .x = inline_box.Box.hidden, .y = 0 };
                try self.emitSubtreeDiffs(box.id, text_engine, items, owned_strings, origin, false);
                if (shown and visible) if (self.getNode(box.id)) |child| child.extendBounds(&extent);
            }
        }
        var i: usize = 0;
        while (i < children_len) : (i += 1) {
            const cid = node.children.items[i];
            try self.emitSubtreeDiffs(cid, text_engine, items, owned_strings, if (through) .{ .x = 0, .y = 0 } else null, false);
            if (visible) if (self.getNode(cid)) |child| child.extendBounds(&extent);
        }
        const outside = extent.x < -0.5 or extent.y < -0.5 or extent.x + extent.w > new_frame.w + 0.5 or extent.y + extent.h > new_frame.h + 0.5;
        if (outside or node.hit_area != null) {
            const area = try node.hitArea(self.alloc);
            if (!outside) extent = .{};
            if (!area.extent.eql(extent)) {
                area.extent = extent;
                try items.append(self.alloc, .{ .hit_overflow = .{ .id = id, .rect = extent } });
            }
        }
    }
    fn inheritsChange(child: *const Node, parent: ?*const Node) bool {
        const s = &child.style;
        return (s.direction == null and s.rtl != (parent != null and parent.?.style.rtl)) or
            (s.paragraph_mask & 8 == 0 and s.paragraph.horizontal != (if (parent) |p| p.style.paragraph.horizontal else .natural)) or
            (!s.text_mask.transform and s.text_transform != (if (parent) |p| p.style.text_transform else .inherit)) or
            (s.paragraph_mask & ops.Paragraph.indent_bit == 0 and s.paragraph.indent != (if (parent) |p| p.style.paragraph.indent else 0));
    }

    fn effectiveStyle(classes: ?tailwind.ParsedClasses, inl: ?ops.Style, parent: ?*const Node) ops.Style {
        var base = if (classes) |cp| cp.style else ops.Style{};
        // Only inline declarations own the mask tail. Class images stay in class_parsed.
        base.gradients = &.{};
        var style = if (inl) |decl| mergeInlineStyle(base, decl) else base;
        style.rtl = style.direction orelse (parent != null and parent.?.style.rtl);
        style.paragraph.layout_rtl = style.rtl;
        if (style.paragraph.horizontal != .natural) style.paragraph_mask |= 8;
        if (style.paragraph_mask & 8 == 0 and parent != null) style.paragraph.horizontal = parent.?.style.paragraph.horizontal;
        style.text_mask.transform = style.text_transform != .inherit;
        if (!style.text_mask.transform and parent != null) style.text_transform = parent.?.style.text_transform;
        if (style.paragraph.indent != 0) style.paragraph_mask |= ops.Paragraph.indent_bit;
        if (style.paragraph_mask & ops.Paragraph.indent_bit == 0) {
            if (parent) |p| style.paragraph.indent = p.style.paragraph.indent;
        } else {
            const indent = style.paragraph.indent * (if (style.indent_em) style.font_size else @as(f32, 1));
            style.paragraph.indent = if (std.math.isFinite(indent)) @max(0, indent) else 0;
        }
        if (style.logical) |logical| logical.apply(&style);
        if (style.sides.suppressed()) {
            style.border_width = 0;
            style.sides.width_mask = 0;
        }
        if (style.explicit_display and style.display == .flex and !style.explicit_direction and
            (classes == null or !classes.?.has_flex_direction)) style.flex_direction = .row;
        style.paragraph.italic = @intFromBool(style.italic orelse false);
        if (style.tracking_em) {
            style.paragraph.tracking *= style.font_size;
            if (!std.math.isFinite(style.paragraph.tracking)) style.paragraph.tracking = 0;
        }
        return style;
    }

    fn styleScroll(self: *Core, node: *Node, ctid: taffy_mod.TaffyNodeId, merged: ops.Style) void {
        var outer = ops.Style{
            .rtl = merged.rtl,
            .flex_direction = if (node.scroll_flags.horizontal) .row else .column,
            .position = merged.position,
            .inset = merged.inset,
            .flex_basis = merged.flex_basis,
            .display = merged.display,
            .align_self = merged.align_self,
            .flex_grow = merged.flex_grow,
            .flex_shrink = merged.flex_shrink,
            .width = merged.width,
            .height = merged.height,
            .aspect_ratio = merged.aspect_ratio,
            .content_box = merged.content_box,
            .explicit_auto = merged.explicit_auto,
            .min_width = merged.min_width,
            .min_height = merged.min_height,
            .max_width = merged.max_width,
            .max_height = merged.max_height,
            .margin = merged.margin,
            .margin_kind = merged.margin_kind,
            .border_width = merged.border_width,
            .sides = merged.sides,
        };
        if (outer.height == .auto and outer.flex_grow == 0) {
            outer.flex_shrink = 1;
        }
        const inner = ops.Style{
            .rtl = merged.rtl,
            .flex_grow = 1,
            .flex_direction = if (node.scroll_flags.horizontal) .row else merged.flex_direction,
            .align_content = merged.align_content,
            .justify_content = merged.justify_content,
            .align_items = merged.align_items,
            .flex_wrap = merged.flex_wrap,
            .wrap_reverse = merged.wrap_reverse,
            .flex_shrink = 0,
            .width = if (node.scroll_flags.horizontal) .auto else .{ .percent = 1.0 },
            .height = if (node.scroll_flags.horizontal) .{ .percent = 1.0 } else .auto,
            .percent_padding = merged.percent_padding,
            .padding = merged.padding,
            .gap_w = merged.gap_w,
            .gap_h = merged.gap_h,
        };
        self.taffy.setStyleWithOverflowY(node.taffy_id, outer, 2);
        self.taffy.setStyle(ctid, inner);
        self.taffy.markDirty(ctid);
        self.taffy.markDirty(node.taffy_id);
    }

    fn applyEffectiveStyle(self: *Core, id: ops.NodeId, items: *std.ArrayList(mount.MountItem)) !void {
        const node = self.getNodeMut(id) orelse return;
        const previous_rtl = node.style.rtl;
        const previous_indent = node.style.paragraph.indent;
        const previous_align = node.style.paragraph.horizontal;
        const previous_transform = node.style.text_transform;
        try self.applyOneStyle(node, items);
        // Like nsh-core update_direction, stop at unchanged directions
        // and explicit descendants. The usual style edit visits no children.
        if (previous_align != node.style.paragraph.horizontal or previous_rtl != node.style.rtl or previous_indent != node.style.paragraph.indent or previous_transform != node.style.text_transform) {
            for (node.children.items) |child| {
                const c = self.getNode(child) orelse continue;
                if (inheritsChange(c, node))
                    try self.applyEffectiveStyle(child, items);
            }
        }
    }

    fn applyOneStyle(self: *Core, node: *Node, items: *std.ArrayList(mount.MountItem)) !void {
        const id = node.id;
        const old_style = node.style;
        const inherited = if (node.parent) |pid| self.getNode(pid) else null;
        var merged = effectiveStyle(node.class_parsed, node.inline_style, inherited);
        if (node.spaced) {
            var ancestor = node.parent;
            while (ancestor) |pid| {
                const parent = self.getNode(pid) orelse break;
                ancestor = parent.parent;
                if (parent.tag == .region) continue;
                if (parent.class_parsed) |*classes| classes.space.apply(&merged);
                break;
            }
        }
        var environment: ?@TypeOf(self.environmentFor(node)) = null;
        if (merged.environment.bits != 0 and node.tag != .span) {
            const env = self.environmentFor(node);
            environment = env;
            env.apply(&merged);
        } else if (old_style.environment.bits != 0) _ = self.env_bindings.swapRemove(id);
        if (id == ops.ROOT_ID) {
            if (merged.width == .auto) merged.width = .{ .px = self.viewport.w };
            if (merged.height == .auto) merged.height = .{ .px = self.viewport.h };
        }
        if (merged.display != old_style.display) self.choices_dirty = true;
        if (node.tag == .view) {
            // A native control supplies each missing dimension independently.
            const size = node.intrinsic_size;
            if (merged.width == .auto and size.w > 0) merged.width = .{ .px = size.w };
            if (merged.height == .auto and size.h > 0) merged.height = .{ .px = size.h };
        }
        if (node.video and merged.object_fit != old_style.object_fit) node.image_dirty = true;
        if (node.tag == .image) {
            if (!std.meta.eql(merged.tint_color, old_style.tint_color)) node.image_dirty = true;
            if (!std.meta.eql(merged.image_position, old_style.image_position) or merged.object_fit != old_style.object_fit) node.image_position_dirty = true;
            const size = node.intrinsic_size;
            if (size.w > 0 and size.h > 0) {
                if (merged.width == .auto) merged.width = .{ .px = if (merged.height == .px) merged.height.px * size.w / size.h else size.w };
                if (merged.height == .auto) merged.height = .{ .px = if (merged.width == .px) merged.width.px * size.h / size.w else size.h };
            }
        }
        if (old_style.animation_preset != merged.animation_preset or
            (old_style.keyframes != merged.keyframes and (old_style.keyframes == null or merged.keyframes == null or
                !std.meta.eql(old_style.keyframes.?.*, merged.keyframes.?.*))))
            node.animation_dirty = true;
        const previous = node.rank();
        // The effective style borrows layers from the active declaration.
        // Publish it before any fallible bookkeeping frees the previous one.
        node.style = merged;
        if (environment) |env| {
            if (self.env_bindings.getPtr(id)) |slot| {
                slot.* = env;
            } else try self.env_bindings.put(self.alloc, id, env);
        }
        if ((merged.edit_colors.mask | old_style.edit_colors.mask) != 0 and !std.meta.eql(merged.edit_colors, old_style.edit_colors))
            try items.append(self.alloc, .{ .edit_colors = .{ .id = id, .colors = merged.edit_colors } });
        const unfix = old_style.position == .fixed and merged.position != .fixed;
        if (node.tag != .span and !node.tag.isOverlay() and id != ops.ROOT_ID) {
            if (unfix) _ = self.fixed_views.swapRemove(id);
            if (merged.position == .fixed and old_style.position != .fixed) try self.addFixed(id);
        }
        if (node.rank() != previous or unfix) {
            if (node.parent) |pid| {
                const parent = self.getNodeMut(pid) orelse return;
                if (previous == 0 and node.rank() != 0) parent.ranked_children += 1;
                if (node.rank() == 0 and previous != 0) parent.ranked_children -= 1;
                if (merged.position == .fixed) {
                    self.fixed_changed = true;
                    if (self.fixed_views.getPtr(id)) |root| root.* = 0;
                }
                // When the last ranked child returns to zero, recover its
                // logical successor even though future inserts are unranked.
                if (parent.tag != .span and parent.tag != .text) {
                    const next = self.stackBefore(parent, node, null);
                    try items.append(self.alloc, .{ .insert = .{ .parent = pid, .child = id, .before = next } });
                }
            }
        }
        if (old_style.text_transform != merged.text_transform and self.descriptions.count() != 0) self.descriptions_dirty = true;
        if (node.tag == .span) return self.dirtyParagraph(id);
        if ((old_style.display != merged.display or !std.meta.eql(old_style.vertical_align, merged.vertical_align)) and node.parent != null)
            self.dirtyParagraph(node.parent.?);
        if (node.tag == .text and node.children.items.len != 0) node.children_dirty = true;
        if (!old_style.layoutEql(merged)) {
            if (node.scroll_content_taffy_id) |ctid| {
                self.styleScroll(node, ctid, merged);
            } else {
                const bar = if (self.title_bars.count() != 0) self.title_bars.get(id) else null;
                self.taffy.setStyle(node.taffy_id, if (bar) |b| b.style(merged) else merged);
                self.taffy.markDirty(node.taffy_id);
            }
            // A list's own style participates in its parent's layout.
            self.markLayoutDirtyForNode(if (node.tag == .list) node.parent orelse id else id);
        }
        // emitSubtreeDiffs compares hover, active and focus tracking
        // independently. A stacking change needs no listener refresh.
        node.visual_dirty = true;
        if (node.tag == .text) {
            if (node.children.items.len == 0 and old_style.text_transform != merged.text_transform) {
                try @import("inline_text.zig").Source.apply(self.alloc, node);
                node.text_dirty = true;
                self.taffy.markDirty(node.taffy_id);
                self.markLayoutDirtyForNode(node.id);
            }
            if (!std.meta.eql(old_style.text_shadow, merged.text_shadow) or !std.meta.eql(old_style.decoration, merged.decoration)) node.text_dirty = true;
            if (old_style.percent_padding != merged.percent_padding or !old_style.contentInsets().eql(merged.contentInsets())) node.text_dirty = true;
            if (!old_style.text_color.eql(merged.text_color) or
                old_style.font_size != merged.font_size or
                old_style.font_bold != merged.font_bold or
                !std.meta.eql(old_style.paragraph, merged.paragraph))
            {
                node.text_dirty = true;
                if (old_style.font_size != merged.font_size or old_style.font_bold != merged.font_bold or !old_style.paragraph.metricsEqual(merged.paragraph)) {
                    self.taffy.markDirty(node.taffy_id);
                    self.markLayoutDirtyForNode(id);
                }
            }
        }
        if (node.tag == .input) {
            if (!old_style.text_color.eql(merged.text_color) or old_style.font_size != merged.font_size or
                old_style.font_bold != merged.font_bold or old_style.paragraph.semibold != merged.paragraph.semibold or old_style.paragraph.mono != merged.paragraph.mono or old_style.paragraph.family != merged.paragraph.family or
                old_style.percent_padding != merged.percent_padding or !old_style.contentInsets().eql(merged.contentInsets()))
            {
                node.input_style_dirty = true;
            }
            if (old_style.font_size != merged.font_size) {
                self.taffy.markDirty(node.taffy_id);
                self.markLayoutDirtyForNode(id);
            }
        }
    }
};

fn mergeInlineStyle(base: ops.Style, inl: ops.Style) ops.Style {
    var out = base;
    const def = ops.Style{};
    out.backdrop.merge(inl.backdrop);
    if (inl.has_text_shadow) {
        out.has_text_shadow = true;
        out.text_shadow = inl.text_shadow;
    }
    out.has_shadows = inl.has_shadows;
    out.shadows = inl.shadows;
    out.filters = inl.filters;
    out.has_filters = inl.has_filters;
    out.filter_count = inl.filter_count;
    out.has_gradients = inl.has_gradients;
    out.mask_count = inl.mask_count;
    out.gradients = inl.gradients;
    out.keyframes = inl.keyframes;
    out.logical = inl.logical;
    out.grid = inl.grid;
    out.clip_path = inl.clip_path;
    out.transform = inl.transform;
    out.justify_items = inl.justify_items;
    out.justify_self = inl.justify_self;
    out.direction = inl.direction;
    if (inl.z_index) |z| out.z_index = z;
    if (inl.user_select != .unspecified) out.user_select = inl.user_select;
    if (inl.overflow != .unspecified) out.overflow = inl.overflow;
    if (inl.cursor != .unset) out.cursor = inl.cursor;
    if (inl.visibility != .unset) out.visibility = inl.visibility;
    if (inl.pointer_events != .inherit) out.pointer_events = inl.pointer_events;
    if (inl.position) |value| out.position = value;
    out.sticky_binding = inl.sticky_binding;
    if (inl.flex_basis) |dim| out.flex_basis = dim;
    for (inl.inset, 0..) |edge, i| if (edge) |dim| {
        out.inset[i] = dim;
    };
    if (inl.aspect_ratio) |value| out.aspect_ratio = value;
    if (inl.content_box) |value| out.content_box = value;
    if (inl.explicit_display or inl.display != def.display) out.display = inl.display;
    out.explicit_display = inl.explicit_display;
    out.explicit_direction = inl.explicit_direction;
    if (inl.explicit_direction or inl.flex_direction != def.flex_direction) out.flex_direction = inl.flex_direction;
    if (inl.justify_content != def.justify_content) out.justify_content = inl.justify_content;
    if (inl.explicit_align_items or inl.align_items != def.align_items) out.align_items = inl.align_items;
    if (inl.explicit_align_self or inl.align_self != def.align_self) out.align_self = inl.align_self;
    if (inl.explicit_wrap or inl.flex_wrap != def.flex_wrap) {
        out.flex_wrap = inl.flex_wrap;
        out.wrap_reverse = inl.wrap_reverse;
    }
    if (inl.align_content != .unset) out.align_content = inl.align_content;
    if (inl.explicit_grow or inl.flex_grow != def.flex_grow) out.flex_grow = inl.flex_grow;
    if (inl.explicit_shrink or inl.flex_shrink != def.flex_shrink) out.flex_shrink = inl.flex_shrink;
    inline for (ops.Style.size_fields, 0..) |key, i| {
        if (inl.explicit_auto & (1 << i) != 0 or @field(inl, key) != .auto) {
            @field(out, key) = @field(inl, key);
            const bit: u8 = 1 << i;
            out.explicit_auto = (out.explicit_auto & ~bit) | (inl.explicit_auto & bit);
        }
    }
    inline for (ops.Style.edges, 0..) |edge, i| {
        const bit: u8 = 1 << i;
        if (inl.explicit_padding & bit != 0 or @field(inl.padding, edge) != 0) {
            out.environment.set(i, inl.environment.get(i));
            @field(out.padding, edge) = @field(inl.padding, edge);
            out.percent_padding = (out.percent_padding & ~bit) | (inl.percent_padding & bit);
        }
        if (inl.margin_kind[i] != .unset or @field(inl.margin, edge) != 0) {
            out.environment.set(i + 4, inl.environment.get(i + 4));
            out.margin_kind[i] = inl.margin_kind[i];
            @field(out.margin, edge) = @field(inl.margin, edge);
        }
    }
    if (inl.gap_w != def.gap_w) out.gap_w = inl.gap_w;
    if (inl.gap_h != def.gap_h) out.gap_h = inl.gap_h;
    if (inl.bg != null or inl.current_bg.weight >= 0) {
        out.bg = inl.bg;
        out.current_bg = inl.current_bg;
    }
    if (inl.hover_bg) |v| out.hover_bg = v;
    if (inl.active_bg) |v| out.active_bg = v;
    if (inl.hover_style) |v| out.hover_style = v;
    if (inl.active_style) |v| out.active_style = v;
    if (inl.focus_style) |v| out.focus_style = v;
    if (inl.disabled_style) |v| out.disabled_style = v;
    out.outline.merge(inl.outline);
    if (inl.border_color != null or inl.current_border.weight >= 0) {
        out.border_color = inl.border_color;
        out.current_border = inl.current_border;
        out.sides.color_mask = 0;
    }
    if (inl.has_border_width or inl.border_width != def.border_width) {
        out.border_width = inl.border_width;
        out.has_border_width = true;
        out.sides.width_mask = 0;
    }
    if (inl.has_radius or inl.corner_radius != def.corner_radius) {
        out.corner_radius = inl.corner_radius;
        out.sides.corner_mask = 0;
    }
    out.sides.merge(inl.sides);
    if (inl.has_opacity or inl.opacity != def.opacity) {
        out.has_opacity = true;
        out.opacity = inl.opacity;
    }
    if (inl.transition.specified != 0) out.transition.merge(inl.transition);
    if (inl.transition_ms != def.transition_ms) out.transition_ms = inl.transition_ms;
    out.edit_colors.merge(inl.edit_colors);
    out.tint_color = inl.tint_color;
    out.image_position.merge(inl.image_position);
    out.object_fit = inl.object_fit orelse out.object_fit;
    if (inl.text_mask.color or !inl.text_color.eql(def.text_color)) out.text_color = inl.text_color;
    if (inl.text_mask.size or inl.font_size != def.font_size) out.font_size = inl.font_size;
    if (inl.text_mask.weight or inl.font_bold != def.font_bold) out.font_bold = inl.font_bold;
    out.text_mask = @bitCast(@as(u8, @bitCast(inl.text_mask)) | @as(u8, @bitCast(base.text_mask)));
    if (inl.italic) |v| out.italic = v;
    if (inl.vertical_align.kind != .unset) out.vertical_align = inl.vertical_align;
    if (inl.text_transform != .inherit) out.text_transform = inl.text_transform;
    out.decoration.merge(inl.decoration);
    out.paragraph.overlay(inl.paragraph, inl.paragraph_mask);
    out.paragraph_mask |= inl.paragraph_mask;
    if (inl.paragraph_mask & ops.Paragraph.indent_bit != 0 or inl.paragraph.indent != 0) out.indent_em = inl.indent_em;
    if (inl.paragraph_mask & 4 != 0 or inl.paragraph.tracking != 0) out.tracking_em = inl.tracking_em;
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
