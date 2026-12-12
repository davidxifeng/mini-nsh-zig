//! Source snapshots belong to a single build. Never open a path from a JS stack.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Anchor = struct { line: u32, column: u32, original: u32 };
pub const File = struct {
    raw: []const u8,
    lowered: bool,
    anchors: []const Anchor,

    fn locate(self: File, line: usize, column: usize) Position {
        if (!self.lowered) return .{ .line = line, .column = column };
        // The compiler injects an import on line one. A generated JSX wrapper
        // points to its tag, copied JS points to the nearest preceding token.
        var best: ?Anchor = null;
        for (self.anchors) |anchor| {
            const row = anchor.line;
            if (row > line) break;
            if (row == line) {
                if (best != null and anchor.column > column) break;
                best = anchor;
            }
        }
        if (best) |a| {
            var p = position(self.raw, a.original);
            p.column += column -| a.column;
            return p;
        }
        return .{ .line = @max(1, line -| 1), .column = column };
    }
};

pub const Sources = struct {
    files: std.StringHashMapUnmanaged(File) = .empty,

    pub fn deinit(self: *Sources, alloc: Allocator) void {
        var it = self.files.iterator();
        while (it.next()) |entry| {
            alloc.free(entry.key_ptr.*);
            alloc.free(entry.value_ptr.raw);
            alloc.free(entry.value_ptr.anchors);
        }
        self.files.deinit(alloc);
        self.* = .{};
    }

    pub fn put(self: *Sources, alloc: Allocator, name: []const u8, raw: []const u8, lowered: bool, anchors: []const Anchor) !void {
        const key = try alloc.dupe(u8, name);
        errdefer alloc.free(key);
        const src = try alloc.dupe(u8, raw);
        errdefer alloc.free(src);
        const map = try alloc.dupe(Anchor, anchors);
        errdefer alloc.free(map);
        try self.files.put(alloc, key, .{ .raw = src, .lowered = lowered, .anchors = map });
    }
};

const Position = struct { line: usize, column: usize };
fn position(raw: []const u8, index: usize) Position {
    const prefix = raw[0..@min(index, raw.len)];
    const start = if (std.mem.lastIndexOfScalar(u8, prefix, '\n')) |i| i + 1 else 0;
    return .{ .line = 1 + std.mem.countScalar(u8, prefix, '\n'), .column = 1 + (std.unicode.utf8CountCodepoints(prefix[start..]) catch prefix.len - start) };
}

/// Bounded, self-contained payload copied across the platform boundary on errors only.
pub const Report = struct {
    data: [8192]u8 = undefined,
    len: usize = 0,
    truncated: bool = false,

    pub fn text(self: *const Report) []const u8 {
        return self.data[0..self.len];
    }
    pub fn append(self: *Report, comptime fmt: []const u8, args: anytype) void {
        if (self.truncated) return;
        var output = std.Io.Writer.fixed(self.data[self.len..]);
        output.print(fmt, args) catch {
            self.truncated = true;
            self.len += output.end;
            // Reserve a complete UTF-8 suffix even for a long line of source.
            self.len -|= 3;
            while (self.len > 0 and self.data[self.len] & 0xc0 == 0x80) self.len -= 1;
            @memcpy(self.data[self.len..][0..3], "...");
            self.len += 3;
            return;
        };
        self.len += output.end;
    }

    fn frame(self: *Report, raw: []const u8, pos: Position) void {
        var lines = std.mem.splitScalar(u8, raw, '\n');
        var n: usize = 1;
        while (lines.next()) |line| : (n += 1) {
            if (n > pos.line + 2) break;
            if (n + 2 < pos.line) continue;
            self.append("{s}{d:4} | {s}\n", .{ if (n == pos.line) ">" else " ", n, line });
            if (n == pos.line) self.append("      | {s: >[1]}^\n", .{ "", @min(512, pos.column -| 1) });
        }
    }

    pub fn syntax(self: *Report, name: []const u8, raw: []const u8, index: usize, err: anyerror) void {
        const p = position(raw, index);
        self.append("{s} at {s}:{d}:{d}\n\n", .{ @errorName(err), name, p.line, p.column });
        self.frame(raw, p);
    }

    pub fn exception(self: *Report, msg: []const u8, sources: ?*const Sources) void {
        const files = sources orelse return self.append("{s}", .{msg});
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, msg, "\n"), '\n');
        self.append("{s}\n", .{lines.next() orelse return});
        var framed = false;
        while (lines.next()) |line| {
            const end = std.mem.trimEnd(u8, line, ") \r").len;
            const col_sep = std.mem.lastIndexOfScalar(u8, line[0..end], ':') orelse 0;
            const row_sep = std.mem.lastIndexOfScalar(u8, line[0..col_sep], ':') orelse 0;
            if (row_sep != 0) {
                const row = std.fmt.parseInt(usize, line[row_sep + 1 .. col_sep], 10) catch 0;
                const col = std.fmt.parseInt(usize, line[col_sep + 1 .. end], 10) catch 0;
                const start = if (std.mem.lastIndexOfScalar(u8, line[0..row_sep], '(')) |i| i + 1 else if (std.mem.indexOf(u8, line[0..row_sep], "at ")) |i| i + 3 else 0;
                if (row > 0 and row <= std.math.maxInt(u32) and col <= std.math.maxInt(u32)) {
                    if (files.files.get(line[start..row_sep])) |file| {
                        const pos = file.locate(row, col);
                        if (!framed) {
                            self.append("{s}:{d}:{d}\n\n", .{ line[start..row_sep], pos.line, pos.column });
                            self.frame(file.raw, pos);
                            self.append("\n", .{});
                            framed = true;
                        }
                        self.append("{s}:{d}:{d}{s}\n", .{ line[0..row_sep], pos.line, pos.column, line[end..] });
                        continue;
                    }
                }
            }
            self.append("{s}\n", .{line});
        }
    }
};
