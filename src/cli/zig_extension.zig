//! Only project commands build the native code selected by nsh.json.
//! NSHB and low-level loaders never resolve native paths from an archive.
const std = @import("std");
const mini = @import("mini_nsh");
const Entry = @import("entry.zig");
const deployment = @import("deployment.zig");
const types = @import("project_types.zig");
const path = std.fs.path;
const Dir = std.Io.Dir;
const Str = []const u8;
const Z = [:0]const u8;
const eq = std.mem.eql;
const fmt = std.fmt.allocPrint;
const sdk = @embedFile("sdk.zig");

pub const Result = struct {
    libs: std.ArrayList(Str) = .empty,
    bridge: ?Z = null,
};

pub fn prepare(init: std.process.Init, entry: Entry, release: bool, trace: bool) !Result {
    var result = Result{};
    const config = entry.manifest.zig orelse return result;
    if (config == .array) {
        for (config.array.items) |item| try add(init, entry, item, release, trace, &result);
    } else try add(init, entry, config, release, trace, &result);
    return result;
}

const Spec = struct {
    path: Str,
    library: ?Str = null,
    kind: enum { module, bridge } = .module,
};

fn add(init: std.process.Init, entry: Entry, value: std.json.Value, release: bool, trace: bool, result: *Result) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const spec: Spec = switch (value) {
        .string => .{ .path = value.string },
        .object => try std.json.parseFromValueLeaky(Spec, a, value, .{}),
        else => return error.InvalidZigExtension,
    };
    try Entry.validateRelative(spec.path);
    const input = try Dir.cwd().realPathFileAlloc(io, try path.join(a, &.{ entry.root, spec.path }), a);
    if (!eq(u8, input, entry.root) and !Entry.inside(entry.root, input)) return error.OutsideProject;
    const lib = if (std.mem.endsWith(u8, input, ".dylib")) input else try compile(init, entry, input, spec, release, trace);
    if (spec.kind == .bridge) {
        if (result.bridge != null) return error.DuplicateZigBridge;
        result.bridge = lib;
        try @import("bundle.zig").setBridge(lib);
    } else {
        try mini.js.quickjs.registerNative(lib);
        try result.libs.append(a, lib);
    }
}

fn run(init: std.process.Init, cwd: Str, argv: []const Str) !void {
    const p = try std.process.run(init.arena.allocator(), init.io, .{ .argv = argv, .cwd = .{ .path = cwd } });
    if (!p.term.success()) {
        std.debug.print("[zig] {s}\n{s}{s}", .{ cwd, p.stdout, p.stderr });
        return error.ZigExtensionBuildFailed;
    }
}

// Only the SDK, std and builtin can be resolved from the input hash alone.
// Delegate arbitrary imports and build scripts to Zig's own dependency cache.
pub fn singleFile(bytes: Z) bool {
    var lexer = std.zig.Tokenizer.init(bytes);
    while (true) {
        const t = lexer.next();
        if (t.tag == .eof) return true;
        if (t.tag != .builtin) continue;
        const name = bytes[t.loc.start..t.loc.end];
        if (eq(u8, name, "@embedFile") or eq(u8, name, "@cImport")) return false;
        if (!eq(u8, name, "@import")) continue;
        if (lexer.next().tag != .l_paren) return false;
        const module = lexer.next();
        if (module.tag != .string_literal) return false;
        const s = bytes[module.loc.start..module.loc.end];
        if (!eq(u8, s, "\"nsh\"") and !eq(u8, s, "\"std\"") and !eq(u8, s, "\"builtin\"")) return false;
    }
}

