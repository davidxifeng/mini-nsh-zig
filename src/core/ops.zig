//! Core UI primitives, typed styles, interaction states, and `Op` mutations.
//!
//! Mirrors `nsh-core/src/ops.rs` and `nsh-core/src/style.rs` in minimal form:
//! - Dense `NodeId` (`1` is `ROOT_ID`).
//! - 3 foundational `Tag`s (`view`, `text`, `input`).
//! - `Style` carries both layout properties (forwarded to Taffy) and visual properties
//!   (diffed natively, including `:hover` and `:active` state overrides).
//! - `Op` is the single mutation language emitted by Zig builders or QuickJS (`nsh:rt`).

const std = @import("std");

pub const NodeId = u32;
pub const ROOT_ID: NodeId = 1;

pub const Tag = enum(u8) {
    view = 0,
    text = 1,
    input = 2,
    scroll = 3,
    image = 4,
    overlay = 5,
    list = 6,
    region = 7, // standalone If/Each ownership boundary, transparent to layout
    dialog = 8,
    alert_dialog = 9,
    popup = 10,
    editor = 11,
    viewport = 13, // Locally fixed child, outside a scroll document or input editor.
    span = 12, // Logical range inside a Text, without a platform view or Taffy box.

    pub fn isOverlay(self: Tag) bool {
        return self == .overlay or self == .dialog or self == .alert_dialog or self == .popup;
    }
};

pub const ObjectPosition = @import("object_position.zig").Position;

pub const ImageFit = enum(u8) {
    contain = 0,
    cover = 1,
    fill = 2,
    center = 3,
    scale_down = 4,

    pub fn resizeMode(self: ImageFit) []const u8 {
        return switch (self) {
            .fill => "stretch",
            .scale_down => "scale-down",
            else => @tagName(self),
        };
    }
};

// Decoration paint is independent of font shaping and line metrics.
pub const Decoration = extern struct {
    thickness: f32 = 0,
    offset: f32 = 0,
    rgba: [4]u8 = @splat(0),
    lines: enum(u8) { inherit, none, underline, strike, both } = .inherit,
    pattern: enum(u8) { inherit, solid, double, dotted, dashed, wavy } = .inherit,
    fields: u8 = 0,
    reserved: u8 = 0,

    pub const ink = 1;
    pub const weight = 2;
    pub const distance = 4;
    pub const auto_distance = 8;
    pub fn merge(self: *Decoration, other: Decoration) void {
        if (other.lines != .inherit) self.lines = other.lines;
        if (other.pattern != .inherit) self.pattern = other.pattern;
        if (other.fields & ink != 0) self.rgba = other.rgba;
        if (other.fields & weight != 0) self.thickness = other.thickness;
        if (other.fields & (distance | auto_distance) != 0) {
            self.offset = other.offset;
            self.fields &= ~@as(u8, distance | auto_distance);
        }
        self.fields |= other.fields;
    }
    pub fn underline(self: Decoration) bool {
        return self.lines == .underline or self.lines == .both;
    }
    pub fn strike(self: Decoration) bool {
        return self.lines == .strike or self.lines == .both;
    }
};

pub const TextTransform = enum(u8) {
    inherit,
    none,
    uppercase,
    lowercase,
    capitalize,
    pub fn active(self: TextTransform) bool {
        return self != .none and self != .inherit;
    }
};

/// Contiguous UTF-16 ranges. See text_run.h. No pointers or padding.
pub const TextRun = extern struct {
    end: u32,
    flags: u32,
    link: u32,
    family: u32 = 0,
    size: f32,
    line_height: f32,
    tracking: f32,
    baseline_shift: f32 = 0,
    color: [4]f32,
    background: [4]f32,
    features: u16 = 0,
    variant: u8 = 0,
    text_transform: TextTransform = .inherit,
    decoration: Decoration = .{},
};

pub const Color = struct {
    r: f32 = 0,
    g: f32 = 0,
    b: f32 = 0,
    a: f32 = 1,

    pub const transparent: Color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const black: Color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
    pub const white: Color = .{ .r = 1, .g = 1, .b = 1, .a = 1 };

    pub fn fromRgba(value: u32) Color {
        return fromHex(@intCast(value >> 8), @as(f32, @floatFromInt(value & 255)) / 255);
    }
    pub fn fromHex(hex: u24, alpha: f32) Color {
        const r: f32 = @floatFromInt((hex >> 16) & 0xFF);
        const g: f32 = @floatFromInt((hex >> 8) & 0xFF);
        const b: f32 = @floatFromInt(hex & 0xFF);
        return .{
            .r = r / 255.0,
            .g = g / 255.0,
            .b = b / 255.0,
            .a = alpha,
        };
    }

    pub fn rgba(c: Color) u32 {
        var value: u32 = 0;
        for ([_]f32{ c.r, c.g, c.b, c.a }) |ch| value = (value << 8) | @as(u32, @intFromFloat(@round(std.math.clamp(ch, 0, 1) * 255)));
        return value;
    }
    pub fn eql(a: Color, b: Color) bool {
        return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a;
    }
};

pub const Dim = union(enum) {
    auto,
    px: f32,
    percent: f32,

    pub fn eql(a: Dim, b: Dim) bool {
        return std.meta.eql(a, b);
    }
};

// A List owns its content spacing separately from the viewport.
// The mask distinguishes omitted inline declarations from explicit zero.
pub const ListContent = struct {
    padding: Edges = .{},
    gap: f32 = 0,
    cross_gap: f32 = 0,
    align_items: AlignItems = .stretch,
    mask: u8 = 0,

    pub fn resolve(classes: ListContent, style: ListContent) ListContent {
        var result = classes;
        inline for (.{ "top", "right", "bottom", "left" }, 0..) |side, i| {
            if (style.mask & (1 << i) != 0) @field(result.padding, side) = @field(style.padding, side);
            @field(result.padding, side) = @max(0, @field(result.padding, side));
        }
        result.gap = @max(0, if (style.mask & 16 != 0) style.gap else classes.gap);
        result.cross_gap = @max(0, if (style.mask & 64 != 0) style.cross_gap else classes.cross_gap);
        if (style.mask & 32 != 0) result.align_items = style.align_items;
        return result;
    }
};

pub const Edges = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    pub fn all(v: f32) Edges {
        return .{ .top = v, .right = v, .bottom = v, .left = v };
    }

    pub fn xy(x: f32, y: f32) Edges {
        return .{ .top = y, .right = x, .bottom = y, .left = x };
    }

    pub fn eql(a: Edges, b: Edges) bool {
        return a.top == b.top and a.right == b.right and a.bottom == b.bottom and a.left == b.left;
    }
};

