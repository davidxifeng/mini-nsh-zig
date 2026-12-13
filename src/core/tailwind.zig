//! Native Zig Tailwind-subset utility parser (`class="..."`).
//!
//! Zero heap allocations on the hot path: parses space-separated utility tokens directly
//! into `ops.Style` + `ops.StateStyle` (`hover:`, `active:`, `focus:`, `disabled:`).

const std = @import("std");
const ops = @import("ops.zig");

const Theme = @import("theme.zig").Theme;

// Lower half for a node, upper half for the nearest group. The mask
// lets a reused cell keep its parsed style when unrelated inputs change.
pub const Variant = enum(u5) {
    first,
    last,
    odd,
    even,
    only,
    hover,
    active,
    focus,
    disabled,
    selected,
    checked,
    indeterminate,
    expanded,
    busy,
    invalid,
    pressed,

    @"focus-visible",
    @"focus-within",
    @"data-dragging",
    // One byte per node, in the same bit order as calendar.js.
    @"data-range-start",
    @"data-range-end",
    @"data-range-middle",
    @"data-range-preview-start",
    @"data-range-preview-end",
    @"data-range-preview-middle",
    @"data-today",
    @"data-outside",

    pub fn bit(self: Variant) u64 {
        return @as(u64, 1) << @backingInt(self);
    }
};

pub const ParsedClasses = struct {
    variant_mask: u64 = 0,
    variant_value: u64 = 0,
    group: bool = false,
    uses_theme: bool = false,
    translate_x: f32 = 0,
    translate_y: f32 = 0,
    style: ops.Style = .{},
    states: [4]?ops.StateStyle = .{ null, null, null, null },

    // Track which style groups were explicitly set by `class` so inline `style`
    // overrides cleanly without clobbering.
    has_display: bool = false,
    has_flex_direction: bool = false,
    has_justify: bool = false,
    has_align: bool = false,
    has_flex_wrap: bool = false,
    has_flex_grow: bool = false,
    has_flex_shrink: bool = false,
    has_width: bool = false,
    has_height: bool = false,
    has_min_width: bool = false,
    has_min_height: bool = false,
    has_pad_t: bool = false,
    has_pad_r: bool = false,
    has_pad_b: bool = false,
    has_pad_l: bool = false,
    has_gap_w: bool = false,
    has_gap_h: bool = false,
    has_bg: bool = false,
    has_border_color: bool = false,
    has_border_width: bool = false,
    has_corner_radius: bool = false,
    default_line_height: f32 = 0,
    has_text_color: bool = false,
    has_font_size: bool = false,
    has_font_bold: bool = false,
};

pub fn parse(class_str: []const u8) ParsedClasses {
    return parseWithTheme(class_str, &.{});
}

pub fn parseWithTheme(class_str: []const u8, theme: *const Theme) ParsedClasses {
    return parseVariants(class_str, theme, 0);
}

// Relative order of the supported subset of nsh-core/tailwind/rank.
// Group variants precede own variants. aria-* follows pseudo-classes.
fn variantRank(variant: Variant, aria: bool) u6 {
    if (aria) return switch (variant) {
        .busy => 19,
        .checked => 20,
        .expanded => 21,
        .invalid => 22,
        .pressed => 23,
        .selected => 24,
        else => 18,
    };
    return switch (variant) {
        .first => 1,
        .last => 2,
        .only => 3,
        .odd => 4,
        .even => 5,
        .checked => 6,
        .indeterminate => 7,
        .selected => 8,
        .@"focus-within" => 9,
        .hover => 10,
        .focus => 11,
        .@"focus-visible" => 12,
        .active => 13,
        .disabled => 14,
        else => 25,
    };
}

