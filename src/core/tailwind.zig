//! Native Zig Tailwind-subset utility parser (`class="..."`).
//!
//! Zero heap allocations on the hot path: parses space-separated utility tokens directly
//! into `ops.Style` + `ops.StateStyle` (`hover:`, `active:`, `focus:`, `disabled:`).

const std = @import("std");
const ops = @import("ops.zig");

const shadow = @import("shadow.zig");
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
    @"data-filled",

    pub fn bit(self: Variant) u64 {
        return @as(u64, 1) << @backingInt(self);
    }
};

// nsh-core tailwind::Space applies to every element except the last.
// A normal rule sits below the child's margins. An important one overrides.
pub const Space = struct {
    values: [2]f32 = .{ 0, 0 },
    set: u8 = 0,
    reverse: u8 = 0,
    important: u8 = 0,
    percent: u8 = 0,

    fn parse(self: *Space, resolver: Resolver, raw: []const u8) bool {
        const negative = raw[0] == '-';
        const key = std.mem.cutPrefix(u8, raw[@intFromBool(negative)..], "space-") orelse return false;
        if (key.len < 3 or (key[0] != 'x' and key[0] != 'y') or key[1] != '-') return false;
        const axis: usize = @intFromBool(key[0] == 'y');
        const mask: u8 = if (axis == 0) 1 else 2;
        const important = key[key.len - 1] == '!';
        const s = key[2 .. key.len - @as(usize, @intFromBool(important))];
        if (std.mem.eql(u8, s, "reverse")) {
            self.reverse |= mask;
            return true;
        }
        if (self.important & mask != 0 and !important) return true;
        const pct = if (s.len > 3 and s[0] == '[' and std.mem.endsWith(u8, s, "%]")) std.fmt.parseFloat(f32, s[1 .. s.len - 2]) catch return true else null;
        const v = if (pct) |n| n / 100 else parseEdgeSpace(resolver, s) orelse return true;
        if (!std.math.isFinite(v)) return true;
        self.values[axis] = if (negative) -v else v;
        self.set |= mask;
        self.percent &= ~mask;
        if (pct != null) self.percent |= mask;
        if (important) self.important |= mask;
        return true;
    }

    pub fn apply(self: Space, style: *ops.Style) void {
        inline for (ops.Style.edges, 0..) |edge, i| {
            const axis = if (i % 2 == 0) 1 else 0;
            const bit: u8 = 1 << axis;
            if (self.set & bit != 0 and (self.important & bit != 0 or style.margin_kind[i] == .unset)) {
                const reverse = (self.reverse & bit != 0) != (axis == 0 and style.rtl);
                const active = (i == 1 or i == 2) != reverse;
                @field(style.margin, edge) = if (active) self.values[axis] else 0;
                style.environment.set(i + 4, .none);
                style.margin_kind[i] = if (active and self.percent & bit != 0) .percent else .px;
            }
        }
    }
};

const Query = struct {
    width: f32,
    maximum: bool,
    rank: u64,

    fn parse(theme: *const Theme, prefix: []const u8) ?Query {
        const upper = std.mem.cutPrefix(u8, prefix, "max-");
        const name = upper orelse std.mem.cutPrefix(u8, prefix, "min-") orelse prefix;
        const defaults = std.StaticStringMap(u8).initComptime(.{
            .{ "sm", 40 }, .{ "md", 48 }, .{ "lg", 64 }, .{ "xl", 80 }, .{ "2xl", 96 },
        });
        var unit: u64 = 0;
        const n: f32 = if (theme.utilities.breakpoints.get(name)) |v| v else if (defaults.get(name)) |rem| blk: {
            unit = 3;
            break :blk @floatFromInt(rem);
        } else if (name.len > 2 and name[0] == '[' and name[name.len - 1] == ']') blk: {
            var arg = name[1 .. name.len - 1];
            inline for (.{ "pt", "px", "rem" }, 1..) |suffix, i| {
                if (std.mem.cutSuffix(u8, arg, suffix)) |raw| {
                    unit = i;
                    arg = raw;
                }
            }
            break :blk @import("css_flex.zig").factor(arg) orelse return null;
        } else return null;
        const width = n * switch (unit) {
            1 => @as(f32, 4.0 / 3.0),
            3 => theme.utilities.rem,
            else => 1,
        };
        if (width < 0 or !std.math.isFinite(width)) return null;
        // CSS unit order, then descending max widths and ascending min widths.
        const bits: u32 = @bitCast(n);
        const rank = (@as(u64, if (upper != null) 52 else 53) << 40) | (unit << 32) | (if (upper != null) ~bits else bits);
        return .{ .width = width, .maximum = upper != null, .rank = rank };
    }
};

pub const ParsedClasses = struct {
    space: Space = .{},
    responsive: bool = false,
    min_width: f32 = 0,
    max_width: f32 = std.math.inf(f32),
    variant_mask: u64 = 0,
    variant_value: u64 = 0,
    group: bool = false,
    uses_theme: bool = false,
    drop_shadow: shadow.Preset = .{},
    text_shadow: shadow.Preset = .{},
    shadows: shadow.Classes = .{},
    transforms: @import("transform.zig").Classes = .{},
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
    leading_ratio: ?f32 = null,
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
    return parseForWidth(class_str, theme, flags, 0);
}

pub fn parseForWidth(class_str: []const u8, theme: *const Theme, flags: u64, width: f32) ParsedClasses {
    return resolve(class_str, theme, flags, width, null);
}

// Keep the paint declaration separate from inline images. Templates own
// parsed stops in their arena and instances copy just the winning image.
pub fn parseForNode(alloc: std.mem.Allocator, class_str: []const u8, theme: *const Theme, flags: u64, width: f32) !ParsedClasses {
    var image: []const u8 = "";
    var parsed = resolve(class_str, theme, flags, width, &image);
    if (image.len != 0) parsed.style.gradients = try @import("gradient.zig").parseClass(alloc, image);
    return parsed;
}