pub const Position = enum(u8) { relative, absolute, sticky, static, fixed };

pub const Display = enum(u8) {
    flex = 0,
    block = 1,
    none = 2,
    grid = 3,
};

pub const FlexDirection = enum(u8) {
    row = 0,
    column = 1,
    row_reverse = 2,
    column_reverse = 3,
};

pub const JustifyContent = enum(u8) {
    flex_start = 0,
    flex_end = 1,
    center = 2,
    space_between = 3,
    space_around = 4,
    space_evenly = 5,
    normal = 6,
    stretch = 7,
    start = 8,
    end = 9,
    unset = 10,
};

pub const AlignContent = enum(u8) { unset, normal, flex_start, flex_end, center, space_between, space_around, space_evenly, stretch, start, end };

pub const AlignItems = enum(u8) {
    auto = 0,
    flex_start = 1,
    flex_end = 2,
    center = 3,
    stretch = 4,
    baseline = 5,
    start = 6,
    end = 7,
    self_start = 8,
    self_end = 9,
    normal = 10,
};

pub const StateSlot = enum(u8) {
    hover = 0,
    active = 1,
    focus = 2,
    disabled = 3,
    selected,
    checked,
    indeterminate,
    expanded,
    pressed,
    focus_within,
    focus_visible,
};

// Compact because the same declaration lives in each optional state style.
// No effect on the Taffy box. See outline.h for the shared C representation.
pub const Outline = extern struct {
    width: f32 = 0,
    offset: f32 = 0,
    rgba: [4]u8 = .{ 0, 0, 0, 255 },
    mask: u8 = 0,
    style: enum(u8) { solid, dashed, dotted, none } = .solid,

    pub fn merge(self: *Outline, decl: Outline) void {
        if (decl.mask == 0) return;
        if (decl.mask & 1 != 0) self.width = decl.width;
        if (decl.mask & 2 != 0) self.offset = decl.offset;
        if (decl.mask & 4 != 0) self.rgba = decl.rgba;
        if (decl.mask & 8 != 0) self.style = decl.style;
        self.mask |= decl.mask;
    }

    pub fn setColor(self: *Outline, c: Color) void {
        for (&self.rgba, [_]f32{ c.r, c.g, c.b, c.a }) |*dst, channel|
            dst.* = @intFromFloat(@round(@max(0, @min(1, channel)) * 255));
        self.mask |= 4;
    }
};

// Only overridden sides are stored. Unset sides follow the uniform
// declarations, including class colors and interactive states.
pub const BorderSides = extern struct {
    widths: [4]f32 = @splat(0),
    colors: [4][4]u8 = @splat(@splat(0)),
    width_mask: u8 = 0,
    color_mask: u8 = 0,
    corner_mask: u8 = 0,
    pattern: enum(u8) { unset, solid, dashed, dotted, none, hidden } = .unset,
    curve: enum(u8) { unset, circular, continuous } = .unset,
    radii: [4]f32 = @splat(0), // top left, top right, bottom left, bottom right

    pub fn radius(self: *const BorderSides, i: usize, base: f32) f32 {
        return if (self.corner_mask & (@as(u8, 1) << @intCast(i)) != 0) self.radii[i] else base;
    }

    pub fn suppressed(self: *const BorderSides) bool {
        return self.pattern == .none or self.pattern == .hidden;
    }

    pub fn merge(self: *BorderSides, other: BorderSides) void {
        if (other.pattern != .unset) self.pattern = other.pattern;
        if (other.curve != .unset) self.curve = other.curve;
        if (other.width_mask | other.color_mask | other.corner_mask == 0) return;
        inline for (0..4) |i| {
            if (other.corner_mask & (1 << i) != 0) self.radii[i] = other.radii[i];
            if (other.width_mask & (1 << i) != 0) self.widths[i] = other.widths[i];
            if (other.color_mask & (1 << i) != 0) self.colors[i] = other.colors[i];
        }
        self.corner_mask |= other.corner_mask;
        self.width_mask |= other.width_mask;
        self.color_mask |= other.color_mask;
    }

    fn eql(a: BorderSides, b: BorderSides) bool {
        if (a.width_mask != b.width_mask or a.color_mask != b.color_mask or a.corner_mask != b.corner_mask) return false;
        if (a.pattern != b.pattern or a.curve != b.curve) return false;
        return (a.corner_mask == 0 or std.meta.eql(a.radii, b.radii)) and (a.width_mask == 0 or std.meta.eql(a.widths, b.widths)) and
            (a.color_mask == 0 or std.meta.eql(a.colors, b.colors));
    }
};

pub const StateStyle = struct {
    color: ?Color = null,
    bg: ?Color = null,
    border_color: ?Color = null,
    border_width: ?f32 = null,
    outline: Outline = .{},
    corner_radius: ?f32 = null,
    opacity: ?f32 = null,

    pub fn applyTo(self: StateStyle, base: *VisualStyle) void {
        if (self.bg) |v| base.bg = v;
        if (self.border_color) |v| {
            base.border_color = v;
            base.sides.color_mask = 0;
        }
        base.outline.merge(self.outline);
        if (self.border_width) |v| {
            base.border_width = v;
            base.has_border_width = true;
            base.sides.width_mask = 0;
        }
        if (self.corner_radius) |v| base.corner_radius = v;
        if (self.opacity) |v| {
            base.opacity = v;
            base.has_opacity = true;
        }
    }

    pub fn isEmpty(self: StateStyle) bool {
        return self.color == null and self.outline.mask == 0 and self.bg == null and self.border_color == null and
            self.border_width == null and self.corner_radius == null and self.opacity == null;
    }
};

pub const UserSelect = enum(u8) { unspecified, auto, none, text };
pub const Overflow = enum(u8) { unspecified, visible, hidden };
// Matches NshCursor in cursor.h.
pub const Cursor = enum(u8) {
    unset,
    auto,
    default,
    pointer,
    text,
    wait,
    progress,
    help,
    crosshair,
    move,
    grab,
    grabbing,
    @"not-allowed",
    @"zoom-in",
    @"zoom-out",
    @"col-resize",
    @"row-resize",
    @"nwse-resize",
    @"nesw-resize",
    @"nw-resize",
    @"se-resize",
    @"ne-resize",
    @"sw-resize",
    @"ew-resize",
    @"ns-resize",
    @"n-resize",
    @"e-resize",
    @"s-resize",
    @"w-resize",
    none,
    pub fn parse(key: []const u8) Cursor {
        return std.meta.stringToEnum(Cursor, key) orelse .unset;
    }
};
pub const Visibility = enum(u8) { unset, visible, hidden };

