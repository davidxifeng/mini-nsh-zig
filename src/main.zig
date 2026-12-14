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
const project = mini_nsh.js.project;
const ops = core.ops;
const reactive = core.reactive;
const base = mini_nsh.base;
const macos = @import("platform/apple/macos.zig");
const ui_test = @import("ui_test.zig");

// An approved AppKit logout can exit without unwinding main. Use the
// same shutdown sequence there as on a normal return from the event loop.
const Shutdown = struct {
    backend: *macos.MacosBackend,
    engine: *core.engine.Engine,
    pair: ?*@import("app_window.zig"),
    watch_stop: std.atomic.Value(bool) = .init(false),
    watch_thread: ?std.Thread = null,

    fn stop(ctx: ?*anyopaque) callconv(.c) void {
        const self: *Shutdown = @ptrCast(@alignCast(ctx.?));
        if (self.watch_stop.swap(true, .acq_rel)) return;
        if (self.watch_thread) |thread| thread.join();
        self.backend.beginShutdown();
        self.engine.stopThread();
        if (self.pair) |windows| windows.stopChild();
    }
};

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

const Dev = @import("cli/dev.zig");

pub fn main(init: std.process.Init) !void {
    startHost(init) catch |err| {
        if (err != error.DevRestart) return err;
        // All engine, watcher, storage and AppKit defers have completed.
        const a = init.arena.allocator();
        const args = try init.minimal.args.toSlice(a);
        const argv = try a.alloc([]const u8, args.len);
        argv[0] = try std.process.executablePathAlloc(init.io, a);
        for (args[1..], 1..) |arg, i| argv[i] = arg;
        std.debug.print("[dev] restarting with rebuilt native code\n", .{});
        return std.process.replace(init.io, .{ .argv = argv });
    };
}

