//! Parse once at registration. The UI thread needs only the compact bindings,
//! never the JS callbacks, strings or a round trip to the engine.
const std = @import("std");

pub const ctrl = 1;
pub const alt = 2;
pub const shift = 4;
pub const cmd = 8;
pub const named_base = 128;
pub const function_base = 160;
const names = [_][]const u8{ "enter", "escape", "tab", "backspace", "delete", "insert", "up", "down", "left", "right", "home", "end", "pageup", "pagedown" };
const labels = [_][]const u8{ "↩", "⎋", "⇥", "⌫", "⌦", "Help", "↑", "↓", "←", "→", "↖", "↘", "⇞", "⇟" };

pub fn named(comptime name: []const u8) u8 {
    inline for (names, 0..) |item, i| {
        if (comptime std.mem.eql(u8, name, item)) return named_base + i;
    }
    @compileError("unknown named key " ++ name);
}

pub const Stroke = packed struct(u16) {
    key: u8,
    mods: u8 = 0,

    pub fn parse(text: []const u8) !Stroke {
        var buf: [64]u8 = undefined;
        if (text.len == 0 or text.len > buf.len) return error.InvalidKeystroke;
        var parts = std.mem.splitScalar(u8, std.ascii.lowerString(&buf, text), '+');
        var mods: u8 = 0;
        var part = parts.first();
        const modifier = std.StaticStringMap(u8).initComptime(.{
            .{ "ctrl", ctrl },   .{ "control", ctrl }, .{ "alt", alt },       .{ "option", alt },           .{ "opt", alt },
            .{ "shift", shift }, .{ "cmd", cmd },      .{ "command", cmd },   .{ "meta", cmd },             .{ "super", cmd },
            .{ "win", cmd },     .{ "mod", cmd },      .{ "cmdorctrl", cmd }, .{ "commandorcontrol", cmd },
        });
        while (parts.next()) |next| {
            const flag = modifier.get(part) orelse return error.InvalidModifier;
            if (mods & flag != 0) return error.DuplicateModifier;
            mods |= flag;
            part = next;
        }
        return .{ .key = try parseKey(part), .mods = mods };
    }

    fn parseKey(key: []const u8) !u8 {
        if (key.len == 1 and std.mem.indexOfScalar(u8, "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./" ++ "\x60", key[0]) != null) return key[0];
        const aliases = std.StaticStringMap(u8).initComptime(.{
            .{ "return", 128 },    .{ "esc", 129 },        .{ "del", 132 },     .{ "space", ' ' },
            .{ "plus", '=' },      .{ "minus", '-' },      .{ "arrowup", 134 }, .{ "arrowdown", 135 },
            .{ "arrowleft", 136 }, .{ "arrowright", 137 },
        });
        if (aliases.get(key)) |v| return v;
        for (names, 0..) |name, i| if (std.mem.eql(u8, name, key)) return named_base + @as(u8, @intCast(i));
        if ((key.len == 2 or key.len == 3) and key[0] == 'f' and key[1] >= '1' and key[1] <= '9' and std.ascii.isDigit(key[key.len - 1])) {
            const n = std.fmt.parseInt(u8, key[1..], 10) catch return error.InvalidKey;
            if (n <= 24) return function_base + n;
        }
        return error.InvalidKey;
    }

    pub fn reserved(s: Stroke) bool {
        return switch (s.mods) {
            cmd => s.key == 'q' or s.key == 'h' or s.key == 'm',
            cmd | alt => s.key == 'h',
            cmd | ctrl => s.key == 'f',
            else => false,
        };
    }

    pub fn editsText(s: Stroke) bool {
        if (s.key > function_base) return false;
        return s.key >= named_base or s.mods & (cmd | ctrl) == 0 or std.mem.indexOfScalar(u8, "acvxyz", s.key) != null;
    }

    pub fn label(s: Stroke, buf: *[24]u8) []const u8 {
        var len: usize = 0;
        for ([_][]const u8{ "⌃", "⌥", "⇧", "⌘" }, 0..) |glyph, i| {
            if (s.mods & (@as(u8, 1) << @intCast(i)) == 0) continue;
            @memcpy(buf[len..][0..glyph.len], glyph);
            len += glyph.len;
        }
        var tmp: [4]u8 = undefined;
        const suffix = if (s.key > function_base)
            std.fmt.bufPrint(&tmp, "F{d}", .{s.key - function_base}) catch unreachable
        else if (s.key >= named_base)
            labels[s.key - named_base]
        else if (s.key == ' ')
            "Space"
        else
            &[_]u8{std.ascii.toUpper(s.key)};
        @memcpy(buf[len..][0..suffix.len], suffix);
        return buf[0 .. len + suffix.len];
    }
};