pub const PointerEvents = enum(u8) { inherit, auto, none, box_none, box_only };

/// Matches paragraph.h. Positioning changes only invalidate painting.
pub const Paragraph = extern struct {
    lines: u32 = 0,
    line_height: f32 = 0,
    tracking: f32 = 0,
    horizontal: enum(u8) { natural, left, center, right, justify, start, end } = .natural,
    vertical: enum(u8) { top, center, bottom } = .top,
    overflow: enum(u8) { ellipsis, clip, start, middle } = .ellipsis,
    mono: u8 = 0,
    family: u32 = 0,
    indent: f32 = 0,
    features: u16 = 0,
    variant: u8 = 0,
    italic: u8 = 0,

    writing: enum(u8) { auto, ltr, rtl } = .auto,
    layout_rtl: bool = false,
    semibold: bool = false,
    // Borrowed only for a synchronous measure or layout.
    boxes: ?*@import("inline_box.zig").Pass = null,

    // start/end follow the surrounding layout. writingDirection controls
    // the Unicode paragraph itself and does not swap physical alignments.
    pub fn directed(self: Paragraph) Paragraph {
        var out = self;
        out.horizontal = switch (self.horizontal) {
            .start => if (self.layout_rtl) .right else .left,
            .end => if (self.layout_rtl) .left else .right,
            .natural => if (self.layout_rtl) .right else .natural,
            else => self.horizontal,
        };
        return out;
    }

    pub const features_bit: u16 = 512;
    pub const variant_bit: u16 = 1024;
    pub const indent_bit: u16 = 256;

    pub fn metricsEqual(a: Paragraph, b: Paragraph) bool {
        return a.hasLayout() == b.hasLayout() and a.lines == b.lines and a.line_height == b.line_height and a.tracking == b.tracking and a.indent == b.indent and a.mono == b.mono and a.family == b.family and a.variant == b.variant and a.features == b.features and a.italic == b.italic and a.semibold == b.semibold and a.writing == b.writing and a.overflow == b.overflow;
    }

    pub fn hasLayout(self: Paragraph) bool {
        return self.lines != 0 or self.line_height != 0 or self.tracking != 0 or self.indent != 0 or self.mono != 0 or self.family != 0 or self.variant != 0 or self.features != 0 or self.italic != 0 or self.semibold or self.writing != .auto or self.layout_rtl or self.horizontal != .natural or self.vertical != .top;
    }

    pub fn overlay(self: *Paragraph, extra: Paragraph, mask: u16) void {
        inline for (@typeInfo(Paragraph).@"struct".field_names, 0..) |f, i| {
            if (mask & (1 << i) != 0 or @field(extra, f) != @field(Paragraph{}, f))
                @field(self, f) = @field(extra, f);
        }
    }
};

// A platform prop survives unrelated inline/class style replacements.
pub const MacBackdrop = extern struct {
    material: enum(u8) { none, popover, titlebar, selection, menu, sidebar, headerView, sheet, windowBackground, hudWindow, fullScreenUI, toolTip, contentBackground, underWindowBackground, underPageBackground } = .none,
    blending: enum(u8) { withinWindow, behindWindow } = .withinWindow,
    state: enum(u8) { active, inactive, followsWindowActiveState } = .active,
};

pub const Backdrop = extern struct {
    blur: f32 = 0,
    tint: [4]u8 = @splat(0),
    glass: u8 = 0,
    interactive: u8 = 0,
    has_tint: u8 = 0,
    specified: u8 = 0,

    macos: MacBackdrop = .{},
    blend: enum(u8) { normal, multiply, screen, overlay, darken, lighten, @"color-dodge", @"color-burn", @"hard-light", @"soft-light", difference, exclusion, hue, saturation, color, luminosity, @"plus-darker", @"plus-lighter" } = .normal,

    pub fn parseGlass(self: *Backdrop, raw: []const u8) void {
        self.specified |= 2;
        self.glass = 0;
        self.interactive = 0;
        var it = std.mem.tokenizeAny(u8, raw, " \t\r\n");
        const style = it.next() orelse return;
        const interactive = it.next();
        if (interactive) |flag| if (!std.mem.eql(u8, flag, "interactive") or it.next() != null) return;
        self.glass = if (std.mem.eql(u8, style, "regular")) 1 else if (std.mem.eql(u8, style, "clear")) 2 else return;
        self.interactive = @intFromBool(interactive != null);
    }

    pub fn merge(self: *Backdrop, patch: Backdrop) void {
        if (patch.specified & 1 != 0) self.blur = patch.blur;
        if (patch.specified & 2 != 0) {
            self.glass = patch.glass;
            self.interactive = patch.interactive;
        }
        if (patch.specified & 4 != 0) {
            self.tint = patch.tint;
            self.has_tint = patch.has_tint;
        }
        if (patch.specified & 8 != 0) self.blend = patch.blend;
        self.specified |= patch.specified;
    }
};

test "backdrop patches reset glass and blur independently" {
    var spec = Backdrop{ .specified = 1, .blur = 16 };
    spec.parseGlass("clear interactive");
    try std.testing.expect(spec.glass == 2 and spec.interactive == 1 and spec.blur == 16);
    var patch = Backdrop{};
    patch.parseGlass("none");
    spec.merge(patch);
    try std.testing.expect(spec.glass == 0 and spec.interactive == 0 and spec.blur == 16);
    spec.merge(.{ .specified = 1 });
    try std.testing.expect(spec.blur == 0);
}

// Rare inline declarations remain logical until the parent is known.
// Start/end pairs in inset, margin, padding order. Same tags as NshJsStyle.
pub const Logical = extern struct {
    kinds: [6]u8,
    values: [6]f32,
    borders: BorderSides,

    pub fn apply(self: *const Logical, style: *Style) void {
        inline for (.{ "left", "right" }, .{ 3, 1 }) |name, side| {
            const i: usize = @intFromBool(style.rtl == (side == 3));
            const flag: u8 = @as(u8, 1) << @intCast(i);
            if (self.borders.width_mask & flag != 0) {
                style.sides.width_mask |= 1 << side;
                style.sides.widths[side] = self.borders.widths[i];
            }
            if (self.borders.color_mask & flag != 0) {
                style.sides.color_mask |= 1 << side;
                style.sides.colors[side] = self.borders.colors[i];
            }
            inline for (.{ 0, 2 }) |row| {
                const physical = row + @as(usize, @intFromBool(side == 1));
                if (self.borders.corner_mask & (flag << row) != 0) {
                    style.sides.corner_mask |= 1 << physical;
                    style.sides.radii[physical] = self.borders.radii[row + i];
                }
            }
            if (self.kinds[i] != 0) style.inset[side] = switch (self.kinds[i]) {
                2 => .{ .px = self.values[i] },
                3 => .{ .percent = self.values[i] },
                else => .auto,
            };
            if (self.kinds[i + 2] != 0) {
                style.environment.set(4 + side, .none);
                style.margin_kind[side] = @fromBackingInt(self.kinds[i + 2]);
                @field(style.margin, name) = self.values[i + 2];
            }
            if (self.kinds[i + 4] != 0) {
                const bit: u8 = 1 << side;
                style.environment.set(side, .none);
                style.percent_padding &= ~bit;
                if (self.kinds[i + 4] == 3) style.percent_padding |= bit;
                @field(style.padding, name) = self.values[i + 4];
            }
        }
    }
};

