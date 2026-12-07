const std = @import("std");

fn linkMacosPlatform(mod: *std.Build.Module, apple_shims_lib: *std.Build.Step.Compile) void {
    mod.linkLibrary(apple_shims_lib);
    mod.linkFramework("Foundation", .{});
    mod.linkFramework("AppKit", .{});
    mod.linkFramework("QuartzCore", .{});
    mod.linkFramework("CoreVideo", .{});
    mod.linkFramework("CoreGraphics", .{});
    mod.linkFramework("CoreText", .{});
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ReleaseFast / ReleaseSmall strip DWARF debug info by default, cutting
    // compile + link times steeply; pass `-Dstrip=false` if DWARF is needed.
    const release_default_strip = switch (optimize) {
        .ReleaseFast, .ReleaseSmall => true,
        .Debug, .ReleaseSafe => false,
    };
    const strip_opt = b.option(
        bool,
        "strip",
        "Strip DWARF debug info from executables (default: true for ReleaseFast/ReleaseSmall)",
    ) orelse release_default_strip;
    const test_strip_opt = b.option(
        bool,
        "test-strip",
        "Strip DWARF debug info from test runner (default: false)",
    ) orelse false;
    const test_filter = b.option(
        []const u8,
        "test-filter",
        "Only run unit tests whose name contains this substring",
    );
    const skip_cargo = b.option(
        bool,
        "skip-cargo",
        "Skip running cargo build for vendor/taffy_ffi (fast inner loop)",
    ) orelse false;
    const smoke_test = b.option(
        bool,
        "smoke-test",
        "Run demo in automated smoke-test mode",
    ) orelse false;

    const cargo_taffy = b.addSystemCommand(&.{
        "cargo",
        "build",
        "--release",
        "--offline",
        "--manifest-path",
        "vendor/taffy_ffi/Cargo.toml",
    });

    // Isolated Apple ObjC shims archive compiled once in ReleaseFast + stripped
    // so Debug and ReleaseFast Zig builds share the same cached `.a`.
    const apple_shims_mod = b.createModule(.{
        .target = target,
        .optimize = .ReleaseFast,
        .strip = true,
        .link_libc = true,
    });
    apple_shims_mod.addIncludePath(b.path("src/platform/apple"));
    apple_shims_mod.addCSourceFile(.{
        .file = b.path("src/platform/apple/text_coretext.m"),
        .flags = &.{ "-O2", "-Wall", "-Wextra", "-fobjc-arc" },
    });
    apple_shims_mod.addCSourceFile(.{
        .file = b.path("src/platform/apple/macos_shim.m"),
        .flags = &.{ "-O2", "-Wall", "-Wextra", "-fobjc-arc" },
    });
    const apple_shims_lib = b.addLibrary(.{
        .name = "mini_nsh_apple_shims",
        .linkage = .static,
        .root_module = apple_shims_mod,
    });

    // Isolated QuickJS-NG C static library compiled once in ReleaseFast + stripped
    // so Debug, ReleaseFast, and test builds share the same cached `.a`.
    const quickjs_mod = b.createModule(.{
        .target = target,
        .optimize = .ReleaseFast,
        .strip = true,
        .link_libc = true,
    });
    quickjs_mod.addIncludePath(b.path("vendor/quickjs"));
    quickjs_mod.addIncludePath(b.path("src/js"));
    const qjs_flags: []const []const u8 = &.{
        "-O2",
        "-D_GNU_SOURCE",
        "-DNDEBUG",
        "-Wno-unused-parameter",
        "-Wno-sign-compare",
        "-Wno-implicit-fallthrough",
        "-Wno-unused-function",
    };
    quickjs_mod.addCSourceFile(.{ .file = b.path("vendor/quickjs/quickjs.c"), .flags = qjs_flags });
    quickjs_mod.addCSourceFile(.{ .file = b.path("vendor/quickjs/dtoa.c"), .flags = qjs_flags });
    quickjs_mod.addCSourceFile(.{ .file = b.path("vendor/quickjs/libregexp.c"), .flags = qjs_flags });
    quickjs_mod.addCSourceFile(.{ .file = b.path("vendor/quickjs/libunicode.c"), .flags = qjs_flags });
    quickjs_mod.addCSourceFile(.{
        .file = b.path("src/js/qjs_shim.c"),
        .flags = &.{ "-O2", "-Wall", "-Wextra", "-Wno-unused-parameter" },
    });
    const quickjs_lib = b.addLibrary(.{
        .name = "mini_nsh_quickjs",
        .linkage = .static,
        .root_module = quickjs_mod,
    });

    const core_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip_opt,
        .link_libc = true,
    });
    core_mod.addIncludePath(b.path("vendor/taffy_ffi/include"));
    core_mod.addObjectFile(b.path("vendor/taffy_ffi/target/release/libtaffy_ffi.a"));
    core_mod.linkLibrary(quickjs_lib);

    // Headless unit & integration tests (keeps DWARF unless `-Dtest-strip=true`).
    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = test_strip_opt,
        .link_libc = true,
    });
    test_mod.addIncludePath(b.path("vendor/taffy_ffi/include"));
    test_mod.addObjectFile(b.path("vendor/taffy_ffi/target/release/libtaffy_ffi.a"));
    test_mod.linkLibrary(quickjs_lib);

    const tests = b.addTest(.{
        .root_module = test_mod,
        .filters = if (test_filter) |f| &.{f} else &.{},
    });
    if (!skip_cargo) {
        tests.step.dependOn(&cargo_taffy.step);
    }

    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run headless core and base component tests");
    test_step.dependOn(&run_tests.step);

    // macOS executable (Engine thread + AppKit + CoreText + Taffy).
    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip_opt,
        .link_libc = true,
    });
    exe_mod.addImport("mini_nsh", core_mod);
    linkMacosPlatform(exe_mod, apple_shims_lib);

    const exe = b.addExecutable(.{
        .name = "mini-nsh-zig",
        .root_module = exe_mod,
    });
    if (!skip_cargo) {
        exe.step.dependOn(&cargo_taffy.step);
    }
    b.installArtifact(exe);

    const run_exe = b.addRunArtifact(exe);
    run_exe.step.dependOn(b.getInstallStep());
    if (smoke_test) {
        run_exe.addArg("--smoke-test");
    }
    const run_step = b.step("run", "Build and run mini-nsh-zig macOS demo");
    run_step.dependOn(&run_exe.step);

    const smoke_exe = b.addRunArtifact(exe);
    smoke_exe.step.dependOn(b.getInstallStep());
    smoke_exe.addArg("--smoke-test");
    const smoke_step = b.step("smoke", "Run macOS AppKit/CoreText smoke test");
    smoke_step.dependOn(&smoke_exe.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig formatting across build.zig and src/");
    fmt_step.dependOn(&fmt_check.step);
}
