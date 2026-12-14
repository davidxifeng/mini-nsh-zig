//! Resolve a project once at command dispatch. Keep the root even when the
//! entry is nested: themes, permissions, extensions and imports share it.
const std = @import("std");
const Dir = std.Io.Dir;
const path = std.fs.path;
const Str = []const u8;
const Entry = @This();

root: Str,
file: [:0]const u8,
manifest: Manifest,

pub const Manifest = struct {
    name: ?Str = null,
    id: ?Str = null,
    version: ?Str = null,
    build: ?u64 = null,
    schemes: []const Str = &.{},
    fileTypes: std.json.Value = .null,
    locales: ?[]const Str = null,
    capabilities: ?struct { notifications: bool = false } = null,
    entry: ?Str = null,
    zig: ?std.json.Value = null,
    macos: struct {
        infoPlist: struct { LSMinimumSystemVersion: ?Str = null } = .{},
    } = .{},
    root: ?Str = null,
};

pub fn read(a: std.mem.Allocator, io: std.Io, root: Str) !?Manifest {
    const config = try path.join(a, &.{ root, "nsh.json" });
    const bytes = Dir.cwd().readFileAlloc(io, config, a, .limited(1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return try std.json.parseFromSliceLeaky(Manifest, a, @import("mini_nsh").js.project.manifestBytes(bytes), .{ .ignore_unknown_fields = true });
}

pub fn inside(root: Str, file: Str) bool {
    return std.mem.startsWith(u8, file, root) and file.len > root.len and
        (root.len == 1 or file[root.len] == '/');
}

pub fn validateRelative(name: Str) !void {
    if (name.len == 0 or path.isAbsolute(name) or std.mem.indexOfScalar(u8, name, 0) != null) return error.InvalidProjectPath;
    var parts = std.mem.tokenizeScalar(u8, name, '/');
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return error.InvalidProjectPath;
}

pub fn resolve(init: std.process.Init, input: Str, allow_types_only: bool) !Entry {
    const a = init.arena.allocator();
    const io = init.io;
    const cwd = Dir.cwd();
    const target = try cwd.realPathFileAlloc(io, input, a);
    const directory = (try cwd.statFile(io, target, .{})).kind == .directory;
    var root = if (directory) target else path.dirname(target) orelse return error.InvalidProjectPath;
    var config = try read(a, io, root);
    // Only inherit native build instructions from an ancestor which names
    // this exact file. Standalone scripts must not execute unrelated code.
    if (!directory and config == null) {
        var parent = path.dirname(root);
        while (parent) |dir| : (parent = path.dirname(dir)) {
            const m = try read(a, io, dir) orelse continue;
            const entry = m.entry orelse break;
            try validateRelative(entry);
            if (std.mem.eql(u8, try path.resolve(a, &.{ dir, entry }), target)) {
                root = dir;
                config = m;
            }
            break;
        }
    }
    const m = config orelse Manifest{};
    var file = target;
    if (directory) {
        if (m.root != null) return error.UnsupportedRustRoot;
        var name = m.entry orelse "App.tsx";
        try validateRelative(name);
        if (m.entry == null) {
            const dir = try cwd.openDir(io, root, .{ .iterate = true });
            defer dir.close(io);
            dir.access(io, name, .{}) catch |err| {
                if (err != error.FileNotFound) return err;
                var it = dir.iterate();
                while (try it.next(io)) |item| {
                    if (std.ascii.eqlIgnoreCase(item.name, name)) {
                        name = try a.dupe(u8, item.name);
                        break;
                    }
                } else if (allow_types_only) return .{ .root = root, .file = "", .manifest = m } else return error.MissingAppEntry;
            };
        }
        file = try cwd.realPathFileAlloc(io, try path.join(a, &.{ root, name }), a);
    }
    if (!inside(root, file) or (try cwd.statFile(io, file, .{})).kind != .file) return error.InvalidProjectEntry;
    for ([_]Str{ ".tsx", ".ts", ".js" }) |ext| {
        if (std.ascii.endsWithIgnoreCase(file, ext)) return .{ .root = root, .file = file, .manifest = m };
    }
    return error.UnsupportedProjectEntry;
}
