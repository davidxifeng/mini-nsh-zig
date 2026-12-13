//! Terminal state belongs to the engine, independent of AppKit and any
//! process. vte parses chunks, then the client reads only changed rows.
const std = @import("std");
const alloc = std.heap.c_allocator;
const Parser = opaque {};
const Step = *const fn (*Terminal, u32, [*]const u8, usize) callconv(.c) void;
extern fn nsh_vt_create() *Parser;
extern fn nsh_vt_destroy(*Parser) void;
extern fn nsh_vt_feed(*Parser, *Terminal, Step, [*]const u8, usize) void;

// Both RGB fields reserve a 25th bit for an explicit color, including black.
const Style = struct {
    fg: u32 = 0,
    bg: u32 = 0,
    flags: u8 = 0,
    fn blank(self: Style) Cell {
        return .{ .style = .{ .bg = self.bg } };
    }
};
const Cell = struct {
    style: Style = .{},
    char: u21 = ' ',
    width: enum { single, wide, tail, pad } = .single,
};
const Cursor = struct {
    x: usize = 0,
    y: usize = 0,
    style: Style = .{},
};
const Row = struct {
    cells: []Cell = &.{},
    stamp: u32 = 1,

    fn deinit(self: Row) void {
        alloc.free(self.cells);
    }
    fn reset(self: *Row, cols: usize, blank: Cell) !void {
        if (cols != self.cells.len) {
            const next = try alloc.alloc(Cell, cols);
            self.deinit();
            self.cells = next;
        }
        @memset(self.cells, blank);
    }
    fn empty(self: Row) bool {
        for (self.cells) |c| if (c.char != ' ') return false;
        return true;
    }
    fn cut(self: Row, x: usize) void {
        if (x > 0 and x < self.cells.len and self.cells[x].width == .tail) {
            self.cells[x - 1] = self.cells[x - 1].style.blank();
            self.cells[x] = self.cells[x].style.blank();
        }
    }
};

const Grid = struct {
    rows: []Row = &.{},
    cursor: Cursor = .{},

    fn init(w: usize, h: usize) !Grid {
        const grid = Grid{ .rows = try alloc.alloc(Row, h) };
        @memset(grid.rows, .{});
        errdefer grid.deinit();
        for (grid.rows) |*row| try row.reset(w, .{});
        return grid;
    }
    fn deinit(self: Grid) void {
        for (self.rows) |row| row.deinit();
        alloc.free(self.rows);
    }
};

