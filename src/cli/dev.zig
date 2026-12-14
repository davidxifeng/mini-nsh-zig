//! TSX edits reuse the current engine. A new native library needs a new
//! process image: a callback or a TLS destructor may still refer to old code.
const std = @import("std");
const mini = @import("mini_nsh");
const Entry = @import("entry.zig");
const Watch = mini.js.project.Watch;
const Str = []const u8;
const Dev = @This();

files: Watch,
command: []const Str,
out: Str,
failed: bool = false,

pub fn init(process: std.process.Init, app: Entry, input: Str, opts: mini.js.project.Options, adapters: []const Str) !Dev {
    const a = process.arena.allocator();
    const io = process.io;
    var nonce: [10]u8 = undefined;
    io.random(&nonce);
    const out = try std.fmt.allocPrint(a, "{s}/.nsh/dev-{s}.nshbc", .{ app.root, std.fmt.bytesToHex(nonce, .lower) });
    var cmd: std.ArrayList(Str) = .empty;
    try cmd.appendSlice(a, &.{ try std.process.executablePathAlloc(io, a), "build", input, "-o", out });
    if (!opts.development) try cmd.append(a, "--release");
    for (opts.dependency_roots) |dir| try cmd.appendSlice(a, &.{ "--dependency-root", dir });
    for (adapters) |lib| try cmd.appendSlice(a, &.{ "--native", lib });
    var dev = Dev{ .files = .{ .alloc = process.gpa }, .command = cmd.items, .out = out };
    errdefer dev.files.deinit();
    const value = app.manifest.zig.?;
    if (value == .array) {
        for (value.array.items) |item| try dev.record(a, io, app.root, item);
    } else try dev.record(a, io, app.root, value);
    try dev.files.record(io, try std.fs.path.join(a, &.{ app.root, "nsh.json" }));
    return dev;
}

fn record(dev: *Dev, a: std.mem.Allocator, io: std.Io, root: Str, item: std.json.Value) !void {
    // prepare() already validated the configuration and real paths.
    const input = if (item == .string) item.string else item.object.get("path").?.string;
    const file = try std.fs.path.resolve(a, &.{ root, input });
    const cwd = std.Io.Dir.cwd();
    const directory = (try cwd.statFile(io, file, .{})).kind == .directory;
    if (!directory) {
        try dev.files.record(io, file);
        if (!std.mem.endsWith(u8, file, ".zig")) return;
        // The usual single-file extension has no reason to watch the
        // application's entire directory tree.
        const src = try cwd.readFileAllocOptions(io, file, a, .limited(8 * 1024 * 1024), .of(u8), 0);
        if (@import("zig_extension.zig").singleFile(src)) return;
    }
    const base = if (directory) file else std.fs.path.dirname(file).?;
    const dir = try cwd.openDir(io, base, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walkSelectively(a);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind == .directory) {
            if (entry.basename[0] != '.' and !std.mem.eql(u8, entry.basename, "zig-out") and
                !std.mem.eql(u8, entry.basename, "node_modules")) try walker.enter(io, entry);
        } else if (entry.kind == .file) {
            for ([_]Str{ ".zig", ".zon", ".c", ".m", ".h" }) |ext| {
                if (std.mem.endsWith(u8, entry.basename, ext)) {
                    try dev.files.record(io, try std.fs.path.join(a, &.{ base, entry.path }));
                    break;
                }
            }
        }
    }
}

pub fn preflight(dev: *Dev, io: std.Io, source: *Watch) !void {
    // A failed preflight is retried only on an edit, including a TSX fix.
    // Snapshot before compiling so edits made during compilation aren't lost.
    dev.files.refresh(io);
    source.refresh(io);
    dev.failed = true;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    defer std.Io.Dir.cwd().deleteFile(io, dev.out) catch {};
    const result = try std.process.run(arena.allocator(), io, .{ .argv = dev.command });
    if (!result.term.success()) {
        std.debug.print("[dev] {s}{s}", .{ result.stdout, result.stderr });
        return error.NativeBuildFailed;
    }
    if (dev.files.changed(io) or source.changed(io)) return error.SourceChanged;
}
