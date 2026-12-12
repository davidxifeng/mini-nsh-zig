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

pub const Options = struct {
    module: []const u8,
    name: []const u8,
    channel: []const u8,
    flag: []const u8,
    width: u16 = 820,
    height: u16 = 640,
};

const Instance = struct {
    engine: *Engine,
    surface: *Surface,
    runtime: *Runtime,

    fn start(main: Instance, channel: *Channel, options: Options, archive: []const u8, arena: std.mem.Allocator) !Instance {
        if (!channel.open) return error.ChildWindowNotOpen;
        const alloc = main.engine.alloc;
        const w: f32 = @floatFromInt(options.width);
        const h: f32 = @floatFromInt(options.height);
        const surface = try Surface.init(alloc, channel.title.?.ptr, w, h, true);
        errdefer surface.deinit();
        const engine = try Engine.init(alloc, .{ .w = w, .h = h }, main.engine.text_engine, surface.sink());
        errdefer engine.deinit();
        engine.core.fixed_viewport = true;
        engine.core.test_ids = .empty;
        engine.core.tasks.virtual_ns = 0;
        engine.core.test_audio = main.engine.core.test_audio;
        engine.core.test_http_port = main.engine.core.test_http_port;
        surface.desktop.samples = main.surface.desktop.samples;
        surface.attachEngine(engine);
        const rt = try Runtime.init(alloc, &engine.ui);
        errdefer rt.deinit();
        errdefer surface.desktop.drain();
        ui.attach(engine, rt);
        rt.dirs = main.runtime.dirs;
        rt.storage = main.runtime.storage;
        rt.sources = main.runtime.sources;
        rt.sink = surface.sink();
        const key = try std.json.Stringify.valueAlloc(arena, options.flag, .{});
        rt.channel.params = try std.fmt.allocPrintSentinel(arena, "{{{s}:true,\"state\":{s}}}", .{ key, channel.state.? }, 0);
        try bind(channel, .child, rt, options, arena);
        channel.attach(engine, rt);
        errdefer channel.port = null;
        try rt.evalBytecode(archive);
        return .{ .engine = engine, .surface = surface, .runtime = rt };
    }

    fn destroy(self: Instance, channel: *Channel) void {
        channel.port = null;
        self.surface.desktop.drain();
        self.runtime.deinit();
        self.engine.deinit();
        self.surface.deinit();
    }
};

pub fn bind(channel: *Channel, role: Channel.Role, rt: *Runtime, options: Options, arena: std.mem.Allocator) !void {
    if (!mini.core.host.validName(options.channel) or options.width == 0 or options.height == 0 or
        std.mem.eql(u8, options.flag, "state") or options.flag.len == 0 or
        std.mem.indexOfScalar(u8, options.module, 0) != null or std.mem.indexOfScalar(u8, options.name, 0) != null)
        return error.InvalidWindowOptions;
    try channel.bind(role, rt, try arena.dupeSentinel(u8, options.module, 0), try arena.dupeSentinel(u8, options.name, 0));
}

pub fn run(plan: ui.Plan, engine: *Engine, surface: *Surface, runtime: *Runtime, channel: *Channel, options: Options, archive: []const u8, arena: std.mem.Allocator) !void {
    const main = Instance{ .engine = engine, .surface = surface, .runtime = runtime };
    var child: ?Instance = null;
    defer if (child) |c| c.destroy(channel);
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
    std.debug.print("[offscreen] engines={d} steps={d} passed\n", .{ @as(usize, if (child == null) 1 else 2), steps.len });
}
