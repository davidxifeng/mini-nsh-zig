//! Offline compilation. Check the same QuickJS graph that is serialized.
const std = @import("std");
const mini = @import("mini_nsh");
const Entry = @import("entry.zig");
const Dir = std.Io.Dir;
const Str = []const u8;
const eq = std.mem.eql;
const path = std.fs.path;

pub fn run(init: std.process.Init, args: []const [:0]const u8, package: bool) !void {
    const a = init.arena.allocator();
    const io = init.io;
    var input: ?Str = null;
    var out: ?Str = null;
    var release = package;
    var options = @import("package.zig").Options{};
    var libs: std.ArrayList(Str) = .empty;
    var trace = false;
    var preflight = false;
    var roots: std.ArrayList(Str) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (@import("command.zig").help(arg)) {
            if (package) {
                std.debug.print("mini-nsh-zig package [entry|directory] [--target macos] [-o directory|path.app] [--id id] [--name name] [--app-version version] [--build number] [--sign identity] [--native dylib] [--dependency-root dir] [--app-window json] [--microphone text] [--zig-lib dylib]\n", .{});
                return;
            }
            std.debug.print("mini-nsh-zig build [entry|directory] [-o directory|file.nshbc] [--release] [--target macos] [--native dylib] [--dependency-root directory] [--trace]\n", .{});
            return;
        }
        if (eq(u8, arg, "--release")) {
            release = true;
        } else if (package and eq(u8, arg, "--development")) {
            release = false;
        } else if (!package and eq(u8, arg, "--check-imports")) {
            preflight = true;
        } else if (eq(u8, arg, "--trace")) {
            trace = true;
        } else if (!std.mem.startsWith(u8, arg, "-")) {
            if (input != null) return error.MultipleEntries;
            input = arg;
        } else {
            i += 1;
            if (i == args.len) return error.MissingBuildOption;
            const value = args[i];
            if (eq(u8, arg, "--out") or eq(u8, arg, "-o")) {
                if (value.len == 0) return error.InvalidOutput;
                out = value;
            } else if (eq(u8, arg, "--target")) {
                if (!eq(u8, value, "macos")) return error.UnsupportedTarget;
            } else if (eq(u8, arg, "--dependency-root")) {
                try roots.append(a, try Dir.cwd().realPathFileAlloc(io, value, a));
            } else if (eq(u8, arg, "--native")) {
                try mini.js.quickjs.registerNative(value);
                try libs.append(a, value);
            } else if (package) {
                try options.parse(a, arg, value);
            } else return error.InvalidBuildOption;
        }
    }
    const entry = try Entry.resolve(init, input orelse ".", false);
    const native = try @import("zig_extension.zig").prepare(init, entry, release, trace);
    try libs.appendSlice(a, native.libs.items);
    if (native.bridge) |lib| {
        if (options.bridge != null) return error.DuplicateZigBridge;
        options.bridge = lib;
    }
    const info = if (package) try options.metadata(entry.manifest, !release) else null;
    var opts = mini.js.project.Options{ .app_info = info, .root = entry.root, .development = !release, .dependency_roots = roots.items, .validate_imports = true };
    if (preflight) return opts.checkImports(a, io, entry.file);
    const dest = out orelse try path.join(a, &.{ entry.root, ".nsh/out" });
    const file = if (std.mem.endsWith(u8, dest, ".nshbc")) dest else try path.join(a, &.{ dest, "App.nshbc" });
    if (!package) opts.native_modules = try @import("artifacts.zig").publish(init, file, libs.items, options.bridge);
    const start = if (trace) mini.core.trace.now() else 0;
    const bytes = try opts.compile(a, io, entry.file, !std.ascii.endsWithIgnoreCase(entry.file, ".js"), null);
    if (trace) mini.core.trace.build(start, "compile", bytes.len);
    if (package) return @import("package.zig").publish(init, entry, options, info.?, dest, libs.items, bytes);
    if (path.dirname(file)) |parent| try Dir.cwd().createDirPath(io, parent);
    var output = try Dir.cwd().createFileAtomic(io, file, .{ .replace = true });
    defer output.deinit(io);
    try output.file.writeStreamingAll(io, bytes);
    try output.replace(io);
    std.debug.print("[build] {s} -> {s} ({d} bytes)\n", .{ entry.file, file, bytes.len });
}
