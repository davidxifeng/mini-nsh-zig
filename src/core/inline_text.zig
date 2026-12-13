//! Flatten only dirty Text roots. Spans retain their bindings and test IDs,
//! while layout and AppKit see one UTF-8 paragraph with UTF-16 run ends.
const std = @import("std");
const ops = @import("ops.zig");
const Run = ops.TextRun;
const Box = @import("inline_box.zig").Box;
const attachment = 1024;
const Allocator = std.mem.Allocator;

// Keep in sync with text_run.h.
const bold = 1;
const italic = 2;
const strike = 4;
const mono = 8;
const underline = 16;
const foreground = 64;
const background = 128;
const resolved = 256;
const semibold = 512;

const Format = struct {
    color: ops.Color,
    bg: ?ops.Color = null,
    opacity: f32 = 1,
    size: f32,
    flags: u32,
    tracking: f32,
    height: f32,
    family: u32,
    features: u16,
    decoration: ops.Decoration,
    transform: ops.TextTransform,
    variant: u8,
    shift: f32 = 0,

    fn cascade(self: Format, s: *const ops.Style) Format {
        var f = self;
        if (s.text_mask.color) f.color = s.text_color;
        if (s.text_mask.size) f.size = s.font_size;
        if (s.text_mask.weight) {
            f.set(bold, s.font_bold and !s.paragraph.semibold);
            f.set(semibold, s.paragraph.semibold);
        }
        if (s.italic) |v| f.set(italic, v);
        if (s.paragraph_mask & ops.Paragraph.variant_bit != 0) f.variant = s.paragraph.variant;
        if (s.paragraph_mask & ops.Paragraph.features_bit != 0) f.features = s.paragraph.features;
        if (s.text_transform != .inherit) f.transform = s.text_transform;
        f.decoration.merge(s.decoration);
        f.set(underline, f.decoration.underline());
        f.set(strike, f.decoration.strike());
        if (s.bg) |v| f.bg = v;
        f.opacity *= if (s.visibility == .hidden) 0 else std.math.clamp(s.opacity, 0, 1);
        if (s.paragraph.mono != 0 or s.paragraph_mask & 64 != 0) f.set(mono, s.paragraph.mono != 0);
        if (s.paragraph.family != 0 or s.paragraph_mask & 128 != 0) f.family = s.paragraph.family;
        if (s.paragraph.line_height != 0 or s.paragraph_mask & 2 != 0) f.height = s.paragraph.line_height;
        if (s.paragraph.tracking != 0 or s.paragraph_mask & 4 != 0) {
            f.tracking = s.paragraph.tracking;
            if (s.tracking_em and s.font_size > 0) f.tracking *= f.size / s.font_size;
        }
        f.shift += s.vertical_align.shift(self.size, f.size, f.height);
        return f;
    }

    fn set(self: *Format, flag: u32, enabled: bool) void {
        if (enabled) self.flags |= flag else self.flags &= ~flag;
    }

    fn run(self: Format, end: u32) Run {
        const c = self.color;
        const b = self.bg orelse ops.Color.transparent;
        return .{ .end = end, .link = 0, .family = self.family, .decoration = self.decoration, .text_transform = self.transform, .features = self.features, .variant = self.variant, .size = self.size, .tracking = self.tracking, .baseline_shift = self.shift, .line_height = self.height, .flags = self.flags | resolved | foreground | @as(u32, if (self.bg != null) background else 0), .color = .{ c.r, c.g, c.b, c.a * self.opacity }, .background = .{ b.r, b.g, b.b, b.a * self.opacity } };
    }
};

// A playback boundary can move every frame, leaving every glyph in place.
// Compare metric ranges without treating a new color boundary as a reflow.
fn sameMetrics(old: []const Run, next: []const Run) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (i < old.len and j < next.len) {
        const a = old[i];
        const b = next[j];
        if (a.size != b.size or a.baseline_shift != b.baseline_shift or a.family != b.family or a.features != b.features or a.variant != b.variant or a.tracking != b.tracking or a.line_height != b.line_height or
            (a.flags ^ b.flags) & (bold | italic | mono | semibold) != 0) return false;
        if (a.end <= b.end) i += 1;
        if (b.end <= a.end) j += 1;
    }
    return i == old.len and j == next.len;
}