const Event = struct { kind: u8, start: usize, end: usize };
const Terminal = struct {
    parser: *Parser,
    max_history: usize,
    // Scrollback capacity grows only as output arrives. Once full, the
    // oldest row becomes the next blank. A resize leaves history untouched.
    history: std.ArrayList(Row) = .empty,
    head: usize = 0,
    screen: Grid,
    primary: ?Grid = null,
    saved: Cursor = .{},
    top: usize = 0,
    bottom: usize,
    cols: usize,
    pending: bool = false,
    wrap: bool = true,
    visible: bool = true,
    application: bool = false,
    bracketed: bool = false,
    failed: bool = false,
    serial: u32 = 1,
    events: std.ArrayList(Event) = .empty,
    scratch: std.ArrayList(u32) = .empty,
    text: std.ArrayList(u8) = .empty,
    payload: std.ArrayList(u8) = .empty,

    fn init(cols: usize, rows: usize, limit: usize) !Terminal {
        const grid = try Grid.init(cols, rows);
        return .{ .parser = nsh_vt_create(), .max_history = limit, .screen = grid, .cols = cols, .bottom = rows - 1 };
    }
    fn deinit(self: *Terminal) void {
        self.clearHistory();
        self.history.deinit(alloc);
        self.events.deinit(alloc);
        self.scratch.deinit(alloc);
        self.text.deinit(alloc);
        self.payload.deinit(alloc);
        self.screen.deinit();
        if (self.primary) |p| p.deinit();
        nsh_vt_destroy(self.parser);
    }
    fn clearHistory(self: *Terminal) void {
        for (self.history.items) |r| r.deinit();
        self.history.clearRetainingCapacity();
        self.head = 0;
    }
    fn mark(self: *Terminal, row: *Row) void {
        self.serial +%= 1;
        row.stamp = self.serial;
    }
    fn dirty(self: *Terminal, y: usize) Row {
        const row = &self.screen.rows[y];
        self.mark(row);
        return row.*;
    }
    fn line(self: *Terminal, at: usize) ?Row {
        const n = self.history.items.len;
        if (at < n) return self.history.items[(self.head + at) % n];
        if (at - n >= self.screen.rows.len) return null;
        return self.screen.rows[at - n];
    }
    fn remember(self: *Terminal, old: Row) !Row {
        if (self.primary != null or self.max_history == 0) return old;
        if (self.history.items.len < self.max_history) {
            try self.history.append(alloc, old);
            return .{};
        }
        const spare = self.history.items[self.head];
        self.history.items[self.head] = old;
        self.head = (self.head + 1) % self.max_history;
        return spare;
    }
    fn fullRegion(self: *Terminal) void {
        self.top = 0;
        self.bottom = self.screen.rows.len - 1;
        self.pending = false;
    }
    fn move(self: *Terminal, x: usize, y: usize) void {
        self.screen.cursor.x = @min(x, self.cols - 1);
        self.screen.cursor.y = @min(y, self.screen.rows.len - 1);
        self.pending = false;
    }
    fn switchScreen(self: *Terminal, alt: bool, restore_cursor: bool) !void {
        if (alt == (self.primary != null)) return;
        const cursor = self.screen.cursor;
        if (alt) {
            const next = try Grid.init(self.cols, self.screen.rows.len);
            self.primary = self.screen;
            self.screen = next;
        } else {
            self.screen.deinit();
            self.screen = self.primary.?;
            self.primary = null;
        }
        if (alt or !restore_cursor) self.screen.cursor = cursor;
        self.fullRegion();
        self.move(self.screen.cursor.x, self.screen.cursor.y);
        for (self.screen.rows) |*row| self.mark(row);
    }
    // Allocate the two new grids before retiring either old one. A failed
    // resize leaves the prior geometry and any alternate screen usable.
    fn resize(self: *Terminal, w: usize, h: usize) !void {
        const rows = self.screen.rows;
        if (w == self.cols and h == rows.len) return;
        if (w == 0 or h == 0 or w > 65535 or h > 65535 or w * h > 4096 * 4096) return error.InvalidGrid;
        var next = try Grid.init(w, h);
        errdefer next.deinit();
        const last = self.screen.cursor;
        var old_height = rows.len;
        while (old_height > h and old_height > last.y + 1 and rows[old_height - 1].empty()) old_height -= 1;
        const from = old_height -| h;
        if (self.primary) |*primary| {
            const p = try Grid.init(w, h);
            self.copyRows(primary.rows, p.rows);
            const cursor = primary.cursor;
            primary.deinit();
            primary.* = p;
            primary.cursor = cursor;
        } else {
            try self.history.ensureTotalCapacity(alloc, @min(self.max_history, self.history.items.len + from));
            for (rows[0..from]) |*r| r.* = self.remember(r.*) catch unreachable;
        }
        self.copyRows(rows[from..old_height], next.rows);
        next.cursor = last;
        self.screen.deinit();
        self.screen = next;
        self.cols = w;
        self.move(last.x, last.y -| from);
        self.fullRegion();
    }
    fn copyRows(self: *Terminal, source: []Row, dest: []Row) void {
        for (dest, 0..) |*r, i| {
            if (i < source.len) {
                const n = @min(source[i].cells.len, r.cells.len);
                @memcpy(r.cells[0..n], source[i].cells[0..n]);
                if (n > 0 and (r.cells[n - 1].width == .wide or r.cells[n - 1].width == .pad)) r.cells[n - 1] = .{};
            }
            self.mark(r);
        }
    }
    fn scroll(self: *Terminal, top: usize, n: usize, down: bool, history: bool) !void {
        const rows = self.screen.rows[top .. self.bottom + 1];
        const count = @min(n, rows.len);
        if (history and top == 0) {
            std.debug.assert(count == 1 and !down);
            rows[0] = try self.remember(rows[0]);
        }
        std.mem.rotate(Row, rows, if (down) rows.len - count else count);
        const clear = if (down) rows[0..count] else rows[rows.len - count ..];
        for (clear) |*r| {
            try r.reset(self.cols, self.screen.cursor.style.blank());
            self.mark(r);
        }
    }
    fn feedLine(self: *Terminal) !void {
        self.pending = false;
        const y = &self.screen.cursor.y;
        if (y.* == self.bottom) try self.scroll(self.top, 1, false, true) else y.* = @min(y.* + 1, self.screen.rows.len - 1);
    }
    fn print(self: *Terminal, ch: u21, width: u32) !void {
        if (width == 0) return;
        const cursor = &self.screen.cursor;
        if (self.pending and self.wrap) {
            cursor.x = 0;
            try self.feedLine();
        }
        const wide = width == 2 and self.cols > 1;
        if (wide and cursor.x == self.cols - 1) {
            if (!self.wrap) return;
            const row = self.dirty(cursor.y);
            row.cut(cursor.x);
            row.cells[cursor.x] = cursor.style.blank();
            row.cells[cursor.x].width = .pad;
            cursor.x = 0;
            try self.feedLine();
        }
        const row = self.dirty(cursor.y);
        const x = cursor.x;
        row.cut(x);
        row.cut(x + 1 + @as(usize, @intFromBool(wide)));
        row.cells[x] = .{ .char = ch, .style = cursor.style, .width = if (wide) .wide else .single };
        if (wide) row.cells[x + 1] = .{ .style = cursor.style, .width = .tail };
        self.pending = x + width >= self.cols;
        cursor.x = @min(x + width, self.cols - 1);
    }
    fn erase(self: *Terminal, y: usize, a: usize, b: usize) void {
        const row = self.dirty(y);
        row.cut(a);
        row.cut(b);
        @memset(row.cells[a..@min(self.cols, b)], self.screen.cursor.style.blank());
    }
    fn event(self: *Terminal, kind: u8, bytes: []const u8) !void {
        const start = self.payload.items.len;
        try self.payload.appendSlice(alloc, bytes);
        try self.events.append(alloc, .{ .kind = kind, .start = start, .end = start + bytes.len });
    }
    fn restore(self: *Terminal) void {
        self.screen.cursor.style = self.saved.style;
        self.move(self.saved.x, self.saved.y);
    }
    fn execute(self: *Terminal, tag: u32, data: []const u8) !void {
        const code: u8 = @truncate(tag);
        const cur = &self.screen.cursor;
        switch (tag >> 24) {
            0 => try self.print(@truncate(tag), (tag >> 21) & 3),
            1 => switch (code) {
                7 => try self.event(0, ""),
                8 => self.move(cur.x -| 1, cur.y),
                9 => self.move((cur.x / 8 + 1) * 8, cur.y),
                10...12 => try self.feedLine(),
                13 => self.move(0, cur.y),
                else => {},
            },
            2 => switch (code) {
                '7' => self.saved = cur.*,
                '8' => self.restore(),
                'D', 'E' => {
                    if (code == 'E') cur.x = 0;
                    try self.feedLine();
                },
                'M' => if (cur.y == self.top) {
                    try self.scroll(self.top, 1, true, false);
                } else self.move(cur.x, cur.y -| 1),
                'c' => self.reset(),
                else => {},
            },
            3 => try self.csi(code, tag & 256 != 0, std.mem.bytesAsSlice(u32, @as([]align(4) const u8, @alignCast(data)))),
            4 => try self.event(1, data),
            else => {},
        }
    }
    fn step(self: *Terminal, tag: u32, ptr: [*]const u8, n: usize) callconv(.c) void {
        if (self.failed) return;
        self.execute(tag, ptr[0..n]) catch {
            self.failed = true;
        };
    }
    fn feed(self: *Terminal, bytes: []const u8) !void {
        self.payload.clearRetainingCapacity();
        self.events.clearRetainingCapacity();
        nsh_vt_feed(self.parser, self, step, bytes.ptr, bytes.len);
        if (self.failed) return error.OutOfMemory;
    }
    fn reset(self: *Terminal) void {
        if (self.primary) |p| p.deinit();
        self.primary = null;
        self.clearHistory();
        self.screen.cursor = .{};
        self.saved = .{};
        self.visible = true;
        self.wrap = true;
        self.application = false;
        self.bracketed = false;
        self.fullRegion();
        for (self.screen.rows) |*row| {
            @memset(row.cells, .{});
            self.mark(row);
        }
    }
    fn arg(p: []const u32, i: usize, default: usize) usize {
        if (i >= p.len) return default;
        const v = p[i] & 65535;
        return if (v > 0) v else default;
    }
    fn csi(self: *Terminal, c: u8, private: bool, p: []const u32) !void {
        const n = arg(p, 0, 1);
        const mode = arg(p, 0, 0);
        const h = self.screen.rows.len;
        const x = self.screen.cursor.x;
        const y = self.screen.cursor.y;
        switch (c) {
            'A' => self.move(x, y -| n),
            'B' => self.move(x, y + n),
            'C' => self.move(x + n, y),
            'D' => self.move(x -| n, y),
            'E' => self.move(0, y + n),
            'F' => self.move(0, y -| n),
            'G', '`' => self.move(n - 1, y),
            'd' => self.move(x, n - 1),
            'H', 'f' => self.move(arg(p, 1, 1) - 1, n - 1),
            'J', 'K' => {
                if (c == 'J') switch (mode) {
                    0 => for (y + 1..h) |i| self.erase(i, 0, self.cols),
                    1 => for (0..y) |i| self.erase(i, 0, self.cols),
                    2 => for (0..h) |i| self.erase(i, 0, self.cols),
                    3 => self.clearHistory(),
                    else => {},
                };
                switch (mode) {
                    0 => self.erase(y, x, self.cols),
                    1 => self.erase(y, 0, x + 1),
                    2 => if (c == 'K') self.erase(y, 0, self.cols),
                    else => {},
                }
            },
            'X' => self.erase(y, x, x + n),
            '@', 'P' => {
                const row = self.dirty(y);
                const count = @min(n, self.cols - x);
                const sub = row.cells[x..];
                row.cut(x);
                row.cut(if (c == '@') self.cols - count else x + count);
                if (sub[sub.len - 1].width == .pad) sub[sub.len - 1].width = .single;
                std.mem.rotate(Cell, sub, if (c == '@') sub.len - count else count);
                @memset(if (c == '@') sub[0..count] else sub[sub.len - count ..], self.screen.cursor.style.blank());
            },
            'L', 'M' => if (y >= self.top and y <= self.bottom) {
                try self.scroll(y, n, c == 'L', false);
                self.move(0, y);
            },
            'S', 'T' => try self.scroll(self.top, n, c == 'T', false),
            'r' => if (!private) {
                const b = @min(h, arg(p, 1, h));
                if (n < b) {
                    self.top = n - 1;
                    self.bottom = b - 1;
                    self.move(0, 0);
                }
            },
            'm' => if (!private) sgr(&self.screen.cursor.style, p),
            'h', 'l' => if (private) {
                const on = c == 'h';
                for (p) |v| switch (v) {
                    1 => self.application = on,
                    7 => self.wrap = on,
                    25 => self.visible = on,
                    2004 => self.bracketed = on,
                    47, 1047, 1049 => try self.switchScreen(on, v == 1049),
                    else => {},
                };
            },
            'n' => if (!private) {
                if (mode == 6) {
                    var buf: [32]u8 = undefined;
                    try self.event(2, try std.fmt.bufPrint(&buf, "\x1b[{d};{d}R", .{ y + 1, x + 1 }));
                } else if (mode == 5) try self.event(2, "\x1b[0n");
            },
            'c' => if (!private and mode == 0) try self.event(2, "\x1b[?62;22c"),
            's' => if (!private) {
                self.saved = self.screen.cursor;
            },
            'u' => if (!private) self.restore(),
            else => {},
        }
    }
};