fn compile(init: std.process.Init, entry: Entry, input: Z, spec: Spec, release: bool, trace: bool) !Z {
    const a = init.arena.allocator();
    const io = init.io;
    const cwd = Dir.cwd();
    const root = entry.root;
    const minimum = try deployment.requested(entry.manifest.macos.infoPlist.LSMinimumSystemVersion);
    const triple = try fmt(a, "{s}-macos.{s}", .{ @tagName(@import("builtin").cpu.arch), try deployment.string(a, minimum) });
    const zig = init.environ_map.get("NSH_ZIG") orelse "zig";
    const project = try cwd.openDir(io, root, .{});
    defer project.close(io);
    const nsh = try types.subdir(io, project, ".nsh");
    defer nsh.close(io);
    const cache = try types.subdir(io, nsh, "zig");
    defer cache.close(io);
    try types.update(io, cache, "sdk.zig", sdk);
    const dir = try path.join(a, &.{ root, ".nsh/zig" });
    var random: [12]u8 = undefined;
    io.random(&random);
    const tmp = try fmt(a, "{s}/stage-{s}", .{ dir, std.fmt.bytesToHex(random, .lower) });
    const mode: Str = if (release) "ReleaseFast" else "ReleaseSafe";
    if ((try cwd.statFile(io, input, .{})).kind == .directory) {
        // A build.zig project owns its dependency graph and build steps.
        const key = std.hash.Wyhash.hash(std.hash.Wyhash.hash(0, triple), input);
        const prefix = try fmt(a, "{s}/project-{x}-{s}", .{ dir, key, mode });
        try run(init, input, &.{ zig, "build", try fmt(a, "-Dtarget={s}", .{triple}), try fmt(a, "-Doptimize={s}", .{mode}), "--prefix", prefix });
        const lib = try path.join(a, &.{ prefix, "lib" });
        const name = spec.library orelse try onlyLibrary(a, io, lib);
        try Entry.validateRelative(name);
        const result = try cwd.realPathFileAlloc(io, try path.join(a, &.{ lib, name }), a);
        if (!Entry.inside(lib, result) or !std.mem.endsWith(u8, name, ".dylib")) return error.InvalidZigLibrary;
        return result;
    }
    if (spec.library != null or !std.mem.endsWith(u8, input, ".zig")) return error.InvalidZigExtension;
    const source = try cwd.readFileAllocOptions(io, input, a, .limited(8 * 1024 * 1024), .of(u8), 0);
    var hash = std.crypto.hash.Blake3.init(.{});
    inline for (.{ @import("builtin").zig_version_string, triple, mode, zig, sdk, input, source }) |s| {
        hash.update(s);
        hash.update("\x00");
    }
    var digest: [24]u8 = undefined;
    hash.final(&digest);
    const target = try std.fmt.allocPrintSentinel(a, "{s}/{s}.dylib", .{ dir, std.fmt.bytesToHex(digest, .lower) }, 0);
    if (singleFile(source)) {
        if (cwd.statFile(io, target, .{ .follow_symlinks = false })) |stat| {
            if (stat.kind != .file or stat.size == 0) return error.InvalidZigLibrary;
            if (trace) std.debug.print("[zig] hit {s}\n", .{input});
            return target;
        } else |err| if (err != error.FileNotFound) return err;
    }
    try cwd.createDir(io, tmp, .fromMode(0o700));
    defer cwd.deleteTree(io, tmp) catch {};
    const output = try path.join(a, &.{ tmp, "native.dylib" });
    try run(init, root, &.{
        zig,       "build-lib", "-dynamic", "-lc", try fmt(a, "-O{s}", .{mode}),       "--name",                                "native",
        "-target", triple,      "--dep",    "nsh", try fmt(a, "-Mroot={s}", .{input}), try fmt(a, "-Mnsh={s}/sdk.zig", .{dir}), try fmt(a, "-femit-bin={s}", .{output}),
    });
    // Do not publish a concurrent edit under the previous source's key.
    const after = try cwd.readFileAlloc(io, input, a, .limited(8 * 1024 * 1024));
    if (!eq(u8, source, after)) return error.ZigSourceChanged;
    try cwd.rename(output, cwd, target, io);
    if (trace) std.debug.print("[zig] built {s}\n", .{input});
    return target;
}

fn onlyLibrary(a: std.mem.Allocator, io: std.Io, lib: Str) !Str {
    var found: ?Str = null;
    const dir = try Dir.cwd().openDir(io, lib, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |item| {
        if (!std.mem.endsWith(u8, item.name, ".dylib")) continue;
        if (found != null) return error.AmbiguousZigLibrary;
        found = try a.dupe(u8, item.name);
    }
    return found orelse error.MissingZigLibrary;
}
