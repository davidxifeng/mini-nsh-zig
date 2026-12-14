//! Exercise two instances of one archive on independent, nonactivating
//! AppKit surfaces. Virtual time only advances in the selected engine.
const std = @import("std");
const mini = @import("mini_nsh");
const ui = @import("ui_test.zig");
const macos = @import("platform/apple/macos.zig");
const Engine = mini.core.engine.Engine;
const Runtime = mini.js.quickjs.QuickJsRuntime;
const Channel = mini.js.WindowChannel;
const Surface = macos.MacosBackend;

const Options = @import("js_launch.zig").Options;
const bind = @import("js_launch.zig").bind;

const Instance = struct {
    engine: *Engine,
    surface: *Surface,
    runtime: *Runtime,
    params: ?[:0]u8 = null,

    fn start(main: Instance, channel: *Channel, options: Options, archive: *mini.js.project.Archive, arena: std.mem.Allocator) !Instance {
        if (!channel.open) return error.ChildWindowNotOpen;
        const alloc = main.engine.alloc;
        const w: f32 = @floatFromInt(options.width);
        const h: f32 = @floatFromInt(options.height);
        const surface = try Surface.init(alloc, channel.title.?.ptr, w, h, true);
        errdefer surface.deinit();
        const engine = try Engine.init(alloc, .{ .w = w, .h = h }, main.engine.text_engine, surface.sink());
        errdefer engine.deinit();
        errdefer surface.beginShutdown();
        engine.core.fixed_viewport = true;
        engine.core.test_ids = .empty;
        engine.core.tasks.virtual_ns = 0;
        engine.core.test_audio = main.engine.core.test_audio;
        engine.core.test_process = main.engine.core.test_process;
        engine.core.test_http_port = main.engine.core.test_http_port;
        surface.desktop.samples = main.surface.desktop.samples;
        surface.attachEngine(engine);
        const rt = try Runtime.init(alloc, &engine.ui);
        errdefer rt.deinit();
        errdefer surface.desktop.drain();
        if (main.engine.trace != null) rt.traceNative();
        ui.attach(engine, rt);
        rt.dirs = main.runtime.dirs;
        rt.storage = main.runtime.storage;
        rt.sources = main.runtime.sources;
        rt.sink = surface.sink();
        const params = try channel.connect(engine, options.flag);
        errdefer alloc.free(params);
        rt.child_channel = channel;
        rt.channel.params = params;
        try bind(channel, .child, rt, options, arena);
        try rt.evalArchive(archive);
        return .{ .engine = engine, .surface = surface, .runtime = rt, .params = params };
    }

    fn destroy(self: Instance) void {
        self.surface.desktop.drain();
        self.runtime.deinit();
        if (self.params) |params| self.engine.alloc.free(params);
        self.surface.beginShutdown();
        self.engine.deinit();
        self.surface.deinit();
    }
};

pub fn run(plan: ui.Plan, engine: *Engine, surface: *Surface, runtime: *Runtime, channel: *Channel, options: Options, archive: *mini.js.project.Archive, arena: std.mem.Allocator) !void {
    const main = Instance{ .engine = engine, .surface = surface, .runtime = runtime };
    var child: ?Instance = null;
    defer if (child) |c| c.destroy();
    var current = main;
    var start: usize = 0;
    const steps = plan.steps.items;
    while (true) {
        var end = start;
        while (end < steps.len and steps[end] != .switch_engine) end += 1;
        if (start > 0) {
            var turns: usize = 0;
            while (try current.engine.stepReady()) {
                try current.runtime.checkCallbacks();
                turns += 1;
                if (turns >= 10000) return error.WindowEventLoop;
            }
        }
        var segment = plan;
        if (current.engine != main.engine) segment.host = null;
        _ = try segment.execute(current.engine, current.surface, current.runtime, steps[start..end]);
        if (end == steps.len) break;
        const target = steps[end].switch_engine;
        if (std.mem.eql(u8, target, "main")) {
            current = main;
        } else if (std.mem.eql(u8, target, "child")) {
            if (child == null) child = try Instance.start(main, channel, options, archive, arena);
            current = child.?;
        } else return error.InvalidEngineName;
        start = end + 1;
    }
    if (child) |c| {
        try c.surface.finishTest(null);
        c.engine.graph.disposeOwner(0);
        try c.runtime.checkCallbacks();
    }
    try surface.finishTest(plan.screenshot);
    engine.graph.disposeOwner(0);
    try runtime.checkCallbacks();
    const count: usize = if (child == null) 1 else 2;
    if (child) |c| {
        c.destroy();
        child = null;
        if (channel.port != null or channel.pending.count() != 0 or channel.queue.items.len != 0)
            return error.ChildWindowNotDrained;
        if (engine.trace != null) std.debug.print("[trace] child_disposed pending=0 queued=0 open={}\n", .{channel.open});
    }
    std.debug.print("[offscreen] engines={d} steps={d} passed\n", .{ count, steps.len });
}
