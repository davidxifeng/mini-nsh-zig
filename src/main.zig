//! Interactive macOS Demo for `mini-nsh-zig`.
//!
//! Demonstrates:
//! - Dedicated Engine thread (Reactive Graph + Core Shadow Tree + Taffy 0.16.1 + CoreText layout)
//! - Single-hop `MountBatch` delivery to AppKit main queue
//! - Headless `Button` and controlled `Switch` components styled by the app
//! - Fine-grained reactive theme switching (Light / Dark) without tree diffing
//! - `when()` conditional mount & owner disposal (`count >= 3`)
//! - Native `Input` (`NSTextField`) driving a reactive greeting

const std = @import("std");
const mini_nsh = @import("mini_nsh");
const core = mini_nsh.core;
const ops = core.ops;
const reactive = core.reactive;
const base = mini_nsh.base;
const macos = @import("platform/apple/macos.zig");

const Theme = struct {
    bg: ops.Color,
    card_bg: ops.Color,
    card_border: ops.Color,
    text: ops.Color,
    muted: ops.Color,
    accent: ops.Color,
    accent_hover: ops.Color,
    accent_active: ops.Color,
    btn_secondary: ops.Color,
    btn_secondary_hover: ops.Color,
    btn_secondary_active: ops.Color,
    input_bg: ops.Color,
    banner_bg: ops.Color,
    banner_border: ops.Color,
    banner_text: ops.Color,

    fn light() Theme {
        return .{
            .bg = ops.Color.fromHex(0xF8FAFC, 1.0),
            .card_bg = ops.Color.fromHex(0xFFFFFF, 1.0),
            .card_border = ops.Color.fromHex(0xE2E8F0, 1.0),
            .text = ops.Color.fromHex(0x0F172A, 1.0),
            .muted = ops.Color.fromHex(0x64748B, 1.0),
            .accent = ops.Color.fromHex(0x2563EB, 1.0),
            .accent_hover = ops.Color.fromHex(0x1D4ED8, 1.0),
            .accent_active = ops.Color.fromHex(0x1E40AF, 1.0),
            .btn_secondary = ops.Color.fromHex(0xF1F5F9, 1.0),
            .btn_secondary_hover = ops.Color.fromHex(0xE2E8F0, 1.0),
            .btn_secondary_active = ops.Color.fromHex(0xCBD5E1, 1.0),
            .input_bg = ops.Color.fromHex(0xF8FAFC, 1.0),
            .banner_bg = ops.Color.fromHex(0xECFDF5, 1.0),
            .banner_border = ops.Color.fromHex(0x6EE7B7, 1.0),
            .banner_text = ops.Color.fromHex(0x065F46, 1.0),
        };
    }

    fn dark_theme() Theme {
        return .{
            .bg = ops.Color.fromHex(0x0B1120, 1.0),
            .card_bg = ops.Color.fromHex(0x111827, 1.0),
            .card_border = ops.Color.fromHex(0x1F2937, 1.0),
            .text = ops.Color.fromHex(0xF8FAFC, 1.0),
            .muted = ops.Color.fromHex(0x94A3B8, 1.0),
            .accent = ops.Color.fromHex(0x3B82F6, 1.0),
            .accent_hover = ops.Color.fromHex(0x2563EB, 1.0),
            .accent_active = ops.Color.fromHex(0x1D4ED8, 1.0),
            .btn_secondary = ops.Color.fromHex(0x1F2937, 1.0),
            .btn_secondary_hover = ops.Color.fromHex(0x374151, 1.0),
            .btn_secondary_active = ops.Color.fromHex(0x4B5563, 1.0),
            .input_bg = ops.Color.fromHex(0x0F172A, 1.0),
            .banner_bg = ops.Color.fromHex(0x064E3B, 1.0),
            .banner_border = ops.Color.fromHex(0x10B981, 1.0),
            .banner_text = ops.Color.fromHex(0xD1FAE5, 1.0),
        };
    }

    fn get(is_dark: bool) Theme {
        return if (is_dark) dark_theme() else light();
    }
};

