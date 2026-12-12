//! Only the check command installs a compiler. The macOS package and SHA-512
//! pins match nsh-cli/check.rs. Publish the verified package in one rename.
const std = @import("std");
const builtin = @import("builtin");
const cwd = std.Io.Dir.cwd;
const fmt = std.fmt.allocPrint;
const version = "7.0.2";
const mac = switch (builtin.cpu.arch) {
    .aarch64 => .{ "darwin-arm64", "gowzar9MwS/aRWp6f3a4KUqzRjAZjOsmGNCM6LcTgXum+dBfgsBVMN+AgvOCCbguXyick6LJhpBszxMebJ8syA==" },
    .x86_64 => .{ "darwin-x64", "SZ9xZInqApNlNGc9s0W1VSsktYSOe9cFqNOIqmN1Gs8SmkjKZYFt017G4VwPxASInODuAdbTW7sXiFUf893RgA==" },
    else => @compileError("unsupported macOS host"),
};
const package = "typescript-" ++ mac[0];
const url = "https://registry.npmjs.org/@typescript/" ++ package ++ "/-/" ++ package ++ "-" ++ version ++ ".tgz";

fn verify(io: std.Io, path: []const u8) !void {
    const file = try cwd().openFile(io, path, .{});
    defer file.close(io);
    var hash = std.crypto.hash.sha2.Sha512.init(.{});
    var buf: [65536]u8 = undefined;
    var pos: u64 = 0;
    while (true) {
        const n = try file.readPositional(io, &.{&buf}, pos);
        if (n == 0) break;
        hash.update(buf[0..n]);
        pos += n;
    }
    var encoded: [88]u8 = undefined;
    const actual = std.base64.standard.Encoder.encode(&encoded, &hash.finalResult());
    if (!std.mem.eql(u8, actual, mac[1])) return error.TypeScriptIntegrityMismatch;
}

fn tool(init: std.process.Init, argv: []const []const u8) !void {
    const result = try std.process.run(init.arena.allocator(), init.io, .{ .argv = argv });
    if (!result.term.success()) {
        std.debug.print("{s} failed ({f}) {s}\n", .{ argv[0], result.term, result.stderr });
        return error.TypeScriptInstallFailed;
    }
}

pub fn resolve(init: std.process.Init, override: ?[]const u8) ![]const u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const env = init.environ_map;
    if (override orelse env.get("NSH_TSC")) |path| {
        if (std.mem.indexOfScalar(u8, path, '/') == null) return path;
        // The compiler runs from the app directory. Preserve wrapper symlinks.
        return std.fs.path.resolve(a, &.{ try std.process.currentPathAlloc(io, a), path });
    }
    // An override may be inside an app. Keep lib.*.d.ts out of TS source globs.
    const cache = if (env.get("MINI_NSH_CACHE")) |root|
        try std.fs.path.join(a, &.{ root, ".mini-nsh-zig" })
    else
        try fmt(a, "{s}/Library/Caches/mini-nsh-zig", .{env.get("HOME") orelse return error.MissingHome});
    const parent = try cwd().createDirPathOpen(io, cache, .{});
    defer parent.close(io);
    const dir = "typescript-" ++ version ++ "-" ++ mac[0];
    const exe = dir ++ "/lib/tsc";
    if (parent.realPathFileAlloc(io, exe, a)) |path| return path else |err| if (err != error.FileNotFound) return err;

    var nonce: [12]u8 = undefined;
    io.random(&nonce);
    const staging = try fmt(a, "{s}/.install-{x}", .{ cache, nonce });
    try cwd().createDir(io, staging, .default_dir);
    defer cwd().deleteTree(io, staging) catch {};
    const archive = try fmt(a, "{s}/tsc.tgz", .{staging});
    std.debug.print("Installing TypeScript " ++ version ++ " (" ++ mac[0] ++ ")\n", .{});
    try tool(init, &.{ "/usr/bin/curl", "-q", "-fsS", "--max-time", "120", "--max-filesize", "67108864", "-o", archive, url });
    try verify(io, archive);
    try tool(init, &.{ "/usr/bin/tar", "-xzf", archive, "-C", staging, "package/lib" });
    const unpacked = try fmt(a, "{s}/package", .{staging});
    cwd().rename(unpacked, parent, dir, io) catch |err| {
        // Another first run may have completed the same install.
        parent.access(io, exe, .{}) catch return err;
    };
    return parent.realPathFileAlloc(io, exe, a);
}