// A standalone label owns its original source only while a case change
// is active. Nested Text leaves already retain their sources as spans.
pub const Source = struct {
    bytes: []u8,
    runs: []Run,

    pub fn restore(alloc: Allocator, node: anytype) void {
        const src = node.untransformed orelse return;
        alloc.free(node.text_content);
        alloc.free(node.text_runs);
        node.text_content = src.bytes;
        node.text_runs = src.runs;
        node.untransformed = null;
        alloc.destroy(src);
    }

    pub fn apply(alloc: Allocator, node: anytype) !void {
        restore(alloc, node);
        const mode = node.style.text_transform;
        if (!mode.active() or node.text_content.len == 0) return;
        var buf = Builder{};
        defer buf.deinit(alloc);
        try buf.transformed(alloc, node.text_content, node.text_runs, mode, 0);
        const src = try alloc.create(Source);
        errdefer alloc.destroy(src);
        const bytes = try buf.bytes.toOwnedSlice(alloc);
        errdefer alloc.free(bytes);
        const runs = try buf.runs.toOwnedSlice(alloc);
        src.* = .{ .bytes = node.text_content, .runs = node.text_runs };
        node.untransformed = src;
        node.text_content = bytes;
        node.text_runs = runs;
    }
};

extern fn nsh_unicode_case([*]const u8, usize, u8, [*]u8, usize) usize;
pub fn appendCase(dest: *std.ArrayList(u8), alloc: Allocator, bytes: []const u8, mode: ops.TextTransform) !void {
    if (!mode.active() or bytes.len == 0) return dest.appendSlice(alloc, bytes);
    try dest.ensureUnusedCapacity(alloc, bytes.len);
    for (bytes) |c| if (!std.ascii.isAscii(c)) {
        var space = dest.unusedCapacitySlice();
        const len = nsh_unicode_case(bytes.ptr, bytes.len, @backingInt(mode), space.ptr, space.len);
        if (len == 0) return dest.appendSlice(alloc, bytes);
        if (len > space.len) {
            try dest.ensureUnusedCapacity(alloc, len);
            space = dest.unusedCapacitySlice();
            if (nsh_unicode_case(bytes.ptr, bytes.len, @backingInt(mode), space.ptr, space.len) != len) return error.InvalidUtf8;
        }
        dest.items.len += len;
        return;
    };
    var start = true;
    for (bytes) |c| {
        const ch = switch (mode) {
            .uppercase => std.ascii.toUpper(c),
            .lowercase => std.ascii.toLower(c),
            .capitalize => blk: {
                if (start and std.ascii.isAlphanumeric(c)) {
                    start = false;
                    break :blk std.ascii.toUpper(c);
                }
                start = start or std.ascii.isWhitespace(c);
                break :blk c;
            },
            else => unreachable,
        };
        dest.appendAssumeCapacity(ch);
    }
}