const AppState = struct {
    alloc: std.mem.Allocator,
    count: reactive.Signal(i32),
    dark: reactive.Signal(bool),
    name_buf: [128]u8 = undefined,
    name_len: usize = 0,
    name_rev: reactive.Signal(u32),

    fn setName(self: *AppState, s: []const u8) void {
        const n = @min(s.len, self.name_buf.len);
        @memcpy(self.name_buf[0..n], s[0..n]);
        self.name_len = n;
        self.name_rev.set(self.name_rev.getUntracked() + 1);
    }

    fn nameSlice(self: *const AppState) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    fn onInc(ptr: *anyopaque, _: *core.ui.UiContext) void {
        const self: *AppState = @ptrCast(@alignCast(ptr));
        self.count.set(self.count.getUntracked() + 1);
    }

    fn onDec(ptr: *anyopaque, _: *core.ui.UiContext) void {
        const self: *AppState = @ptrCast(@alignCast(ptr));
        self.count.set(self.count.getUntracked() - 1);
    }

    fn onThemeSwitch(ptr: *anyopaque, next: bool) void {
        const self: *AppState = @ptrCast(@alignCast(ptr));
        self.dark.set(next);
    }

    fn onNameInput(ptr: *anyopaque, _: *core.ui.UiContext, text: []const u8) void {
        const self: *AppState = @ptrCast(@alignCast(ptr));
        self.setName(text);
    }
};

