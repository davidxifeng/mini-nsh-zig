//! A trusted CLI build may publish companion native code. The archive
//! contains digests only. Neither a source path nor a library is serialized.
//! Only the explicit project runner opts in; --bytecode remains VM-only.
const std = @import("std");
const mini = @import("mini_nsh");
const project = mini.js.project;
const Dir = std.Io.Dir;
const path = std.fs.path;
const Str = []const u8;
const Hash = std.crypto.hash.Blake3;
const Digest = [Hash.digest_length]u8;
const Artifacts = @This();

init: std.process.Init,
parent: Str,
seen: bool = false,

fn digest(io: std.Io, file: Str) !Digest {
    const f = try Dir.cwd().openFile(io, file, .{ .follow_symlinks = false });
    defer f.close(io);
    var hash = Hash.init(.{});
    var buf: [65536]u8 = undefined;
    var pos: u64 = 0;
    while (true) {
        const n = try f.readPositional(io, &.{&buf}, pos);
        if (n == 0) break;
        hash.update(buf[0..n]);
        pos += n;
    }
    var result: Digest = undefined;
    hash.final(&result);
    return result;
}

fn library(self: Artifacts, key: Digest) ![:0]const u8 {
    return std.fmt.allocPrintSentinel(self.init.arena.allocator(), "{s}/.nsh-libs/{s}.dylib", .{
        self.parent, std.fmt.bytesToHex(key, .lower),
    }, 0);
}

pub fn publish(process: std.process.Init, file: Str, modules: []const Str, bridge: ?Str) !?Str {
    if (modules.len == 0 and bridge == null) return null;
    if (modules.len > 255) return error.TooManyModules;
    const a = process.arena.allocator();
    const io = process.io;
    const parent = path.dirname(file) orelse ".";
    const out = try Dir.cwd().createDirPathOpen(io, parent, .{});
    defer out.close(io);
    const dir = try @import("project_types.zig").subdir(io, out, ".nsh-libs");
    defer dir.close(io);
    const artifacts = Artifacts{ .init = process, .parent = parent };
    const count = modules.len + @as(usize, @intFromBool(bridge != null));
    const index = try a.alloc(u8, 1 + count * @sizeOf(Digest));
    index[0] = @intFromBool(bridge != null);
    for (0..count) |i| {
        const source = if (i == modules.len) bridge.? else modules[i];
        const key = try digest(io, source);
        const target = try artifacts.library(key);
        @memcpy(index[1 + i * key.len ..][0..key.len], &key);
        if (digest(io, target)) |existing| {
            if (std.mem.eql(u8, &existing, &key)) continue;
        } else |err| if (err != error.FileNotFound) return err;
        try Dir.cwd().copyFile(source, Dir.cwd(), target, io, .{ .permissions = .fromMode(0o755) });
        if (!std.mem.eql(u8, &try digest(io, target), &key)) return error.NativeLibraryChanged;
    }
    return index;
}

pub fn load(process: std.process.Init, file: Str, archive: Str) !void {
    var artifacts = Artifacts{ .init = process, .parent = path.dirname(file) orelse "." };
    try project.visitResources(archive, &artifacts);
}

pub fn resource(self: *Artifacts, name: Str, bytes: Str) !void {
    if (!std.mem.eql(u8, name, project.native_index)) return;
    const len = @sizeOf(Digest);
    if (self.seen or bytes.len <= 1 or bytes[0] > 1 or (bytes.len - 1) % len != 0) return error.InvalidArchive;
    self.seen = true;
    const count = (bytes.len - 1) / len;
    if (count > 255 + @as(usize, bytes[0])) return error.InvalidArchive;
    const libs = try self.init.arena.allocator().alloc([:0]const u8, count);
    for (libs, 0..) |*lib, i| {
        const key = bytes[1 + i * len ..][0..len].*;
        lib.* = try self.library(key);
        if (!std.mem.eql(u8, &try digest(self.init.io, lib.*), &key)) return error.NativeLibraryChanged;
    }
    if (bytes[0] == 1) try @import("bundle.zig").setBridge(libs[count - 1]);
    for (libs[0 .. count - bytes[0]]) |lib| try mini.js.quickjs.registerNative(lib);
}