pub fn parseVariants(class_str: []const u8, theme: *const Theme, flags: u64) ParsedClasses {
    var out = ParsedClasses{};
    const resolver = Resolver{ .theme = theme, .used = &out.uses_theme };
    // Scan ordinary classes once. Replay the conditional suffix only
    // for ranks actually active on this node. No token array or sorting.
    var pending: u64 = 1;
    var start = class_str.len;
    while (pending != 0) {
        const pass: u6 = @intCast(@ctz(pending));
        pending &= pending - 1;
        const offset = if (pass == 0) 0 else start;
        var it = std.mem.tokenizeAny(u8, class_str[offset..], " \t\r\n");
        tokens: while (it.next()) |raw| {
            if (std.mem.eql(u8, raw, "group")) {
                out.group = true;
                continue;
            }
            var tok = raw;
            var state: ?usize = null;
            var rank: u6 = 0;
            while (std.mem.cut(u8, tok, ":")) |pair| {
                const prefix, const rest = pair;
                if (std.mem.eql(u8, prefix, "dark")) {
                    out.uses_theme = true;
                    if (!theme.dark) continue :tokens;
                    rank = 63;
                } else if (std.mem.eql(u8, prefix, "motion-reduce") or std.mem.eql(u8, prefix, "motion-safe")) {
                    out.uses_theme = true;
                    if (theme.reduce_motion != std.mem.eql(u8, prefix, "motion-reduce")) continue :tokens;
                } else {
                    const State = enum { hover, active, focus, disabled };
                    if (std.meta.stringToEnum(State, prefix)) |key| {
                        const index = @backingInt(key);
                        if (state != null and state != index) continue :tokens;
                        state = index;
                    } else {
                        const group = std.mem.cutPrefix(u8, prefix, "group-");
                        const attr = group orelse prefix;
                        const name = std.mem.cutPrefix(u8, attr, "aria-") orelse attr;
                        const variant = std.meta.stringToEnum(Variant, name) orelse break;
                        const flag = if (group != null) variant.bit() << 32 else variant.bit();
                        out.uses_theme = true;
                        out.variant_mask |= flag;
                        if (flags & flag == 0) continue :tokens;
                        out.variant_value |= flag;
                        const order = variantRank(variant, attr.len != name.len);
                        rank = @max(rank, if (group == null) order + 26 else order);
                    }
                }
                tok = rest;
            }
            if (rank != pass) {
                if (pass == 0) {
                    pending |= @as(u64, 1) << rank;
                    start = @min(start, it.index - raw.len);
                }
                continue;
            }
            if (state) |index| {
                // Keep the visual-only fast path. Layout utilities need
                // normal style resolution, but only when their bit changes.
                if (applyStateToken(resolver, &out.states[index], tok)) continue;
                const states = [_]Variant{ .hover, .active, .focus, .disabled };
                const flag = states[index].bit();
                out.uses_theme = true;
                out.variant_mask |= flag;
                if (flags & flag != 0) {
                    out.variant_value |= flag;
                    applyBaseToken(resolver, &out, tok);
                }
            } else {
                applyBaseToken(resolver, &out, tok);
            }
        }
    }
    if (out.style.paragraph.line_height == 0) out.style.paragraph.line_height = out.default_line_height;
    out.style.text_mask = .{ .color = out.has_text_color, .size = out.has_font_size, .weight = out.has_font_bold };
    return out;
}

fn outlineToken(resolver: Resolver, out: *ops.Outline, tok: []const u8) bool {
    if (std.mem.eql(u8, tok, "outline")) {
        out.width = 1;
        out.mask |= 1;
        return true;
    }
    const negative = std.mem.startsWith(u8, tok, "-outline-offset-");
    const value = std.mem.cutPrefix(u8, if (negative) tok[1..] else tok, "outline-") orelse return false;
    if (std.meta.stringToEnum(@TypeOf(out.style), value)) |style| {
        out.style = style;
        out.mask |= 8;
        return true;
    }
    const offset = std.mem.cutPrefix(u8, value, "offset-");
    var raw = offset orelse value;
    if (raw.len > 2 and raw[0] == '[' and raw[raw.len - 1] == ']') {
        raw = raw[1 .. raw.len - 1];
        if (std.mem.endsWith(u8, raw, "px")) raw = raw[0 .. raw.len - 2];
    }
    if (std.fmt.parseFloat(f32, raw)) |n| {
        if (!std.math.isFinite(n)) return false;
        if (offset != null) {
            out.offset = if (negative) -n else n;
            out.mask |= 2;
        } else {
            out.width = @max(0, n);
            out.mask |= 1;
        }
    } else |_| {
        if (offset != null) return false;
        out.setColor(resolver.color(value) orelse return false);
    }
    return true;
}

fn applyStateToken(resolver: Resolver, slot: *?ops.StateStyle, tok: []const u8) bool {
    var ss = slot.* orelse ops.StateStyle{};
    if (outlineToken(resolver, &ss.outline, tok)) {
        slot.* = ss;
        return true;
    }
    var matched = true;
    if (std.mem.startsWith(u8, tok, "bg-")) {
        if (resolver.color(tok[3..])) |c| ss.bg = c else matched = false;
    } else if (std.mem.cutPrefix(u8, tok, "text-")) |token| {
        if (resolver.color(token)) |c| ss.color = c else matched = false;
    } else if (std.mem.startsWith(u8, tok, "border-")) {
        const rest = tok[7..];
        if (std.mem.eql(u8, rest, "0")) ss.border_width = 0 else if (std.mem.eql(u8, rest, "2")) ss.border_width = 2 else if (std.mem.eql(u8, rest, "4")) ss.border_width = 4 else if (std.mem.eql(u8, rest, "8")) ss.border_width = 8 else if (resolver.color(rest)) |c| ss.border_color = c else matched = false;
    } else if (std.mem.eql(u8, tok, "border")) {
        ss.border_width = 1;
    } else if (resolver.radius(tok)) |r| {
        if (r.mask != 0) return false;
        ss.corner_radius = r.size;
    } else if (parseOpacity(tok)) |op| {
        ss.opacity = op;
    } else {
        matched = false;
    }
    if (matched) slot.* = ss;
    return matched;
}