pub const EditColors = extern struct {
    mask: u8 = 0,
    colors: [3]u32 = @splat(0),

    pub const Field = enum(u8) { selectionColor, caretColor, placeholderColor };
    pub fn get(c: EditColors, f: Field) ?u32 {
        const i = @backingInt(f);
        if (c.mask & (@as(u8, 1) << @intCast(i)) == 0) return null;
        return c.colors[i];
    }
    pub fn set(c: *EditColors, f: Field, value: Color) void {
        c.mask |= @as(u8, 1) << @intCast(@backingInt(f));
        c.colors[@backingInt(f)] = value.rgba();
    }
    pub fn merge(c: *EditColors, overrides: EditColors) void {
        if (overrides.mask == 0) return;
        inline for (0..3) |i| if (overrides.get(@fromBackingInt(@intCast(i)))) |v| {
            c.colors[i] = v;
        };
        c.mask |= overrides.mask;
    }
};

pub const Style = struct {
    edit_colors: EditColors = .{},
    backdrop: Backdrop = .{},
    pointer_events: PointerEvents = .inherit,
    cursor: Cursor = .unset,
    visibility: Visibility = .unset,
    overflow: Overflow = .unspecified,
    user_select: UserSelect = .unspecified,
    z_index: ?i32 = null,
    has_text_shadow: bool = false,
    text_shadow: ?@import("shadow.zig").Layer = null,
    has_shadows: bool = false,
    shadows: []const @import("shadow.zig").Layer = &.{},
    filters: []const @import("filter.zig").Filter = &.{},
    filter_count: u32 = 0,
    has_filters: bool = false,
    has_gradients: bool = false,
    mask_count: u32 = 0,
    gradients: []const @import("gradient.zig").Stop = &.{},
    // Layout
    position: ?Position = null,
    sticky_binding: [2]u32 = .{ 0, 0 },
    // Clockwise from top. Distinguish an unspecified edge from explicit auto.
    inset: [4]?Dim = @splat(null),
    flex_basis: ?Dim = null,
    display: Display = .flex,
    explicit_display: bool = false,
    direction: ?bool = null,
    rtl: bool = false,
    clip_path: ?*const @import("clip.zig").Inset = null,
    transform: ?*const @import("transform.zig").Spec = null,
    logical: ?*const Logical = null,
    grid: ?*@import("grid.zig").Spec = null,
    justify_items: AlignItems = .auto,
    justify_self: AlignItems = .auto,
    aspect_ratio: ?f32 = null,
    content_box: ?bool = null,
    environment: @import("css_space.zig").Variables = .{},
    explicit_padding: u8 = 0,
    percent_padding: u8 = 0,
    flex_direction: FlexDirection = .column,
    justify_content: JustifyContent = .unset,
    align_items: AlignItems = .stretch,
    align_self: AlignItems = .auto,
    flex_wrap: bool = false,
    wrap_reverse: bool = false,
    explicit_wrap: bool = false,
    explicit_direction: bool = false,
    explicit_align_items: bool = false,
    flex_grow: f32 = 0,
    flex_shrink: f32 = 0,
    explicit_grow: bool = false,
    explicit_shrink: bool = false,
    align_content: AlignContent = .unset,
    // Explicit auto clears a utility class dimension in inline styles.
    explicit_auto: u8 = 0,
    width: Dim = .auto,
    height: Dim = .auto,
    min_width: Dim = .auto,
    min_height: Dim = .auto,
    max_width: Dim = .auto,
    max_height: Dim = .auto,
    padding: Edges = .{},
    margin: Edges = .{},
    // An unset edge keeps its class value. Native callers can still
    // supply plain point values directly in margin.
    margin_kind: [4]MarginKind = @splat(.unset),
    explicit_align_self: bool = false,
    gap_w: f32 = 0,
    gap_h: f32 = 0,

    // Visual
    bg: ?Color = null,
    current_bg: @import("css_color.zig").Current = .{},
    current_border: @import("css_color.zig").Current = .{},
    hover_bg: ?Color = null,
    active_bg: ?Color = null,
    hover_style: ?StateStyle = null,
    active_style: ?StateStyle = null,
    focus_style: ?StateStyle = null,
    disabled_style: ?StateStyle = null,
    border_color: ?Color = null,
    border_width: f32 = 0,
    has_border_width: bool = false,
    has_radius: bool = false,
    has_opacity: bool = false,
    sides: BorderSides = .{},
    outline: Outline = .{},
    corner_radius: f32 = 0,
    opacity: f32 = 1,
    transition_ms: u16 = 0,
    transition: @import("transition.zig").Spec = .{},
    animation_preset: @import("keyframes.zig").Name = .none,
    keyframes: ?*const @import("keyframes.zig").Spec = null,

    // Text
    tint_color: ?Color = null,
    image_position: ObjectPosition = .{},
    object_fit: ?ImageFit = null,
    text_color: Color = Color.fromHex(0x111827, 1.0),
    font_size: f32 = 14,
    font_bold: bool = false,
    // Explicit defaults such as normal weight must override a bold parent.
    text_mask: packed struct(u8) {
        color: bool = false,
        size: bool = false,
        weight: bool = false,
        transform: bool = false,
        rest: u4 = 0,
    } = .{},
    italic: ?bool = null,
    text_transform: TextTransform = .inherit,
    decoration: Decoration = .{},
    paragraph: Paragraph = .{},
    vertical_align: @import("inline_box.zig").Align = .{},
    paragraph_mask: u16 = 0,
    indent_em: bool = false,
    tracking_em: bool = false,

    pub const MarginKind = enum(u8) { unset, auto, px, percent };
    pub const edges = [_][]const u8{ "top", "right", "bottom", "left" };
    pub const size_fields = .{ "width", "height", "min_width", "min_height", "max_width", "max_height" };

    pub fn borders(self: *const Style) Edges {
        var result = Edges.all(self.border_width);
        if (self.sides.width_mask != 0) {
            inline for (edges, 0..) |name, i| if (self.sides.width_mask & (1 << i) != 0) {
                @field(result, name) = self.sides.widths[i];
            };
        }
        return result;
    }

    pub fn contentInsets(self: *const Style) Edges {
        var result = self.borders();
        inline for (edges) |name| @field(result, name) += @field(self.padding, name);
        return result;
    }

    pub fn layoutEql(a: Style, b: Style) bool {
        return a.display == b.display and a.rtl == b.rtl and
            a.justify_items == b.justify_items and a.justify_self == b.justify_self and
            @import("grid.zig").Spec.eql(a.grid, b.grid) and a.aspect_ratio == b.aspect_ratio and a.content_box == b.content_box and
            a.percent_padding == b.percent_padding and (a.overflow == .hidden) == (b.overflow == .hidden) and
            a.position == b.position and std.meta.eql(a.inset, b.inset) and
            std.meta.eql(a.flex_basis, b.flex_basis) and
            a.flex_direction == b.flex_direction and
            a.justify_content == b.justify_content and
            a.align_content == b.align_content and a.align_items == b.align_items and
            a.align_self == b.align_self and
            a.flex_wrap == b.flex_wrap and a.wrap_reverse == b.wrap_reverse and
            a.flex_grow == b.flex_grow and
            a.flex_shrink == b.flex_shrink and
            a.width.eql(b.width) and
            a.height.eql(b.height) and
            (a.explicit_auto ^ b.explicit_auto) & 12 == 0 and
            a.min_width.eql(b.min_width) and
            a.min_height.eql(b.min_height) and
            a.max_width.eql(b.max_width) and
            a.max_height.eql(b.max_height) and
            a.padding.eql(b.padding) and
            a.margin.eql(b.margin) and std.meta.eql(a.margin_kind, b.margin_kind) and
            a.gap_w == b.gap_w and
            a.gap_h == b.gap_h and
            a.borders().eql(b.borders());
    }

    pub fn animation(self: *const Style) @import("keyframes.zig").Spec {
        return @import("keyframes.zig").Spec.resolve(self.animation_preset, self.keyframes);
    }

    pub fn copyLayers(self: *Style, alloc: std.mem.Allocator) !void {
        const layers = try alloc.dupe(@import("shadow.zig").Layer, self.shadows);
        errdefer alloc.free(layers);
        const filters = try alloc.dupe(@import("filter.zig").Filter, self.filters);
        errdefer alloc.free(filters);
        const gradients = try alloc.dupe(@import("gradient.zig").Stop, self.gradients);
        errdefer alloc.free(gradients);
        if (self.logical) |src| {
            const decl = try alloc.create(Logical);
            decl.* = src.*;
            self.logical = decl;
        }
        errdefer if (self.logical) |decl| alloc.destroy(decl);
        if (self.clip_path) |src| {
            const decl = try alloc.create(@import("clip.zig").Inset);
            decl.* = src.*;
            self.clip_path = decl;
        }
        errdefer if (self.clip_path) |decl| alloc.destroy(decl);
        if (self.transform) |src| {
            const decl = try alloc.create(@import("transform.zig").Spec);
            decl.* = src.*;
            self.transform = decl;
        }
        errdefer if (self.transform) |decl| alloc.destroy(decl);
        if (self.keyframes) |spec| {
            const decl = try alloc.create(@import("keyframes.zig").Spec);
            decl.* = spec.*;
            self.keyframes = decl;
        }
        if (self.grid) |spec| spec.retain();
        self.filters = filters;
        self.gradients = gradients;
        self.shadows = layers;
    }

    pub fn freeLayers(self: *const Style, alloc: std.mem.Allocator) void {
        alloc.free(self.shadows);
        alloc.free(self.filters);
        alloc.free(self.gradients);
        if (self.grid) |spec| spec.release();
        if (self.logical) |decl| alloc.destroy(decl);
        if (self.clip_path) |decl| alloc.destroy(decl);
        if (self.transform) |decl| alloc.destroy(decl);
        if (self.keyframes) |spec| alloc.destroy(spec);
    }

    pub fn resolveVisual(self: Style, state: InteractionState) VisualStyle {
        var out = VisualStyle{
            .backdrop = self.backdrop,
            .bg = self.bg,
            .border_color = self.border_color,
            .border_width = self.border_width,
            .has_border_width = self.has_border_width or self.border_width != 0,
            .sides = self.sides,
            .outline = self.outline,
            .corner_radius = self.corner_radius,
            .opacity = self.opacity,
            .has_opacity = self.has_opacity or self.opacity != 1,
            .pointer_events = self.pointer_events,
            .cursor = self.cursor,
            .visibility = self.visibility,
            .overflow = self.overflow,
            .user_select = self.user_select,
            .transition_ms = self.transition_ms,
            .transition = self.transition,
        };
        if (state.hovered) {
            if (self.hover_bg) |v| out.bg = v;
            if (self.hover_style) |ss| ss.applyTo(&out);
        }
        if (state.focused) {
            if (self.focus_style) |ss| ss.applyTo(&out);
        }
        if (state.active) {
            if (self.active_bg) |v| out.bg = v;
            if (self.active_style) |ss| ss.applyTo(&out);
        }
        if (state.disabled) {
            if (self.disabled_style) |ss| ss.applyTo(&out);
        }
        return out;
    }
};

