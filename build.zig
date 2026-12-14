const std = @import("std");

fn linkMacosPlatform(mod: *std.Build.Module, apple_shims_lib: *std.Build.Step.Compile) void {
    mod.linkLibrary(apple_shims_lib);
    mod.linkFramework("Foundation", .{});
    mod.linkFramework("AppKit", .{});
    mod.linkFramework("ServiceManagement", .{});
    mod.linkFramework("UserNotifications", .{});
    mod.linkFramework("Carbon", .{});
    mod.linkFramework("Metal", .{});
    mod.linkFramework("UniformTypeIdentifiers", .{});
    mod.linkFramework("QuartzCore", .{});
    mod.linkFramework("CoreImage", .{});
    mod.linkFramework("CoreVideo", .{});
    mod.linkFramework("CoreMedia", .{});
    mod.linkFramework("CoreGraphics", .{});
    mod.linkFramework("CoreText", .{});
}

pub fn build(b: *std.Build) void {
    const api = @import("src/js/api.zig");
    const headers = b.addWriteFiles();
    _ = headers.add("nsh_exports.inc", api.registration);
    const manifest = @import("build.zig.zon");
    _ = headers.add("nsh_version.h", "#define MINI_NSH_VERSION \"" ++ manifest.version ++ "\"\n");
    const types = b.addUpdateSourceFiles();
    types.addBytesToSource(api.declarations, "types/nsh.d.ts");
    b.step("types", "Regenerate TypeScript declarations").dependOn(&types.step);
    const check_types = b.addCheckFile(b.path("types/nsh.d.ts"), .{ .expected_exact = api.declarations });
    check_types.setName("Check TypeScript declarations (run zig build types to update)");
    b.step("check-types", "Check generated TypeScript declarations").dependOn(&check_types.step);

    const tsan = b.option(bool, "tsan", "Instrument the native app and Apple shims with ThreadSanitizer") orelse false;
    const host = b.graph.host.result;
    // Keep local packages runnable on earlier Macs of the same architecture.
    // Zig's Darwin sanitizer runtime needs native system headers.
    const target = b.standardTargetOptions(.{ .default_target = if (host.os.tag == .macos and !tsan) .{
        .cpu_arch = host.cpu.arch,
        .cpu_model = .baseline,
        .os_tag = .macos,
        .os_version_min = .{ .semver = @import("src/cli/deployment.zig").floor },
    } else .{} });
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
        "Strip DWARF and macOS executable local symbols (default: true for ReleaseFast/ReleaseSmall)",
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
    const ios_sdk_opt = b.option(
        []const u8,
        "ios-sdk",
        "Path to iPhoneSimulator SDK (auto-detected via xcrun if omitted)",
    );

    const cargo_taffy = b.addSystemCommand(&.{
        "cargo",
        "build",
        "--release",
        "--offline",
        "--manifest-path",
        "vendor/taffy_ffi/Cargo.toml",
    });

    if (target.result.os.tag == .macos) {
        const min = target.result.os.version_range.semver.min;
        cargo_taffy.setEnvironmentVariable("MACOSX_DEPLOYMENT_TARGET", b.fmt("{d}.{d}.{d}", .{ min.major, min.minor, min.patch }));
    }

    // Isolated Apple ObjC shims archive compiled once in ReleaseFast + stripped
    // so Debug and ReleaseFast Zig builds share the same cached `.a`.
    const apple_shims_mod = b.createModule(.{
        .target = target,
        .optimize = .ReleaseFast,
        .strip = true,
        .link_libc = true,
    });
    apple_shims_mod.addIncludePath(b.path("src/platform/apple"));
    // A newer SDK can silently leave unguarded weak imports on older hosts.
    const objc_flags = [_][]const u8{ "-fobjc-arc", "-fblocks", "-Werror=unguarded-availability", "-Werror=unguarded-availability-new" };
    for ([_][]const u8{ "text_coretext.m", "macos_shim.m", "desktop.m" }) |file| {
        apple_shims_mod.addCSourceFile(.{
            .file = b.path(b.pathJoin(&.{ "src/platform/apple", file })),
            .flags = &([_][]const u8{ "-O2", "-Wall", "-Wextra" } ++ objc_flags),
        });
    }
    apple_shims_mod.addCSourceFile(.{
        .file = b.path("src/cli/deployment.c"),
        .flags = &.{ "-O2", "-Wall", "-Wextra", "-fblocks" },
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
    if (target.result.os.tag.isDarwin()) {
        quickjs_mod.linkFramework("CoreFoundation", .{});
        quickjs_mod.linkFramework("CoreGraphics", .{});
        quickjs_mod.linkFramework("CoreText", .{});
        quickjs_mod.addCSourceFile(.{ .file = b.path("src/platform/apple/font_names.c") });
    }
    if (target.result.os.tag == .macos) {
        quickjs_mod.linkFramework("ImageIO", .{});
        quickjs_mod.addCSourceFile(.{ .file = b.path("src/platform/apple/http.m"), .flags = &objc_flags });
        quickjs_mod.linkFramework("AVFoundation", .{});
        quickjs_mod.linkFramework("Network", .{});
        quickjs_mod.linkFramework("AudioToolbox", .{});
        quickjs_mod.linkFramework("Foundation", .{});
        quickjs_mod.addCSourceFile(.{ .file = b.path("src/platform/apple/fonts.m"), .flags = &objc_flags });
        quickjs_mod.addCSourceFile(.{ .file = b.path("src/platform/apple/audio.m"), .flags = &objc_flags });
        quickjs_mod.addCSourceFile(.{ .file = b.path("src/platform/apple/image_metadata.c") });
    }
    quickjs_mod.addIncludePath(b.path("vendor/quickjs"));
    quickjs_mod.addIncludePath(b.path("src/js"));
    quickjs_mod.addIncludePath(headers.getDirectory());
    const qjs_flags: []const []const u8 = &.{
        "-O2",
        "-D_GNU_SOURCE",
        "-DNDEBUG",
        "-Wno-unused-parameter",
        "-Wno-sign-compare",
        "-Wno-implicit-fallthrough",
        "-Wno-unused-function",
    };
    quickjs_mod.addCSourceFile(.{ .file = b.path("src/js/quickjs_engine.c"), .flags = qjs_flags });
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

    // Use the target's QuickJS sources and serializer on the build host.
    const compiler_mod = b.createModule(.{
        .root_source_file = b.path("src/js/compile_base.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .link_libc = true,
    });
    compiler_mod.addIncludePath(b.path("vendor/quickjs"));
    compiler_mod.addCSourceFile(.{ .file = b.path("src/js/compile_base.c") });
    if (target.result.os.tag == host.os.tag and target.result.cpu.arch == host.cpu.arch) {
        compiler_mod.linkLibrary(quickjs_lib);
    } else {
        for ([_][]const u8{ "quickjs.c", "dtoa.c", "libregexp.c", "libunicode.c" }) |file| {
            compiler_mod.addCSourceFile(.{ .file = b.path(b.pathJoin(&.{ "vendor/quickjs", file })), .flags = qjs_flags });
        }
    }
    const compiler = b.addExecutable(.{ .name = "compile-base", .root_module = compiler_mod });
    const generate_base = b.addRunArtifact(compiler);
    const base_code = generate_base.addOutputFileArg("nsh-base.qbc");

    const core_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip_opt,
        .link_libc = true,
    });
    core_mod.addAnonymousImport("base_code", .{ .root_source_file = base_code });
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
    test_mod.addAnonymousImport("base_code", .{ .root_source_file = base_code });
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
    test_step.dependOn(&check_types.step);

    // macOS executable (Engine thread + AppKit + CoreText + Taffy).
    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip_opt,
        .link_libc = true,
    });
    exe_mod.addImport("mini_nsh", core_mod);
    const cli_options = b.addOptions();
    cli_options.addOption([]const u8, "version", manifest.version);
    exe_mod.addOptions("cli_options", cli_options);
    linkMacosPlatform(exe_mod, apple_shims_lib);

    const embed_mod = b.createModule(.{
        .root_source_file = b.path("src/embed.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip_opt,
        .link_libc = true,
    });
    embed_mod.addImport("mini_nsh", core_mod);
    embed_mod.addCSourceFile(.{ .file = b.path("src/app_view.m"), .flags = &.{ "-O2", "-fobjc-arc", "-fblocks" } });
    linkMacosPlatform(embed_mod, apple_shims_lib);
    const embed = b.addLibrary(.{ .name = "mini_nsh", .linkage = .dynamic, .root_module = embed_mod });
    if (!skip_cargo) embed.step.dependOn(&cargo_taffy.step);
    embed.install_name = "@rpath/libmini_nsh.dylib";
    embed.installHeader(b.path("src/NSHAppView.h"), "NSHAppView.h");
    const install_embed = b.addInstallArtifact(embed, .{});
    b.step("embed", "Build the macOS NSHAppView library and header").dependOn(&install_embed.step);

    if (target.result.os.tag == .macos and !target.query.isNativeOs()) {
        // Zig skips native SDK discovery with an explicit deployment target.
        const sdk = std.mem.trim(u8, b.run(&.{ "xcrun", "--sdk", "macosx", "--show-sdk-path" }), " \t\r\n");
        for ([_]*std.Build.Module{ apple_shims_mod, quickjs_mod, exe_mod, embed_mod, test_mod }) |mod| {
            mod.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System/Library/Frameworks" }) });
            mod.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/include" }) });
            mod.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/lib" }) });
        }
    }

    if (tsan) {
        for ([_]*std.Build.Module{ apple_shims_mod, quickjs_mod, compiler_mod, core_mod, exe_mod, embed_mod, test_mod }) |mod| {
            mod.sanitize_thread = true;
        }
    }

    const exe = b.addExecutable(.{
        .name = "nz",
        .root_module = exe_mod,
    });
    if (!skip_cargo) {
        exe.step.dependOn(&cargo_taffy.step);
    }
    // Apple's strip rejects the __LLVM layout of Zig's debug linker.
    if (release_default_strip and strip_opt and target.result.os.tag == .macos and @import("builtin").os.tag == .macos) {
        // Zig suppresses DWARF but retains Mach-O local symbols. Strip a copy
        // for distribution, leaving the linker output and public exports intact.
        const strip = b.addSystemCommand(&.{ "xcrun", "strip", "-x", "-o" });
        const stripped = strip.addOutputFileArg("nz");
        strip.addFileArg(exe.getEmittedBin());
        b.getInstallStep().dependOn(&b.addInstallBinFile(stripped, "nz").step);
    } else {
        b.installArtifact(exe);
    }

    const run_exe = b.addRunArtifact(exe);
    run_exe.step.dependOn(b.getInstallStep());
    if (smoke_test) {
        run_exe.addArg("--smoke-test");
    }
    run_exe.addPassthruArgs();
    const run_step = b.step("run", "Build and run mini-nsh-zig macOS demo");
    run_step.dependOn(&run_exe.step);

    const smoke_exe = b.addRunArtifact(exe);
    smoke_exe.step.dependOn(b.getInstallStep());
    smoke_exe.addArg("--smoke-test");
    const smoke_step = b.step("smoke", "Run offscreen macOS AppKit/CoreText smoke test");
    smoke_step.dependOn(&smoke_exe.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig formatting across build.zig and src/");
    fmt_step.dependOn(&fmt_check.step);

    // Optional iOS Simulator (aarch64-apple-ios-sim) UIKit target: `zig build ios-sim`
    const ios_sim_step = b.step("ios-sim", "Build iOS Simulator (aarch64-apple-ios-sim) UIKit binary");
    const detected_ios_sdk: ?[]const u8 = ios_sdk_opt orelse blk: {
        var exit_code: u8 = 0;
        const raw = b.runAllowFail(&.{ "xcrun", "--sdk", "iphonesimulator", "--show-sdk-path" }, &exit_code, .ignore) catch break :blk null;
        if (exit_code != 0) break :blk null;
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        break :blk if (trimmed.len > 0) trimmed else null;
    };

    if (detected_ios_sdk) |sdk| {
        const ios_sim_target = b.resolveTargetQuery(.{
            .cpu_arch = .aarch64,
            .os_tag = .ios,
            .abi = .simulator,
            .os_version_min = .{ .semver = .{ .major = 16, .minor = 0, .patch = 0 } },
        });
        const sdk_frameworks: std.Build.LazyPath = .{ .cwd_relative = b.fmt("{s}/System/Library/Frameworks", .{sdk}) };
        const sdk_subframeworks: std.Build.LazyPath = .{ .cwd_relative = b.fmt("{s}/System/Library/SubFrameworks", .{sdk}) };
        const sdk_includes: std.Build.LazyPath = .{ .cwd_relative = b.fmt("{s}/usr/include", .{sdk}) };
        const sdk_libs: std.Build.LazyPath = .{ .cwd_relative = b.fmt("{s}/usr/lib", .{sdk}) };

        const cargo_taffy_ios = b.addSystemCommand(&.{
            "cargo",
            "build",
            "--release",
            "--offline",
            "--target",
            "aarch64-apple-ios-sim",
            "--manifest-path",
            "vendor/taffy_ffi/Cargo.toml",
        });

        const ios_shims_mod = b.createModule(.{
            .target = ios_sim_target,
            .optimize = .ReleaseFast,
            .strip = true,
            .link_libc = true,
        });
        ios_shims_mod.addIncludePath(b.path("src/platform/apple"));
        ios_shims_mod.addSystemFrameworkPath(sdk_frameworks);
        ios_shims_mod.addSystemFrameworkPath(sdk_subframeworks);
        ios_shims_mod.addSystemIncludePath(sdk_includes);
        ios_shims_mod.addCSourceFile(.{
            .file = b.path("src/platform/apple/text_coretext.m"),
            .flags = &.{ "-O2", "-Wall", "-Wextra", "-fobjc-arc", "-isysroot", sdk },
        });
        ios_shims_mod.addCSourceFile(.{
            .file = b.path("src/platform/apple/ios_shim.m"),
            .flags = &.{ "-O2", "-Wall", "-Wextra", "-fobjc-arc", "-isysroot", sdk },
        });
        const ios_shims_lib = b.addLibrary(.{
            .name = "mini_nsh_ios_shims",
            .linkage = .static,
            .root_module = ios_shims_mod,
        });

        const ios_qjs_mod = b.createModule(.{
            .target = ios_sim_target,
            .optimize = .ReleaseFast,
            .strip = true,
            .link_libc = true,
        });
        ios_qjs_mod.addIncludePath(b.path("vendor/quickjs"));
        ios_qjs_mod.addIncludePath(b.path("src/js"));
        ios_qjs_mod.addIncludePath(headers.getDirectory());
        ios_qjs_mod.addSystemFrameworkPath(sdk_frameworks);
        ios_qjs_mod.addSystemFrameworkPath(sdk_subframeworks);
        ios_qjs_mod.addSystemIncludePath(sdk_includes);
        const ios_qjs_flags: []const []const u8 = &.{
            "-O2",
            "-D_GNU_SOURCE",
            "-DNDEBUG",
            "-Wno-unused-parameter",
            "-Wno-sign-compare",
            "-Wno-implicit-fallthrough",
            "-Wno-unused-function",
            "-isysroot",
            sdk,
        };
        ios_qjs_mod.addCSourceFile(.{ .file = b.path("src/platform/apple/font_names.c"), .flags = &.{ "-isysroot", sdk } });
        ios_qjs_mod.addCSourceFile(.{ .file = b.path("src/js/quickjs_engine.c"), .flags = ios_qjs_flags });
        ios_qjs_mod.addCSourceFile(.{ .file = b.path("vendor/quickjs/dtoa.c"), .flags = ios_qjs_flags });
        ios_qjs_mod.addCSourceFile(.{ .file = b.path("vendor/quickjs/libregexp.c"), .flags = ios_qjs_flags });
        ios_qjs_mod.addCSourceFile(.{ .file = b.path("vendor/quickjs/libunicode.c"), .flags = ios_qjs_flags });
        ios_qjs_mod.addCSourceFile(.{
            .file = b.path("src/js/qjs_shim.c"),
            .flags = &.{ "-O2", "-Wall", "-Wextra", "-Wno-unused-parameter", "-isysroot", sdk },
        });
        const ios_qjs_lib = b.addLibrary(.{
            .name = "mini_nsh_quickjs_ios",
            .linkage = .static,
            .root_module = ios_qjs_mod,
        });

        const ios_core_mod = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = ios_sim_target,
            .optimize = optimize,
            .strip = strip_opt,
            .link_libc = true,
        });
        ios_core_mod.addAnonymousImport("base_code", .{ .root_source_file = base_code });
        ios_core_mod.addIncludePath(b.path("vendor/taffy_ffi/include"));
        ios_core_mod.addObjectFile(b.path("vendor/taffy_ffi/target/aarch64-apple-ios-sim/release/libtaffy_ffi.a"));
        ios_core_mod.linkLibrary(ios_qjs_lib);

        const ios_exe_mod = b.createModule(.{
            .root_source_file = b.path("src/ios_main.zig"),
            .target = ios_sim_target,
            .optimize = optimize,
            .strip = strip_opt,
            .link_libc = true,
        });
        ios_exe_mod.addImport("mini_nsh", ios_core_mod);
        ios_exe_mod.addAnonymousImport("showcase_tsx", .{
            .root_source_file = b.path("examples/Showcase.tsx"),
        });
        ios_exe_mod.addSystemFrameworkPath(sdk_frameworks);
        ios_exe_mod.addSystemFrameworkPath(sdk_subframeworks);
        ios_exe_mod.addSystemIncludePath(sdk_includes);
        ios_exe_mod.addLibraryPath(sdk_libs);
        ios_exe_mod.linkLibrary(ios_shims_lib);
        ios_exe_mod.linkFramework("Foundation", .{});
        ios_exe_mod.linkFramework("CoreFoundation", .{});
        ios_exe_mod.linkFramework("UIKit", .{});
        ios_exe_mod.linkFramework("QuartzCore", .{});
        ios_exe_mod.linkFramework("CoreGraphics", .{});
        ios_exe_mod.linkFramework("CoreText", .{});
        ios_exe_mod.linkSystemLibrary("objc", .{});

        const ios_exe = b.addExecutable(.{
            .name = "mini-nsh-ios-sim",
            .root_module = ios_exe_mod,
        });
        if (!skip_cargo) {
            ios_exe.step.dependOn(&cargo_taffy_ios.step);
        }
        const install_ios = b.addInstallArtifact(ios_exe, .{});
        ios_sim_step.dependOn(&install_ios.step);
    } else {
        const fail_ios = b.addFail("iPhoneSimulator SDK not found; install Xcode or pass -Dios-sdk=<path>");
        ios_sim_step.dependOn(&fail_ios.step);
    }
}
