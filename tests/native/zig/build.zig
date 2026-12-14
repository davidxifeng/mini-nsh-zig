const std = @import("std");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sdk = b.createModule(.{ .root_source_file = b.path(".nsh/zig/sdk.zig") });
    const extension = b.createModule(.{
        .root_source_file = b.path("native.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "nsh", .module = sdk }},
    });
    b.installArtifact(b.addLibrary(.{ .name = "sample", .linkage = .dynamic, .root_module = extension }));
}
