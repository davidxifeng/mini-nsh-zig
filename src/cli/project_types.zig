//! Materialize editor inputs from the same compiled table as QuickJS.
//! The app owns tsconfig.json. Only files below .nsh are replaceable.
const std = @import("std");
const declarations = @import("mini_nsh").js.api.declarations;
const Dir = std.Io.Dir;

const base =
    \\{
    \\  "compilerOptions": {
    \\    "target": "ES2022",
    \\    "lib": ["ES2022", "ESNext.Disposable"],
    \\    "types": [],
    \\    "module": "ESNext",
    \\    "moduleResolution": "Bundler",
    \\    "resolveJsonModule": true,
    \\    "jsx": "react-jsx",
    \\    "jsxImportSource": "nsh",
    \\    "strict": true,
    \\    "noEmit": true,
    \\    "paths": {
    \\      "nsh": ["./types/nsh/index.d.ts"],
    \\      "nsh/jsx-runtime": ["./types/nsh/jsx-runtime.d.ts"]
;
const base_end =
    \\    }
    \\  },
    \\  "files": ["./types/nsh/index.d.ts", "./types/nsh/native.d.ts", "./types/nsh/globals.d.ts", "./types/nsh/tokens.d.ts", "./types/nsh/translations.d.ts"]
    \\}
    \\
;
const app =
    \\{
    \\  "extends": "./.nsh/tsconfig.json",
    \\  "include": ["**/*.ts", "**/*.tsx"]
    \\}
    \\
;

pub fn subdir(io: std.Io, parent: Dir, name: []const u8) !Dir {
    parent.createDir(io, name, .default_dir) catch |err| if (err != error.PathAlreadyExists) return err;
    return parent.openDir(io, name, .{ .follow_symlinks = false });
}

pub fn update(io: std.Io, dir: Dir, name: []const u8, data: []const u8) !void {
    const buf = try std.heap.page_allocator.alloc(u8, data.len + 1);
    defer std.heap.page_allocator.free(buf);
    if (dir.readFile(io, name, buf)) |old| {
        if (std.mem.eql(u8, old, data)) return;
    } else |err| if (err != error.FileNotFound) return err;
    var file = try dir.createFileAtomic(io, name, .{ .replace = true });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, data);
    try file.replace(io);
}

extern fn qjs_plugin_declarations(index: usize, specifier: *[*:0]const u8) ?[*:0]const u8;

pub fn generate(io: std.Io, path: []const u8, roots: []const []const u8, native_mode: enum { registered, preserve }) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const project = try @import("mini_nsh").js.project.projectDeclarations(arena.allocator(), io, path, roots);
    const root = try Dir.cwd().openDir(io, path, .{});
    defer root.close(io);
    const nsh = try subdir(io, root, ".nsh");
    defer nsh.close(io);
    const types = try subdir(io, nsh, "types");
    defer types.close(io);
    const module = try subdir(io, types, "nsh");
    defer module.close(io);
    switch (native_mode) {
        .preserve => {
            // Plain init never loads a project's native code. An empty plugin
            // registry therefore says nothing about the existing declarations.
            if (module.createFile(io, "native.d.ts", .{ .exclusive = true })) |file| {
                file.close(io);
            } else |err| if (err != error.PathAlreadyExists) return err;
        },
        .registered => {
            var native: std.ArrayList(u8) = .empty;
            var i: usize = 0;
            var specifier: [*:0]const u8 = undefined;
            const a = arena.allocator();
            while (qjs_plugin_declarations(i, &specifier)) |defs| : (i += 1) {
                // Match scripts/build_native.py. NSH descriptors supply the
                // module body. Its exports are ambient inside declare module.
                const exports = std.mem.span(defs);
                const body = if (std.mem.indexOf(u8, exports, "export declare ") != null)
                    try std.mem.replaceOwned(u8, a, exports, "export declare ", "export ")
                else
                    exports;
                try native.print(a, "declare module {f} {{\n{s}\n}}\n", .{ std.json.fmt(std.mem.span(specifier), .{}), std.mem.trimEnd(u8, body, "\n") });
            }
            try update(io, module, "native.d.ts", native.items);
        },
    }
    try update(io, module, "index.d.ts", declarations);
    try update(io, module, "tokens.d.ts", project.tokens);
    try update(io, module, "translations.d.ts", project.translations);
    try update(io, module, "jsx-runtime.d.ts", "export type { JSX } from \"nsh\";\n");
    try update(io, module, "globals.d.ts", "type BlobPart = NshBlobPart;\n");
    var config: std.ArrayList(u8) = .empty;
    const alloc = arena.allocator();
    try config.appendSlice(alloc, base);
    for (project.exports) |entry| {
        try config.print(alloc, ",\n      {f}: [{f}]", .{ std.json.fmt(entry.specifier, .{}), std.json.fmt(entry.file, .{}) });
    }
    try config.appendSlice(alloc, "\n" ++ base_end);
    try update(io, nsh, "tsconfig.json", config.items);

    root.access(io, "tsconfig.json", .{}) catch |err| {
        if (err != error.FileNotFound) return err;
        var file = try root.createFileAtomic(io, "tsconfig.json", .{});
        defer file.deinit(io);
        try file.file.writeStreamingAll(io, app);
        file.link(io) catch |e| if (e != error.PathAlreadyExists) return e;
    };
}