fn sideBorder(resolver: Resolver, sides: *ops.BorderSides, token: []const u8) bool {
    if (token.len == 0 or (token.len > 1 and token[1] != '-')) return false;
    const mask: u8 = switch (token[0]) {
        't' => 1,
        'r' => 2,
        'b' => 4,
        'l' => 8,
        'x' => 10,
        'y' => 5,
        else => return false,
    };
    const arg = if (token.len == 1) "1" else token[2..];
    const number = if (arg.len > 2 and arg[0] == '[' and arg[arg.len - 1] == ']') arg[1 .. arg.len - 1] else arg;
    const value = std.mem.cutSuffix(u8, number, "px") orelse number;
    if (std.fmt.parseFloat(f32, value)) |width| {
        if (!std.math.isFinite(width) or width < 0) return true;
        inline for (0..4) |i| if (mask & (1 << i) != 0) {
            sides.widths[i] = width;
        };
        sides.width_mask |= mask;
    } else |_| if (resolver.color(arg)) |c| {
        var rgba: [4]u8 = undefined;
        for (&rgba, [_]f32{ c.r, c.g, c.b, c.a }) |*dst, ch| dst.* = @intFromFloat(@round(std.math.clamp(ch, 0, 1) * 255));
        inline for (0..4) |i| if (mask & (1 << i) != 0) {
            sides.colors[i] = rgba;
        };
        sides.color_mask |= mask;
    }
    return true;
}

