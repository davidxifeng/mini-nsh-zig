//! Measure one TSX module per process. Load sources and the optional library
//! once. Both paths release all per-call memory inside the timed loop.
const std = @import("std");
const mini = @import("mini_nsh");
const now = mini.core.trace.now;
const Lower = *const fn ([*]const u8, usize, *[*]u8, *usize) callconv(.c) bool;
const Release = *const fn ([*]u8, usize) callconv(.c) void;

const Reference = struct {
    lower: Lower,
    release: Release,
};

fn compile(src: []const u8, reference: ?Reference, emit: ?std.Io) !bool {
    if (reference) |lib| {
        var ptr: [*]u8 = undefined;
        var len: usize = undefined;
        const ok = lib.lower(src.ptr, src.len, &ptr, &len);
        defer lib.release(ptr, len);
        if (emit) |io| try std.Io.File.stdout().writeStreamingAll(io, ptr[0..len]);
        return ok;
    }
    var arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    defer arena.deinit();
    var offset: usize = 0;
    var anchors: std.ArrayList(mini.core.diagnostic.Anchor) = .empty;
    const code = mini.tsx.compileLocated(arena.allocator(), src, &offset, &anchors) catch |err| {
        if (err == error.OutOfMemory) return err;
        if (emit) |io| try std.Io.File.stdout().writeStreamingAll(io, @errorName(err));
        return false;
    };
    std.mem.doNotOptimizeAway(code);
    if (emit) |io| try std.Io.File.stdout().writeStreamingAll(io, code);
    return true;
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const src = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], a, .limited(4 * 1024 * 1024));
    const count = try std.fmt.parseInt(usize, args[2], 10);
    var lib: ?std.DynLib = if (args.len == 4) try std.DynLib.open(args[3]) else null;
    defer if (lib) |*d| d.close();
    const reference: ?Reference = if (lib) |*d| .{
        .lower = d.lookup(Lower, "lower") orelse return error.MissingCompiler,
        .release = d.lookup(Release, "release") orelse return error.MissingRelease,
    } else null;
    if (!try compile(src, reference, init.io)) std.process.exit(2);
    if (count == 0) return;
    const samples = try a.alloc(u64, count);
    // A fixed iteration count can leave small modules with less than a
    // millisecond of warmup, especially just after a toolchain build.
    const warmup = now();
    var calls: usize = 0;
    while (calls < 25 or now() - warmup < 50 * std.time.ns_per_ms) : (calls += 1) {
        if (!try compile(src, reference, null)) return error.WarmupFailed;
    }
    for (samples) |*ns| {
        const start = now();
        if (!try compile(src, reference, null)) return error.CompileFailed;
        ns.* = now() - start;
    }
    std.debug.print("samples={s}\n", .{try std.json.Stringify.valueAlloc(a, samples, .{})});
}