const explicit = 0x1000000;
const colors = [_]u32{
    0x000000, 0xcd3131, 0x0dbc79, 0xe5e510, 0x2472c8, 0xbc3fbc, 0x11a8cd, 0xe5e5e5,
    0x666666, 0xf14c4c, 0x23d18b, 0xf5f543, 0x3b8eea, 0xd670d6, 0x29b8db, 0xffffff,
};
fn level(n: u32) u32 {
    return if (n == 0) 0 else 55 + 40 * n;
}
fn palette(n: u32) u32 {
    if (n < 16) return explicit | colors[n];
    if (n > 255) return 0;
    if (n >= 232) return explicit | (8 + (n - 232) * 10) * 0x010101;
    const i = n - 16;
    return explicit | (level(i / 36) << 16) | (level(i / 6 % 6) << 8) | level(i % 6);
}
fn extended(args: []const u32) u32 {
    if (args.len < 2) return 0;
    const mode = args[0] & 65535;
    if (mode == 5) return palette(args[1] & 65535);
    if (mode != 2 or args.len < 4) return 0;
    var rgb: u32 = 0;
    for (args[args.len - 3 ..]) |v| {
        if (v & 65535 > 255) return 0;
        rgb = (rgb << 8) | (v & 255);
    }
    return explicit | rgb;
}
fn sgr(s: *Style, p: []const u32) void {
    var i: usize = 0;
    if (p.len == 0) s.* = .{};
    while (i < p.len) {
        const mode = p[i];
        i += 1;
        const start = i;
        while (i < p.len and p[i] >> 31 != 0) i += 1;
        switch (mode) {
            0 => s.* = .{},
            1 => s.flags |= 1,
            2 => s.flags |= 32,
            3 => s.flags |= 2,
            4 => if (start == i or p[start] & 65535 != 0) {
                s.flags |= 16;
            } else {
                s.flags &= ~@as(u8, 16);
            },
            7 => s.flags |= 64,
            8 => s.flags |= 128,
            9 => s.flags |= 4,
            21, 22 => s.flags &= ~@as(u8, 33),
            23 => s.flags &= ~@as(u8, 2),
            24 => s.flags &= ~@as(u8, 16),
            27 => s.flags &= ~@as(u8, 64),
            28 => s.flags &= ~@as(u8, 128),
            29 => s.flags &= ~@as(u8, 4),
            30...37 => s.fg = palette(mode - 30),
            40...47 => s.bg = palette(mode - 40),
            90...97 => s.fg = palette(mode - 90 + 8),
            100...107 => s.bg = palette(mode - 100 + 8),
            39 => s.fg = 0,
            49 => s.bg = 0,
            38, 48 => {
                if (start == i and i < p.len) i = @min(p.len, i + @as(usize, if (p[i] == 2) 4 else 2));
                const rgb = extended(p[start..i]);
                if (mode == 38) s.fg = rgb else s.bg = rgb;
            },
            else => {},
        }
    }
}

