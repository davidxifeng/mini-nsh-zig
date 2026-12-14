// A packaged runtime has fixed resource and library names. Resolve them
// from the actual executable, never from argv[0] or the working directory.
const std = @import("std");
const mini = @import("mini_nsh");
const Options = @import("../js_launch.zig").Options;
const Z = [:0]const u8;

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;

pub fn setBridge(bridge: Z) !void {
    if (setenv("NSH_ZIG_LIB", bridge.ptr, 1) != 0) return error.BridgeEnvironment;
}

pub const Bundle = struct {
    name: Z,
    identifier: []const u8,
    archive: Z,
    window: ?Options,
};

pub const Config = struct {
    name: []const u8,
    identifier: []const u8,
    adapters: u8,
    bridge: bool,
    window: ?Options,
};

pub fn load(init: std.process.Init) !?Bundle {
    const arena = init.arena.allocator();
    const exe = try std.process.executablePathAlloc(init.io, arena);
    if (!std.mem.eql(u8, std.fs.path.basename(exe), "mini-nsh-app")) return null;
    const suffix = "/Contents/MacOS/mini-nsh-app";
    if (!std.mem.endsWith(u8, exe, suffix)) return error.InvalidBundle;
    const root = exe[0 .. exe.len - suffix.len];
    const path = try std.fs.path.join(arena, &.{ root, "Contents/Resources/Runtime.json" });
    const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, path, arena, .limited(64 * 1024));
    const config = try std.json.parseFromSliceLeaky(Config, arena, raw, .{});
    if (config.identifier.len == 0 or config.name.len == 0 or std.mem.indexOfScalar(u8, config.name, 0) != null) return error.InvalidBundle;
    if (config.bridge) {
        const bridge = try std.fmt.allocPrintSentinel(arena, "{s}/Contents/Frameworks/bridge.dylib", .{root}, 0);
        try std.Io.Dir.cwd().access(init.io, bridge, .{});
        try setBridge(bridge);
    }
    for (0..config.adapters) |i| {
        const lib = try std.fmt.allocPrintSentinel(arena, "{s}/Contents/Frameworks/adapter-{d}.dylib", .{ root, i }, 0);
        try mini.js.quickjs.registerNative(lib);
    }
    return .{
        .name = try arena.dupeSentinel(u8, config.name, 0),
        .identifier = config.identifier,
        .archive = try std.fmt.allocPrintSentinel(arena, "{s}/Contents/Resources/App.nshbc", .{root}, 0),
        .window = config.window,
    };
}