pub const VisualStyle = struct {
    backdrop: Backdrop = .{},
    sides: BorderSides = .{},
    pointer_events: PointerEvents = .inherit,
    cursor: Cursor = .unset,
    visibility: Visibility = .unset,
    overflow: Overflow = .unspecified,
    user_select: UserSelect = .unspecified,
    bg: ?Color = null,
    border_color: ?Color = null,
    border_width: f32 = 0,
    has_border_width: bool = false,
    outline: Outline = .{},
    corner_radius: f32 = 0,
    opacity: f32 = 1,
    transition_ms: u16 = 0,
    transition: @import("transition.zig").Spec = .{},

    selectable: bool = false,
    selection_listener: bool = false,
    has_opacity: bool = false,

    pub fn eql(a: VisualStyle, b: VisualStyle) bool {
        const bg_eq = if (a.bg) |ca| (if (b.bg) |cb| ca.eql(cb) else false) else b.bg == null;
        const bc_eq = if (a.border_color) |ca| (if (b.border_color) |cb| ca.eql(cb) else false) else b.border_color == null;
        return bg_eq and std.meta.eql(a.backdrop, b.backdrop) and
            bc_eq and std.meta.eql(a.outline, b.outline) and
            a.border_width == b.border_width and a.sides.eql(b.sides) and
            a.corner_radius == b.corner_radius and
            a.selectable == b.selectable and a.selection_listener == b.selection_listener and a.user_select == b.user_select and
            a.cursor == b.cursor and a.visibility == b.visibility and a.pointer_events == b.pointer_events and a.overflow == b.overflow and
            a.opacity == b.opacity and
            a.transition_ms == b.transition_ms and std.meta.eql(a.transition, b.transition);
    }
};