fn checkCells(t: *Terminal) !void {
    for (t.screen.rows) |r| {
        for (r.cells, 0..) |c, i| switch (c.width) {
            .wide => try std.testing.expect(i + 1 < r.cells.len and r.cells[i + 1].width == .tail),
            .tail => try std.testing.expect(i > 0 and r.cells[i - 1].width == .wide),
            .pad => try std.testing.expect(i + 1 == r.cells.len),
            else => {},
        };
    }
}

test "terminal carries CSI and UTF8 across writes and answers in order" {
    var t = try Terminal.init(10, 2, 2);
    defer t.deinit();
    try t.feed("\x1b[1;38;2;1;");
    try t.feed("2;3m\xe4");
    try t.feed("\xb8\xad\x1b]0;Demo\x07\x07\x1b[6n\x1b[5n\x1b[c");
    const cell = t.line(0).?.cells[0];
    try std.testing.expect(cell.char == '中' and cell.style.fg == 0x1010203 and cell.style.flags == 1);
    try std.testing.expectEqual(5, t.events.items.len);
    try std.testing.expectEqualStrings("Demo\x1b[1;3R\x1b[0n\x1b[?62;22c", t.payload.items);
    try checkCells(&t);
}
test "scrollback recycles rows and an alternate screen leaves history alone" {
    var t = try Terminal.init(3, 2, 2);
    defer t.deinit();
    try t.feed("a\r\nb\r\nc\r\nd");
    const first = t.line(0).?.cells.ptr;
    try t.feed("\r\ne");
    try std.testing.expect(first == t.line(3).?.cells.ptr);
    try std.testing.expectEqual('b', t.line(0).?.cells[0].char);
    try t.feed("\x1b[?1049h\x1b[?2004h\r\nx\r\ny\r\nz");
    try std.testing.expect(t.bracketed and t.primary != null);
    try t.resize(4, 2);
    try t.feed("\x1b[?1049l");
    try std.testing.expectEqual('e', t.line(3).?.cells[0].char);
    try std.testing.expectEqual('b', t.line(0).?.cells[0].char);
    try t.feed("\x1bc");
    try std.testing.expect(t.history.items.len == 0 and !t.bracketed);
}
test "terminal editing and resizing never orphan half of a wide cell" {
    var t = try Terminal.init(5, 3, 1);
    defer t.deinit();
    for ([_][]const u8{ "中文中", "字\r\nabcd中", "\x1b[H中\x1b[2Gx", "\r文\x1b[2G\x1b[P", "\r中\x1b[2G\x1b[@", "\r文\x1b[2G\x1b[K" }) |data| {
        try t.feed(data);
        try checkCells(&t);
    }
    try t.feed("\x1b[H中文");
    try t.resize(3, 2);
    try checkCells(&t);
    try t.resize(1, 1);
    try t.feed("中");
    try checkCells(&t);
}
test "terminal scroll margins keep surrounding lines and erase with active background" {
    var t = try Terminal.init(4, 4, 5);
    defer t.deinit();
    try t.feed("A\r\nB\r\nC\r\nD\x1b[2;3r\x1b[3;1H\x1b[48:5:196m\n");
    try std.testing.expectEqual('A', t.line(0).?.cells[0].char);
    try std.testing.expectEqual('C', t.line(1).?.cells[0].char);
    try std.testing.expectEqual(0x1ff0000, t.line(2).?.cells[0].style.bg);
    try std.testing.expectEqual('D', t.line(3).?.cells[0].char);
    try std.testing.expectEqual(0, t.history.items.len);
}