pub fn main(init: std.process.Init) !void {
    const alloc = init.gpa;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var smoke_test = false;
    var dump_js = false;
    var watch_mode = false;
    var screenshot_path: ?[:0]const u8 = null;
    var js_path: ?[:0]const u8 = null;
    var bench_path: ?[:0]const u8 = null;
    var compile_in: ?[:0]const u8 = null;
    var compile_out: ?[:0]const u8 = null;
    var bytecode_path: ?[:0]const u8 = null;
    var is_tsx = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--smoke-test")) {
            smoke_test = true;
        } else if (std.mem.eql(u8, args[i], "--dump-js")) {
            dump_js = true;
        } else if (std.mem.eql(u8, args[i], "--watch")) {
            watch_mode = true;
        } else if (std.mem.eql(u8, args[i], "--screenshot") and i + 1 < args.len) {
            i += 1;
            screenshot_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--compile") and i + 1 < args.len) {
            i += 1;
            compile_in = args[i];
        } else if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
            i += 1;
            compile_out = args[i];
        } else if (std.mem.eql(u8, args[i], "--bytecode") and i + 1 < args.len) {
            i += 1;
            bytecode_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--js") and i + 1 < args.len) {
            i += 1;
            js_path = args[i];
            is_tsx = false;
        } else if (std.mem.eql(u8, args[i], "--tsx") and i + 1 < args.len) {
            i += 1;
            js_path = args[i];
            is_tsx = true;
        } else if (std.mem.eql(u8, args[i], "--bench") and i + 1 < args.len) {
            i += 1;
            bench_path = args[i];
        }
    }

    if (bench_path) |bp| {
        const raw_code = try std.Io.Dir.cwd().readFileAlloc(init.io, bp, alloc, .limited(4 * 1024 * 1024));
        defer alloc.free(raw_code);

        const nowNs = struct {
            fn get() u64 {
                var ts: std.c.timespec = undefined;
                _ = std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts);
                return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
            }
        }.get;

        const t_compile_0 = nowNs();
        const compiled = if (std.mem.endsWith(u8, bp, ".tsx")) try mini_nsh.tsx.compile(alloc, raw_code) else null;
        const t_compile_1 = nowNs();
        defer if (compiled) |c| alloc.free(c);
        const exec_code = compiled orelse raw_code;

        var apple_te = macos.AppleTextEngine{};
        const noop_sink = struct {
            fn submit(_: *anyopaque, b: core.mount.MountBatch) void {
                var mb = b;
                var ate = macos.AppleTextEngine{};
                mb.deinit(ate.engine());
            }
        };
        var dummy: u8 = 0;
        const sink = core.mount.MountSink{ .ptr = &dummy, .vtable = &.{ .submit = noop_sink.submit } };
        const eng = try core.engine.Engine.init(alloc, .{ .w = 560, .h = 520 }, apple_te.engine(), sink);
        defer eng.deinit();

        const qjs = try mini_nsh.js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
        defer qjs.deinit();
        eng.attachScript(qjs, struct {
            fn onPress(ptr: ?*anyopaque, id: ops.NodeId) void {
                const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchPress(id);
            }
            fn onInput(ptr: ?*anyopaque, id: ops.NodeId, txt: []const u8) void {
                const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchInputChange(id, txt);
            }
        }.onPress, struct {
            fn onInput(ptr: ?*anyopaque, id: ops.NodeId, txt: []const u8) void {
                const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchInputChange(id, txt);
            }
        }.onInput);
        eng.script_scroll_fn = struct {
            fn onScroll(ptr: ?*anyopaque, id: ops.NodeId, oy: f32, vh: f32) void {
                const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchScroll(id, oy, vh);
            }
        }.onScroll;
        eng.script_bind_list_fn = struct {
            fn onBind(ptr: ?*anyopaque, binds: []const core.list.CellBind) void {
                const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.bindListCells(binds);
            }
        }.onBind;

        const t_mount_0 = nowNs();
        try qjs.evalModule(bp.ptr, exec_code);
        const init_stats = try eng.commitAndSubmit();
        const t_mount_1 = nowNs();

        const nodes_after_mount = eng.ui.next_id;
        std.debug.print(
            "[bench] {s}\n  tsx_compile_us={d}\n  initial_mount_us={d} ops={d} items={d} outer_layout={} cell_layouts={d} text_measures={d} cache_hits={d} nodes={d}\n",
            .{
                bp,
                (t_compile_1 - t_compile_0) / 1000,
                (t_mount_1 - t_mount_0) / 1000,
                init_stats.ops_applied,
                init_stats.items_emitted,
                init_stats.layout_ran,
                init_stats.list_cell_layouts,
                init_stats.text_measures,
                init_stats.text_measure_cache_hits,
                nodes_after_mount,
            },
        );

        var list_id: ?ops.NodeId = null;
        var list_vh: f32 = 400.0;
        for (eng.core.slots.items) |slot| {
            if (slot) |n| {
                if (n.tag == .list) {
                    list_id = n.id;
                    if (n.last_frame) |lf| list_vh = lf.h;
                    break;
                }
            }
        }

        if (list_id) |lid| {
            const frames: usize = 100;
            var frame_us: [frames]u64 = undefined;
            var total_outer_layout: usize = 0;
            var total_cell_layouts: usize = 0;
            var total_measures: usize = 0;
            var total_hits: usize = 0;
            var total_items: usize = 0;

            var f_idx: usize = 0;
            while (f_idx < frames) : (f_idx += 1) {
                const offset_y: f32 = @floatFromInt((f_idx + 1) * 50);
                const tf0 = nowNs();
                const st = try eng.stepEvent(.{ .scroll = .{ .id = lid, .offset_y = offset_y, .viewport_h = list_vh } });
                const tf1 = nowNs();
                frame_us[f_idx] = (tf1 - tf0) / 1000;
                if (st.layout_ran) total_outer_layout += 1;
                total_cell_layouts += st.list_cell_layouts;
                total_measures += st.text_measures;
                total_hits += st.text_measure_cache_hits;
                total_items += st.items_emitted;
            }
            std.mem.sort(u64, &frame_us, {}, std.sort.asc(u64));
            const nodes_after_scroll = eng.ui.next_id;
            std.debug.print(
                "  scroll_100_frames: min={d}us median={d}us p95={d}us max={d}us | outer_layouts={d} cell_layouts={d} text_measures={d} cache_hits={d} items={d} new_nodes={d}\n",
                .{
                    frame_us[0],
                    frame_us[frames / 2],
                    frame_us[(frames * 95) / 100],
                    frame_us[frames - 1],
                    total_outer_layout,
                    total_cell_layouts,
                    total_measures,
                    total_hits,
                    total_items,
                    nodes_after_scroll - nodes_after_mount,
                },
            );
        }
        return;
    }

    if (compile_in) |cin| {
        const out_p = compile_out orelse return error.MissingOutputPath;
        const raw_code = try std.Io.Dir.cwd().readFileAlloc(init.io, cin, alloc, .limited(4 * 1024 * 1024));
        defer alloc.free(raw_code);
        const is_tsx_file = std.mem.endsWith(u8, cin, ".tsx");
        const compiled = if (is_tsx_file) try mini_nsh.tsx.compile(alloc, raw_code) else null;
        defer if (compiled) |c| alloc.free(c);
        const js_src = compiled orelse raw_code;

        var mock_te = core.mount.MockTextEngine{};
        const noop_sink = struct {
            fn submit(_: *anyopaque, b: core.mount.MountBatch) void {
                var mb = b;
                var mte = core.mount.MockTextEngine{};
                mb.deinit(mte.engine());
            }
        };
        var dummy: u8 = 0;
        const sink = core.mount.MountSink{ .ptr = &dummy, .vtable = &.{ .submit = noop_sink.submit } };
        const eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), sink);
        defer eng.deinit();
        var qjs = try mini_nsh.js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
        defer qjs.deinit();

        const bc = try qjs.compileModuleBytecode(cin.ptr, js_src);
        defer alloc.free(bc);
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = out_p, .data = bc });
        std.debug.print("[compile] {s} -> {s} ({d} bytes)\n", .{ cin, out_p, bc.len });
        return;
    }

    if (bytecode_path) |bcp| {
        const bc_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, bcp, alloc, .limited(16 * 1024 * 1024));
        defer alloc.free(bc_bytes);

        const width: f32 = 560;
        const height: f32 = 520;
        var apple_te = macos.AppleTextEngine{};
        const backend = try macos.MacosBackend.init(alloc, "Mini NSH (Bytecode + QuickJS-NG)", width, height, true);
        defer backend.deinit();
        const eng = try core.engine.Engine.init(alloc, .{ .w = width, .h = height }, apple_te.engine(), backend.sink());
        defer eng.deinit();
        backend.attachEngine(eng);

        const BcCtx = struct {
            alloc: std.mem.Allocator,
            bytes: []const u8,
            fn onStart(ctx_ptr: *anyopaque, e: *core.engine.Engine) anyerror!?*anyopaque {
                const c: *@This() = @ptrCast(@alignCast(ctx_ptr));
                e.assertEngineThread();
                const qjs = try mini_nsh.js.quickjs.QuickJsRuntime.init(c.alloc, &e.ui);
                errdefer qjs.deinit();
                try qjs.evalBytecode(c.bytes);
                return qjs;
            }
            fn onPress(sp: *anyopaque, id: ops.NodeId) void {
                const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
                r.dispatchPress(id);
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
        var bc_ctx = BcCtx{ .alloc = alloc, .bytes = bc_bytes };
        try eng.startThreadWithScript(.{
            .init_ctx = &bc_ctx,
            .on_thread_start = BcCtx.onStart,
            .on_press = BcCtx.onPress,
            .on_input = BcCtx.onInput,
            .on_scroll = BcCtx.onScroll,
            .on_bind_list_cells = BcCtx.onBindListCells,
            .on_thread_exit = BcCtx.onExit,
        });
        if (screenshot_path) |sp| {
            backend.scheduleScreenshotAndQuit(sp.ptr, 450);
        } else if (smoke_test) {
            macos.MacosBackend.scheduleQuitAfterMs(450);
        }
        backend.runLoop();
        return;
    }

    if (js_path) |jsp| {
        const raw_code = try std.Io.Dir.cwd().readFileAlloc(init.io, jsp, alloc, .limited(4 * 1024 * 1024));
        defer alloc.free(raw_code);

        const compiled_code = if (is_tsx) try mini_nsh.tsx.compile(alloc, raw_code) else null;
        defer if (compiled_code) |cc| alloc.free(cc);
        const exec_code = compiled_code orelse raw_code;

        if (dump_js) {
            std.debug.print("{s}\n", .{exec_code});
            return;
        }

        const width: f32 = 560;
        const height: f32 = 520;

        var apple_te = macos.AppleTextEngine{};
        const backend = try macos.MacosBackend.init(
            alloc,
            if (is_tsx) "Mini NSH (TSX + QuickJS-NG + Zig)" else "Mini NSH (QuickJS-NG + Zig)",
            width,
            height,
            true,
        );
        defer backend.deinit();

        const eng = try core.engine.Engine.init(alloc, .{ .w = width, .h = height }, apple_te.engine(), backend.sink());
        defer eng.deinit();
        backend.attachEngine(eng);

        const JsLaunchCtx = struct {
            alloc: std.mem.Allocator,
            filename: [:0]const u8,
            code: []const u8,

            fn onStart(ctx_ptr: *anyopaque, e: *core.engine.Engine) anyerror!?*anyopaque {
                const c: *@This() = @ptrCast(@alignCast(ctx_ptr));
                e.assertEngineThread();
                const qjs = try mini_nsh.js.quickjs.QuickJsRuntime.init(c.alloc, &e.ui);
                errdefer qjs.deinit();
                try qjs.evalModule(c.filename.ptr, c.code);
                return qjs;
            }

            fn onReload(ctx_ptr: *anyopaque, e: *core.engine.Engine, new_code: []const u8) anyerror!?*anyopaque {
                const c: *@This() = @ptrCast(@alignCast(ctx_ptr));
                e.assertEngineThread();
                const qjs = try mini_nsh.js.quickjs.QuickJsRuntime.init(c.alloc, &e.ui);
                errdefer qjs.deinit();
                try qjs.evalModule(c.filename.ptr, new_code);
                return qjs;
            }

            fn onPress(sp: *anyopaque, id: ops.NodeId) void {
                const r: *mini_nsh.js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
                r.dispatchPress(id);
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

        var launch_ctx = JsLaunchCtx{
            .alloc = alloc,
            .filename = jsp,
            .code = exec_code,
        };
        try eng.startThreadWithScript(.{
            .init_ctx = &launch_ctx,
            .on_thread_start = JsLaunchCtx.onStart,
            .on_press = JsLaunchCtx.onPress,
            .on_input = JsLaunchCtx.onInput,
            .on_scroll = JsLaunchCtx.onScroll,
            .on_bind_list_cells = JsLaunchCtx.onBindListCells,
            .on_thread_exit = JsLaunchCtx.onExit,
            .on_reload = JsLaunchCtx.onReload,
        });

        var watch_stop = std.atomic.Value(bool).init(false);
        var watch_thread: ?std.Thread = null;
        if (watch_mode) {
            const WatchCtx = struct {
                alloc: std.mem.Allocator,
                io: std.Io,
                path: [:0]const u8,
                is_tsx: bool,
                eng: *core.engine.Engine,
                stop: *std.atomic.Value(bool),

                fn run(w: *@This()) void {
                    var last_mtime: i96 = 0;
                    if (std.Io.Dir.cwd().statFile(w.io, w.path, .{})) |st| {
                        last_mtime = st.mtime.nanoseconds;
                    } else |_| {}

                    while (!w.stop.load(.acquire)) {
                        var ts = std.c.timespec{ .sec = 0, .nsec = 250 * 1000 * 1000 };
                        _ = std.c.nanosleep(&ts, null);
                        if (w.stop.load(.acquire)) break;

                        const st = std.Io.Dir.cwd().statFile(w.io, w.path, .{}) catch continue;
                        if (st.mtime.nanoseconds != last_mtime) {
                            last_mtime = st.mtime.nanoseconds;
                            const raw = std.Io.Dir.cwd().readFileAlloc(w.io, w.path, w.alloc, .limited(4 * 1024 * 1024)) catch continue;
                            defer w.alloc.free(raw);
                            const compiled = if (w.is_tsx)
                                mini_nsh.tsx.compile(w.alloc, raw) catch |err| {
                                    std.debug.print("[watch] TSX compile error: {}\n", .{err});
                                    continue;
                                }
                            else
                                null;
                            defer if (compiled) |c| w.alloc.free(c);
                            const next_code = compiled orelse raw;
                            std.debug.print("[watch] Reloading {s}...\n", .{w.path});
                            w.eng.postReloadScriptCopy(next_code);
                        }
                    }
                }
            };
            const wctx = try alloc.create(WatchCtx);
            wctx.* = .{
                .alloc = alloc,
                .io = init.io,
                .path = jsp,
                .is_tsx = is_tsx,
                .eng = eng,
                .stop = &watch_stop,
            };
            watch_thread = try std.Thread.spawn(.{}, struct {
                fn entry(w: *WatchCtx) void {
                    defer w.alloc.destroy(w);
                    WatchCtx.run(w);
                }
            }.entry, .{wctx});
        }
        defer {
            watch_stop.store(true, .release);
            if (watch_thread) |wt| wt.join();
        }
        if (screenshot_path) |sp| {
            backend.scheduleScreenshotAndQuit(sp.ptr, 450);
        } else if (smoke_test) {
            macos.MacosBackend.scheduleQuitAfterMs(450);
        }
        backend.runLoop();
        return;
    }

    const width: f32 = 560;
    const height: f32 = 500;

    var apple_te = macos.AppleTextEngine{};
    const backend = try macos.MacosBackend.init(
        alloc,
        "Mini NSH (Zig + Taffy + CoreText)",
        width,
        height,
        true,
    );
    defer backend.deinit();

    const eng = try core.engine.Engine.init(alloc, .{ .w = width, .h = height }, apple_te.engine(), backend.sink());
    defer eng.deinit();
    backend.attachEngine(eng);

    const count_sig = try eng.graph.createSignal(i32, 0);
    const dark_sig = try eng.graph.createSignal(bool, false);
    const name_rev_sig = try eng.graph.createSignal(u32, 0);

    const app = try eng.ui.allocState(AppState, .{
        .alloc = alloc,
        .count = count_sig,
        .dark = dark_sig,
        .name_rev = name_rev_sig,
    });
    app.setName("NSH");

    // Root container padding & reactive background.
    const root_bind = struct {
        ui: *core.ui.UiContext,
        dark: reactive.Signal(bool),
        fn run(s: *@This(), _: *reactive.Graph) void {
            const t = Theme.get(s.dark.get());
            s.ui.setStyle(ops.ROOT_ID, .{
                .width = .{ .px = s.ui.core.viewport.w },
                .height = .{ .px = s.ui.core.viewport.h },
                .flex_direction = .column,
                .padding = ops.Edges.all(24),
                .gap_h = 16,
                .bg = t.bg,
            }) catch {};
        }
    };
    _ = try eng.ui.effect(root_bind, .{ .ui = &eng.ui, .dark = dark_sig }, root_bind.run);

    // 1. Header row (Title + Dark Mode Switch).
    const header = try eng.ui.view(ops.ROOT_ID, .{
        .flex_direction = .row,
        .justify_content = .space_between,
        .align_items = .center,
    });
    const title_col = try eng.ui.view(header, .{
        .flex_direction = .column,
        .gap_h = 4,
    });
    const title_id = try eng.ui.text(title_col, "Mini NSH (Zig 0.17 + Taffy)", .{
        .font_size = 20,
        .font_bold = true,
    });
    const subtitle_id = try eng.ui.text(title_col, "Fine-grained Signals • AppKit + CoreText • No VDOM", .{
        .font_size = 12,
    });
    const HeaderBind = struct {
        ui: *core.ui.UiContext,
        dark: reactive.Signal(bool),
        title_id: ops.NodeId,
        sub_id: ops.NodeId,
        fn run(s: *@This(), _: *reactive.Graph) void {
            const t = Theme.get(s.dark.get());
            s.ui.setStyle(s.title_id, .{ .font_size = 20, .font_bold = true, .text_color = t.text }) catch {};
            s.ui.setStyle(s.sub_id, .{ .font_size = 12, .text_color = t.muted }) catch {};
        }
    };
    _ = try eng.ui.effect(HeaderBind, .{ .ui = &eng.ui, .dark = dark_sig, .title_id = title_id, .sub_id = subtitle_id }, HeaderBind.run);

    const switch_row = try eng.ui.view(header, .{
        .flex_direction = .row,
        .align_items = .center,
        .gap_w = 8,
    });
    const theme_lbl = try eng.ui.text(switch_row, "Dark", .{ .font_size = 13 });
    const ThemeLblBind = struct {
        ui: *core.ui.UiContext,
        dark: reactive.Signal(bool),
        lbl: ops.NodeId,
        fn run(s: *@This(), _: *reactive.Graph) void {
            const t = Theme.get(s.dark.get());
            s.ui.setStyle(s.lbl, .{ .font_size = 13, .text_color = t.muted }) catch {};
        }
    };
    _ = try eng.ui.effect(ThemeLblBind, .{ .ui = &eng.ui, .dark = dark_sig, .lbl = theme_lbl }, ThemeLblBind.run);

    _ = try base.Switch.mount(&eng.ui, switch_row, .{
        .checked = dark_sig,
        .track_style = struct {
            fn f(on: bool) ops.Style {
                return .{
                    .width = .{ .px = 46 },
                    .height = .{ .px = 26 },
                    .corner_radius = 13,
                    .bg = if (on) ops.Color.fromHex(0x3B82F6, 1.0) else ops.Color.fromHex(0xCBD5E1, 1.0),
                    .hover_bg = if (on) ops.Color.fromHex(0x2563EB, 1.0) else ops.Color.fromHex(0x94A3B8, 1.0),
                };
            }
        }.f,
        .thumb_style = struct {
            fn f(on: bool) ops.Style {
                return .{
                    .width = .{ .px = 20 },
                    .height = .{ .px = 20 },
                    .corner_radius = 10,
                    .margin = .{ .left = if (on) 23 else 3, .top = 3 },
                    .bg = ops.Color.white,
                };
            }
        }.f,
        .on_change_ptr = app,
        .on_change_fn = AppState.onThemeSwitch,
    });

    // 2. Counter Card.
    const card = try eng.ui.view(ops.ROOT_ID, .{});
    const CardBind = struct {
        ui: *core.ui.UiContext,
        dark: reactive.Signal(bool),
        card: ops.NodeId,
        fn run(s: *@This(), _: *reactive.Graph) void {
            const t = Theme.get(s.dark.get());
            s.ui.setStyle(s.card, .{
                .flex_direction = .column,
                .padding = ops.Edges.all(18),
                .gap_h = 12,
                .corner_radius = 12,
                .border_width = 1,
                .border_color = t.card_border,
                .bg = t.card_bg,
            }) catch {};
        }
    };
    _ = try eng.ui.effect(CardBind, .{ .ui = &eng.ui, .dark = dark_sig, .card = card }, CardBind.run);

    const counter_text_id = try eng.ui.text(card, "Count: 0", .{ .font_size = 18, .font_bold = true });
    const CounterBind = struct {
        ui: *core.ui.UiContext,
        count: reactive.Signal(i32),
        dark: reactive.Signal(bool),
        tid: ops.NodeId,
        fn run(s: *@This(), _: *reactive.Graph) void {
            const c = s.count.get();
            const t = Theme.get(s.dark.get());
            var buf: [64]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "Count: {d}", .{c}) catch "Count";
            s.ui.setText(s.tid, msg) catch {};
            s.ui.setStyle(s.tid, .{ .font_size = 18, .font_bold = true, .text_color = t.text }) catch {};
        }
    };
    _ = try eng.ui.effect(CounterBind, .{ .ui = &eng.ui, .count = count_sig, .dark = dark_sig, .tid = counter_text_id }, CounterBind.run);

    const btn_row = try eng.ui.view(card, .{
        .flex_direction = .row,
        .gap_w = 10,
    });
    _ = try base.Button.mount(&eng.ui, btn_row, .{
        .label = "Decrement (-1)",
        .container_style = struct {
            fn f(_: bool) ops.Style {
                const t = Theme.light();
                return .{
                    .padding = ops.Edges.xy(14, 9),
                    .corner_radius = 8,
                    .bg = t.btn_secondary,
                    .hover_bg = t.btn_secondary_hover,
                    .active_bg = t.btn_secondary_active,
                };
            }
        }.f,
        .label_style = struct {
            fn f(_: bool) ops.Style {
                return .{ .font_size = 13, .font_bold = true, .text_color = ops.Color.fromHex(0x0F172A, 1.0) };
            }
        }.f,
        .on_press_ptr = app,
        .on_press_fn = AppState.onDec,
    });

    const inc_btn_id = try base.Button.mount(&eng.ui, btn_row, .{
        .label = "Increment (+1)",
        .container_style = struct {
            fn f(_: bool) ops.Style {
                const t = Theme.light();
                return .{
                    .padding = ops.Edges.xy(14, 9),
                    .corner_radius = 8,
                    .bg = t.accent,
                    .hover_bg = t.accent_hover,
                    .active_bg = t.accent_active,
                };
            }
        }.f,
        .label_style = struct {
            fn f(_: bool) ops.Style {
                return .{ .font_size = 13, .font_bold = true, .text_color = ops.Color.white };
            }
        }.f,
        .on_press_ptr = app,
        .on_press_fn = AppState.onInc,
    });

    // 3. Conditional `when()` banner (mounts when count >= 3, disposes owner when < 3).
    const WhenCtx = struct {
        count: reactive.Signal(i32),
        dark: reactive.Signal(bool),
    };
    try eng.ui.when(
        ops.ROOT_ID,
        WhenCtx,
        .{ .count = count_sig, .dark = dark_sig },
        struct {
            fn cond(c: *WhenCtx, _: *reactive.Graph) bool {
                return c.count.get() >= 3;
            }
        }.cond,
        struct {
            fn thenBranch(c: *WhenCtx, ui: *core.ui.UiContext, parent: ops.NodeId, before: ops.NodeId) !void {
                const banner = try ui.createNode(.view, parent, before);
                const msg = try ui.createNode(.text, banner, null);
                try ui.setText(msg, "Milestone reached (count >= 3)! Mounted via when() child Owner.");
                const BannerBind = struct {
                    ui: *core.ui.UiContext,
                    dark: reactive.Signal(bool),
                    banner: ops.NodeId,
                    msg: ops.NodeId,
                    fn run(s: *@This(), _: *reactive.Graph) void {
                        const t = Theme.get(s.dark.get());
                        s.ui.setStyle(s.banner, .{
                            .padding = ops.Edges.all(14),
                            .corner_radius = 10,
                            .border_width = 1,
                            .border_color = t.banner_border,
                            .bg = t.banner_bg,
                        }) catch {};
                        s.ui.setStyle(s.msg, .{ .font_size = 13, .font_bold = true, .text_color = t.banner_text }) catch {};
                    }
                };
                _ = try ui.effect(BannerBind, .{ .ui = ui, .dark = c.dark, .banner = banner, .msg = msg }, BannerBind.run);
            }
        }.thenBranch,
        null,
    );

    // 4. Native Input + Live Greeting Card.
    const input_card = try eng.ui.view(ops.ROOT_ID, .{});
    const greeting_id = try eng.ui.text(input_card, "Hello, NSH!", .{ .font_size = 15, .font_bold = true });
    const input_id = try eng.ui.input(input_card, "Type your name...", .{
        .height = .{ .px = 38 },
        .corner_radius = 8,
        .border_width = 1,
    });
    try eng.core.pushOp(.{ .set_input_value = .{ .id = input_id, .value = "NSH" } });
    try eng.ui.onInputChange(input_id, app, AppState.onNameInput);

    const InputCardBind = struct {
        ui: *core.ui.UiContext,
        app: *AppState,
        name_rev: reactive.Signal(u32),
        dark: reactive.Signal(bool),
        card: ops.NodeId,
        greeting: ops.NodeId,
        input: ops.NodeId,
        fn run(s: *@This(), _: *reactive.Graph) void {
            _ = s.name_rev.get();
            const t = Theme.get(s.dark.get());
            var buf: [160]u8 = undefined;
            const raw = s.app.nameSlice();
            const display = if (raw.len > 0) raw else "stranger";
            const msg = std.fmt.bufPrint(&buf, "Hello, {s}!", .{display}) catch "Hello!";
            s.ui.setText(s.greeting, msg) catch {};
            s.ui.setStyle(s.greeting, .{ .font_size = 15, .font_bold = true, .text_color = t.text }) catch {};
            s.ui.setStyle(s.card, .{
                .flex_direction = .column,
                .padding = ops.Edges.all(18),
                .gap_h = 10,
                .corner_radius = 12,
                .border_width = 1,
                .border_color = t.card_border,
                .bg = t.card_bg,
            }) catch {};
            s.ui.setStyle(s.input, .{
                .height = .{ .px = 38 },
                .corner_radius = 8,
                .border_width = 1,
                .border_color = t.card_border,
                .bg = t.input_bg,
                .text_color = t.text,
            }) catch {};
        }
    };
    _ = try eng.ui.effect(InputCardBind, .{
        .ui = &eng.ui,
        .app = app,
        .name_rev = name_rev_sig,
        .dark = dark_sig,
        .card = input_card,
        .greeting = greeting_id,
        .input = input_id,
    }, InputCardBind.run);

    // Start dedicated Engine thread (initial commit runs there and dispatches 1 MountBatch to main queue).
    try eng.startThread();

    if (screenshot_path) |sp| {
        backend.scheduleScreenshotAndQuit(sp.ptr, 450);
    } else if (smoke_test) {
        eng.postEvent(.{ .press = inc_btn_id });
        macos.MacosBackend.scheduleQuitAfterMs(450);
    }

    // Enter macOS AppKit run loop on main thread.
    backend.runLoop();
}