pub const ScrollPhase = enum(u8) {
    onScrollDragStart,
    onScrollDragEnd,
    onMomentumStart,
    onMomentumEnd,
    onScrollEnd,
    onRefresh,

    pub fn mask(self: ScrollPhase) u8 {
        return @as(u8, 1) << @intCast(@backingInt(self));
    }
};
pub const ScrollSignal = struct { id: NodeId, phase: ScrollPhase, x: f32 = 0, y: f32 = 0 };
pub const ScrollDelivery = enum { metrics, offset, rest };

pub const ScrollFlags = packed struct(u16) {
    horizontal: bool = false,
    hide_bar: bool = false,
    observed: bool = false,
    phases: u8 = 0,
    dependents: bool = false,
    _pad: u4 = 0,
};

pub const EventKind = enum(u8) {
    press = 0,
    input_change = 1,
    scroll = 2,
    submit = 3,
    keep_focus = 4,
    auto_focus = 5,
    layout = 6,
    touch = 7,
    hint = 8,
    context_menu = 9,
    image_load = 10,
    file_drop = 11,
    composition = 12,
    read_only = 13,
    paste = 14,
    report_paste = 15,
    multiline = 16,
    input_size = 17,
    no_correct = 18,
    blur_submit = 19,
    mouse_enter = 20,
    mouse_move = 21,
    mouse_leave = 22,
    mouse_up = 23,
    horizontal = 24,
    hide_bar = 25,
    observe_scroll = 26,
    press_down,
    press_up,
    focus,
    blur,
    ax_action,
    long_press,
    prefetch,
    drag_start,
    drag_end,
    momentum_start,
    momentum_end,
    scroll_end,
    refresh,
    selection_change,
    key_down,
    key_up,
    key_press,
    caret_move,
    text_layout,
    focus_in,
    focus_out,
    wheel = 48,
};

// input.h NshKeyTransition. No AppKit or VM references enter the queue.
pub const KeyTransition = extern struct {
    timestamp: f64 = 0,
    id: NodeId,
    modifiers: u8 = 0,
    up: u8 = 0,
    repeat: u8 = 0,
    prevented: u8 = 0,
    cancelled: u8 = 0,
    composing: u8 = 0,
    key: [32]u8 = @splat(0),
    code: [24]u8 = @splat(0),
};

pub const ImageLoad = struct {
    id: NodeId,
    revision: u32,
    phase: enum(u8) { start, loaded, failed, denied },
    width: f64 = 0,
    height: f64 = 0,
};

pub const InputAction = enum(u8) { submit = 3, focus = 4, blur = 5, menu_hover = 8, hint = 9, file_enter = 10, file_leave = 11, file_drop = 12, composition = 13, paste = 14, content_size = 15, ax_action, selection_change = 28, key_press = 31, caret_move = 32, focus_in = 41, focus_out = 42 };

pub const Modality = enum(u8) { unknown, keyboard, pointer };

pub const Press = extern struct {
    id: NodeId,
    x: f32 = 0,
    y: f32 = 0,
    page_x: f32 = 0,
    page_y: f32 = 0,
    clicks: u32 = 0,
    mods: u8 = 0,
    kind: Kind = .activate,

    pub const Kind = enum(u8) { activate, down, up, long, outside };

    pub fn outside(id: NodeId, x: f32, y: f32) Press {
        return .{ .id = id, .kind = .outside, .page_x = x, .page_y = y };
    }
};

// Only the engine needs these individual listener bits. The platform
// already tracks active and focus transitions for the same views.
pub const ActionMask = packed struct(u8) {
    press_down: bool = false,
    press_up: bool = false,
    focus: bool = false,
    blur: bool = false,
    ax_action: bool = false,
    long_press: bool = false,
    key_down: bool = false,
    key_up: bool = false,
};

pub const InputObservers = packed struct(u8) {
    key_press: bool = false,
    caret_move: bool = false,
    wheel: bool = false,
    _pad: u5 = 0,
};

pub const InputFlags = packed struct(u8) {
    composition: bool = false,
    read_only: bool = false,
    paste: bool = false,
    report_paste: bool = false,
    multiline: bool = false,
    size: bool = false,
    no_correct: bool = false,
    blur_submit: bool = false,
};

// Shared with NshHostView. Fits in the old drag byte and the six unused
// bits of EventMask. No new mount item or extra per-view allocation.
pub const WindowParts = packed struct(u8) {
    drag: enum(u2) { inherit, prevent, allow } = .inherit,
    control: enum(u2) { none, minimize, maximize, close } = .none,
    resize: enum(u4) { none, top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight } = .none,

    // AppKit screen coordinates grow upwards. Clamp the moving edges
    // independently, holding their opposite edges fixed at the initial frame.
    pub fn resizeFrame(self: WindowParts, frame: *[4]f64, dx: f64, dy: f64, min: [2]f64, max: [2]f64) void {
        const left = self.resize == .left or self.resize == .topLeft or self.resize == .bottomLeft;
        const bottom = self.resize == .bottom or self.resize == .bottomLeft or self.resize == .bottomRight;
        if (left or self.resize == .right or self.resize == .topRight or self.resize == .bottomRight) {
            const w = @max(min[0], @min(max[0], frame[2] + if (left) -dx else dx));
            if (left) frame[0] += frame[2] - w;
            frame[2] = w;
        }
        if (bottom or self.resize == .top or self.resize == .topLeft or self.resize == .topRight) {
            const h = @max(min[1], @min(max[1], frame[3] + if (bottom) -dy else dy));
            if (bottom) frame[1] += frame[3] - h;
            frame[3] = h;
        }
    }
};