fn startHost(init: std.process.Init) !void {
    const alloc = init.gpa;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    const bundle = try @import("cli/bundle.zig").load(init);
    if (bundle != null and args.len > 1 and !std.mem.eql(u8, args[1], "--headless") and
        !(args.len == 2 and std.mem.startsWith(u8, args[1], "-psn_"))) return error.InvalidBundleArguments;

    if (args.len > 1 and (std.mem.eql(u8, args[1], "build") or std.mem.eql(u8, args[1], "package")))
        return @import("cli/build.zig").run(init, args[2..], std.mem.eql(u8, args[1], "package"));
    if (args.len > 1 and std.mem.eql(u8, args[1], "init")) return @import("cli/init.zig").run(init, args[2..]);
    if (args.len > 1 and std.mem.eql(u8, args[1], "check")) {
        const status = try @import("cli/check.zig").run(init, args[2..]);
        if (status != 0) std.process.exit(status);
        return;
    }

    if (args.len > 1 and std.mem.eql(u8, args[1], "types")) {
        if (args.len > 3 or (args.len == 3 and std.mem.startsWith(u8, args[2], "-"))) {
            std.debug.print("mini-nsh-zig types [directory]\n", .{});
            if (args.len == 3 and std.mem.eql(u8, args[2], "--help")) return;
            return error.InvalidArguments;
        }
        const app = try @import("cli/entry.zig").resolve(init, if (args.len == 3) args[2] else ".", true);
        _ = try @import("cli/zig_extension.zig").prepare(init, app, false, false);
        try @import("cli/project_types.zig").generate(init.io, app.root, .registered);
        return;
    }

    const cli = @import("cli/command.zig");
    const Entry = @import("cli/entry.zig");
    if (args.len > 1 and (cli.help(args[1]) or std.mem.eql(u8, args[1], "help"))) return cli.usage();
    const command = if (args.len > 1) std.meta.stringToEnum(cli.Command, args[1]) else null;
    var input: ?[]const u8 = null;
    var entry: ?Entry = null;
    var title: ?[:0]const u8 = null;
    var samples: std.ArrayList([*:0]const u8) = .empty;
    const test_window = @import("test_window.zig");
    const js_launch = @import("js_launch.zig");
    var window_options: ?js_launch.Options = if (bundle) |app| app.window else null;
    var child_timeout: ?u32 = null;
    var watch_editor: ?[]const macos.MacosBackend.EditorStep = null;
    var mount_timeout: ?u32 = null;
    var plan = ui_test.Plan{};
    var approximate_text = false;
    var test_no_canvas_renderer = false;
    var explicit_viewport = false;
    var viewport_w: f32 = 560;
    var viewport_h: f32 = 520;
    defer plan.steps.deinit(alloc);
    defer plan.test_process.deinit(alloc);
    var fps = false;
    var recorder = core.trace.Recorder{};
    var trace: ?*core.trace.Recorder = null;
    var dump_js = false;
    var watch_mode = false;
    var release_build = false;
    var adapters: std.ArrayList([]const u8) = .empty;
    var dependency_roots: std.ArrayList([]const u8) = .empty;
    var dirs = mini_nsh.js.quickjs.Directories{};
    var host_params: [:0]const u8 = "{}";
    var storage_dir: ?[]const u8 = null;
    var js_path: ?[:0]const u8 = null;
    var bench_path: ?[:0]const u8 = null;
    var imports_path: ?[:0]const u8 = null;
    var compile_in: ?[:0]const u8 = null;
    var compile_out: ?[:0]const u8 = null;
    var bytecode_path: ?[:0]const u8 = null;
    var is_tsx = false;
    var i: usize = if (command != null) 2 else if (bundle != null and args.len == 2 and std.mem.startsWith(u8, args[1], "-psn_")) 2 else 1;
    while (i < args.len) : (i += 1) {
        if (command != null and cli.help(args[i])) return cli.usage();
        if (command != null and !std.mem.startsWith(u8, args[i], "-")) {
            if (input != null) return error.MultipleEntries;
            input = args[i];
        } else if (command != null and std.mem.eql(u8, args[i], "--target")) {
            i += 1;
            if (i == args.len or !std.mem.eql(u8, args[i], "macos")) return error.UnsupportedTarget;
        } else if (command != null and std.mem.eql(u8, args[i], "--name")) {
            i += 1;
            if (i == args.len or args[i].len == 0) return error.MissingName;
            title = args[i];
        } else if (std.mem.eql(u8, args[i], "--smoke-test")) {
            plan.smoke = true;
        } else if (std.mem.eql(u8, args[i], "--fps")) {
            fps = true;
        } else if (std.mem.eql(u8, args[i], "--trace")) {
            trace = &recorder;
        } else if (std.mem.eql(u8, args[i], "--next-frame")) {
            plan.headless = true;
            try plan.steps.append(alloc, .{ .next_frame = "" });
        } else if (std.mem.eql(u8, args[i], "--test-http-port")) {
            i += 1;
            if (i >= args.len) return error.MissingTestArgument;
            plan.test_http_port = try std.fmt.parseInt(u16, args[i], 10);
            if (plan.test_http_port == 0) return error.InvalidTestPort;
            plan.headless = true;
        } else if (std.mem.eql(u8, args[i], "--test-process")) {
            i += 1;
            if (i >= args.len) return error.MissingTestArgument;
            try plan.test_process.append(alloc, args[i]);
            plan.headless = true;
        } else if (std.mem.eql(u8, args[i], "--test-native-order")) {
            plan.headless = true;
            plan.native_order = true;
        } else if (std.mem.eql(u8, args[i], "--test-no-canvas-renderer")) {
            plan.headless = true;
            test_no_canvas_renderer = true;
        } else if (std.mem.eql(u8, args[i], "--test-scripted-images")) {
            plan.headless = true;
            plan.scripted_images = true;
        } else if (std.mem.eql(u8, args[i], "--test-instant-scroll")) {
            plan.headless = true;
            plan.instant_scroll = true;
        } else if (std.mem.eql(u8, args[i], "--test-approx-text")) {
            plan.headless = true;
            approximate_text = true;
        } else if (std.mem.eql(u8, args[i], "--test-audio")) {
            plan.headless = true;
            plan.test_audio = true;
        } else if (std.mem.eql(u8, args[i], "--headless")) {
            plan.headless = true;
        } else if (std.mem.eql(u8, args[i], "--pick-file")) {
            if (i + 1 >= args.len) return error.MissingTestArgument;
            i += 1;
            plan.headless = true;
            try samples.append(init.arena.allocator(), args[i].ptr);
        } else if (std.mem.eql(u8, args[i], "--viewport") or (command != null and std.mem.eql(u8, args[i], "--window-size"))) {
            const headless_viewport = std.mem.eql(u8, args[i], "--viewport");
            if (i + 1 >= args.len) return error.MissingTestArgument;
            i += 1;
            const sep = std.mem.indexOfScalar(u8, args[i], 'x') orelse return error.InvalidViewport;
            explicit_viewport = true;
            viewport_w = @floatFromInt(try std.fmt.parseInt(u16, args[i][0..sep], 10));
            viewport_h = @floatFromInt(try std.fmt.parseInt(u16, args[i][sep + 1 ..], 10));
            if (viewport_w == 0 or viewport_h == 0) return error.InvalidViewport;
            if (headless_viewport) plan.headless = true;
        } else if (ui_test.Step.option(args[i])) |tag| {
            if (i + 1 >= args.len) return error.MissingTestArgument;
            i += 1;
            try plan.steps.append(alloc, switch (tag) {
                inline else => |t| @unionInit(ui_test.Step, @tagName(t), args[i]),
            });
        } else if (std.mem.eql(u8, args[i], "--dump-js")) {
            dump_js = true;
        } else if ((std.mem.eql(u8, args[i], "--data-dir") or std.mem.eql(u8, args[i], "--home-dir") or std.mem.eql(u8, args[i], "--plugin-dir")) and i + 1 < args.len) {
            const home = std.mem.eql(u8, args[i], "--home-dir");
            const plugin = std.mem.eql(u8, args[i], "--plugin-dir");
            i += 1;
            if (!std.fs.path.isAbsolute(args[i])) return error.AbsoluteDirectoryRequired;
            const dir = try std.fs.path.resolveAllocPosix(init.arena.allocator(), &.{args[i]});
            const z = try init.arena.allocator().dupeSentinel(u8, dir, 0);
            if (home) {
                dirs.home = z;
                dirs.home_files = true;
            } else if (plugin) dirs.plugin = z else dirs.data = z;
        } else if (std.mem.eql(u8, args[i], "--watch-editor")) {
            i += 1;
            if (i >= args.len) return error.MissingTestArgument;
            plan.smoke = true;
            watch_editor = try std.json.parseFromSliceLeaky([]const macos.MacosBackend.EditorStep, init.arena.allocator(), args[i], .{});
            if (watch_editor.?.len == 0) return error.MissingTestArgument;
        } else if (std.mem.eql(u8, args[i], "--await-first-mount")) {
            i += 1;
            if (i >= args.len) return error.MissingTestArgument;
            plan.smoke = true;
            mount_timeout = try std.fmt.parseInt(u32, args[i], 10);
            if (mount_timeout.? == 0) return error.InvalidTimeout;
        } else if (std.mem.eql(u8, args[i], "--await-child-close") and i + 1 < args.len) {
            i += 1;
            plan.smoke = true;
            child_timeout = try std.fmt.parseInt(u32, args[i], 10);
        } else if ((std.mem.eql(u8, args[i], "--host-window") or std.mem.eql(u8, args[i], "--app-window")) and i + 1 < args.len) {
            if (window_options != null) return error.DuplicateWindowOptions;
            if (std.mem.eql(u8, args[i], "--host-window")) plan.smoke = true;
            i += 1;
            window_options = try std.json.parseFromSliceLeaky(js_launch.Options, init.arena.allocator(), args[i], .{});
        } else if (std.mem.eql(u8, args[i], "--host-handlers") and i + 1 < args.len) {
            i += 1;
            plan.headless = true;
            plan.host = try @import("test_host.zig").init(init.arena.allocator(), args[i]);
        } else if (std.mem.eql(u8, args[i], "--host-params") and i + 1 < args.len) {
            i += 1;
            const params = try std.json.parseFromSliceLeaky(std.json.Value, init.arena.allocator(), args[i], .{});
            if (params != .object) return error.InvalidHostParams;
            host_params = args[i];
        } else if (std.mem.eql(u8, args[i], "--storage-dir") and i + 1 < args.len) {
            i += 1;
            storage_dir = args[i];
            if (args[i].len == 0) return error.InvalidStoragePath;
        } else if (std.mem.eql(u8, args[i], "--dependency-root") and i + 1 < args.len) {
            i += 1;
            const arena = init.arena.allocator();
            const root = try std.Io.Dir.cwd().realPathFileAlloc(init.io, args[i], arena);
            try dependency_roots.append(arena, root);
        } else if (std.mem.eql(u8, args[i], "--native") and i + 1 < args.len) {
            i += 1;
            if (bundle != null) return error.InvalidBundleArguments;
            try mini_nsh.js.quickjs.registerNative(args[i]);
            if (command == .dev) try adapters.append(init.arena.allocator(), args[i]);
        } else if (std.mem.eql(u8, args[i], "--watch")) {
            watch_mode = true;
        } else if (std.mem.eql(u8, args[i], "--screenshot") and i + 1 < args.len) {
            i += 1;
            plan.screenshot = args[i];
        } else if (std.mem.eql(u8, args[i], "--check-imports") and i + 1 < args.len) {
            i += 1;
            imports_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--release")) {
            release_build = true;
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
        } else {
            std.debug.print("Unknown option or missing value: {s}\n", .{args[i]});
            return error.InvalidArguments;
        }
    }
    if (command) |cmd| {
        if (js_path != null or bytecode_path != null or bench_path != null or imports_path != null or compile_in != null or compile_out != null)
            return error.ConflictingProjectOptions;
        const path = input orelse ".";
        if (std.mem.endsWith(u8, path, ".nshbc")) {
            if (cmd != .run or watch_mode) return error.WatchRequiresSource;
            bytecode_path = try std.Io.Dir.cwd().realPathFileAlloc(init.io, path, init.arena.allocator());
        } else {
            const app = Entry.resolve(init, path, false) catch |err| {
                std.debug.print("[{s}] {s}: {s}\n", .{ @tagName(cmd), path, @errorName(err) });
                return err;
            };
            _ = try @import("cli/zig_extension.zig").prepare(init, app, release_build, trace != null);
            entry = app;
            js_path = app.file;
            is_tsx = !std.ascii.endsWithIgnoreCase(app.file, ".js");
            if (title == null) if (app.manifest.name) |name| {
                if (std.mem.indexOfScalar(u8, name, 0) != null) return error.InvalidName;
                title = try init.arena.allocator().dupeSentinel(u8, name, 0);
            };
            if (cmd == .dev) {
                try @import("cli/project_types.zig").generate(init.io, app.root, .registered);
                watch_mode = !plan.enabled() or watch_editor != null or child_timeout != null;
            }
        }
    }
    if (bundle) |app| {
        if (js_path != null or bytecode_path != null or watch_mode or compile_in != null or
            bench_path != null or dump_js or imports_path != null) return error.InvalidBundleArguments;
        bytecode_path = app.archive;
        if (!explicit_viewport) {
            viewport_w = 1100;
            viewport_h = 760;
        }
    }
    if (watch_editor != null and (!watch_mode or js_path == null or bytecode_path != null or child_timeout != null or mount_timeout != null))
        return error.ConflictingTestOptions;
    const threaded = child_timeout != null or mount_timeout != null or watch_editor != null;
    if (mount_timeout != null and js_path == null and bytecode_path == null) return error.NativeRuntimeRequired;
    if (child_timeout != null and (window_options == null or mount_timeout != null)) return error.ConflictingTestOptions;
    if (threaded and (plan.steps.items.len != 0 or plan.host != null or plan.screenshot != null or
        plan.test_audio or plan.test_process.items.len != 0 or samples.items.len != 0 or
        (plan.test_http_port != 0 and (watch_editor == null or window_options != null))))
        return error.ConflictingTestOptions;
    if (window_options == null) {
        for (plan.steps.items) |step| if (step == .switch_engine) return error.HostWindowRequired;
    } else {
        if (js_path == null and bytecode_path == null) return error.NativeRuntimeRequired;
        if (watch_mode and bytecode_path != null) return error.WatchRequiresSource;
        if (plan.enabled()) plan.smoke = true;
    }
    if (plan.enabled() and ((watch_mode and child_timeout == null and watch_editor == null) or bench_path != null or compile_in != null or dump_js))
        return error.ConflictingTestOptions;

    if (release_build and (bundle != null or bytecode_path != null)) return error.InvalidBundleArguments;
    const project_options = project.Options{ .root = if (entry) |e| e.root else null, .development = !release_build, .dependency_roots = dependency_roots.items };
    if (imports_path) |source| {
        if (compile_in != null or watch_mode or bench_path != null or js_path != null or bytecode_path != null or plan.enabled()) return error.ConflictingTestOptions;
        return project_options.checkImports(alloc, init.io, source);
    }
    if (bench_path) |bp| {
        const nowNs = core.trace.now;
        const t_compile_0 = nowNs();
        const compiled = try project_options.compile(alloc, init.io, bp, !std.mem.endsWith(u8, bp, ".js"), null);
        const t_compile_1 = nowNs();
        const archive = try project.Archive.createOwned(alloc, compiled);
        defer archive.destroy();
        if (trace != null) core.trace.build(t_compile_0, "compile", compiled.len);

        var apple_te = macos.AppleTextEngine{};
        const sink = ui_test.discardSink(&apple_te);
        const eng = try core.engine.Engine.init(alloc, .{ .w = 560, .h = 520 }, apple_te.engine(), sink);
        defer eng.deinit();

        const qjs = try mini_nsh.js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
        defer qjs.deinit();
        ui_test.attach(eng, qjs);

        eng.trace = trace;
        if (trace) |t| t.begin("initial", 0);
        const t_mount_0 = nowNs();
        try qjs.evalArchive(archive);
        const init_stats = try eng.commitAndSubmit();
        const t_mount_1 = nowNs();
        try qjs.checkCallbacks();

        const nodes_after_mount = eng.ui.next_id;
        std.debug.print(
            "[bench] {s}\n  project_compile_us={d}\n  initial_mount_us={d} ops={d} items={d} outer_layout={} cell_layouts={d} text_measures={d} cache_hits={d} nodes={d}\n",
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
        var live_nodes = eng.core.slots.iterator();
        while (live_nodes.next()) |n| {
            if (n.tag == .list) {
                list_id = n.id;
                if (n.last_frame) |lf| list_vh = lf.h;
                break;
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
                try qjs.checkCallbacks();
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
        const start = if (trace != null) core.trace.now() else 0;
        const bc = try project_options.compile(alloc, init.io, cin, !std.mem.endsWith(u8, cin, ".js"), null);
        defer alloc.free(bc);
        if (trace != null) core.trace.build(start, "compile", bc.len);
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = out_p, .data = bc });
        std.debug.print("[compile] {s} -> {s} ({d} bytes)\n", .{ cin, out_p, bc.len });
        return;
    }

    if (bytecode_path orelse js_path) |jsp| {
        if (dump_js and bytecode_path == null) {
            const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, jsp, alloc, .limited(4 * 1024 * 1024));
            defer alloc.free(raw);
            var offset: usize = 0;
            const lowered = if (is_tsx) mini_nsh.tsx.compileLocated(init.arena.allocator(), raw, &offset, null) catch |err| {
                var diagnostic = core.diagnostic.Report{};
                diagnostic.syntax(jsp, raw, offset, err);
                std.debug.print("[compile] {s}\n", .{diagnostic.text()});
                return err;
            } else null;
            std.debug.print("{s}\n", .{lowered orelse raw});
            return;
        }
        var watch = project.Watch{ .alloc = alloc };
        defer watch.deinit();
        const watching = watch_mode and bytecode_path == null;
        var report = core.diagnostic.Report{};
        var sources = core.diagnostic.Sources{};
        defer sources.deinit(alloc);
        const start = if (trace != null) core.trace.now() else 0;
        var failure: ?anyerror = null;
        const bytes: []const u8 = if (bytecode_path != null)
            try std.Io.Dir.cwd().readFileAlloc(init.io, jsp, alloc, .limited(project.max_bytes))
        else
            project_options.build(alloc, init.io, jsp, is_tsx, if (watching) &watch else null, &sources, &report) catch |err| blk: {
                failure = err;
                break :blk &.{};
            };
        if (command == .run and bytecode_path != null) {
            errdefer alloc.free(bytes);
            try @import("cli/artifacts.zig").load(init, jsp, bytes);
        }
        const archive = if (failure == null) try project.Archive.createOwned(alloc, bytes) else null;
        var archive_transferred = false;
        defer if (!archive_transferred) {
            if (archive) |a| a.destroy();
        };
        if (trace != null) core.trace.build(start, if (bytecode_path != null) "read" else if (failure != null) "failed" else "compile", bytes.len);

        const width = viewport_w;
        const height = viewport_h;

        var apple_te = macos.AppleTextEngine{};
        const backend = try plan.backend(
            alloc,
            if (bundle) |app| app.name.ptr else if (title) |name| name.ptr else if (is_tsx) "Mini NSH (TSX + QuickJS-NG + Zig)" else "Mini NSH (QuickJS-NG + Zig)",
            width,
            height,
        );
        defer if (backend) |b| b.deinit();
        const arena = init.arena.allocator();
        const source_path = std.Io.Dir.cwd().realPathFileAlloc(init.io, jsp, arena) catch jsp;
        const project_id = std.hash.Wyhash.hash(0, if (bundle) |app| app.identifier else source_path);
        dirs.restrict_user_files = dirs.data != null or dirs.home_files or dirs.plugin != null;
        if (!plan.enabled()) {
            dirs.cwd = try arena.dupeSentinel(u8, try std.process.currentPathAlloc(init.io, arena), 0);
            if (init.environ_map.get("HOME")) |home| {
                if (dirs.home == null) dirs.home = try arena.dupeSentinel(u8, home, 0);
                if (dirs.data == null) dirs.data = try std.fmt.allocPrintSentinel(arena, "{s}/Library/Application Support/mini-nsh-zig/{x}", .{ home, project_id }, 0);
                dirs.cache = try std.fmt.allocPrintSentinel(arena, "{s}/Library/Caches/mini-nsh-zig/{x}", .{ home, project_id }, 0);
            }
        }
        dirs.io = init.io;
        if (bytecode_path == null) dirs.module_root = project_options.root orelse std.fs.path.dirname(source_path);
        if (plan.enabled() and dirs.data != null) dirs.cwd = dirs.data.?;
        var storage = mini_nsh.js.quickjs.Storage{ .alloc = alloc };
        defer storage.deinit();
        if (storage_dir == null) storage_dir = dirs.data;
        if (storage_dir) |dir| storage.disk = .{ .io = init.io, .path = try std.fs.path.join(arena, &.{ dir, "storage.json" }) };
        var headless = ui_test.Headless{};
        defer headless.desktop.deinit();
        const sink = if (backend) |b| b.sink() else headless.sink();
        var metrics = apple_te.engine().vtable.*;
        if (approximate_text) {
            metrics.measure = core.mount.approximateMeasure;
            metrics.lines = null;
        }
        const eng = try core.engine.Engine.init(alloc, .{ .w = width, .h = height }, .{ .ptr = &apple_te, .vtable = &metrics }, sink);
        defer eng.deinit();
        defer if (backend) |b| b.beginShutdown();
        eng.trace = trace;
        if (backend) |b| b.desktop.samples = samples.items else headless.desktop.samples = samples.items;
        // No worker answer may outlive the driver's event queue.
        defer if (backend) |b| b.desktop.drain() else headless.desktop.drain();
        headless.eng = eng;
        eng.core.fixed_viewport = explicit_viewport;
        eng.sources = sources;
        sources = .{};
        if (backend) |b| {
            b.desktop.packaged = bundle != null and !plan.enabled();
            b.project_id = project_id;
            b.attachEngine(eng);
            // A mixed test suite can need AppKit hit testing but still
            // target the headless backend's optional canvas capability.
            if (test_no_canvas_renderer) eng.core.render_canvas = null;
            if (core.perf.launch(fps, init.environ_map.get("NSH_FPS"))) |mode|
                b.configureMonitor(.{ .enabled = true, .mode = mode }, true);
        }

        if (failure) |err| {
            sink.report(.compile, report.text());
            if (plan.enabled()) {
                if (backend) |b| try b.finishTest(plan.screenshot);
                return err;
            }
        }
        if (plan.enabled() and !threaded) {
            eng.core.test_ids = .empty;
            eng.core.tasks.virtual_ns = 0;
            eng.core.test_audio = plan.test_audio;
            eng.core.test_process = plan.test_process.items;
            eng.core.test_http_port = plan.test_http_port;
            var channel = mini_nsh.js.WindowChannel{ .alloc = alloc, .name = if (window_options) |opt| opt.channel else "" };
            defer channel.deinit();
            const runtime = try mini_nsh.js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
            defer runtime.deinit();
            if (trace != null) runtime.traceNative();
            for (plan.steps.items) |step| {
                if (step == .expect_log) try runtime.logs.put(runtime.alloc, step.expect_log, false);
                if (step == .expect_log_fragment) try runtime.log_fragments.put(runtime.alloc, step.expect_log_fragment, false);
            }
            ui_test.attach(eng, runtime);
            runtime.dirs = dirs;
            runtime.channel.params = host_params;
            if (plan.host) |host| runtime.channel.handler = .{ .ptr = host, .send = @import("test_host.zig").send };
            runtime.storage = &storage;
            runtime.sources = &eng.sources;
            runtime.sink = sink;
            if (window_options) |opt| try js_launch.bind(&channel, .main, runtime, opt, arena);
            if (trace) |t| t.begin("initial", 0);
            runtime.evalArchive(archive.?) catch |err| {
                if (backend) |b| try b.finishTest(plan.screenshot);
                return err;
            };
            if (window_options) |opt| return test_window.run(plan, eng, backend.?, runtime, &channel, opt, archive.?, arena);
            return plan.run(eng, backend, runtime);
        }

        var launch_ctx = js_launch{
            .isolated = plan.enabled(),
            .test_http_port = plan.test_http_port,
            .dirs = dirs,
            .host_params = host_params,
            .storage = &storage,
            .alloc = alloc,
            .archive = archive,
        };
        var pair: ?@import("app_window.zig") = null;
        var hooks = launch_ctx.hooks();
        if (window_options) |opt| {
            pair = .{ .main = backend.?, .options = opt, .template = launch_ctx };
            hooks = try pair.?.install();
            archive_transferred = true;
        }
        defer if (pair) |*windows| windows.deinit();
        if (threaded) backend.?.threaded_test = true;
        var native_watch = if (command == .dev and watching and entry.?.manifest.zig != null)
            try Dev.init(init, entry.?, input orelse ".", project_options, adapters.items)
        else
            null;
        defer if (native_watch) |*d| d.files.deinit();
        const start_ns = if (mount_timeout != null) core.trace.now() else 0;
        try eng.startThreadWithScript(hooks);
        var shutdown = Shutdown{ .backend = backend.?, .engine = eng, .pair = if (pair) |*p| p else null };
        defer Shutdown.stop(&shutdown);
        if (watching) {
            shutdown.watch_thread = try std.Thread.spawn(.{}, watchProject, .{ project_options, &watch, init.io, jsp, is_tsx, eng, shutdown.pair, &shutdown.watch_stop, if (native_watch) |*d| d else null, backend.? });
            if (native_watch != null) std.debug.print("[dev] watching native sources\n", .{});
        }
        if (watch_editor) |steps| return backend.?.waitForEditor(steps);
        if (mount_timeout) |ms| return backend.?.waitForMount(start_ns, ms);
        if (child_timeout) |ms| return pair.?.waitForClose(ms, watching);
        backend.?.runLoop(Shutdown.stop, &shutdown);
        if (backend.?.dev_restart.load(.acquire)) return error.DevRestart;
        if (backend.?.restartRequested()) {
            Shutdown.stop(&shutdown);
            try macos.MacosBackend.relaunch();
        }
        return;
    }

    const width: f32 = 560;
    const height: f32 = 500;

    var apple_te = macos.AppleTextEngine{};
    const backend = try plan.backend(
        alloc,
        "Mini NSH (Zig + Taffy + CoreText)",
        width,
        height,
    );
    defer if (backend) |b| b.deinit();
    const sink = if (backend) |b| b.sink() else ui_test.discardSink(&apple_te);
    const eng = try core.engine.Engine.init(alloc, .{ .w = width, .h = height }, apple_te.engine(), sink);
    defer eng.deinit();
    defer if (backend) |b| b.beginShutdown();
    if (backend) |b| {
        b.attachEngine(eng);
        if (core.perf.launch(fps, init.environ_map.get("NSH_FPS"))) |mode|
            b.configureMonitor(.{ .enabled = true, .mode = mode }, true);
    }

    eng.trace = trace;
    if (trace) |t| t.begin("initial", 0);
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

    _ = try base.Button.mount(&eng.ui, btn_row, .{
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

    if (plan.enabled()) {
        if (plan.smoke and plan.steps.items.len == 0 and plan.screenshot == null) {
            try plan.steps.append(alloc, .{ .press = "Increment (+1)" });
            try plan.steps.append(alloc, .{ .expect_text = "Count: 1" });
        }
        return plan.run(eng, backend, null);
    }
    try eng.startThread();
    backend.?.runLoop(null, null);
}

fn watchProject(project_options: project.Options, watch: *project.Watch, io: std.Io, entry: []const u8, lower: bool, eng: *core.engine.Engine, pair: ?*@import("app_window.zig"), stop: *std.atomic.Value(bool), dev: ?*Dev, backend: *macos.MacosBackend) void {
    while (!stop.load(.acquire)) {
        var ts = std.c.timespec{ .sec = 0, .nsec = 250 * 1000 * 1000 };
        _ = std.c.nanosleep(&ts, null);
        if (stop.load(.acquire)) break;
        const changed = watch.changed(io);
        if (dev) |d| {
            if (d.files.changed(io) or (changed and d.failed)) {
                d.preflight(io, watch) catch |err| {
                    std.debug.print("[dev] {s}. Keeping the current UI.\n", .{@errorName(err)});
                    continue;
                };
                if (!stop.load(.acquire)) backend.restartDev();
                return;
            }
        }
        if (!changed) continue;
        var sources = core.diagnostic.Sources{};
        var report = core.diagnostic.Report{};
        const start = if (eng.trace != null) core.trace.now() else 0;
        const next = project_options.build(watch.alloc, io, entry, lower, watch, &sources, &report) catch |err| {
            if (eng.trace != null) core.trace.build(start, "failed", 0);
            sources.deinit(watch.alloc);
            eng.postEvent(.{ .build_error = watch.alloc.dupe(u8, report.text()) catch continue });
            std.debug.print("[watch] {s}: {}. Keeping the current UI.\n", .{ entry, err });
            continue;
        };
        if (eng.trace != null) core.trace.build(start, "reload", next.len);
        std.debug.print("[watch] Reloading {s}...\n", .{entry});
        if (pair) |windows| {
            windows.reload(next, &sources) catch |err| {
                std.debug.print("[watch] Paired reload rejected: {s}. Keeping both previous windows.\n", .{@errorName(err)});
                continue;
            };
            std.debug.print("[watch] Paired reload committed.\n", .{});
        } else eng.postEvent(.{ .reload_script = .{ .code = next, .sources = sources } });
    }
}
