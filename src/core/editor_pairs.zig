//! Typing decisions use only the adjacent scalars. A closer on an indented
//! blank line may request a bounded backwards scan in UTF-16 chunks.
const std = @import("std");

const skip = 0xffff;

fn quote(c: u16, mask: u8) bool {
    return switch (c) {
        '"' => mask & 1 != 0,
        '\'' => mask & 2 != 0,
        96 => mask & 4 != 0,
        else => false,
    };
}

fn opener(close: u16) u16 {
    return switch (close) {
        ')' => '(',
        ']' => '[',
        '}' => '{',
        else => 0,
    };
}

// Zero means ordinary typing, 0xffff advances over an existing closer.
// Otherwise wrap the selected range with the typed character and the result.
export fn nsh_editor_pair(c: u16, next: u16, quotes: u8, selected: bool, word_before: bool, space_after: bool) u16 {
    if (!selected and c == next and (opener(c) != 0 or quote(c, quotes))) return skip;
    const close = switch (c) {
        '(' => @as(u16, ')'),
        '[' => @as(u16, ']'),
        '{' => @as(u16, '}'),
        else => if (quote(c, quotes)) c else return 0,
    };
    if (selected) return close;
    if (c == close and word_before) return 0;
    if (space_after or opener(next) != 0 or quote(next, quotes)) return close;
    return switch (next) {
        0, ';', ':', '.', ',', '=', '>' => close,
        else => 0,
    };
}

export fn nsh_editor_empty_pair(before: u16, after: u16, quotes: u8) bool {
    return (before != 0 and before == opener(after)) or (before == after and quote(before, quotes));
}

export fn nsh_editor_find_open(ptr: [*]const u16, len: usize, close: u16, depth: *usize) usize {
    const open = opener(close);
    var i = len;
    while (i > 0) {
        i -= 1;
        if (ptr[i] == close) {
            depth.* += 1;
        } else if (ptr[i] == open) {
            if (depth.* == 0) return i;
            depth.* -= 1;
        }
    }
    return len;
}

test "pair selection, punctuation, Markdown apostrophe and type-over" {
    try std.testing.expectEqual(')', nsh_editor_pair('(', 0, 0, false, true, false));
    try std.testing.expectEqual(0, nsh_editor_pair('(', 'a', 7, false, false, false));
    try std.testing.expectEqual(']', nsh_editor_pair('[', 'a', 7, true, false, false));
    try std.testing.expectEqual(0, nsh_editor_pair('\'', 0, 5, false, false, false));
    try std.testing.expectEqual(0, nsh_editor_pair('"', ';', 1, false, true, false));
    try std.testing.expectEqual('"', nsh_editor_pair('"', ';', 1, false, false, false));
    try std.testing.expectEqual(skip, nsh_editor_pair('"', '"', 1, false, true, false));
    try std.testing.expect(nsh_editor_empty_pair('[', ']', 0));
    try std.testing.expect(!nsh_editor_empty_pair(96, 96, 3));
}

test "closer scan carries nested pairs across chunk boundaries" {
    var depth: usize = 0;
    const a = [_]u16{ '{', '{', '\n', '{' };
    const b = [_]u16{ '}', '}', '\n' };
    try std.testing.expectEqual(b.len, nsh_editor_find_open(&b, b.len, '}', &depth));
    try std.testing.expectEqual(0, nsh_editor_find_open(&a, a.len, '}', &depth));
}