test "window edges clamp from the original frame and preserve opposite corners" {
    const cases = [_]struct { WindowParts, [4]f64 }{
        .{ .{ .resize = .bottomLeft }, .{ 30, -10, 80, 130 } },
        .{ .{ .resize = .topRight }, .{ 10, 20, 130, 80 } },
        .{ .{ .resize = .right }, .{ 10, 20, 130, 100 } },
        .{ .{ .resize = .topLeft }, .{ 30, 20, 80, 80 } },
        .{ .{ .resize = .bottomRight }, .{ 10, -10, 130, 130 } },
        .{ .{}, .{ 10, 20, 100, 100 } },
    };
    for (cases) |c| {
        var frame = [4]f64{ 10, 20, 100, 100 };
        c[0].resizeFrame(&frame, 50, -60, .{ 80, 80 }, .{ 130, 130 });
        try std.testing.expectEqual(c[1], frame);
    }
}

pub const EventMask = packed struct(u32) {
    press: bool = false,
    input_change: bool = false,
    scroll: bool = false,
    submit: bool = false,
    keep_focus: bool = false,
    auto_focus: bool = false,
    layout: bool = false,
    touch: bool = false,
    hint: bool = false,
    context_menu: bool = false,
    image_load: bool = false,
    window: WindowParts = .{},
    file_drop: bool = false,
    input: InputFlags = .{},
    mouse: packed struct(u4) {
        enter: bool = false,
        move: bool = false,
        leave: bool = false,
        up: bool = false,
    } = .{},

    pub fn eql(a: EventMask, b: EventMask) bool {
        return @as(u32, @bitCast(a)) == @as(u32, @bitCast(b));
    }
};

pub const InteractionState = packed struct(u8) {
    hovered: bool = false,
    active: bool = false,
    focused: bool = false,
    disabled: bool = false,
    _pad: u4 = 0,
};

/// Immutable preorder tree. The VM and queued operations hold independent
/// references on the engine thread, including during failed reload teardown.
pub const Template = struct {
    pub const Node = struct {
        parent: ?u32,
        children: u32,
        text: ?[]const u8,
        test_id: ?[]const u8,
        disabled: bool,
        style: ?*const Style,
        theme_classes: ?[]const u8 = null,
        theme_revision: u64 = 0,
        classes: ?*const @import("tailwind.zig").ParsedClasses,
    };

    arena: std.heap.ArenaAllocator,
    nodes: []Node,
    grids: std.ArrayList(*@import("grid.zig").Spec) = .empty,
    refs: usize = 1,

    pub fn init(alloc: std.mem.Allocator, count: usize) !*Template {
        const self = try alloc.create(Template);
        errdefer alloc.destroy(self);
        self.* = .{ .arena = .init(alloc), .nodes = undefined };
        self.nodes = try self.arena.allocator().alloc(Node, count);
        return self;
    }

    pub fn release(self: *Template) void {
        self.refs -= 1;
        if (self.refs != 0) return;
        const alloc = self.arena.child_allocator;
        for (self.grids.items) |spec| spec.release();
        self.arena.deinit();
        alloc.destroy(self);
    }
};

// Layout matches NshAccessibility in accessibility.h.
pub const HitSlop = struct { id: NodeId, sides: [4]f32 };

pub const Accessibility = extern struct {
    role: u8 = 0,
    state: u8 = 0,
    hidden: u8 = 0,

    accessible: u8 = 0,
    focusable: u8 = 0,

    // Explicit false differs from an unspecified checked/expanded state.
    details: u8 = 0,
    importance: u8 = 0,
    live_region: u8 = 0,
    level: u8 = 0,
    pub const Field = enum(u8) { role, state, hidden, accessible, focusable, details, importance, live_region, level };

    pub fn effective(self: Accessibility) Accessibility {
        var result = self;
        if (self.importance != 0) result.accessible = @min(self.importance, 2);
        if (self.importance == 3) result.hidden = 1;
        return result;
    }

    pub fn canFocus(self: Accessibility, pressable: bool) bool {
        return (self.focusable == 1 or (self.focusable == 0 and pressable)) and self.state & 4 == 0;
    }
};

pub const Choice = enum(u8) {
    none,
    tabs,
    tabs_horizontal,
    tabs_vertical,
    tab,
    selected_tab,
    indicator,
    radio_group,
    radios_horizontal,
    radios_vertical,
    radio,
    checked_radio,
    menu,
    menu_item,
    menu_checkbox,
    menu_checked,
    menu_radio,
    menu_selected,
    menu_separator,
    combo,
    combo_open,
    listbox,
    option,
    option_selected,
    option_checked,
    section_heading,
    command,
    listbox_busy,
    checkbox,
    checked_checkbox,
    toggles,
    toggles_horizontal,
    toggles_vertical,
    toolbar_horizontal,
    toolbar_vertical,
    bar_item,
    pressed_toggle,
    carousel_slide,
    carousel_content,
    pagination,
    pagination_item,

    pub fn native(self: Choice) Choice {
        return switch (self) {
            .carousel_slide, .carousel_content, .pagination, .pagination_item => .none,
            else => self,
        };
    }

    pub fn isBarItem(self: Choice) bool {
        return self == .bar_item or self == .pressed_toggle;
    }

    pub fn isToolbar(self: Choice) bool {
        return self == .toolbar_horizontal or self == .toolbar_vertical;
    }

    pub fn isBar(self: Choice) bool {
        return self.isToolbar() or self == .toggles or self == .toggles_horizontal or self == .toggles_vertical;
    }

    pub fn isOption(self: Choice) bool {
        return self == .option or self == .option_selected or self == .option_checked;
    }
    pub fn isCheckbox(self: Choice) bool {
        return self == .checkbox or self == .checked_checkbox;
    }

    pub fn focusable(self: Choice) bool {
        return self == .combo or self == .combo_open or self == .command or self.isCheckbox();
    }

    pub fn isMenuItem(self: Choice) bool {
        return switch (self) {
            .menu_item, .menu_checkbox, .menu_checked, .menu_radio, .menu_selected => true,
            else => false,
        };
    }

    pub fn isMember(self: Choice) bool {
        return self.isBarItem() or self == .tab or self == .selected_tab or self == .radio or self == .checked_radio;
    }

    pub fn isGroup(self: Choice) bool {
        return self.isBar() or self == .menu or self.isTabs() or self == .radio_group or self == .radios_horizontal or self == .radios_vertical;
    }

    pub fn isTabs(self: Choice) bool {
        return self == .tabs or self == .tabs_horizontal or self == .tabs_vertical;
    }
};