fn resolve(class_str: []const u8, theme: *const Theme, flags: u64, width: f32, image: ?*[]const u8) ParsedClasses {
    var out = ParsedClasses{};
    const resolver = Resolver{ .theme = theme, .used = &out.uses_theme, .image = image };
    // Scan ordinary classes once. Replay the conditional suffix only
    // for ranks actually active on this node. No token array or sorting.
    var pass: u64 = 0;
    var start = class_str.len;
    while (pass != std.math.maxInt(u64)) {
        var next: u64 = std.math.maxInt(u64);
        defer pass = next;
        const offset = if (pass == 0) 0 else start;
        var it = std.mem.tokenizeAny(u8, class_str[offset..], " \t\r\n");
        tokens: while (it.next()) |raw| {
            if (std.mem.eql(u8, raw, "group")) {
                out.group = true;
                continue;
            }
            var tok = raw;
            var state: ?usize = null;
            var rank: u64 = 0;
            while (std.mem.cut(u8, tok, ":")) |pair| {
                const prefix, const rest = pair;
                if (std.mem.eql(u8, prefix, "dark")) {
                    out.uses_theme = true;
                    if (!theme.dark) continue :tokens;
                    rank = 63 << 40;
                } else if (std.mem.eql(u8, prefix, "motion-reduce") or std.mem.eql(u8, prefix, "motion-safe")) {
                    out.uses_theme = true;
                    if (theme.reduce_motion != std.mem.eql(u8, prefix, "motion-reduce")) continue :tokens;
                } else {
                    if (Query.parse(theme, prefix)) |query| {
                        out.uses_theme = true;
                        out.responsive = true;
                        const above = width >= query.width;
                        if (above) out.min_width = @max(out.min_width, query.width) else out.max_width = @min(out.max_width, query.width);
                        if (query.maximum == above) continue :tokens;
                        rank = @max(rank, query.rank);
                        tok = rest;
                        continue;
                    }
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
                        // Once visible, fold its higher-ranked paint into
                        // the same slot as focus. Otherwise the fast focus
                        // pass would overwrite focus-visible at draw time.
                        if (group == null and variant == .@"focus-visible" and state == null) state = 2;
                        const order = variantRank(variant, attr.len != name.len);
                        rank = @max(rank, @as(u64, if (group == null) order + 26 else order) << 40);
                    }
                }
                tok = rest;
            }
            if (rank != pass) {
                if (rank > pass) next = @min(next, rank);
                if (pass == 0) start = @min(start, it.index - raw.len);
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
    out.style.transition.finishUtilities();
    if (out.text_shadow.size != .none) out.style.text_shadow = out.text_shadow.text(out.style.text_color.rgba());
    if (out.leading_ratio) |ratio| {
        out.style.paragraph.line_height = ratio * out.style.font_size;
    } else if (out.style.paragraph.line_height == 0) out.style.paragraph.line_height = out.default_line_height;
    out.style.text_mask = .{ .color = out.has_text_color, .size = out.has_font_size, .weight = out.has_font_bold };
    out.style.has_border_width = out.has_border_width;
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
    if (std.meta.stringToEnum(@TypeOf(out.style), if (std.mem.eql(u8, value, "hidden")) "none" else value)) |style| {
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

fn alphaModifier(s: []const u8) ?u8 {
    const value = if (s.len > 2 and s[0] == '[' and s[s.len - 1] == ']')
        std.fmt.parseFloat(f32, s[1 .. s.len - 1]) catch return null
    else
        (std.fmt.parseFloat(f32, s) catch return null) / 100;
    if (!std.math.isFinite(value) or value < 0 or value > 1) return null;
    return @intFromFloat(@round(value * 255));
}
fn currentColor(name: []const u8) ?@import("css_color.zig").Current {
    const Current = @import("css_color.zig").Current;
    if (name.len < 7) return null;
    const i = std.mem.lastIndexOfScalar(u8, name, '/') orelse name.len;
    const base = name[0..i];
    var result: Current = if (std.mem.eql(u8, base, "current")) .{ .weight = 1 } else blk: {
        if (base.len < 3 or base[0] != '[' or base[base.len - 1] != ']') return null;
        var buf: [512]u8 = undefined;
        const s = base[1 .. base.len - 1];
        if (s.len > buf.len) return null;
        for (s, 0..) |ch, j| buf[j] = if (ch == '_') ' ' else ch;
        break :blk Current.parseDynamic(buf[0..s.len]) orelse return null;
    };
    if (i < name.len) result.alpha *= @as(f32, @floatFromInt(alphaModifier(name[i + 1 ..]) orelse return null)) / 255;
    return result;
}
fn tint(r: Resolver, name: []const u8) ?shadow.Tint {
    if (std.mem.eql(u8, name, "current")) return .{ .mode = .current, .rgba = 255 };
    if (std.mem.cutPrefix(u8, name, "current/")) |alpha| return .{ .mode = .current, .rgba = alphaModifier(alpha) orelse return null };
    return .{ .mode = .fixed, .rgba = (r.color(name) orelse return null).rgba() };
}
fn presetToken(r: Resolver, p: *shadow.Preset, arg: []const u8, inner: bool) void {
    const pair = std.mem.cut(u8, arg, "/");
    if (std.meta.stringToEnum(shadow.Size, if (pair) |parts| parts[0] else arg)) |size| {
        if (size == .default or (inner and @backingInt(size) > @backingInt(shadow.Size.sm))) return;
        if (pair) |parts| p.alpha = alphaModifier(parts[1]) orelse return;
        p.size = size;
    } else p.tint = tint(r, arg) orelse return;
}
fn shadowToken(r: Resolver, c: *shadow.Classes, token: []const u8) bool {
    const eq = std.mem.eql;
    if (eq(u8, token, "ring")) c.ring = 1 else if (eq(u8, token, "inset-ring")) c.inset = 1 else if (eq(u8, token, "ring-inset")) c.ring_inset = true else if (eq(u8, token, "shadow")) c.shadow.size = .default else if (std.mem.cutPrefix(u8, token, "shadow-")) |s| {
        presetToken(r, &c.shadow, s, false);
    } else if (std.mem.cutPrefix(u8, token, "inset-shadow-")) |s| {
        presetToken(r, &c.inner, s, true);
    } else {
        inline for (.{ "inset-ring-", "ring-offset-", "ring-" }, .{ "inset", "offset", "ring" }) |prefix, key| {
            if (std.mem.cutPrefix(u8, token, prefix)) |arg| {
                if (r.length(arg) orelse if (std.fmt.parseInt(u16, arg, 10)) |v| @as(?f32, @floatFromInt(v)) else |_| null) |w| {
                    @field(c, key) = w;
                } else @field(c, key ++ "_color") = tint(r, arg) orelse return true;
                return true;
            }
        }
        return false;
    }
    return true;
}

fn transformToken(r: Resolver, out: *@import("transform.zig").Classes, token: []const u8) bool {
    const negative = token[0] == '-';
    const key = if (negative) token[1..] else token;
    const prop, const value = std.mem.cut(u8, key, "-") orelse return false;
    const op = std.meta.stringToEnum(enum { translate, scale, rotate, skew, transform, perspective, origin, backface }, prop) orelse return false;
    const eq = std.mem.eql;
    const none = eq(u8, value, "none");
    const axis: u8 = if (value.len > 2 and value[1] == '-' and value[0] >= 'x' and value[0] <= 'z') value[0] else 0;
    const amount = if (axis != 0) value[2..] else value;
    const arbitrary = if (std.mem.cutPrefix(u8, amount, "[")) |tail| std.mem.cutSuffix(u8, tail, "]") else null;
    const sign: f32 = if (negative) -1 else 1;
    switch (op) {
        .translate => {
            const pct = if (arbitrary) |a| std.mem.cutSuffix(u8, a, "%") else null;
            const fraction = std.mem.cut(u8, amount, "/");
            const full = eq(u8, amount, "full");
            const n: f32 = if (none) 0 else if (full) 100 else if (pct) |s| std.fmt.parseFloat(f32, s) catch return false else if (fraction) |pair| blk: {
                const a = std.fmt.parseFloat(f32, pair[0]) catch return false;
                const b = std.fmt.parseFloat(f32, pair[1]) catch return false;
                if (b == 0) return false;
                break :blk 100 * a / b;
            } else parseSpace(r, amount) orelse return false;
            if (!std.math.isFinite(n)) return false;
            for (0..2) |i| if (axis == 0 or axis == 'x' + i) {
                out.translation[i] = n * sign;
                out.fraction[i] = full or pct != null or fraction != null;
            };
        },
        .scale => {
            const factor: f32 = if (none) 1 else if (arbitrary) |s| std.fmt.parseFloat(f32, s) catch return false else if (std.mem.cutPrefix(u8, amount, "(")) |tail| blk: {
                const name = std.mem.cutSuffix(u8, tail, ")") orelse return false;
                break :blk r.number(std.mem.cutPrefix(u8, name, "number:--") orelse std.mem.cutPrefix(u8, name, "--") orelse return false) orelse return false;
            } else (std.fmt.parseFloat(f32, amount) catch return false) / 100;
            if (!std.math.isFinite(factor)) return false;
            if (axis == 0 or axis == 'x') out.scale[0] = factor * sign;
            if (axis == 0 or axis == 'y') out.scale[1] = factor * sign;
        },
        .rotate, .skew => {
            const raw = arbitrary orelse amount;
            const angle = if (none) 0 else (std.fmt.parseFloat(f32, std.mem.cutSuffix(u8, raw, "deg") orelse raw) catch return false) * sign;
            if (!std.math.isFinite(angle)) return false;
            if (op == .skew) {
                if (axis == 0 or axis == 'x') out.functions[3] = angle;
                if (axis == 0 or axis == 'y') out.functions[4] = angle;
            } else if (axis == 0) out.rotate = angle else out.functions[axis - 'x'] = angle;
        },
        .transform => if (none) {
            out.functions = @splat(0);
        } else return false,
        .origin => {
            var buf: [96]u8 = undefined;
            const s = arbitrary orelse value;
            if (s.len > buf.len) return false;
            for (s, 0..) |ch, i| buf[i] = if (ch == '_' or (arbitrary == null and ch == '-')) ' ' else ch;
            out.origin = @import("transform.zig").Origin.parse(buf[0..s.len]) orelse return false;
        },
        .perspective => {
            const distances = std.StaticStringMap(f32).initComptime(.{ .{ "none", 0 }, .{ "dramatic", 100 }, .{ "near", 300 }, .{ "normal", 500 }, .{ "midrange", 800 }, .{ "distant", 1200 } });
            out.perspective = distances.get(value) orelse r.length(value) orelse return false;
            return true;
        },
        .backface => out.back = if (eq(u8, value, "hidden")) 2 else if (eq(u8, value, "visible")) 1 else return false,
    }
    out.used = true;
    return true;
}

fn applyBaseToken(resolver: Resolver, out: *ParsedClasses, tok: []const u8) void {
    if (tok.len > 7 and (tok[0] == 's' or tok[0] == '-') and out.space.parse(resolver, tok)) return;
    if (outlineToken(resolver, &out.style.outline, tok)) return;
    if (std.mem.eql(u8, tok, "drop-shadow")) {
        out.drop_shadow.size = .default;
        return;
    }
    if (std.mem.cutPrefix(u8, tok, "drop-shadow-")) |s| return presetToken(resolver, &out.drop_shadow, s, false);
    if (std.mem.cutPrefix(u8, tok, "text-shadow-")) |s| return presetToken(resolver, &out.text_shadow, s, false);
    if (tok.len >= 4 and (tok[0] == 'r' or tok[0] == 's' or tok[0] == 'i') and shadowToken(resolver, &out.shadows, tok)) return;
    if (tok.len >= 6 and switch (tok[0]) {
        '-', 't', 'r', 's', 'o', 'p', 'b' => true,
        else => false,
    } and transformToken(resolver, &out.transforms, tok)) return;
    // Display & Flex
    if (std.mem.eql(u8, tok, "flex")) {
        out.style.display = .flex;
        out.has_display = true;
    } else if (std.mem.eql(u8, tok, "block") or std.mem.eql(u8, tok, "inline-block") or std.mem.eql(u8, tok, "inline")) {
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
    } else if (std.mem.cutPrefix(u8, tok, "cursor-")) |name| {
        const cursor = ops.Cursor.parse(name);
        if (cursor != .unset) out.style.cursor = cursor;
    } else if (std.mem.eql(u8, tok, "visible")) {
        out.style.visibility = .visible;
    } else if (std.mem.eql(u8, tok, "invisible") or std.mem.eql(u8, tok, "collapse")) {
        out.style.visibility = .hidden;
    } else if (std.mem.cutPrefix(u8, tok, "object-")) |mode| {
        if (std.mem.eql(u8, mode, "none")) out.style.object_fit = .center else if (std.mem.eql(u8, mode, "scale-down")) out.style.object_fit = .scale_down else if (!std.mem.eql(u8, mode, "center") and std.meta.stringToEnum(ops.ImageFit, mode) != null) {
            out.style.object_fit = std.meta.stringToEnum(ops.ImageFit, mode);
        } else {
            const arbitrary = mode.len > 2 and mode[0] == '[' and mode[mode.len - 1] == ']';
            const arg = if (arbitrary) mode[1 .. mode.len - 1] else mode;
            var buf: [128]u8 = undefined;
            if (arg.len > buf.len) return;
            for (arg, 0..) |ch, i| buf[i] = if (ch == '-' and !arbitrary) ' ' else ch;
            out.style.image_position.merge(ops.ObjectPosition.parse(buf[0..arg.len]) orelse return);
        }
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
    } else if (std.mem.startsWith(u8, tok, "self-")) {
        const values = std.StaticStringMap(ops.AlignItems).initComptime(.{
            .{ "auto", .auto },     .{ "start", .flex_start }, .{ "end", .flex_end },
            .{ "center", .center }, .{ "stretch", .stretch },  .{ "baseline", .baseline },
        });
        out.style.align_self = values.get(tok[5..]) orelse return;
    } else if (tok.len >= 3 and (tok[0] == 'p' or tok[0] == 'm') and (tok[1] == '-' or tok[2] == '-')) {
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
        const margin = tok[0] == 'm';
        const auto = margin and std.mem.eql(u8, raw, "auto");
        const term = if (auto) spacing.Term{ .value = 0 } else edgeTerm(resolver, raw) orelse return;
        inline for (ops.Style.edges, 0..) |edge, i| {
            if (mask & (1 << i) != 0) {
                if (margin) {
                    @field(out.style.margin, edge) = term.value;
                    out.style.margin_kind[i] = if (auto) .auto else .px;
                    out.style.environment.set(i + 4, term.variable);
                } else {
                    @field(out.style.padding, edge) = term.value;
                    @field(out, "has_pad_" ++ edge[0..1]) = true;
                    out.style.environment.set(i, term.variable);
                }
            }
        }
    }
    // Gap
    else if (std.mem.startsWith(u8, tok, "gap-x-")) {
        if (parseSpace(resolver, tok[6..])) |v| {
            out.style.gap_w = v;
            out.has_gap_w = true;
        }
    } else if (std.mem.startsWith(u8, tok, "gap-y-")) {
        if (parseSpace(resolver, tok[6..])) |v| {
            out.style.gap_h = v;
            out.has_gap_h = true;
        }
    } else if (std.mem.startsWith(u8, tok, "gap-")) {
        if (parseSpace(resolver, tok[4..])) |v| {
            out.style.gap_w = v;
            out.style.gap_h = v;
            out.has_gap_w = true;
            out.has_gap_h = true;
        }
    } else if (std.mem.eql(u8, tok, "box-border") or std.mem.eql(u8, tok, "box-content")) {
        out.style.content_box = tok[4] == 'c';
    } else if (std.mem.cutPrefix(u8, tok, "aspect-")) |value| {
        const raw = if (value.len >= 2 and value[0] == '[' and value[value.len - 1] == ']') value[1 .. value.len - 1] else value;
        out.style.aspect_ratio = if (std.mem.eql(u8, raw, "square")) 1 else if (std.mem.eql(u8, raw, "video")) 16.0 / 9.0 else if (std.mem.eql(u8, raw, "auto")) 0 else @import("css_flex.zig").ratio(raw) orelse return;
    } else if (std.meta.stringToEnum(ops.Position, tok)) |position| {
        out.style.position = position;
    } else if (std.mem.eql(u8, tok, "pointer-events-none")) {
        out.style.pointer_events = .none;
    } else if (std.mem.eql(u8, tok, "pointer-events-auto")) {
        out.style.pointer_events = .auto;
    } else if (applyInset(resolver, &out.style, tok)) {
        return;
    }
    // Sizing
    else if (std.mem.startsWith(u8, tok, "size-")) {
        if (parseSize(resolver, tok[5..])) |v| {
            out.style.width = v;
            out.style.height = v;
            out.has_width = true;
            out.has_height = true;
        }
    } else if (std.mem.startsWith(u8, tok, "w-") or std.mem.startsWith(u8, tok, "h-")) {
        const v = parseSize(resolver, tok[2..]) orelse return;
        if (tok[0] == 'w') {
            out.style.width = v;
            out.has_width = true;
        } else {
            out.style.height = v;
            out.has_height = true;
        }
    } else if (std.mem.startsWith(u8, tok, "min-w-")) {
        out.style.min_width = parseSize(resolver, tok[6..]) orelse return;
        out.has_min_width = true;
    } else if (std.mem.startsWith(u8, tok, "min-h-")) {
        out.style.min_height = parseSize(resolver, tok[6..]) orelse return;
        out.has_min_height = true;
    } else if (std.mem.startsWith(u8, tok, "max-w-")) {
        out.style.max_width = parseSize(resolver, tok[6..]) orelse return;
    } else if (std.mem.startsWith(u8, tok, "max-h-")) {
        out.style.max_height = parseSize(resolver, tok[6..]) orelse return;
    }
    // Radius & Border & Opacity
    else if (resolver.radius(tok)) |r| {
        if (r.mask == 0) {
            out.style.corner_radius = r.size;
            out.style.sides.corner_mask = 0;
        } else {
            out.style.sides.corner_mask |= r.mask;
            inline for (0..4) |i| if (r.mask & (1 << i) != 0) {
                out.style.sides.radii[i] = r.size;
            };
        }
        out.has_corner_radius = true;
    } else if (std.mem.eql(u8, tok, "border")) {
        out.style.border_width = 1;
        out.style.sides.width_mask = 0;
        out.has_border_width = true;
    } else if (std.mem.startsWith(u8, tok, "border-")) {
        const rest = tok[7..];
        if (sideBorder(resolver, &out.style.sides, rest)) return;
        if (std.meta.stringToEnum(@TypeOf(out.style.sides.pattern), rest)) |pattern| {
            out.style.sides.pattern = pattern;
        } else if (resolver.length(rest)) |w| {
            out.style.sides.width_mask = 0;
            out.style.border_width = @max(0, w);
            out.has_border_width = true;
        } else if (std.mem.eql(u8, rest, "0")) {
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
        } else if (currentColor(rest)) |c| {
            out.style.current_border = c;
            out.style.border_color = null;
            out.has_border_color = true;
            out.style.sides.color_mask = 0;
        } else if (resolver.color(rest)) |c| {
            out.style.current_border = .{};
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
    } else if (std.mem.cutPrefix(u8, tok, "font-features-[")) |tail| {
        const raw = std.mem.cutSuffix(u8, tail, "]") orelse return;
        out.style.paragraph.features = @import("font_features.zig").classValue(raw) orelse return;
        out.style.paragraph_mask |= ops.Paragraph.features_bit;
    } else if (@import("font_features.zig").utility(tok, &out.style.paragraph.variant)) {
        out.style.paragraph_mask |= ops.Paragraph.variant_bit;
    } else if (std.mem.cutPrefix(u8, tok, "align-")) |tail| {
        const value = if (std.mem.cutPrefix(u8, tail, "[")) |raw| std.mem.cutSuffix(u8, raw, "]") orelse return else tail;
        out.style.vertical_align = @import("inline_box.zig").Align.parse(value, resolver.theme.utilities.rem) orelse return;
    } else if (std.mem.eql(u8, tok, "normal-case")) {
        out.style.text_transform = .none;
    } else if (std.mem.eql(u8, tok, "uppercase") or std.mem.eql(u8, tok, "lowercase") or std.mem.eql(u8, tok, "capitalize")) {
        out.style.text_transform = std.meta.stringToEnum(ops.TextTransform, tok).?;
    } else if (std.mem.eql(u8, tok, "italic") or std.mem.eql(u8, tok, "not-italic")) {
        out.style.italic = tok[0] == 'i';
    } else if (std.mem.cutPrefix(u8, tok, "decoration-")) |v| {
        const d = &out.style.decoration;
        if (std.meta.stringToEnum(@TypeOf(d.pattern), v)) |pat| d.pattern = pat else if (std.mem.eql(u8, v, "auto") or std.mem.eql(u8, v, "from-font")) {
            d.thickness = 0;
            d.fields |= ops.Decoration.weight;
        } else if (resolver.length(v) orelse (std.fmt.parseFloat(f32, v) catch null)) |t| {
            if (std.math.isFinite(t) and t >= 0) {
                d.thickness = t;
                d.fields |= ops.Decoration.weight;
            }
        } else if (resolver.color(v)) |c| {
            std.mem.writeInt(u32, &d.rgba, c.rgba(), .big);
            d.fields |= ops.Decoration.ink;
        }
    } else if (std.mem.cutPrefix(u8, tok, "underline-offset-")) |v| {
        const d = &out.style.decoration;
        if (std.mem.eql(u8, v, "auto")) {
            d.fields = (d.fields & ~@as(u8, ops.Decoration.distance)) | ops.Decoration.auto_distance;
            d.offset = 0;
        } else {
            const n = resolver.length(v) orelse (std.fmt.parseFloat(f32, v) catch return);
            if (!std.math.isFinite(n)) return;
            d.fields = (d.fields & ~@as(u8, ops.Decoration.auto_distance)) | ops.Decoration.distance;
            d.offset = n;
        }
    } else if (std.mem.eql(u8, tok, "underline")) {
        out.style.decoration.lines = .underline;
    } else if (std.mem.eql(u8, tok, "line-through")) {
        out.style.decoration.lines = .strike;
    } else if (std.mem.eql(u8, tok, "no-underline")) {
        out.style.decoration.lines = .none;
    } else if (std.mem.startsWith(u8, tok, "font-") and resolver.theme.utilities.fontFamily.contains(tok[5..])) {
        const family = resolver.theme.utilities.fontFamily.get(tok[5..]).?;
        const api = struct {
            extern fn nsh_font_name([*]const u8, usize) u32;
        };
        if (comptime @import("builtin").os.tag.isDarwin()) out.style.paragraph.family = api.nsh_font_name(family.ptr, family.len);
    } else if (std.mem.eql(u8, tok, "font-mono")) {
        out.style.paragraph.mono = 1;
    } else if (std.mem.cutPrefix(u8, tok, "leading-")) |v| {
        const ratios = std.StaticStringMap(f32).initComptime(.{
            .{ "none", 1 }, .{ "tight", 1.25 }, .{ "snug", 1.375 }, .{ "normal", 1.5 }, .{ "relaxed", 1.625 }, .{ "loose", 2 },
        });
        if (ratios.get(v)) |ratio| {
            out.leading_ratio = ratio;
        } else if (parseSpace(resolver, v)) |n| {
            if (std.math.isFinite(n) and n > 0) {
                out.leading_ratio = null;
                out.style.paragraph.line_height = n;
            }
        }
    } else if (std.mem.cutPrefix(u8, tok, "indent-")) |v| {
        const em = v.len > 4 and v[0] == '[' and std.mem.endsWith(u8, v, "em]");
        const n = if (em) std.fmt.parseFloat(f32, v[1 .. v.len - 3]) catch return else parseSpace(resolver, v) orelse return;
        if (!std.math.isFinite(n)) return;
        out.style.paragraph.indent = n;
        out.style.paragraph_mask |= ops.Paragraph.indent_bit;
        out.style.indent_em = em;
    } else if (std.mem.cutPrefix(u8, tok, "tracking-")) |v| {
        const em = std.mem.endsWith(u8, v, "em]");
        const tracking = if (std.mem.startsWith(u8, v, "[") and (em or std.mem.endsWith(u8, v, "px]")) and v.len > 4)
            std.fmt.parseFloat(f32, v[1 .. v.len - 3]) catch return
        else
            resolver.theme.utilities.tracking.get(v) orelse std.StaticStringMap(f32).initComptime(.{
                .{ "tighter", -0.05 }, .{ "tight", -0.025 }, .{ "normal", 0 }, .{ "wide", 0.025 }, .{ "wider", 0.05 }, .{ "widest", 0.1 },
            }).get(v) orelse return;
        if (!std.math.isFinite(tracking)) return;
        out.style.tracking_em = em or v[0] != '[';
        out.style.paragraph.tracking = tracking;
    } else if (resolver.textStep(tok)) |step| {
        out.style.font_size = step.size;
        out.has_font_size = true;
        out.default_line_height = step.height;
        if (step.leading) |line| {
            out.leading_ratio = null;
            out.style.paragraph.line_height = line;
        }
    } else if (std.mem.eql(u8, tok, "font-bold") or std.mem.eql(u8, tok, "font-semibold")) {
        out.style.font_bold = true;
        out.style.paragraph.semibold = std.mem.eql(u8, tok, "font-semibold");
        out.has_font_bold = true;
    } else if (std.mem.eql(u8, tok, "font-normal") or std.mem.eql(u8, tok, "font-medium")) {
        out.style.font_bold = false;
        out.style.paragraph.semibold = false;
        out.has_font_bold = true;
    }
    // Colors
    else if (std.mem.cutPrefix(u8, tok, "selection:bg-")) |color| {
        if (resolver.color(color)) |c| out.style.edit_colors.set(.selectionColor, c);
    } else if (std.mem.cutPrefix(u8, tok, "caret-")) |color| {
        if (resolver.color(color)) |c| out.style.edit_colors.set(.caretColor, c);
    } else if (std.mem.cutPrefix(u8, tok, "placeholder:text-")) |color| {
        if (resolver.color(color)) |c| out.style.edit_colors.set(.placeholderColor, c);
    } else if (std.mem.startsWith(u8, tok, "bg-")) {
        if (resolver.image) |image| {
            if (std.mem.eql(u8, tok, "bg-none")) {
                image.* = "";
                return;
            }
            if (std.mem.startsWith(u8, tok, "bg-[") and tok[tok.len - 1] == ']' and std.mem.indexOf(u8, tok, "gradient(") != null) {
                const value = tok[4 .. tok.len - 1];
                image.* = std.mem.cutPrefix(u8, value, "image:") orelse value;
                return;
            }
        }
        if (currentColor(tok[3..])) |c| {
            out.style.bg = null;
            out.style.current_bg = c;
            out.has_bg = true;
        } else if (resolver.color(tok[3..])) |c| {
            out.style.current_bg = .{};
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
    } else {
        out.style.transition.utility(tok);
    }
}

const Resolver = struct {
    theme: *const Theme,
    used: *bool,
    image: ?*[]const u8,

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
        const line = if (sep < value.len) parseSpace(self, value[sep + 1 ..]) orelse return null else null;
        const sizes = std.StaticStringMap([2]f32).initComptime(.{
            .{ "xs", .{ 12, 16 } },    .{ "sm", .{ 14, 20 } },  .{ "base", .{ 16, 24 } }, .{ "lg", .{ 18, 28 } },
            .{ "xl", .{ 20, 28 } },    .{ "2xl", .{ 24, 32 } }, .{ "3xl", .{ 30, 36 } },  .{ "4xl", .{ 36, 40 } },
            .{ "5xl", .{ 48, 48 } },   .{ "6xl", .{ 60, 60 } }, .{ "7xl", .{ 72, 72 } },  .{ "8xl", .{ 96, 96 } },
            .{ "9xl", .{ 128, 128 } },
        });
        if (self.theme.utilities.fontSize.get(base) orelse sizes.get(base)) |pair| {
            const key = tok[0 .. 5 + sep];
            const size = self.number(key) orelse pair[0];
            const fallback = if (pair[0] > 0) size * pair[1] / pair[0] else 0;
            const height = if (line != null) 0 else self.theme.lineHeight(key, size) orelse fallback;
            return .{ .size = size, .height = height, .leading = line };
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
        const size: f32 = self.theme.utilities.radius.get(step) orelse if (steps.get(step)) |fallback| blk: {
            var buf: [12]u8 = undefined;
            const name = std.fmt.bufPrint(&buf, "radius-{s}", .{step}) catch unreachable;
            break :blk self.number(name) orelse fallback;
        } else if (std.mem.eql(u8, step, "none")) 0 else if (std.mem.eql(u8, step, "full")) 9999 else self.length(step) orelse return null;
        return .{ .size = @max(0, size), .mask = mask };
    }

    fn color(self: Resolver, value: []const u8) ?ops.Color {
        var parts = std.mem.splitScalar(u8, value, '/');
        const name = parts.next().?;
        var result = if (self.theme.utilities.colors.get(name)) |rgba|
            ops.Color.fromHex(@intCast(rgba >> 8), @as(f32, @floatFromInt(rgba & 255)) / 255)
        else
            parseColor(name) orelse blk: {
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

fn applyInset(resolver: Resolver, style: *ops.Style, token: []const u8) bool {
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
                const px = parseSpace(resolver, v) orelse return false;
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

fn parseSize(resolver: Resolver, s: []const u8) ?ops.Dim {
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
    if (resolver.theme.utilities.container.get(s)) |px| return .{ .px = px };
    if (containers.get(s)) |rem| return .{ .px = @as(f32, @floatFromInt(rem)) * 16 };
    const px = parseSpace(resolver, s) orelse return null;
    return if (std.math.isFinite(px) and px >= 0) .{ .px = px } else null;
}

const spacing = @import("css_space.zig");

fn parseEdgeSpace(resolver: Resolver, s: []const u8) ?f32 {
    return (edgeTerm(resolver, s) orelse return null).value;
}

fn edgeTerm(resolver: Resolver, s: []const u8) ?spacing.Term {
    if (s.len > 2 and s[0] == '[' and s[s.len - 1] == ']')
        return spacing.parseTerm(s[1 .. s.len - 1], true, resolver.theme.utilities.rem);
    return .{ .value = parseSpace(resolver, s) orelse return null };
}

fn parseSpace(resolver: Resolver, s: []const u8) ?f32 {
    const value = rawSpace(resolver, s) orelse return null;
    return if (std.math.isFinite(value)) value else null;
}

fn rawSpace(resolver: Resolver, s: []const u8) ?f32 {
    if (std.mem.startsWith(u8, s, "[") and std.mem.endsWith(u8, s, "px]")) {
        return std.fmt.parseFloat(f32, s[1 .. s.len - 3]) catch null;
    }
    if (std.mem.eql(u8, s, "px")) return 1;
    if (s.len >= 2 and s[0] == '[' and s[s.len - 1] == ']') return resolver.length(s);
    const n = std.fmt.parseFloat(f32, s) catch return null;
    return n * resolver.theme.utilities.spacing;
}

fn parseColor(s: []const u8) ?ops.Color {
    if (s.len >= 2 and s[0] == '[' and s[s.len - 1] == ']') {
        const rgba = @import("css_color.zig").parse(s[1 .. s.len - 1]) orelse return null;
        return ops.Color.fromHex(@intCast(rgba >> 8), @as(f32, @floatFromInt(rgba & 255)) / 255);
    }
    if (std.mem.eql(u8, s, "white")) return ops.Color.white;
    if (std.mem.eql(u8, s, "black")) return ops.Color.black;
    if (std.mem.eql(u8, s, "transparent")) return ops.Color.transparent;

    const at = std.mem.lastIndexOfScalar(u8, s, '-') orelse return null;
    const family = palette.get(s[0..at]) orelse return null;
    const shade = shades.get(s[at + 1 ..]) orelse return null;
    return ops.Color.fromHex(family[shade], 1);
}

// Tailwind v4.3 sRGB, as used by nsh-core/src/tailwind/palette.rs.
// Index by family and shade separately so new colors never extend a scan.
const shades = std.StaticStringMap(u8).initComptime(.{
    .{ "50", 0 },  .{ "100", 1 }, .{ "200", 2 }, .{ "300", 3 }, .{ "400", 4 },  .{ "500", 5 },
    .{ "600", 6 }, .{ "700", 7 }, .{ "800", 8 }, .{ "900", 9 }, .{ "950", 10 },
});

const palette = std.StaticStringMap([11]u24).initComptime(.{
    .{ "red", .{ 0xfef2f2, 0xffe2e2, 0xffc9c9, 0xffa2a2, 0xff6467, 0xfb2c36, 0xe7000b, 0xc10007, 0x9f0712, 0x82181a, 0x460809 } },
    .{ "orange", .{ 0xfff7ed, 0xffedd4, 0xffd6a7, 0xffb86a, 0xff8904, 0xff6900, 0xf54900, 0xca3500, 0x9f2d00, 0x7e2a0c, 0x441306 } },
    .{ "amber", .{ 0xfffbeb, 0xfef3c6, 0xfee685, 0xffd230, 0xffb900, 0xfe9a00, 0xe17100, 0xbb4d00, 0x973c00, 0x7b3306, 0x461901 } },
    .{ "yellow", .{ 0xfefce8, 0xfef9c2, 0xfff085, 0xffdf20, 0xfdc700, 0xf0b100, 0xd08700, 0xa65f00, 0x894b00, 0x733e0a, 0x432004 } },
    .{ "lime", .{ 0xf7fee7, 0xecfcca, 0xd8f999, 0xbbf451, 0x9ae600, 0x7ccf00, 0x5ea500, 0x497d00, 0x3c6300, 0x35530e, 0x192e03 } },
    .{ "green", .{ 0xf0fdf4, 0xdcfce7, 0xb9f8cf, 0x7bf1a8, 0x05df72, 0x00c950, 0x00a63e, 0x008236, 0x016630, 0x0d542b, 0x032e15 } },
    .{ "emerald", .{ 0xecfdf5, 0xd0fae5, 0xa4f4cf, 0x5ee9b5, 0x00d492, 0x00bc7d, 0x009966, 0x007a55, 0x006045, 0x004f3b, 0x002c22 } },
    .{ "teal", .{ 0xf0fdfa, 0xcbfbf1, 0x96f7e4, 0x46ecd5, 0x00d5be, 0x00bba7, 0x009689, 0x00786f, 0x005f5a, 0x0b4f4a, 0x022f2e } },
    .{ "cyan", .{ 0xecfeff, 0xcefafe, 0xa2f4fd, 0x53eafd, 0x00d3f2, 0x00b8db, 0x0092b8, 0x007595, 0x005f78, 0x104e64, 0x053345 } },
    .{ "sky", .{ 0xf0f9ff, 0xdff2fe, 0xb8e6fe, 0x74d4ff, 0x00bcff, 0x00a6f4, 0x0084d1, 0x0069a8, 0x00598a, 0x024a70, 0x052f4a } },
    .{ "blue", .{ 0xeff6ff, 0xdbeafe, 0xbedbff, 0x8ec5ff, 0x51a2ff, 0x2b7fff, 0x155dfc, 0x1447e6, 0x193cb8, 0x1c398e, 0x162456 } },
    .{ "indigo", .{ 0xeef2ff, 0xe0e7ff, 0xc6d2ff, 0xa3b3ff, 0x7c86ff, 0x615fff, 0x4f39f6, 0x432dd7, 0x372aac, 0x312c85, 0x1e1a4d } },
    .{ "violet", .{ 0xf5f3ff, 0xede9fe, 0xddd6ff, 0xc4b4ff, 0xa684ff, 0x8e51ff, 0x7f22fe, 0x7008e7, 0x5d0ec0, 0x4d179a, 0x2f0d68 } },
    .{ "purple", .{ 0xfaf5ff, 0xf3e8ff, 0xe9d4ff, 0xdab2ff, 0xc27aff, 0xad46ff, 0x9810fa, 0x8200db, 0x6e11b0, 0x59168b, 0x3c0366 } },
    .{ "fuchsia", .{ 0xfdf4ff, 0xfae8ff, 0xf6cfff, 0xf4a8ff, 0xed6aff, 0xe12afb, 0xc800de, 0xa800b7, 0x8a0194, 0x721378, 0x4b004f } },
    .{ "pink", .{ 0xfdf2f8, 0xfce7f3, 0xfccee8, 0xfda5d5, 0xfb64b6, 0xf6339a, 0xe60076, 0xc6005c, 0xa3004c, 0x861043, 0x510424 } },
    .{ "rose", .{ 0xfff1f2, 0xffe4e6, 0xffccd3, 0xffa1ad, 0xff637e, 0xff2056, 0xec003f, 0xc70036, 0xa50036, 0x8b0836, 0x4d0218 } },
    .{ "slate", .{ 0xf8fafc, 0xf1f5f9, 0xe2e8f0, 0xcad5e2, 0x90a1b9, 0x62748e, 0x45556c, 0x314158, 0x1d293d, 0x0f172b, 0x020618 } },
    .{ "gray", .{ 0xf9fafb, 0xf3f4f6, 0xe5e7eb, 0xd1d5dc, 0x99a1af, 0x6a7282, 0x4a5565, 0x364153, 0x1e2939, 0x101828, 0x030712 } },
    .{ "zinc", .{ 0xfafafa, 0xf4f4f5, 0xe4e4e7, 0xd4d4d8, 0x9f9fa9, 0x71717b, 0x52525c, 0x3f3f46, 0x27272a, 0x18181b, 0x09090b } },
    .{ "neutral", .{ 0xfafafa, 0xf5f5f5, 0xe5e5e5, 0xd4d4d4, 0xa1a1a1, 0x737373, 0x525252, 0x404040, 0x262626, 0x171717, 0x0a0a0a } },
    .{ "stone", .{ 0xfafaf9, 0xf5f5f4, 0xe7e5e4, 0xd6d3d1, 0xa6a09b, 0x79716b, 0x57534d, 0x44403b, 0x292524, 0x1c1917, 0x0c0a09 } },
    .{ "mauve", .{ 0xfafafa, 0xf3f1f3, 0xe7e4e7, 0xd7d0d7, 0xa89ea9, 0x79697b, 0x594c5b, 0x463947, 0x2a212c, 0x1d161e, 0x0c090c } },
    .{ "olive", .{ 0xfbfbf9, 0xf4f4f0, 0xe8e8e3, 0xd8d8d0, 0xabab9c, 0x7c7c67, 0x5b5b4b, 0x474739, 0x2b2b22, 0x1d1d16, 0x0c0c09 } },
    .{ "mist", .{ 0xf9fbfb, 0xf1f3f3, 0xe3e7e8, 0xd0d6d8, 0x9ca8ab, 0x67787c, 0x4b585b, 0x394447, 0x22292b, 0x161b1d, 0x090b0c } },
    .{ "taupe", .{ 0xfbfaf9, 0xf3f1f1, 0xe8e4e3, 0xd8d2d0, 0xaba09c, 0x7c6d67, 0x5b4f4b, 0x473c39, 0x2b2422, 0x1d1816, 0x0c0a09 } },
});

test "a responsive image wins independently of its background color" {
    const alloc = std.testing.allocator;
    const css = "bg-white bg-[conic-gradient(red,blue)] md:bg-[image:linear-gradient(to_right,currentColor,black)]";
    const cp = try parseForNode(alloc, css, &.{}, 0, 1000);
    defer alloc.free(cp.style.gradients);
    try std.testing.expect(cp.style.bg != null);
    try std.testing.expectEqual(2, cp.style.gradients.len);
    const first = cp.style.gradients[0];
    try std.testing.expect(first.kind == .linear and first.current == 1 and first.degrees == 90);
    const cleared = try parseForNode(alloc, "bg-[linear-gradient(red,blue)] hover:bg-none", &.{}, Variant.bit(.hover), 0);
    defer alloc.free(cleared.style.gradients);
    try std.testing.expect(cleared.style.gradients.len == 0);
}

test "named line heights retain their CSS dimension per appearance" {
    var theme = Theme{};
    defer theme.deinit();
    var bad: []const u8 = "";
    try theme.install(std.testing.allocator,
        \\{"cssVars":{"theme":{"ratio":"calc(21px / 14px)","text-sm--line-height":"var(--ratio)"},"dark":{"ratio":"1.5rem"}}}
    , &bad);
    try std.testing.expectEqual(21, parseWithTheme("text-sm", &theme).style.paragraph.line_height);
    theme.dark = true;
    try std.testing.expectEqual(24, parseWithTheme("text-sm", &theme).style.paragraph.line_height);
    try std.testing.expectEqual(17.5, parseWithTheme("text-sm leading-tight", &theme).style.paragraph.line_height);
    try std.testing.expectEqual(28, parseWithTheme("text-sm/7", &theme).style.paragraph.line_height);
}