pub const Binding = struct {
    id: u32,
    stroke: Stroke,
    in_text: bool,
    repeat: bool,
    pass: bool,
    for_focus: bool,
    over_focused: bool,
    pointer: bool,
};

pub const Focus = struct {
    editing: bool = false,
    composing: bool = false,
    control: bool = false,
    pointer: bool = false,
};

pub const Match = struct { id: u32 = 0, consume: bool = false };

pub fn find(bindings: []const Binding, stroke: Stroke, focus: Focus, repeated: bool) Match {
    if (focus.composing) return .{};
    const pressing = focus.control and !focus.editing and (stroke.key == ' ' or stroke.key == named_base) and stroke.mods & (ctrl | cmd | alt) == 0;
    var i = bindings.len;
    while (i > 0) {
        i -= 1;
        const b = bindings[i];
        if (b.stroke != stroke or (focus.editing and !b.in_text)) continue;
        if (pressing and !b.for_focus and !b.over_focused and !(b.pointer and focus.pointer)) continue;
        return .{ .id = if (repeated and !b.repeat) 0 else b.id, .consume = !b.pass };
    }
    return .{};
}

pub const Table = struct {
    entries: std.ArrayList(Binding) = .empty,
    last_id: u32 = 0,
    dirty: bool = false,

    pub fn add(self: *Table, a: std.mem.Allocator, stroke: Stroke, flags: u8) !u32 {
        if (stroke.reserved()) return error.ReservedShortcut;
        const id = std.math.add(u32, self.last_id, 1) catch return error.TooManyBindings;
        try self.entries.append(a, .{
            .id = id,
            .stroke = stroke,
            .in_text = if (flags & 3 == 0) !stroke.editsText() else flags & 1 != 0,
            .repeat = flags & 4 != 0,
            .pass = flags & 8 != 0,
            .for_focus = flags & 16 != 0,
            .over_focused = flags & 32 != 0,
            .pointer = flags & 64 != 0,
        });
        self.last_id = id;
        self.dirty = true;
        return id;
    }

    pub fn remove(self: *Table, id: u32) void {
        var i = self.entries.items.len;
        while (i > 0) {
            i -= 1;
            if (self.entries.items[i].id != id) continue;
            _ = self.entries.orderedRemove(i);
            self.dirty = true;
            return;
        }
    }
};

test "macOS shortcuts preserve editing, focus, composition and held keys" {
    const t = std.testing;
    var table: Table = .{};
    defer table.entries.deinit(t.allocator);
    const copy = try Stroke.parse("Mod+C");
    var buf: [24]u8 = undefined;
    try t.expectEqualStrings("⌃⌥⇧⌘↩", (try Stroke.parse("commandorcontrol+opt+control+shift+return")).label(&buf));
    try t.expectEqualStrings("F24", (try Stroke.parse("F24")).label(&buf));
    try t.expectError(error.DuplicateModifier, Stroke.parse("mod+cmd+c"));
    try t.expectError(error.InvalidKey, Stroke.parse("shift+?"));
    try t.expectError(error.ReservedShortcut, table.add(t.allocator, try Stroke.parse("cmd+q"), 0));
    const first = try table.add(t.allocator, copy, 0);
    try t.expectEqual(Match{}, find(table.entries.items, copy, .{ .editing = true }, false));
    try t.expectEqual(Match{ .consume = true }, find(table.entries.items, copy, .{}, true));
    const last = try table.add(t.allocator, copy, 1 | 4 | 8);
    try t.expectEqual(Match{ .id = last }, find(table.entries.items, copy, .{ .editing = true }, true));
    try t.expectEqual(Match{}, find(table.entries.items, copy, .{ .composing = true }, false));
    table.remove(last);
    try t.expectEqual(Match{ .id = first, .consume = true }, find(table.entries.items, copy, .{}, false));
    const space = try Stroke.parse("space");
    _ = try table.add(t.allocator, space, 64);
    try t.expect(!find(table.entries.items, space, .{ .control = true }, false).consume);
    try t.expect(find(table.entries.items, space, .{ .control = true, .pointer = true }, false).consume);
}
