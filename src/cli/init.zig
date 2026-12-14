const std = @import("std");
const Dir = std.Io.Dir;
const Str = []const u8;
const eq = std.mem.eql;

const app =
    \\import { mount, signal, Text, View } from "nsh";
    \\
    \\function App() {
    \\  const count = signal(0);
    \\  return <View class="flex-1 items-center justify-center gap-4 bg-background">
    \\    <Text class="text-3xl font-semibold text-foreground">{count()}</Text>
    \\    <View role="button" class="bg-primary px-5 py-3 rounded-xl"
    \\      onPress={() => count.update(c => c + 1)}>
    \\      <Text class="text-primary-foreground">Tap</Text>
    \\    </View>
    \\  </View>;
    \\}
    \\
    \\mount(App);
    \\
;

fn create(io: std.Io, dir: Dir, name: Str, bytes: Str) !void {
    var file = try dir.createFileAtomic(io, name, .{});
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, bytes);
    file.link(io) catch |err| if (err != error.PathAlreadyExists) return err;
}

pub fn run(init: std.process.Init, args: []const Str) !void {
    const a = init.arena.allocator();
    const io = init.io;
    var output: ?Str = null;
    var mixed = false;
    var display: ?Str = null;
    var id: ?Str = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (eq(u8, arg, "--help") or eq(u8, arg, "-h")) {
            std.debug.print("mini-nsh-zig init [dir] [--name name] [--id com.example.app] [--template ts|zig]\n", .{});
            return;
        }
        if (!std.mem.startsWith(u8, arg, "-") and output == null) {
            output = arg;
            continue;
        }
        i += 1;
        if (i == args.len) return error.MissingInitOption;
        if (eq(u8, arg, "--name")) display = args[i] else if (eq(u8, arg, "--id")) id = args[i] else if (eq(u8, arg, "--template")) {
            mixed = eq(u8, args[i], "zig") or eq(u8, args[i], "mixed");
            if (!mixed and !eq(u8, args[i], "ts")) return error.UnsupportedTemplate;
        } else return error.InvalidInitOption;
    }
    const dest = output orelse ".";
    const dir = try Dir.cwd().createDirPathOpen(io, dest, .{});
    defer dir.close(io);
    const root = try Dir.cwd().realPathFileAlloc(io, dest, a);
    const name = std.mem.trim(u8, display orelse std.fs.path.basename(root), " \t\r\n");
    if (name.len == 0) return error.EmptyName;
    var slug: std.ArrayList(u8) = .empty;
    for (name) |ch| if (std.ascii.isAlphanumeric(ch)) {
        try slug.append(a, std.ascii.toLower(ch));
    };
    const identifier = id orelse try std.fmt.allocPrint(a, "com.example.{s}", .{if (slug.items.len == 0) "app" else slug.items});
    try validateId(identifier);
    const data = try std.json.Stringify.valueAlloc(a, .{ .name = name, .id = identifier, .version = "1.0.0", .build = 1, .zig = if (mixed) @as(?Str, "native.zig") else null }, .{ .whitespace = .indent_2, .emit_null_optional_fields = false });
    if (mixed) {
        // A partially merged native template could execute pre-existing code.
        for ([_]Str{ "App.tsx", "nsh.json", "native.zig" }) |file| {
            if (dir.statFile(io, file, .{ .follow_symlinks = false })) |_| return error.TemplateConflict else |err| if (err != error.FileNotFound) return err;
        }
        try create(io, dir, "native.zig", @embedFile("native.zig"));
    }
    try create(io, dir, "nsh.json", try std.mem.concat(a, u8, &.{ data, "\n" }));
    const idx = comptime std.mem.indexOf(u8, app, "c => c + 1").?;
    const mixed_app = "import { increment } from \"app/native\";\n" ++ app[0..idx] ++ "increment" ++ app[idx + "c => c + 1".len ..];
    try create(io, dir, "App.tsx", if (mixed) mixed_app else app);
    try create(io, dir, ".gitignore", ".nsh/\n.zig-cache/\nzig-out/\n");
    if (mixed) _ = try @import("zig_extension.zig").prepare(init, try @import("entry.zig").resolve(init, root, false), false, false);
    try @import("project_types.zig").generate(io, root, &.{}, if (mixed) .registered else .preserve);
    std.debug.print("[init] {s}\n", .{root});
}

pub fn validateId(identifier: Str) !void {
    if (std.mem.indexOfScalar(u8, identifier, '.') == null) return error.InvalidIdentifier;
    var parts = std.mem.splitScalar(u8, identifier, '.');
    while (parts.next()) |part| {
        if (part.len == 0) return error.InvalidIdentifier;
        for (part) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-') return error.InvalidIdentifier;
    }
}
