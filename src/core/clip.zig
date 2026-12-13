//! CSS inset() in clockwise order. Keep fractions separate from lengths
//! through transitions, so a resize never invalidates an animation.
const std = @import("std");

pub const Inset = extern struct {
    offsets: [4]f32 = @splat(0),
    fractions: [4]f32 = @splat(0),
    radii: [4]f32 = @splat(0),
    enabled: bool = false,

    fn expand(values: []const f32) [4]f32 {
        return switch (values.len) {
            1 => @splat(values[0]),
            2 => .{ values[0], values[1], values[0], values[1] },
            3 => .{ values[0], values[1], values[2], values[1] },
            4 => values[0..4].*,
            else => unreachable,
        };
    }
    pub fn parse(text: []const u8) ?Inset {
        const s = std.mem.trim(u8, text, &std.ascii.whitespace);
        if (std.mem.eql(u8, s, "none")) return .{};
        const tail = std.mem.cutPrefix(u8, s, "inset(") orelse return null;
        const args = std.mem.cutSuffix(u8, tail, ")") orelse return null;
        var it = std.mem.tokenizeAny(u8, args, &std.ascii.whitespace);
        var d = Inset{ .enabled = true };
        var edges: usize = 0;
        var corners: usize = 0;
        var round = false;
        while (it.next()) |word| {
            if (std.mem.eql(u8, word, "round")) {
                if (round or edges == 0) return null;
                round = true;
                continue;
            }
            if (round) {
                if (corners >= 4) return null;
                const r = @import("shadow.zig").length(word) orelse return null;
                if (r < 0) return null;
                d.radii[corners] = r;
                corners += 1;
            } else {
                if (edges >= 4) return null;
                if (std.mem.cutSuffix(u8, word, "%")) |raw| {
                    const n = std.fmt.parseFloat(f32, raw) catch return null;
                    if (!std.math.isFinite(n)) return null;
                    d.fractions[edges] = n / 100;
                } else d.offsets[edges] = @import("shadow.zig").length(word) orelse return null;
                edges += 1;
            }
        }
        if (edges == 0 or (round and corners == 0)) return null;
        d.offsets = expand(d.offsets[0..edges]);
        d.fractions = expand(d.fractions[0..edges]);
        if (round) d.radii = expand(d.radii[0..corners]);
        return d;
    }
    pub fn sample(from: Inset, to: Inset, t: f32) Inset {
        var d = Inset{ .enabled = true };
        for (0..4) |i| {
            d.offsets[i] = from.offsets[i] + (to.offsets[i] - from.offsets[i]) * t;
            d.fractions[i] = from.fractions[i] + (to.fractions[i] - from.fractions[i]) * t;
            d.radii[i] = @max(0, from.radii[i] + (to.radii[i] - from.radii[i]) * t);
        }
        return d;
    }
    pub fn print(d: Inset, w: *std.Io.Writer) !void {
        if (!d.enabled) return;
        try w.writeAll("inset(");
        for (d.offsets, d.fractions, 0..) |v, f, i| {
            if (i != 0) try w.writeByte(' ');
            if (f != 0) try w.print("{d}%", .{f * 100}) else try w.print("{d}", .{v});
        }
        try w.writeAll(" round");
        for (d.radii) |r| try w.print(" {d}", .{r});
        try w.writeByte(')');
    }
};

test "inset expands shorthand and samples lengths independently of fractions" {
    const a = Inset.parse("inset(-4px 20% 0 round 1px 2px 3px)").?;
    const b = Inset.parse("inset(50% 2px)").?;
    const c = Inset.sample(a, b, 0.5);
    try std.testing.expectEqual([4]f32{ -2, 1, 0, 1 }, c.offsets);
    try std.testing.expectEqual([4]f32{ 0.25, 0.1, 0.25, 0.1 }, c.fractions);
    try std.testing.expectEqual([4]f32{ 0.5, 1, 1.5, 1 }, c.radii);
    for ([_][]const u8{ "inset()", "inset(1 2 3 4 5)", "inset(0 round -4)", "inset(0 round 20%)", "inset(0 round)", "circle(10px)" }) |bad|
        try std.testing.expect(Inset.parse(bad) == null);
}