fn applyBaseToken(resolver: Resolver, out: *ParsedClasses, tok: []const u8) void {
    if (outlineToken(resolver, &out.style.outline, tok)) return;
    // Display & Flex
    if (std.mem.eql(u8, tok, "flex")) {
        out.style.display = .flex;
        out.has_display = true;
    } else if (std.mem.eql(u8, tok, "block")) {
        out.style.display = .block;
        out.has_display = true;
    } else if (std.mem.eql(u8, tok, "hidden")) {
        out.style.display = .none;
        out.has_display = true;
    } else if (std.mem.startsWith(u8, tok, "z-") or std.mem.startsWith(u8, tok, "-z-")) {
        const negative = tok[0] == '-';
        var raw = if (negative) tok[3..] else tok[2..];
        if (!negative and std.mem.eql(u8, raw, "auto")) {
            out.style.z_index = 0;
            return;
        }
        if (raw.len > 2 and raw[0] == '[' and raw[raw.len - 1] == ']') {
            raw = raw[1 .. raw.len - 1];
        } else {
            for (raw) |c| if (!std.ascii.isDigit(c)) return;
        }
        const z = std.fmt.parseInt(i32, raw, 10) catch return;
        out.style.z_index = if (negative) 0 -| z else z;
    } else if (std.mem.cutPrefix(u8, tok, "object-")) |mode| {
        out.style.object_fit = if (std.mem.eql(u8, mode, "none")) .center else if (std.mem.eql(u8, mode, "scale-down")) .scale_down else std.meta.stringToEnum(ops.ImageFit, mode) orelse return;
    } else if (std.mem.cutPrefix(u8, tok, "select-")) |mode| {
        out.style.user_select = std.meta.stringToEnum(ops.UserSelect, mode) orelse return;
    } else if (std.mem.eql(u8, tok, "overflow-hidden") or std.mem.eql(u8, tok, "overflow-clip")) {
        out.style.overflow = .hidden;
    } else if (std.mem.eql(u8, tok, "overflow-visible")) {
        out.style.overflow = .visible;
    } else if (std.mem.eql(u8, tok, "flex-row")) {
        out.style.flex_direction = .row;
        out.has_flex_direction = true;
    } else if (std.mem.eql(u8, tok, "flex-col")) {
        out.style.flex_direction = .column;
        out.has_flex_direction = true;
    } else if (std.mem.eql(u8, tok, "flex-row-reverse") or std.mem.eql(u8, tok, "flex-col-reverse")) {
        out.style.flex_direction = if (tok[5] == 'r') .row_reverse else .column_reverse;
        out.has_flex_direction = true;
    } else if (std.mem.eql(u8, tok, "flex-wrap") or std.mem.eql(u8, tok, "flex-nowrap") or std.mem.eql(u8, tok, "flex-wrap-reverse")) {
        out.style.flex_wrap = !std.mem.eql(u8, tok, "flex-nowrap");
        out.style.wrap_reverse = std.mem.eql(u8, tok, "flex-wrap-reverse");
        out.has_flex_wrap = true;
    } else if (std.mem.eql(u8, tok, "flex-1")) {
        out.style.flex_basis = .{ .px = 0 };
        out.style.flex_grow = 1;
        out.style.flex_shrink = 1;
        out.has_flex_grow = true;
        out.has_flex_shrink = true;
    } else if (std.mem.eql(u8, tok, "shrink-0") or std.mem.eql(u8, tok, "shrink")) {
        out.style.flex_shrink = if (tok.len == 6) 1 else 0;
        out.has_flex_shrink = true;
    } else if (std.mem.eql(u8, tok, "grow")) {
        out.style.flex_grow = 1;
        out.has_flex_grow = true;
    } else if (std.mem.eql(u8, tok, "items-start")) {
        out.style.align_items = .flex_start;
        out.has_align = true;
    } else if (std.mem.eql(u8, tok, "items-center")) {
        out.style.align_items = .center;
        out.has_align = true;
    } else if (std.mem.eql(u8, tok, "items-end")) {
        out.style.align_items = .flex_end;
        out.has_align = true;
    } else if (std.mem.eql(u8, tok, "items-baseline")) {
        out.style.align_items = .baseline;
        out.has_align = true;
    } else if (std.mem.eql(u8, tok, "items-stretch")) {
        out.style.align_items = .stretch;
        out.has_align = true;
    } else if (std.mem.eql(u8, tok, "justify-start")) {
        out.style.justify_content = .flex_start;
        out.has_justify = true;
    } else if (std.mem.eql(u8, tok, "justify-center")) {
        out.style.justify_content = .center;
        out.has_justify = true;
    } else if (std.mem.eql(u8, tok, "justify-end")) {
        out.style.justify_content = .flex_end;
        out.has_justify = true;
    } else if (std.mem.eql(u8, tok, "justify-between")) {
        out.style.justify_content = .space_between;
        out.has_justify = true;
    } else if (std.mem.eql(u8, tok, "justify-around")) {
        out.style.justify_content = .space_around;
        out.has_justify = true;
    } else if (std.mem.eql(u8, tok, "justify-evenly")) {
        out.style.justify_content = .space_evenly;
        out.has_justify = true;
    }
    // Padding
    else if (std.mem.startsWith(u8, tok, "p-")) {
        if (parseEdgeSpace(tok[2..])) |v| {
            out.style.padding = ops.Edges.all(v);
            out.has_pad_t = true;
            out.has_pad_r = true;
            out.has_pad_b = true;
            out.has_pad_l = true;
        }
    } else if (std.mem.startsWith(u8, tok, "px-")) {
        if (parseEdgeSpace(tok[3..])) |v| {
            out.style.padding.left = v;
            out.style.padding.right = v;
            out.has_pad_l = true;
            out.has_pad_r = true;
        }
    } else if (std.mem.startsWith(u8, tok, "py-")) {
        if (parseEdgeSpace(tok[3..])) |v| {
            out.style.padding.top = v;
            out.style.padding.bottom = v;
            out.has_pad_t = true;
            out.has_pad_b = true;
        }
    } else if (std.mem.startsWith(u8, tok, "pt-")) {
        if (parseEdgeSpace(tok[3..])) |v| {
            out.style.padding.top = v;
            out.has_pad_t = true;
        }
    } else if (std.mem.startsWith(u8, tok, "pr-")) {
        if (parseEdgeSpace(tok[3..])) |v| {
            out.style.padding.right = v;
            out.has_pad_r = true;
        }
    } else if (std.mem.startsWith(u8, tok, "pb-")) {
        if (parseEdgeSpace(tok[3..])) |v| {
            out.style.padding.bottom = v;
            out.has_pad_b = true;
        }
    } else if (std.mem.startsWith(u8, tok, "pl-")) {
        if (parseEdgeSpace(tok[3..])) |v| {
            out.style.padding.left = v;
            out.has_pad_l = true;
        }
    } else if (std.mem.startsWith(u8, tok, "self-")) {
        const values = std.StaticStringMap(ops.AlignItems).initComptime(.{
            .{ "auto", .auto },     .{ "start", .flex_start }, .{ "end", .flex_end },
            .{ "center", .center }, .{ "stretch", .stretch },  .{ "baseline", .baseline },
        });
        out.style.align_self = values.get(tok[5..]) orelse return;
    } else if (tok.len >= 3 and tok[0] == 'm' and (tok[1] == '-' or tok[2] == '-')) {
        const mask: u4 = switch (tok[1]) {
            '-' => 15,
            'x' => 10,
            'y' => 5,
            't' => 1,
            'r' => 2,
            'b' => 4,
            'l' => 8,
            else => return,
        };
        const raw = tok[if (tok[1] == '-') @as(usize, 2) else 3..];
        const auto = std.mem.eql(u8, raw, "auto");
        const value = if (auto) 0 else parseEdgeSpace(raw) orelse return;
        inline for (ops.Style.edges, 0..) |edge, i| {
            if (mask & (1 << i) != 0) {
                @field(out.style.margin, edge) = value;
                out.style.margin_kind[i] = if (auto) .auto else .px;
            }
        }
    }
    // Gap
    else if (std.mem.startsWith(u8, tok, "gap-x-")) {
        if (parseSpace(tok[6..])) |v| {
            out.style.gap_w = v;
            out.has_gap_w = true;
        }
    } else if (std.mem.startsWith(u8, tok, "gap-y-")) {
        if (parseSpace(tok[6..])) |v| {
            out.style.gap_h = v;
            out.has_gap_h = true;
        }
    } else if (std.mem.startsWith(u8, tok, "gap-")) {
        if (parseSpace(tok[4..])) |v| {
            out.style.gap_w = v;
            out.style.gap_h = v;
            out.has_gap_w = true;
            out.has_gap_h = true;
        }
    } else if (std.mem.eql(u8, tok, "absolute") or std.mem.eql(u8, tok, "relative")) {
        out.style.absolute = tok[0] == 'a';
    } else if (std.mem.eql(u8, tok, "pointer-events-none")) {
        out.style.pointer_events = .none;
    } else if (std.mem.eql(u8, tok, "pointer-events-auto")) {
        out.style.pointer_events = .auto;
    } else if (applyInset(&out.style, tok)) {
        return;
    }
    // Keep translations out of the flex layout. The mount diff applies
    // them after list positioning and reuses the previous measured size.
    else if (std.mem.startsWith(u8, tok, "translate-") or std.mem.startsWith(u8, tok, "-translate-")) {
        const negative = tok[0] == '-';
        const axis = tok[if (negative) @as(usize, 11) else 10..];
        if (axis.len > 2 and axis[1] == '-') {
            const amount = parseSpace(axis[2..]) orelse return;
            if (!std.math.isFinite(amount)) return;
            const shift = if (negative) -amount else amount;
            if (axis[0] == 'x') out.translate_x = shift;
            if (axis[0] == 'y') out.translate_y = shift;
        }
    }
    // Sizing
    else if (std.mem.startsWith(u8, tok, "size-")) {
        if (parseSize(tok[5..])) |v| {
            out.style.width = v;
            out.style.height = v;
            out.has_width = true;
            out.has_height = true;
        }
    } else if (std.mem.startsWith(u8, tok, "w-") or std.mem.startsWith(u8, tok, "h-")) {
        const v = parseSize(tok[2..]) orelse return;
        if (tok[0] == 'w') {
            out.style.width = v;
            out.has_width = true;
        } else {
            out.style.height = v;
            out.has_height = true;
        }
    } else if (std.mem.startsWith(u8, tok, "min-w-")) {
        out.style.min_width = parseSize(tok[6..]) orelse return;
        out.has_min_width = true;
    } else if (std.mem.startsWith(u8, tok, "min-h-")) {
        out.style.min_height = parseSize(tok[6..]) orelse return;
        out.has_min_height = true;
    } else if (std.mem.startsWith(u8, tok, "max-w-")) {
        out.style.max_width = parseSize(tok[6..]) orelse return;
    } else if (std.mem.startsWith(u8, tok, "max-h-")) {
        out.style.max_height = parseSize(tok[6..]) orelse return;
    }
    // Radius & Border & Opacity
    else if (resolver.radius(tok)) |r| {
        if (out.has_corner_radius and r.mask != 0 and out.style.corner_radius == r.size) {
            if (out.style.sides.corner_mask != 0) out.style.sides.corner_mask |= r.mask;
        } else out.style.sides.corner_mask = r.mask;
        out.style.corner_radius = r.size;
        out.has_corner_radius = true;
    } else if (std.mem.eql(u8, tok, "border")) {
        out.style.border_width = 1;
        out.style.sides.width_mask = 0;
        out.has_border_width = true;
    } else if (std.mem.startsWith(u8, tok, "border-")) {
        const rest = tok[7..];
        if (sideBorder(resolver, &out.style.sides, rest)) return;
        if (std.mem.eql(u8, rest, "0")) {
            out.style.sides.width_mask = 0;
            out.style.border_width = 0;
            out.has_border_width = true;
        } else if (std.mem.eql(u8, rest, "2")) {
            out.style.sides.width_mask = 0;
            out.style.border_width = 2;
            out.has_border_width = true;
        } else if (std.mem.eql(u8, rest, "4")) {
            out.style.sides.width_mask = 0;
            out.style.border_width = 4;
            out.has_border_width = true;
        } else if (std.mem.eql(u8, rest, "8")) {
            out.style.sides.width_mask = 0;
            out.style.border_width = 8;
            out.has_border_width = true;
        } else if (resolver.color(rest)) |c| {
            out.style.sides.color_mask = 0;
            out.style.border_color = c;
            out.has_border_color = true;
        }
    } else if (parseOpacity(tok)) |op| {
        out.style.opacity = op;
        out.style.has_opacity = true;
    }
    // Typography
    else if (std.mem.cutPrefix(u8, tok, "line-clamp-")) |count| {
        out.style.paragraph.lines = std.fmt.parseInt(u32, count, 10) catch 0;
    } else if (std.mem.eql(u8, tok, "truncate")) {
        out.style.paragraph.lines = 1;
        out.style.paragraph.overflow = .ellipsis;
    } else if (std.mem.eql(u8, tok, "text-clip")) {
        out.style.paragraph.overflow = .clip;
    } else if (std.mem.eql(u8, tok, "text-ellipsis")) {
        out.style.paragraph.overflow = .ellipsis;
    } else if (std.mem.eql(u8, tok, "italic") or std.mem.eql(u8, tok, "not-italic")) {
        out.style.italic = tok[0] == 'i';
    } else if (std.mem.eql(u8, tok, "underline")) {
        out.style.decoration = .underline;
    } else if (std.mem.eql(u8, tok, "line-through")) {
        out.style.decoration = .strike;
    } else if (std.mem.eql(u8, tok, "no-underline")) {
        out.style.decoration = .none;
    } else if (std.mem.eql(u8, tok, "font-mono")) {
        out.style.paragraph.mono = 1;
    } else if (std.mem.cutPrefix(u8, tok, "leading-")) |v| {
        if (parseSpace(v)) |n| if (std.math.isFinite(n) and n > 0) {
            out.style.paragraph.line_height = n;
        };
    } else if (std.mem.cutPrefix(u8, tok, "tracking-")) |v| {
        const em = std.mem.endsWith(u8, v, "em]");
        const tracking = if (std.mem.startsWith(u8, v, "[") and (em or std.mem.endsWith(u8, v, "px]")) and v.len > 4)
            std.fmt.parseFloat(f32, v[1 .. v.len - 3]) catch return
        else
            std.StaticStringMap(f32).initComptime(.{
                .{ "tighter", -0.05 }, .{ "tight", -0.025 }, .{ "normal", 0 }, .{ "wide", 0.025 }, .{ "wider", 0.05 }, .{ "widest", 0.1 },
            }).get(v) orelse return;
        if (!std.math.isFinite(tracking)) return;
        out.style.tracking_em = em or v[0] != '[';
        out.style.paragraph.tracking = tracking;
    } else if (resolver.textStep(tok)) |step| {
        out.style.font_size = step.size;
        out.has_font_size = true;
        out.default_line_height = step.height;
        if (step.leading) |line| out.style.paragraph.line_height = line;
    } else if (std.mem.eql(u8, tok, "font-bold") or std.mem.eql(u8, tok, "font-semibold")) {
        out.style.font_bold = true;
        out.has_font_bold = true;
    } else if (std.mem.eql(u8, tok, "font-normal") or std.mem.eql(u8, tok, "font-medium")) {
        out.style.font_bold = false;
        out.has_font_bold = true;
    }
    // Colors
    else if (std.mem.startsWith(u8, tok, "bg-")) {
        if (resolver.color(tok[3..])) |c| {
            out.style.bg = c;
            out.has_bg = true;
        }
    } else if (std.mem.startsWith(u8, tok, "text-")) {
        const alignment = std.meta.stringToEnum(@TypeOf(out.style.paragraph.horizontal), tok[5..]);
        if (alignment) |a| {
            out.style.paragraph.horizontal = a;
        } else if (resolver.color(tok[5..])) |c| {
            out.style.text_color = c;
            out.has_text_color = true;
        }
    } else if (std.mem.startsWith(u8, tok, "animate-")) {
        out.style.animation_preset = std.meta.stringToEnum(@import("keyframes.zig").Name, tok[8..]) orelse return;
    } else if (std.mem.eql(u8, tok, "transition")) {
        out.style.transition_ms = 180;
    } else if (std.mem.eql(u8, tok, "duration-150")) {
        out.style.transition_ms = 150;
    } else if (std.mem.eql(u8, tok, "duration-200")) {
        out.style.transition_ms = 200;
    } else if (std.mem.eql(u8, tok, "duration-300")) {
        out.style.transition_ms = 300;
    } else if (std.mem.eql(u8, tok, "duration-500")) {
        out.style.transition_ms = 500;
    }
}

