//! Gregorian civil dates. A month is year*12 + month-1. A single call
//! supplies its complete weeks in ascending YYYYMMDD order, without a
//! timezone conversion, per-day JS Date allocations or locale lookups.
const std = @import("std");
const starts = [_]u32{ 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334 };

fn first(month: u32) u32 {
    const y = month / 12;
    const m = month % 12;
    // Count days since year 0, whose January began on Saturday.
    const n = y + @as(u32, @intFromBool(m >= 2));
    return y * 365 + starts[m] + (n + 3) / 4 - (n + 99) / 100 + (n + 399) / 400;
}

fn code(month: u32, day: u32) u32 {
    return month / 12 * 10000 + (month % 12 + 1) * 100 + day;
}

pub fn grid(page: u32, weekday: u32, dates: *[42]u32) u32 {
    if (page < 12 or page >= 120000 or weekday >= 7) return 0;
    const start = first(page);
    const lead = (start + 6 + 7 - weekday) % 7;
    const days = first(page + 1) - start;
    const count = (lead + days + 6) / 7 * 7;
    const previous = start - first(page - 1);
    for (0..count) |i| {
        const n: u32 = @intCast(i + 1);
        dates[i] = if (n <= lead) code(page - 1, previous + n - lead) else if (n > lead + days) code(page + 1, n - lead - days) else code(page, n - lead);
    }
    return count;
}

test "calendar complete weeks honor Sunday and Monday including leap and century boundaries" {
    var dates: [42]u32 = undefined;
    try std.testing.expectEqual(35, grid(2026 * 12 + 9, 1, &dates));
    try std.testing.expectEqual(20260928, dates[0]);
    try std.testing.expectEqual(20261101, dates[34]);
    try std.testing.expectEqual(28, grid(2021 * 12 + 1, 1, &dates));
    try std.testing.expectEqual(42, grid(2026 * 12 + 7, 0, &dates));
    for (1900 * 12..2300 * 12) |month| {
        const page: u32 = @intCast(month);
        const y = page / 12;
        const m = page % 12 + 1;
        const leap = y % 4 == 0 and (y % 100 != 0 or y % 400 == 0);
        const days: u32 = switch (m) {
            2 => if (leap) 29 else 28,
            4, 6, 9, 11 => 30,
            else => 31,
        };
        for (0..7) |weekday| {
            const n = grid(page, @intCast(weekday), &dates);
            try std.testing.expect(n == 28 or n == 35 or n == 42);
            var in_month: u32 = 0;
            for (dates[0..n], 0..) |date, i| {
                if (i != 0) try std.testing.expect(dates[i - 1] < date);
                if (date / 100 == y * 100 + m) in_month += 1;
            }
            try std.testing.expectEqual(days, in_month);
        }
    }
}
