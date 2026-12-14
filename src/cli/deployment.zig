//! Match nsh's NSView display link requirement. Mach-O stores the deployment
//! version as 16.8.8, so integer ordering also compares patch releases.
const std = @import("std");
const Str = []const u8;
pub const floor: std.SemanticVersion = .{ .major = 14, .minor = 0, .patch = 0 };

pub fn requested(value: ?Str) !u32 {
    const base = floor.major << 16 | floor.minor << 8 | floor.patch;
    const text = value orelse return base;
    var parts = std.mem.splitScalar(u8, text, '.');
    var result: u32 = 0;
    var i: usize = 0;
    while (parts.next()) |part| : (i += 1) {
        if (i == 3 or part.len == 0) return error.InvalidMacOSMinimum;
        for (part) |c| if (!std.ascii.isDigit(c)) return error.InvalidMacOSMinimum;
        const number = std.fmt.parseInt(u16, part, 10) catch return error.InvalidMacOSMinimum;
        if (i != 0 and number > 255) return error.InvalidMacOSMinimum;
        result |= @as(u32, number) << @intCast(16 - i * 8);
    }
    if (result < base) return error.InvalidMacOSMinimum;
    return result;
}

pub fn string(a: std.mem.Allocator, version: u32) !Str {
    const major = version >> 16;
    const minor = (version >> 8) & 255;
    const patch = version & 255;
    if (patch == 0) return std.fmt.allocPrint(a, "{d}.{d}", .{ major, minor });
    return std.fmt.allocPrint(a, "{d}.{d}.{d}", .{ major, minor, patch });
}

extern fn nsh_macos_minimum(fd: c_int, library: bool) u32;

pub fn include(io: std.Io, dir: std.Io.Dir, file: Str, library: bool, minimum: *u32, explicit: bool) !void {
    const handle = try dir.openFile(io, file, .{});
    defer handle.close(io);
    const required = nsh_macos_minimum(handle.handle, library);
    if (required == 0) {
        std.debug.print("Missing compatible macOS Mach-O slice in {s}\n", .{file});
        return error.InvalidMacOSBinary;
    }
    if (required <= minimum.*) return;
    std.debug.print("{s} requires macOS {d}.{d}.{d}\n", .{ file, required >> 16, (required >> 8) & 255, required & 255 });
    if (explicit) return error.MacOSMinimumTooLow;
    minimum.* = required;
}
