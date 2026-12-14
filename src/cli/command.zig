const std = @import("std");
const Str = []const u8;

pub const Command = enum { run, dev };

pub fn help(arg: Str) bool {
    return std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h");
}

pub fn usage() void {
    std.debug.print(
        \\nz <command> [entry or directory] [options]
        \\  -V, --version  Print the installed CLI version
        \\  init    Create a TSX project without replacing existing files
        \\  dev     Run with live source reload and error recovery
        \\  run     Launch a project, source file or .nshbc archive
        \\  check   Check TypeScript and emit editor declarations
        \\  build   Validate imports and emit .nsh/out/App.nshbc
        \\  package Create a relocatable, signed macOS .app
        \\  types   Refresh the project's editor declarations
        \\
        \\Projects default to . and use nsh.json entry or App.tsx.
        \\run/dev: --target macos --release --trace --fps --name NAME
        \\         --window-size WxH --headless --native LIB --dependency-root DIR
        \\Headless dev runs one pass. --watch-editor drives live reload offscreen.
        \\
    , .{});
}