const Resolver = struct {
    theme: *const Theme,
    used: *bool,

    fn number(self: Resolver, name: []const u8) ?f32 {
        self.used.* = true;
        const token = self.theme.get(name) orelse return null;
        return if (token == .number) token.number else null;
    }

    fn length(self: Resolver, arg: []const u8) ?f32 {
        if (std.mem.cutPrefix(u8, arg, "(")) |body| {
            const key = std.mem.cutSuffix(u8, body, ")") orelse return null;
            const name = std.mem.cutPrefix(u8, key, "length:") orelse key;
            return self.number(std.mem.cutPrefix(u8, name, "--") orelse return null);
        }
        if (arg.len < 3 or arg[0] != '[' or arg[arg.len - 1] != ']') return null;
        const val = arg[1 .. arg.len - 1];
        if (std.mem.indexOf(u8, val, "var(") != null) self.used.* = true;
        return @import("theme.zig").classLength(self.theme, std.mem.cutPrefix(u8, val, "length:") orelse val);
    }

    const TextStep = struct { size: f32, height: f32 = 0, leading: ?f32 = null };
    fn textStep(self: Resolver, tok: []const u8) ?TextStep {
        const value = std.mem.cutPrefix(u8, tok, "text-") orelse return null;
        const sep = if (value.len > 0 and value[0] == '[')
            if (std.mem.indexOf(u8, value, "]/")) |i| i + 1 else value.len
        else
            std.mem.indexOfScalar(u8, value, '/') orelse value.len;
        const base = value[0..sep];
        const line = if (sep < value.len) parseSpace(value[sep + 1 ..]) orelse return null else null;
        const sizes = std.StaticStringMap([2]f32).initComptime(.{
            .{ "xs", .{ 12, 16 } },    .{ "sm", .{ 14, 20 } },  .{ "base", .{ 16, 24 } }, .{ "lg", .{ 18, 28 } },
            .{ "xl", .{ 20, 28 } },    .{ "2xl", .{ 24, 32 } }, .{ "3xl", .{ 30, 36 } },  .{ "4xl", .{ 36, 40 } },
            .{ "5xl", .{ 48, 48 } },   .{ "6xl", .{ 60, 60 } }, .{ "7xl", .{ 72, 72 } },  .{ "8xl", .{ 96, 96 } },
            .{ "9xl", .{ 128, 128 } },
        });
        if (sizes.get(base)) |pair| {
            const size = self.number(tok[0 .. 5 + sep]) orelse pair[0];
            return .{ .size = size, .height = size * pair[1] / pair[0], .leading = line };
        }
        return .{ .size = self.length(base) orelse return null, .leading = line };
    }

    const Radius = struct { size: f32, mask: u8 };
    fn radius(self: Resolver, tok: []const u8) ?Radius {
        if (std.mem.eql(u8, tok, "rounded")) return .{ .size = self.number("radius-sm") orelse 4, .mask = 0 };
        var step = std.mem.cutPrefix(u8, tok, "rounded-") orelse return null;
        // Corner mask order follows CALayer on a flipped geometry host.
        const sides = std.StaticStringMap(u8).initComptime(.{
            .{ "t", 3 }, .{ "r", 10 }, .{ "b", 12 }, .{ "l", 5 },  .{ "tl", 1 }, .{ "tr", 2 }, .{ "bl", 4 }, .{ "br", 8 },
            .{ "s", 5 }, .{ "e", 10 }, .{ "ss", 1 }, .{ "se", 2 }, .{ "es", 4 }, .{ "ee", 8 },
        });
        const end = std.mem.indexOfScalar(u8, step, '-') orelse step.len;
        const mask = sides.get(step[0..end]) orelse 0;
        if (mask != 0) step = if (end < step.len) step[end + 1 ..] else "sm";
        const steps = std.StaticStringMap(f32).initComptime(.{
            .{ "xs", 2 }, .{ "sm", 4 }, .{ "md", 6 }, .{ "lg", 8 }, .{ "xl", 12 }, .{ "2xl", 16 }, .{ "3xl", 24 }, .{ "4xl", 32 },
        });
        const size: f32 = if (steps.get(step)) |fallback| blk: {
            var buf: [12]u8 = undefined;
            const name = std.fmt.bufPrint(&buf, "radius-{s}", .{step}) catch unreachable;
            break :blk self.number(name) orelse fallback;
        } else if (std.mem.eql(u8, step, "none")) 0 else if (std.mem.eql(u8, step, "full")) 9999 else self.length(step) orelse return null;
        return .{ .size = @max(0, size), .mask = mask };
    }

    fn color(self: Resolver, value: []const u8) ?ops.Color {
        var parts = std.mem.splitScalar(u8, value, '/');
        const name = parts.next().?;
        var result = parseColor(name) orelse blk: {
            if (name.len == 0 or name[0] == '[') return null;
            // Keep unresolved names too. A runtime theme can introduce them.
            self.used.* = true;
            const token = self.theme.get(name) orelse return null;
            if (token != .color) return null;
            const rgba = token.color;
            break :blk ops.Color.fromHex(@intCast(rgba >> 8), @as(f32, @floatFromInt(rgba & 255)) / 255);
        };
        if (parts.next()) |opacity| {
            const n = std.fmt.parseFloat(f32, opacity) catch return null;
            if (parts.next() != null or !std.math.isFinite(n)) return null;
            result.a *= std.math.clamp(n / 100, 0, 1);
        }
        return result;
    }
};