// The VM copies a borrowed snapshot before calling any app listener.
// Event strings and the last rendered line use separate reusable buffers.
const Result = extern struct {
    data: [*]const u32,
    count: usize,
    bytes: [*]const u8,
    len: usize,
};

export fn nsh_terminal_create(history: u32) ?*Terminal {
    const t = alloc.create(Terminal) catch return null;
    t.* = Terminal.init(80, 24, history) catch {
        alloc.destroy(t);
        return null;
    };
    return t;
}
export fn nsh_terminal_drop(t: *Terminal) void {
    t.deinit();
    alloc.destroy(t);
}

fn terminalSnapshot(t: *Terminal, result: *Result) !void {
    const cursor = t.screen.cursor;
    const flags = @as(u32, @intFromBool(t.visible)) | @as(u32, @intFromBool(t.application)) << 1 |
        @as(u32, @intFromBool(t.bracketed)) << 2;
    try t.scratch.appendSlice(alloc, &.{ @intCast(t.history.items.len + t.screen.rows.len), @intCast(cursor.x), @intCast(cursor.y), flags, @intCast(t.cols), @intCast(t.screen.rows.len) });
    var offset: u32 = 0;
    for (t.events.items) |e| {
        const size = try std.unicode.calcUtf16LeLen(t.payload.items[e.start..e.end]);
        offset += @intCast(size);
        try t.scratch.appendSlice(alloc, &.{ e.kind, offset });
    }
    result.* = .{ .data = t.scratch.items.ptr, .count = t.scratch.items.len, .bytes = t.payload.items.ptr, .len = t.payload.items.len };
}

