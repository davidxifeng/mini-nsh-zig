//! Developer command. Runs before any JS engine, platform or UI setup.
const std = @import("std");
const typescript = @import("typescript.zig");
const Str = []const u8;
const mem = std.mem;

const Diagnostic = struct {
    code: Str,
    severity: enum { @"error", warning } = .@"error",
    source: Str = "tsc",
    file: ?Str = null,
    line: ?usize = null,
    column: ?usize = null,
    message: Str,

    fn parse(line: Str) ?Diagnostic {
        var d = Diagnostic{ .code = "", .message = "" };
        var body = line;
        if (!mem.startsWith(u8, line, "error ") and !mem.startsWith(u8, line, "warning ")) {
            const end = mem.indexOf(u8, line, "): ") orelse return null;
            const open = mem.lastIndexOfScalar(u8, line[0..end], '(') orelse return null;
            const comma = mem.indexOfScalarPos(u8, line, open + 1, ',') orelse return null;
            if (comma >= end) return null;
            d.file = line[0..open];
            d.line = std.fmt.parseInt(usize, line[open + 1 .. comma], 10) catch return null;
            d.column = std.fmt.parseInt(usize, mem.trim(u8, line[comma + 1 .. end], " "), 10) catch return null;
            body = line[end + 3 ..];
        }
        if (mem.startsWith(u8, body, "warning TS")) {
            d.severity = .warning;
            body = body[8..];
        } else if (mem.startsWith(u8, body, "error TS")) {
            body = body[6..];
        } else return null;
        const split = mem.indexOf(u8, body, ": ") orelse return null;
        d.code = body[0..split];
        d.message = body[split + 2 ..];
        return d;
    }
};

const Report = struct {
    arena: mem.Allocator,
    root: ?Str = null,
    errors: usize = 0,
    diagnostics: std.ArrayList(Diagnostic) = .empty,

    fn add(self: *Report, d: Diagnostic) !void {
        if (d.severity == .@"error") self.errors += 1;
        try self.diagnostics.append(self.arena, d);
    }

    fn collect(self: *Report, output: Str) !void {
        var start: usize = 0;
        while (start < output.len) {
            var end = mem.indexOfScalarPos(u8, output, start, '\n') orelse output.len;
            const line = output[start..end];
            start = end + 1;
            var d = Diagnostic.parse(line) orelse continue;
            const message_start = end - d.message.len;
            while (start < output.len and (output[start] == ' ' or output[start] == '\t')) {
                end = mem.indexOfScalarPos(u8, output, start, '\n') orelse output.len;
                start = end + 1;
            }
            d.message = mem.trimEnd(u8, output[message_start..end], "\r");
            try self.add(d);
        }
    }

    fn emit(self: Report, io: std.Io) !void {
        const json = try std.json.Stringify.valueAlloc(self.arena, .{
            .version = 1,
            .ok = self.errors == 0,
            .root = self.root,
            .errors = self.errors,
            .warnings = self.diagnostics.items.len - self.errors,
            .diagnostics = self.diagnostics.items,
        }, .{ .emit_null_optional_fields = false });
        const out = std.Io.File.stdout();
        try out.writeStreamingAll(io, json);
        try out.writeStreamingAll(io, "\n");
    }
};

const usage = "mini-nsh-zig check [entry|directory] [--dependency-root dir] [--tsc path] [--format human|json] [-- tsc-options...]";

pub fn run(init: std.process.Init, args: []const Str, comptime mode: enum { check, types }) !u8 {
    var roots: std.ArrayList(Str) = .empty;
    var dir: ?Str = null;
    var override: ?Str = null;
    var json = false;
    var extra: []const Str = &.{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (mem.eql(u8, arg, "--help") or mem.eql(u8, arg, "-h")) {
            std.debug.print("{s}\n", .{if (mode == .types) "mini-nsh-zig types [directory] [--dependency-root dir]" else usage});
            return 0;
        } else if (mode == .check and mem.eql(u8, arg, "--")) {
            extra = args[i + 1 ..];
            break;
        } else if (mem.eql(u8, arg, "--dependency-root")) {
            i += 1;
            if (i == args.len) return error.MissingCheckOption;
            try roots.append(init.arena.allocator(), args[i]);
        } else if (mode == .check and (mem.eql(u8, arg, "--tsc") or mem.eql(u8, arg, "--format"))) {
            i += 1;
            if (i == args.len) return error.MissingCheckOption;
            if (mem.eql(u8, arg, "--tsc")) {
                override = args[i];
            } else {
                json = mem.eql(u8, args[i], "json");
                if (!json and !mem.eql(u8, args[i], "human")) return error.InvalidCheckFormat;
            }
        } else if (dir == null and !mem.startsWith(u8, arg, "-")) {
            dir = arg;
        } else return error.InvalidCheckOption;
    }
    var report = Report{ .arena = init.arena.allocator() };
    execute(init, &report, dir orelse ".", roots.items, override, extra, json, mode == .types) catch |err| {
        if (mode == .types) return err;
        const message = try std.fmt.allocPrint(report.arena, "check {s} failed ({s})", .{ dir orelse ".", @errorName(err) });
        try report.add(.{ .source = "nsh", .code = "nsh-error", .message = message });
        if (!json) std.debug.print("{s}\n", .{message});
    };
    if (json) try report.emit(init.io);
    return if (report.errors == 0) 0 else 1;
}

fn execute(init: std.process.Init, report: *Report, path: Str, roots: []Str, override: ?Str, extra: []const Str, json: bool, comptime types_only: bool) !void {
    const a = report.arena;
    const root = try std.Io.Dir.cwd().realPathFileAlloc(init.io, path, a);
    report.root = root;
    const entry = try @import("entry.zig").resolve(init, path, true);
    report.root = entry.root;
    for (roots) |*dir| dir.* = try std.Io.Dir.cwd().realPathFileAlloc(init.io, dir.*, a);
    _ = try @import("zig_extension.zig").prepare(init, entry, false, false);
    try @import("project_types.zig").generate(init.io, entry.root, roots, .registered);
    if (types_only) return;
    const tsc = try typescript.resolve(init, override);
    var argv: std.ArrayList(Str) = .empty;
    try argv.appendSlice(a, &.{ tsc, "-p", "." });
    // Like nsh, keep TypeScript's incremental graph under .nsh unless
    // the caller chose an incremental policy or cache location.
    for (extra) |arg| {
        const key = arg[0 .. mem.indexOfScalar(u8, arg, '=') orelse arg.len];
        if (std.ascii.eqlIgnoreCase(key, "-i") or std.ascii.eqlIgnoreCase(key, "--incremental") or
            std.ascii.eqlIgnoreCase(key, "--tsBuildInfoFile")) break;
    } else try argv.appendSlice(a, &.{ "--incremental", "--tsBuildInfoFile", ".nsh/tsc.tsbuildinfo" });
    try argv.appendSlice(a, extra);
    try argv.append(a, "--noEmit");
    if (json) try argv.appendSlice(a, &.{ "--pretty", "false", "--locale", "en" });
    const result = try std.process.run(a, init.io, .{ .argv = argv.items, .cwd = .{ .path = entry.root } });
    if (!json) {
        std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
        if (!result.term.success()) return error.TypeCheckFailed;
        std.debug.print("Type check passed in {s}\n", .{entry.root});
        return;
    }
    try report.collect(result.stdout);
    try report.collect(result.stderr);
    if (!result.term.success() and report.errors == 0) {
        try report.add(.{ .code = "tsc", .message = try std.fmt.allocPrint(a, "tsc {f} {s}{s}", .{ result.term, result.stdout, result.stderr }) });
    }
}