fn parseOpacity(tok: []const u8) ?f32 {
    if (!std.mem.startsWith(u8, tok, "opacity-")) return null;
    const n = std.fmt.parseFloat(f32, tok[8..]) catch return null;
    return std.math.clamp(n / 100.0, 0.0, 1.0);
}

fn applyInset(style: *ops.Style, token: []const u8) bool {
    const neg = token[0] == '-';
    const tok = token[@intFromBool(neg)..];
    const sides = [_][]const u8{ "top-", "right-", "bottom-", "left-", "inset-x-", "inset-y-", "inset-" };
    const masks = [_]u4{ 1, 2, 4, 8, 10, 5, 15 };
    inline for (sides, masks) |side, mask| {
        if (std.mem.cutPrefix(u8, tok, side)) |v| {
            const sign: f32 = if (neg) -1 else 1;
            const dim: ops.Dim = if (std.mem.eql(u8, v, "auto"))
                .auto
            else if (std.mem.eql(u8, v, "full"))
                .{ .percent = sign }
            else if (std.mem.eql(u8, v, "1/2"))
                .{ .percent = sign * 0.5 }
            else blk: {
                const px = parseSpace(v) orelse return false;
                if (!std.math.isFinite(px)) return false;
                break :blk .{ .px = px * sign };
            };
            inline for (0..4) |i| {
                if (mask & (1 << i) != 0) style.inset[i] = dim;
            }
            return true;
        }
    }
    return false;
}

