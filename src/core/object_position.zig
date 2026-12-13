//! CSS positions use the space left *after* object-fit, including a
//! negative remainder when a cover image extends beyond its box.
const std = @import("std");
const Keyword = enum { left, right, top, bottom, center };

fn length(s: []const u8) ?f32 {
    inline for (.{ "px", "rem", "pt", "%", "" }, .{ 1, 16, 4.0 / 3.0, 1, 1 }) |unit, factor| {
        if (std.mem.cutSuffix(u8, s, unit)) |n| {
            const v = (std.fmt.parseFloat(f32, n) catch return null) * @as(f32, factor);
            return if (std.math.isFinite(v)) v else null;
        }
    }
    return null;
}

pub const Position = extern struct {
    xy: [2]f32 = .{ 50, 50 },
    percent: u8 = 3,
    from_end: u8 = 0,
    specified: bool = false,
    rendering: enum(u8) { unset, auto, pixelated } = .unset,

    pub fn merge(p: *Position, decl: Position) void {
        const rendering = p.rendering;
        if (decl.specified) p.* = decl;
        p.rendering = if (decl.rendering == .unset) rendering else decl.rendering;
    }
    fn set(p: *Position, i: u1, word: []const u8) bool {
        const bit = @as(u8, 1) << i;
        if (std.meta.stringToEnum(Keyword, word)) |key| {
            p.xy[i] = switch (key) {
                .left => if (i == 0) 0 else return false,
                .right => if (i == 0) 100 else return false,
                .top => if (i == 1) 0 else return false,
                .bottom => if (i == 1) 100 else return false,
                .center => 50,
            };
        } else {
            p.xy[i] = length(word) orelse return false;
            if (!std.mem.endsWith(u8, word, "%")) p.percent &= ~bit;
        }
        return true;
    }
    pub fn parse(raw: []const u8) ?Position {
        var tokens = std.mem.tokenizeAny(u8, raw, " \t\r\n_");
        var words: [4][]const u8 = undefined;
        var count: usize = 0;
        while (tokens.next()) |token| {
            if (count == 4) return null;
            words[count] = token;
            count += 1;
        }
        var p = Position{ .specified = true };
        switch (count) {
            1, 2 => {
                const a = std.meta.stringToEnum(Keyword, words[0]);
                const b = if (count == 2) std.meta.stringToEnum(Keyword, words[1]) else Keyword.center;
                const swap = a != null and b != null and (a == .top or a == .bottom or b == .left or b == .right);
                if (!p.set(@intFromBool(swap), words[0])) return null;
                if (count == 2 and !p.set(@intFromBool(!swap), words[1])) return null;
            },
            4 => {
                var used: u8 = 0;
                inline for (.{ 0, 2 }) |j| {
                    const edge = std.meta.stringToEnum(Keyword, words[j]) orelse return null;
                    const i: u1 = switch (edge) {
                        .top, .bottom => 1,
                        .left, .right => 0,
                        .center => return null,
                    };
                    const bit = @as(u8, 1) << i;
                    if (used & bit != 0 or std.meta.stringToEnum(Keyword, words[j + 1]) != null or !p.set(i, words[j + 1])) return null;
                    used |= bit;
                    if (edge == .right or edge == .bottom) p.from_end |= bit;
                }
            },
            else => return null,
        }
        return p;
    }
    pub fn print(p: Position, out: *std.Io.Writer) !void {
        try out.print("{s} {d}{s} {s} {d}{s}", .{
            if (p.from_end & 1 != 0) "right" else "left", p.xy[0], if (p.percent & 1 != 0) "%" else "",
            if (p.from_end & 2 != 0) "bottom" else "top", p.xy[1], if (p.percent & 2 != 0) "%" else "",
        });
    }
};

test "CSS position accepts reversed edges and rejects malformed tuples" {
    const p = Position.parse("bottom 20% right 1rem").?;
    try std.testing.expect(p.from_end == 3 and p.percent == 2 and p.xy[0] == 16 and p.xy[1] == 20);
    try std.testing.expectEqual([2]f32{ 0, 0 }, Position.parse("top left").?.xy);
    try std.testing.expectEqual([2]f32{ 100, 30 }, Position.parse("right 30%").?.xy);
    for ([_][]const u8{ "left right", "10px left", "top 10px", "left 10px top", "left 10% left 20%", "center NaN" }) |bad|
        try std.testing.expect(Position.parse(bad) == null);
}
