const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Ensure vendor/taffy_ffi staticlib is built via Cargo.
    const cargo_taffy = b.addSystemCommand(&.{
        "cargo",
        "build",
        "--release",
        "--offline",
        "--manifest-path",
        "vendor/taffy_ffi/Cargo.toml",
    });

    const core_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    core_mod.addIncludePath(b.path("vendor/taffy_ffi/include"));
    core_mod.addObjectFile(b.path("vendor/taffy_ffi/target/release/libtaffy_ffi.a"));

    // Headless unit & integration tests (reactive, taffy, commit diff, when, headless base, js hook).
    const tests = b.addTest(.{
        .root_module = core_mod,
    });
    tests.step.dependOn(&cargo_taffy.step);

    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run headless core and base component tests");
    test_step.dependOn(&run_tests.step);

    // macOS executable (Engine thread + AppKit + CoreText + Taffy).
    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    exe_mod.addImport("mini_nsh", core_mod);
    exe_mod.addIncludePath(b.path("vendor/taffy_ffi/include"));
    exe_mod.addIncludePath(b.path("src/platform/apple"));
    exe_mod.addObjectFile(b.path("vendor/taffy_ffi/target/release/libtaffy_ffi.a"));

    exe_mod.addCSourceFile(.{
        .file = b.path("src/platform/apple/text_coretext.m"),
        .flags = &.{ "-O2", "-Wall", "-Wextra", "-fobjc-arc" },
    });
    exe_mod.addCSourceFile(.{
        .file = b.path("src/platform/apple/macos_shim.m"),
        .flags = &.{ "-O2", "-Wall", "-Wextra", "-fobjc-arc" },
    });

    exe_mod.linkFramework("Foundation", .{});
    exe_mod.linkFramework("AppKit", .{});
    exe_mod.linkFramework("QuartzCore", .{});
    exe_mod.linkFramework("CoreGraphics", .{});
    exe_mod.linkFramework("CoreText", .{});

    const exe = b.addExecutable(.{
        .name = "mini-nsh-zig",
        .root_module = exe_mod,
    });
    exe.step.dependOn(&cargo_taffy.step);
    b.installArtifact(exe);

    const smoke_test = b.option(bool, "smoke-test", "Run demo in automated smoke-test mode") orelse false;
    const run_exe = b.addRunArtifact(exe);
    run_exe.step.dependOn(b.getInstallStep());
    if (smoke_test) {
        run_exe.addArg("--smoke-test");
    }
    const run_step = b.step("run", "Build and run mini-nsh-zig macOS demo");
    run_step.dependOn(&run_exe.step);
}
