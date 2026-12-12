//! Logical row starts in TextKit's UTF-16 space. The zero start is implicit.
//! A storage edit borrows only the inserted text, including during IME.
const std = @import("std");
const alloc = std.heap.c_allocator;
const Lines = std.ArrayList(usize);

export fn nsh_lines_create() ?*Lines {
    const lines = alloc.create(Lines) catch return null;
    lines.* = .empty;
    return lines;
}

export fn nsh_lines_free(ptr: ?*Lines) void {
    const lines = ptr orelse return;
    lines.deinit(alloc);
    alloc.destroy(lines);
}

export fn nsh_lines_count(lines: *const Lines) usize {
    return lines.items.len + 1;
}

export fn nsh_lines_start(lines: *const Lines, row: usize) usize {
    return if (row == 0) 0 else lines.items[row - 1];
}

export fn nsh_lines_row(lines: *const Lines, at: usize) usize {
    var low: usize = 0;
    var high = lines.items.len;
    while (low < high) {
        const mid = low + (high - low) / 2;
        if (lines.items[mid] <= at) low = mid + 1 else high = mid;
    }
    return low;
}

export fn nsh_lines_edit(lines: *Lines, at: usize, removed: usize, ptr: [*]const u16, len: usize) bool {
    const first = nsh_lines_row(lines, at);
    const end = nsh_lines_row(lines, at + removed);
    const text = ptr[0..len];
    const added = std.mem.countScalar(u16, text, '\n');
    const old = lines.items.len;
    const tail = first + added;
    if (tail > end) {
        lines.resize(alloc, old + (tail - end)) catch return false;
        std.mem.copyBackwards(usize, lines.items[tail..], lines.items[end..old]);
    } else if (tail < end) {
        std.mem.copyForwards(usize, lines.items[tail..], lines.items[end..]);
        lines.shrinkRetainingCapacity(old - (end - tail));
    }
    if (len != removed) {
        for (lines.items[tail..]) |*offset| offset.* = offset.* - removed + len;
    }
    var next = first;
    if (added > 0) {
        for (text, at + 1..) |unit, start| {
            if (unit != '\n') continue;
            lines.items[next] = start;
            next += 1;
        }
    }
    return true;
}

test "logical rows keep the trailing empty line and shift across UTF-16 replacements" {
    const lines = nsh_lines_create() orelse return error.OutOfMemory;
    defer nsh_lines_free(lines);
    const insert = std.unicode.utf8ToUtf16LeStringLiteral("🍎\nx\ny\n");
    try std.testing.expect(nsh_lines_edit(lines, 0, 0, insert, insert.len));
    try std.testing.expectEqualSlices(usize, &.{ 3, 5, 7 }, lines.items);
    try std.testing.expectEqual(1, nsh_lines_row(lines, 3));
    try std.testing.expect(nsh_lines_edit(lines, 3, 2, insert, 2));
    try std.testing.expectEqualSlices(usize, &.{ 3, 7 }, lines.items);
    try std.testing.expect(nsh_lines_edit(lines, 2, 1, insert, 0));
    try std.testing.expectEqualSlices(usize, &.{6}, lines.items);
    try std.testing.expect(nsh_lines_edit(lines, 0, 0, insert, 3));
    try std.testing.expectEqualSlices(usize, &.{ 3, 9 }, lines.items);
}

/// TextKit can install the fragments of a contiguous single-cell run
/// together. Keep the terminating LF in the glyph span but out of its width.
/// Leave a partial paragraph (or a row needing shaping) to the typesetter.
const Fragment = extern struct {
    offset: usize,
    cells: usize,
    width: f64,
};

export fn nsh_editor_fragments(units: [*]const u16, len: usize, cell: f64, available: f64, output: [*]Fragment, limit: usize) usize {
    var start: usize = 0;
    var used: usize = 0;
    for (units[0..len], 0..) |unit, i| {
        if (unit == '\n') {
            const width = @as(f64, @floatFromInt(i - start)) * cell;
            if (used == limit or width >= available) break;
            output[used] = .{ .offset = start, .cells = i - start, .width = width };
            used += 1;
            if (used == limit) break;
            start = i + 1;
        } else if (unit < ' ' or unit > '~') break;
    }
    return used;
}

test "editor fragments end before wrapping, tabs, shaping and incomplete paragraphs" {
    var output: [5]Fragment = undefined;
    const lines = std.unicode.utf8ToUtf16LeStringLiteral("abc\n\nx\nfour\n🌸\n");
    try std.testing.expectEqual(3, nsh_editor_fragments(lines, lines.len, 8.5, 34, &output, output.len));
    try std.testing.expectEqual(25.5, output[0].width);
    try std.testing.expectEqual(4, output[1].offset);
    try std.testing.expectEqual(0, output[1].cells);
    try std.testing.expectEqual(5, output[2].offset);
    try std.testing.expectEqual(4, nsh_editor_fragments(lines, lines.len, 8.5, 35, &output, output.len));
    try std.testing.expectEqual(2, nsh_editor_fragments(lines, 6, 8.5, 35, &output, output.len));
    try std.testing.expectEqual(1, nsh_editor_fragments(lines, lines.len, 8.5, 35, &output, 1));
    const tab = std.unicode.utf8ToUtf16LeStringLiteral("a\tb\n");
    try std.testing.expectEqual(0, nsh_editor_fragments(tab, tab.len, 8.5, 100, &output, output.len));
}