pub const Builder = struct {
    bytes: std.ArrayList(u8) = .empty,
    runs: std.ArrayList(Run) = .empty,
    boxes: std.ArrayList(Box) = .empty,

    pub fn deinit(self: *Builder, alloc: Allocator) void {
        self.bytes.deinit(alloc);
        self.runs.deinit(alloc);
        self.boxes.deinit(alloc);
    }

    // Preserve link tokens and move UTF-16 run boundaries with expansions
    // such as sharp s -> SS. Never rescan a prefix for another run.
    fn transformed(self: *Builder, alloc: Allocator, text: []const u8, runs: []const Run, mode: ops.TextTransform, base: u32) !void {
        if (runs.len == 0) return appendCase(&self.bytes, alloc, text, mode);
        var offset = base;
        var unit: usize = 0;
        var i: usize = 0;
        for (runs) |run| {
            const first = i;
            while (i < text.len and unit < run.end) {
                const len = try std.unicode.utf8ByteSequenceLength(text[i]);
                unit += if (len == 4) @as(usize, 2) else 1;
                i += len;
            }
            if (unit != run.end or i > text.len) return error.InvalidTextRun;
            const prev = self.bytes.items.len;
            try appendCase(&self.bytes, alloc, text[first..i], mode);
            const length = try std.unicode.calcUtf16LeLen(self.bytes.items[prev..]);
            if (length > std.math.maxInt(u32) - offset) return error.TextTooLong;
            offset += @intCast(length);
            var out = run;
            out.end = offset;
            out.text_transform = mode;
            try self.runs.append(alloc, out);
        }
        try appendCase(&self.bytes, alloc, text[i..], mode);
    }

    fn append(self: *Builder, tree: anytype, node: anytype, format: Format) !void {
        for (node.children.items) |id| {
            const span = tree.getNode(id) orelse continue;
            if (span.style.display == .none) continue;
            const offset = if (self.runs.getLastOrNull()) |last| last.end else 0;
            if (span.tag != .span) {
                if (offset == std.math.maxInt(u32)) return error.TextTooLong;
                const a = span.style.vertical_align;
                try self.boxes.append(tree.alloc, .{ .id = id, .index = offset, .edge = a.kind, .shift = format.shift + a.shift(format.size, format.size, format.height) });
                try self.bytes.appendSlice(tree.alloc, "\u{fffc}");
                var run = format.run(offset + 1);
                run.flags |= attachment;
                run.baseline_shift = 0;
                try self.runs.append(tree.alloc, run);
                continue;
            }
            const f = format.cascade(&span.style);
            if (span.children.items.len != 0) {
                try self.append(tree, span, f);
                continue;
            }
            const text = span.text_content;
            if (text.len == 0) continue;
            if (f.transform.active() and span.text_runs.len != 0) {
                try self.transformed(tree.alloc, text, span.text_runs, f.transform, offset);
                continue;
            }
            const prev = self.bytes.items.len;
            try appendCase(&self.bytes, tree.alloc, text, f.transform);
            const length = try std.unicode.calcUtf16LeLen(self.bytes.items[prev..]);
            if (length > std.math.maxInt(u32) - offset) return error.TextTooLong;
            // A TextView fragment between app spans can have attributed
            // runs of its own. Relocate links and styles with the same
            // UTF-16 offset as the adjoining reactive Text children.
            if (span.text_runs.len != 0) {
                try self.runs.ensureUnusedCapacity(tree.alloc, span.text_runs.len);
                for (span.text_runs) |run| {
                    if (run.end > length) return error.TextTooLong;
                    var out = run;
                    out.end += offset;
                    self.runs.appendAssumeCapacity(out);
                }
                continue;
            }
            const run = f.run(offset + @as(u32, @intCast(length)));
            if (self.runs.items.len != 0) {
                const last = &self.runs.items[self.runs.items.len - 1];
                if (std.mem.eql(u8, std.mem.asBytes(last)[4..], std.mem.asBytes(&run)[4..])) {
                    last.end = run.end;
                    continue;
                }
            }
            try self.runs.append(tree.alloc, run);
        }
    }

    pub fn update(self: *Builder, tree: anytype, node: anytype) !bool {
        Source.restore(tree.alloc, node);
        self.bytes.clearRetainingCapacity();
        self.runs.clearRetainingCapacity();
        self.boxes.clearRetainingCapacity();
        const style = &node.style;
        var base = Format{ .family = style.paragraph.family, .decoration = style.decoration, .transform = style.text_transform, .variant = style.paragraph.variant, .features = style.paragraph.features, .color = style.text_color, .size = style.font_size, .flags = 0, .tracking = style.paragraph.tracking, .height = style.paragraph.line_height };
        base.set(bold, style.font_bold and !style.paragraph.semibold);
        base.set(semibold, style.paragraph.semibold);
        base.set(italic, style.italic orelse false);
        base.set(mono, style.paragraph.mono != 0);
        base.set(underline, style.decoration.underline());
        base.set(strike, style.decoration.strike());
        try self.append(tree, node, base);
        const changed = !std.mem.eql(u8, node.text_content, self.bytes.items);
        const runs = self.runs.items;
        if (!changed and std.mem.eql(u8, std.mem.sliceAsBytes(node.text_runs), std.mem.sliceAsBytes(runs))) return false;
        const layout = changed or !sameMetrics(node.text_runs, runs);
        if (changed) {
            const copy = try tree.alloc.dupe(u8, self.bytes.items);
            tree.alloc.free(node.text_content);
            node.text_content = copy;
        }
        if (runs.len == node.text_runs.len) {
            @memcpy(node.text_runs, runs);
        } else {
            const copy = try tree.alloc.dupe(Run, runs);
            tree.alloc.free(node.text_runs);
            node.text_runs = copy;
        }
        node.text_dirty = true;
        return layout;
    }
};

test "Unicode expansions relocate nested link ranges and leave source runs alone" {
    const alloc = std.testing.allocator;
    var b = Builder{};
    defer b.deinit(alloc);
    var a = std.mem.zeroes(Run);
    a.end = 1;
    var next = a;
    next.link = 8;
    next.end = 3;
    try b.transformed(alloc, "ß🍏", &.{ a, next }, .uppercase, 7);
    try std.testing.expectEqualStrings("SS🍏", b.bytes.items);
    try std.testing.expect(b.runs.items[0].end == 9 and b.runs.items[1].end == 11 and b.runs.items[1].link == 8 and next.end == 3);
}