// The responder resolves keys against mounted order without waiting for JS.
pub const ChoiceLinks = extern struct {
    previous: NodeId = 0,
    next: NodeId = 0,
    first: NodeId = 0,
    last: NodeId = 0,
    axes: u8 = 0,
    entry: u8 = 0,

    const code = @import("keymap.zig").named;

    pub fn target(self: ChoiceLinks, id: NodeId, key: u8, rtl: bool) NodeId {
        return switch (key) {
            ' ', code("enter") => id,
            code("up") => if (self.axes & 2 != 0) self.previous else 0,
            code("down") => if (self.axes & 2 != 0) self.next else 0,
            code("left") => if (self.axes & 1 == 0) 0 else if (rtl) self.next else self.previous,
            code("right") => if (self.axes & 1 == 0) 0 else if (rtl) self.previous else self.next,
            code("home") => self.first,
            code("end") => self.last,
            else => 0,
        };
    }
};

pub const ComponentUpdate = struct {
    pub const Kind = enum(u8) { renderer, shader, props, animated_props = 4, native, command, shader_config, shader_clear, shader_transition, navigation_shader };
    id: NodeId,
    kind: Kind,
    ready_token: u32 = 0,
    data: []const u8,
};

/// The initial/controlled document is a raw UTF-8 string. Commands carry
/// small JSON records, including range edits, independent of document size.
pub const EditorUpdate = struct {
    id: NodeId,
    value: bool,
    data: []const u8,
};

pub const ScrollAnchor = struct { index: u32, offset: f32 };
pub const ScrollTarget = union(enum) {
    end,
    pixel: f32,
    index: u32,
    anchor: ScrollAnchor,
    aligned: struct { index: u32, position: f32, offset: f32 },
};

// Discriminants are shared with nsh_accessibility_label in qjs_shim.c.
pub const LabelKind = enum(u8) { label, description, choice_value, hint, ax_actions, ax_value, inline_copy };

/// Shared with nsh/mobile. Keep the original impact or notification kind
/// through commit so each platform can select its closest feedback.
pub const Haptic = enum(u8) { selection, light, medium, heavy, soft, rigid, success, warning, @"error" };

pub const FocusRequest = struct { id: NodeId, focused: bool = true };

pub const RefCommand = struct {
    id: NodeId,
    action: enum(u8) { accessibility_focus, select_all, clear_selection },
};

pub const KeyCapture = struct {
    id: NodeId,
    mode: enum(u8) { none, all, text, keys },
    strokes: []const u16,
};

pub const input = @import("input.zig");
pub const Op = union(enum) {
    gesture: @import("gesture.zig").Update,
    input_config: input.Update,
    font_scale: f32,
    text_fit: struct { id: NodeId, field: enum(u8) { enabled, minimum, fixed, maximum }, value: f32 },
    key_capture: KeyCapture,
    scroll_config: @import("scroll.zig").Update,
    zoom: @import("zoom.zig").Command,
    reveal: @import("scroll.zig").Reveal,
    scroll_to: struct { id: NodeId, target: ScrollTarget, x: ?f32 = null, animated: bool = false },
    editor: EditorUpdate,
    component: ComponentUpdate,
    component_size: struct { id: NodeId, width: f32, height: f32 },
    clears_keyboard: struct { id: NodeId, enabled: bool },
    safe_insets: struct { id: NodeId, edges: Edges },
    status_bar: struct { id: NodeId, value: ?@import("status_bar.zig").Setting },
    title_bar: struct { id: NodeId, area: Edges },
    snap_margin: f32,
    popup: @import("popup.zig").Config,
    splitter: @import("resizable.zig").Handle,
    slider: @import("slider.zig").Update,
    data_flags: struct { id: NodeId, flags: u16 },
    slider_part: struct { id: NodeId, role: @import("slider.zig").Role },
    set_label: struct { id: NodeId, text: []const u8, kind: LabelKind = .label },
    describe_by: struct { id: NodeId, target: NodeId },
    request_focus: FocusRequest,
    ref_command: RefCommand,
    haptic: Haptic,
    set_hit_slop: HitSlop,
    press_delay: struct { id: NodeId, ms: f32 },
    set_accessibility: struct { id: NodeId, field: Accessibility.Field, value: u8 },
    set_selectable: struct { id: NodeId, enabled: bool },
    set_macos_backdrop: struct { id: NodeId, spec: MacBackdrop },
    set_window_parts: struct { id: NodeId, parts: WindowParts },
    set_choice: struct { id: NodeId, role: Choice },
    create_template: struct { id: NodeId, template: *Template, as_span: bool = false },
    create: struct { id: NodeId, tag: Tag, slot_holder: bool = false },
    insert: struct { parent: NodeId, child: NodeId, before: ?NodeId = null },
    remove: struct { id: NodeId },
    delete: struct { id: NodeId },
    set_style: struct { id: NodeId, style: Style },
    set_class: struct { id: NodeId, class_name: []const u8 },
    set_state_style: struct { id: NodeId, slot: StateSlot, state_style: ?StateStyle },
    set_text: struct { id: NodeId, text: []const u8, runs: []const TextRun = &.{} },
    image_effect: struct { id: NodeId, kind: enum { blur, fade }, value: ?f32 },
    set_image: struct { id: NodeId, src: ?[]const u8 = null, fit: ?ImageFit = null, width: f32 = 0, height: f32 = 0 },
    set_input_value: struct { id: NodeId, value: []const u8 },
    set_input_placeholder: struct { id: NodeId, text: []const u8 },
    set_input_max_length: struct { id: NodeId, max_length: u32 },
    set_disabled: struct { id: NodeId, disabled: bool },
    listen: struct { id: NodeId, event: EventKind, enabled: bool },
    list_alignment: struct { id: NodeId, bottom: bool },
    list_follow: struct { id: NodeId, threshold: ?f32, animated: bool },
    observe_list: struct { id: NodeId, item: f32, area: f32 },
    list_parent: struct { id: NodeId, enabled: bool },
    list_sticky: struct { id: NodeId, indices: []const u32 },
    list_sticky_offset: struct { id: NodeId, value: f32, binding: u32 },
    list_inverted: struct { id: NodeId, enabled: bool },
    list_columns: struct { id: NodeId, count: u32 },
    set_list_content: struct { id: NodeId, classes: bool, value: ListContent },
    set_list_config: struct { id: NodeId, item_count: u32, item_height: f32, overscan: u32, variable: bool = false, fixed_separator: bool = false, initial_end: bool = false, initial_index: ?u32 = null, at: u32 = 0, removed: ?u32 = null, start_threshold: ?f32 = null, end_threshold: ?f32 = null },
    set_list_extra: struct { list_id: NodeId, role: u8, node_id: NodeId },
    set_list_cell: struct { list_id: NodeId, slot_id: u32, cell_node_id: NodeId },
};
