//! Regional defaults from the same CLDR territory data as nsh-core/platform.rs.
const std = @import("std");

fn member(region: []const u8, names: []const u8) bool {
    var iter = std.mem.tokenizeScalar(u8, names, ' ');
    while (iter.next()) |code| if (std.ascii.eqlIgnoreCase(region, code)) return true;
    return false;
}

pub const Region = extern struct {
    hour: u8,
    weekday: u8,
    units: enum(u8) { metric, us, uk },
    fahrenheit: bool,

    pub fn of(tag: []const u8) Region {
        var parts = std.mem.tokenizeAny(u8, tag, "-_");
        const lang = parts.next() orelse "en";
        var region: []const u8 = "001";
        while (parts.next()) |s| {
            if (s.len == 1) break;
            if (s.len == 2 or s.len == 3) {
                region = s;
                break;
            }
        }
        const twelve = if (member(region, "001")) member(lang, "ar en") else !(member(lang, "fr") and member(region, "CA")) and !(member(lang, "ku") and member(region, "SY")) and
            member(region, "419 AE AG AL AR AS AU BB BD BH BM BN BO BS BT CA CL CO CR CU CY DJ DM DO DZ EC EG EH ER ET FJ FM GD GH GM GR GT GU GY HK HN IN IQ JM JO KH KI KN KP KR KW KY LB LC LR LS LY MH MO MP MR MW MX MY NA NI NZ OM PA PE PG PH PK PR PS PW PY QA SA SB SD SG SL SO SS SV SY SZ TC TD TN TO TT TW UM US UY VC VE VG VI VU WS YE ZM");
        const sun = member(region, "AG AS BD BR BS BT BW BZ CA CO DM DO ET GT GU HK HN ID IL IN IS JM JP KE KH KR LA MH MM MO MT MX MZ NI NP PA PE PH PK PR PT PY SA SG SV TH TT TW UM US VE VI WS YE ZA ZW");
        return .{
            .hour = if (twelve) 12 else 23,
            .weekday = if (sun) 7 else if (member(region, "AF BH DJ DZ EG IQ IR JO KW LY OM QA SD SY")) 6 else if (member(region, "MV")) 5 else 1,
            .units = if (member(region, "LR US")) .us else if (member(region, "GB MM")) .uk else .metric,
            .fahrenheit = member(region, "BS BZ KY PR PW US"),
        };
    }
};

test "locale region and language exceptions" {
    try std.testing.expect(Region.of("fr-CA").hour == 23 and Region.of("en-CA").hour == 12);
    try std.testing.expect(Region.of("zh-Hant-TW").weekday == 7 and Region.of("fa_IR").weekday == 6);
    try std.testing.expect(Region.of("en-GB").units == .uk and Region.of("es-PR").fahrenheit);
}

const reactive = @import("reactive.zig");
pub const Life = enum(u8) { active, inactive, background };
pub const Accent = struct { light: u24, dark: u24 };
pub const Network = struct {
    kind: enum(u8) { unknown, none, wifi, cellular, wired, other } = .unknown,
    expensive: bool = false,
    constrained: bool = false,

    pub fn bits(self: Network) u8 {
        return @backingInt(self.kind) | (@as(u8, @intFromBool(self.expensive)) << 3) |
            (@as(u8, @intFromBool(self.constrained)) << 4);
    }
};

const Edges = @import("ops.zig").Edges;
pub const Keyboard = struct { height: f32 = 0, duration: f32 = 0 };

pub const Change = union(enum) {
    safe_area: Edges,
    keyboard: Keyboard,
    lifecycle: Life,
    wake,
    accent: ?Accent,
    network: Network,
};
pub const Snapshot = struct {
    safe_area: Edges = .{},
    keyboard: Keyboard = .{},
    lifecycle: Life = .active,
    wakes: u32 = 0,
    accent: ?Accent = null,
    network: Network = .{},
};

pub const State = struct {
    current: Snapshot = .{},
    signals: ?struct {
        safe_area: reactive.Signal(Edges),
        keyboard: reactive.Signal(Keyboard),
        lifecycle: reactive.Signal(Life),
        wakes: reactive.Signal(u32),
        accent: reactive.Signal(?Accent),
        network: reactive.Signal(Network),
    } = null,

    pub fn attach(self: *State, graph: *reactive.Graph) !void {
        self.signals = .{
            .safe_area = try graph.createSignal(Edges, self.current.safe_area),
            .keyboard = try graph.createSignal(Keyboard, self.current.keyboard),
            .lifecycle = try graph.createSignal(Life, self.current.lifecycle),
            .wakes = try graph.createSignal(u32, self.current.wakes),
            .accent = try graph.createSignal(?Accent, self.current.accent),
            .network = try graph.createSignal(Network, self.current.network),
        };
    }

    pub fn apply(self: *State, change: Change) void {
        switch (change) {
            .wake => {
                self.current.wakes +%= 1;
                if (self.signals) |s| s.wakes.set(self.current.wakes);
            },
            inline else => |value, tag| {
                @field(self.current, @tagName(tag)) = value;
                if (self.signals) |s| @field(s, @tagName(tag)).set(value);
            },
        }
    }
};