fn parseSize(s: []const u8) ?ops.Dim {
    if (std.mem.eql(u8, s, "full")) return .{ .percent = 1 };
    if (std.mem.eql(u8, s, "auto") or std.mem.eql(u8, s, "none")) return .auto;
    if (s.len > 3 and s[0] == '[' and std.mem.endsWith(u8, s, "%]")) {
        const percent = std.fmt.parseFloat(f32, s[1 .. s.len - 2]) catch return null;
        if (std.math.isFinite(percent) and percent >= 0) return .{ .percent = percent / 100 };
        return null;
    }
    const containers = std.StaticStringMap(u8).initComptime(.{
        .{ "3xs", 16 }, .{ "2xs", 18 }, .{ "xs", 20 },  .{ "sm", 24 },  .{ "md", 28 },
        .{ "lg", 32 },  .{ "xl", 36 },  .{ "2xl", 42 }, .{ "3xl", 48 }, .{ "4xl", 56 },
        .{ "5xl", 64 }, .{ "6xl", 72 }, .{ "7xl", 80 },
    });
    if (containers.get(s)) |rem| return .{ .px = @as(f32, @floatFromInt(rem)) * 16 };
    const px = parseSpace(s) orelse return null;
    return if (std.math.isFinite(px) and px >= 0) .{ .px = px } else null;
}

