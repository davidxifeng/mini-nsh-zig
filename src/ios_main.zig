//! iOS Simulator UIKit entrypoint for `mini-nsh-zig`.
//!
//! Embeds `examples/Showcase.tsx`, compiles it in pure Zig, and runs QuickJS-NG + Taffy + CoreText
//! on the Engine thread while UIKit renders on the main thread.

const std = @import("std");
const mini_nsh = @import("mini_nsh");
const core = mini_nsh.core;
const ops = core.ops;
const ios = @import("platform/apple/ios.zig");

const showcase_tsx = @embedFile("showcase_tsx");

var g_apple_te = ios.AppleTextEngine{};

fn onIosReady(backend: *ios.IosBackend, width: f32, height: f32) void {
    const alloc = std.heap.c_allocator;
    const js_code = mini_nsh.tsx.compile(alloc, showcase_tsx) catch return;
    const eng = core.engine.Engine.init(
        alloc,
        .{ .w = width, .h = height },
        g_apple_te.engine(),
        backend.sink(),
    ) catch return;
    backend.attachEngine(eng);

    const IosJsCtx = struct {
        alloc: std.mem.Allocator,
        code: []const u8,

        fn onStart(ctx_ptr: *anyopaque, e: *core.engine.Engine) anyerror!?*anyopaque {
            const c: *@This() = @ptrCast(@alignCast(ctx_ptr));
            e.assertEngineThread();
            const qjs = try mini_nsh.js.quickjs.QuickJsRuntime.init(c.alloc, &e.ui);
            errdefer qjs.deinit();
            try qjs.evalModule("Showcase.tsx.js", c.code);
            return qjs;
        }

        fn onPress(sp: *anyopaque, event: ops.Press) void {
            const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.dispatchPress(event);
        }

        fn onInput(sp: *anyopaque, id: ops.NodeId, txt: []const u8) void {
            const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.dispatchInputChange(id, txt);
        }

        fn onScroll(sp: *anyopaque, id: ops.NodeId, oy: f32, vh: f32) void {
            const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.dispatchScroll(id, oy, vh);
        }

        fn onBindListCells(sp: *anyopaque, binds: []const core.list.CellBind) void {
            const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.bindListCells(binds);
        }

        fn onExit(sp: *anyopaque) void {
            const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.deinit();
        }
    };

    const launch_ctx = alloc.create(IosJsCtx) catch return;
    launch_ctx.* = .{ .alloc = alloc, .code = js_code };
    eng.startThreadWithScript(.{
        .init_ctx = launch_ctx,
        .on_thread_start = IosJsCtx.onStart,
        .on_press = IosJsCtx.onPress,
        .on_input = IosJsCtx.onInput,
        .on_scroll = IosJsCtx.onScroll,
        .on_bind_list_cells = IosJsCtx.onBindListCells,
        .on_thread_exit = IosJsCtx.onExit,
    }) catch return;
}

pub fn main() !void {
    try ios.IosBackend.runApp(std.heap.c_allocator, onIosReady);
}