fn isBlank(c: u21) bool {
    return switch (c) {
        9...13, 32, 0x85, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => true,
        else => false,
    };
}
fn emitLine(t: *Terminal, r: Row, styled: bool) !void {
    var end = r.cells.len;
    while (end > 0) {
        const last = r.cells[end - 1];
        if (styled) {
            if (!std.meta.eql(last.style, Style{}) or last.char != ' ') break;
        } else if (last.width != .tail and !isBlank(last.char)) break;
        end -= 1;
    }
    var units: u32 = 0;
    for (r.cells[0..end], 0..) |cell, i| {
        if (cell.width == .tail) continue;
        var bytes: [4]u8 = undefined;
        const len = try std.unicode.utf8Encode(cell.char, &bytes);
        try t.text.appendSlice(alloc, bytes[0..len]);
        if (!styled) continue;
        units += if (cell.char > 65535) @as(u32, 2) else 1;
        const next = i + @as(usize, if (cell.width == .wide) 2 else 1);
        if (next >= end or !std.meta.eql(cell.style, r.cells[next].style)) {
            try t.scratch.appendSlice(alloc, &.{ units, cell.style.flags, cell.style.fg, cell.style.bg, @intCast(next) });
        }
    }
}
fn query(t: *Terminal, cmd: u32, a: u32, b: u32, bytes: [*]const u8, len: usize, result: *Result) !bool {
    if (t.failed) return error.OutOfMemory;
    t.scratch.clearRetainingCapacity();
    t.text.clearRetainingCapacity();
    switch (cmd) {
        1, 2 => {
            if (cmd == 1) try t.feed(bytes[0..len]) else {
                t.events.clearRetainingCapacity();
                t.payload.clearRetainingCapacity();
                try t.resize(a, b);
            }
            try terminalSnapshot(t, result);
            return true;
        },
        3 => {
            const row = t.line(a) orelse return false;
            if (b != 0 and row.stamp == b) return false;
            try t.scratch.append(alloc, row.stamp);
            try emitLine(t, row, true);
        },
        4 => {
            for (0..t.history.items.len + t.screen.rows.len) |i| {
                if (i > 0) try t.text.append(alloc, '\n');
                try emitLine(t, t.line(i).?, false);
            }
        },
        else => return error.InvalidCommand,
    }
    result.* = .{ .data = t.scratch.items.ptr, .count = t.scratch.items.len, .bytes = t.text.items.ptr, .len = t.text.items.len };
    return true;
}
export fn nsh_terminal_query(t: *Terminal, cmd: u32, a: u32, b: u32, bytes: [*]const u8, len: usize, result: *Result) i32 {
    return @intFromBool(query(t, cmd, a, b, bytes, len, result) catch return -1);
}
test "terminal snapshots skip unchanged rows, trim trailing cells and never replay events" {
    const t = nsh_terminal_create(0).?;
    defer nsh_terminal_drop(t);
    var r: Result = undefined;
    try std.testing.expect(try query(t, 2, 10, 2, "", 0, &r));
    const input = "\x1b]2;🍎\x07\x1b[31m中\x1b[m!!   \r\nhi";
    try std.testing.expect(try query(t, 1, 0, 0, input, input.len, &r));
    try std.testing.expectEqualSlices(u32, &.{ 2, 2, 1, 1, 10, 2, 1, 2 }, r.data[0..r.count]);
    try std.testing.expect(try query(t, 3, 0, 0, "", 0, &r));
    const stamp = r.data[0];
    try std.testing.expectEqualStrings("中!!", r.bytes[0..r.len]);
    try std.testing.expectEqualSlices(u32, &.{ 1, 0, 0x1cd3131, 0, 2, 3, 0, 0, 0, 4 }, r.data[1..r.count]);
    try std.testing.expect(!try query(t, 3, 0, stamp, "", 0, &r));
    try std.testing.expect(try query(t, 4, 0, 0, "", 0, &r));
    try std.testing.expectEqualStrings("中!!\nhi", r.bytes[0..r.len]);
    try std.testing.expect(try query(t, 2, 9, 2, "", 0, &r));
    try std.testing.expectEqual(6, r.count);
}