fn parseEdgeSpace(s: []const u8) ?f32 {
    if (s.len > 2 and s[0] == '[' and s[s.len - 1] == ']')
        return @import("css_space.zig").parse(s[1 .. s.len - 1], true);
    return parseSpace(s);
}

fn parseSpace(s: []const u8) ?f32 {
    const value = rawSpace(s) orelse return null;
    return if (std.math.isFinite(value)) value else null;
}

fn rawSpace(s: []const u8) ?f32 {
    if (std.mem.startsWith(u8, s, "[") and std.mem.endsWith(u8, s, "px]")) {
        return std.fmt.parseFloat(f32, s[1 .. s.len - 3]) catch null;
    }
    if (std.mem.eql(u8, s, "px")) return 1;
    const n = std.fmt.parseFloat(f32, s) catch return null;
    return n * 4.0;
}

fn parseColor(s: []const u8) ?ops.Color {
    if (s.len >= 2 and s[0] == '[' and s[s.len - 1] == ']') {
        const rgba = @import("css_color.zig").parse(s[1 .. s.len - 1]) orelse return null;
        return ops.Color.fromHex(@intCast(rgba >> 8), @as(f32, @floatFromInt(rgba & 255)) / 255);
    }
    if (std.mem.eql(u8, s, "white")) return ops.Color.white;
    if (std.mem.eql(u8, s, "black")) return ops.Color.black;
    if (std.mem.eql(u8, s, "transparent")) return ops.Color.transparent;

    const palette = [_]struct { name: []const u8, hex: u24 }{
        .{ .name = "slate-50", .hex = 0xF8FAFC },
        .{ .name = "slate-100", .hex = 0xF1F5F9 },
        .{ .name = "slate-200", .hex = 0xE2E8F0 },
        .{ .name = "slate-300", .hex = 0xCBD5E1 },
        .{ .name = "slate-400", .hex = 0x94A3B8 },
        .{ .name = "slate-500", .hex = 0x64748B },
        .{ .name = "slate-600", .hex = 0x475569 },
        .{ .name = "slate-700", .hex = 0x334155 },
        .{ .name = "slate-800", .hex = 0x1E293B },
        .{ .name = "slate-900", .hex = 0x0F172A },
        .{ .name = "slate-950", .hex = 0x020617 },
        .{ .name = "gray-50", .hex = 0xF9FAFB },
        .{ .name = "gray-100", .hex = 0xF3F4F6 },
        .{ .name = "gray-200", .hex = 0xE5E7EB },
        .{ .name = "gray-300", .hex = 0xD1D5DB },
        .{ .name = "gray-400", .hex = 0x9CA3AF },
        .{ .name = "gray-500", .hex = 0x6B7280 },
        .{ .name = "gray-600", .hex = 0x4B5563 },
        .{ .name = "gray-700", .hex = 0x374151 },
        .{ .name = "gray-800", .hex = 0x1F2937 },
        .{ .name = "gray-900", .hex = 0x111827 },
        .{ .name = "gray-950", .hex = 0x0B1120 },
        .{ .name = "blue-50", .hex = 0xEFF6FF },
        .{ .name = "blue-100", .hex = 0xDBEAFE },
        .{ .name = "blue-500", .hex = 0x3B82F6 },
        .{ .name = "blue-600", .hex = 0x2563EB },
        .{ .name = "blue-700", .hex = 0x1D4ED8 },
        .{ .name = "blue-800", .hex = 0x1E40AF },
        .{ .name = "emerald-50", .hex = 0xECFDF5 },
        .{ .name = "emerald-300", .hex = 0x6EE7B7 },
        .{ .name = "emerald-500", .hex = 0x10B981 },
        .{ .name = "emerald-600", .hex = 0x059669 },
        .{ .name = "emerald-800", .hex = 0x065F46 },
        .{ .name = "emerald-900", .hex = 0x064E3B },
        .{ .name = "red-50", .hex = 0xFEF2F2 },
        .{ .name = "red-100", .hex = 0xFEE2E2 },
        .{ .name = "red-500", .hex = 0xEF4444 },
        .{ .name = "red-600", .hex = 0xDC2626 },
        .{ .name = "red-700", .hex = 0xB91C1C },
        .{ .name = "amber-50", .hex = 0xFFFBEB },
        .{ .name = "amber-500", .hex = 0xF59E0B },
        .{ .name = "amber-600", .hex = 0xD97706 },
    };
    for (palette) |entry| {
        if (std.mem.eql(u8, s, entry.name)) {
            return ops.Color.fromHex(entry.hex, 1.0);
        }
    }
    return null;
}
