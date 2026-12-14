//! Run from the repository root with
//! mise exec -- zig run -O ReleaseFast -lc --dep reactive -Mroot=scripts/bench_reactive.zig -Mreactive=src/core/reactive.zig
const std = @import("std");
const reactive = @import("reactive");

const State = struct {
    value: reactive.Signal(usize),
    total: usize = 0,

    fn read(ptr: *anyopaque, graph: *reactive.Graph) void {
        const self: *State = @ptrCast(@alignCast(ptr));
        self.total += self.value.get();
        graph.onCleanup(self, cleanup) catch unreachable;
    }

    fn cleanup(_: *anyopaque, _: std.mem.Allocator) void {}
};

pub fn main() !void {
    var graph = try reactive.Graph.init(std.heap.c_allocator);
    defer graph.deinit();
    var state: State = .{ .value = undefined };
    for (1..100001) |i| {
        const owner = try graph.createOwner(null);
        const saved = graph.enterOwner(owner);
        try graph.onCleanup(&state, State.cleanup);
        state.value = try graph.createSignal(usize, i);
        _ = try graph.createEffect(&state, State.read, null);
        graph.leaveOwner(saved);
        graph.disposeOwner(owner);
        if (i == 1000 or i == 10000 or i == 50000 or i == 100000) {
            var usage: std.c.rusage = undefined;
            if (std.c.getrusage(std.c.rusage.SELF, &usage) != 0) return error.GetUsageFailed;
            std.debug.print("cycles={d} owners={d} signals={d} effects={d} peak_bytes={d}\n", .{
                i, graph.owners.items.len, graph.signals.items.len, graph.effects.items.len, usage.maxrss,
            });
        }
    }
    if (state.total != 5000050000) return error.WrongTotal;
}
