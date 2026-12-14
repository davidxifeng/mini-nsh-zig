//! macOS packaging uses only the installed executable and system tools.
//! Publish by exclusive rename after signing all nested code and verifying it.
const std = @import("std");
const mini = @import("mini_nsh");
const Entry = @import("entry.zig");
const deployment = @import("deployment.zig");
const bundle = @import("bundle.zig");
const Dir = std.Io.Dir;
const Str = []const u8;
const path = std.fs.path;
const eq = std.mem.eql;
const AppInfo = mini.core.assets.AppInfo;
const fmt = std.fmt.allocPrint;

pub const Options = struct {
    name: ?Str = null,
    id: ?Str = null,
    version: ?Str = null,
    build: ?u64 = null,
    identity: Str = "-",
    bridge: ?Str = null,
    microphone: ?Str = null,
    window: ?@import("../js_launch.zig").Options = null,

    pub fn parse(o: *Options, a: std.mem.Allocator, arg: Str, value: Str) !void {
        if (eq(u8, arg, "--name")) o.name = value else if (eq(u8, arg, "--id")) o.id = value else if (eq(u8, arg, "--build")) {
            o.build = try std.fmt.parseInt(u64, value, 10);
        } else if (eq(u8, arg, "--app-version")) o.version = value else if (eq(u8, arg, "--sign")) o.identity = value else if (eq(u8, arg, "--zig-lib")) {
            o.bridge = value;
        } else if (eq(u8, arg, "--microphone")) o.microphone = value else if (eq(u8, arg, "--app-window")) {
            const w = try std.json.parseFromSliceLeaky(@import("../js_launch.zig").Options, a, value, .{});
            for ([_]Str{ w.module, w.name, w.channel, w.flag }) |s| if (s.len == 0 or std.mem.indexOfScalar(u8, s, 0) != null) return error.InvalidWindowOptions;
            if (w.width == 0 or w.height == 0) return error.InvalidWindowOptions;
            o.window = w;
        } else return error.InvalidPackageOption;
    }

    pub fn metadata(o: Options, m: Entry.Manifest, development: bool) !AppInfo {
        const name = o.name orelse m.name orelse return error.MissingAppName;
        if (std.mem.trim(u8, name, " \r\n\t").len == 0 or std.mem.indexOfAny(u8, name, "\x00/") != null) return error.InvalidName;
        const id = o.id orelse m.id orelse return error.MissingBundleIdentifier;
        try @import("init.zig").validateId(id);
        const version = o.version orelse m.version orelse "1.0";
        if (std.mem.countScalar(u8, version, '.') > 2) return error.InvalidVersion;
        var parts = std.mem.splitScalar(u8, version, '.');
        while (parts.next()) |part| {
            if (part.len == 0) return error.InvalidVersion;
            for (part) |ch| if (!std.ascii.isDigit(ch)) return error.InvalidVersion;
        }
        return .{ .id = id, .name = name, .version = version, .build = o.build orelse m.build orelse 1, .development = development };
    }
};

const Resources = struct {
    io: std.Io,
    a: std.mem.Allocator,
    dir: Dir,
    sounds: bool,
    locales: ?[]const Str,

    pub fn resource(r: *Resources, name: Str, bytes: Str) !void {
        if (eq(u8, name, "nsh:i18n") and r.locales == null) {
            const data = try std.json.parseFromSliceLeaky(std.json.Value, r.a, bytes, .{});
            if (data.object.get("translations")) |obj| r.locales = obj.object.keys();
        }
        if (!r.sounds or !std.mem.startsWith(u8, name, "asset:/")) return;
        for ([_]Str{ ".aif", ".aiff", ".wav", ".caf" }) |ext| {
            if (std.ascii.endsWithIgnoreCase(name, ext)) {
                var file = try r.dir.createFile(r.io, path.basename(name), .{ .exclusive = true });
                defer file.close(r.io);
                try file.writeStreamingAll(r.io, bytes);
                break;
            }
        }
    }
};

fn tool(init: std.process.Init, argv: []const Str) !void {
    const result = try std.process.run(init.arena.allocator(), init.io, .{ .argv = argv });
    if (!result.term.success()) {
        std.debug.print("{s}: {s}{s}\n", .{ argv[0], result.stderr, result.stdout });
        return error.PackageToolFailed;
    }
}

pub fn publish(init: std.process.Init, entry: Entry, options: Options, info: AppInfo, dest: Str, libs: []const Str, bytes: Str) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const cwd = Dir.cwd();
    const name = info.name.?;
    const output = if (std.mem.endsWith(u8, dest, ".app")) dest else try path.join(a, &.{ dest, try fmt(a, "{s}.app", .{name}) });
    const parent = path.dirname(output) orelse ".";
    try cwd.createDirPath(io, parent);
    if (cwd.statFile(io, output, .{ .follow_symlinks = false })) |_| {
        std.debug.print("package requires a new .app path: {s}\n", .{output});
        return error.PathAlreadyExists;
    } else |err| if (err != error.FileNotFound) return err;
    var nonce: [12]u8 = undefined;
    io.random(&nonce);
    const stage = try path.join(a, &.{ try cwd.realPathFileAlloc(io, parent, a), try fmt(a, ".mini-{s}.app", .{std.fmt.bytesToHex(nonce, .lower)}) });
    try cwd.createDir(io, stage, .fromMode(0o700));
    errdefer cwd.deleteTree(io, stage) catch {};
    const app = try cwd.openDir(io, stage, .{});
    defer app.close(io);
    const dir = try app.createDirPathOpen(io, "Contents/Resources", .{});
    defer dir.close(io);
    try cwd.copyFile(try std.process.executablePathAlloc(io, a), app, "Contents/MacOS/mini-nsh-app", io, .{ .make_path = true, .permissions = .fromMode(0o755) });
    const config = bundle.Config{
        .identifier = info.id.?,
        .name = name,
        .window = options.window,
        .adapters = std.math.cast(u8, libs.len) orelse return error.TooManyModules,
        .bridge = options.bridge != null,
    };
    try dir.writeFile(io, .{ .sub_path = "Runtime.json", .data = try std.json.Stringify.valueAlloc(a, config, .{}) });
    try dir.writeFile(io, .{ .sub_path = "App.nshbc", .data = bytes });
    const m = entry.manifest;
    var resources = Resources{ .a = a, .io = io, .dir = dir, .locales = m.locales, .sounds = if (m.capabilities) |c| c.notifications else true };
    try mini.js.project.visitResources(bytes, &resources);
    const version = m.macos.infoPlist.LSMinimumSystemVersion;
    const explicit = version != null;
    var minimum = try deployment.requested(version);
    try deployment.include(io, app, "Contents/MacOS/mini-nsh-app", false, &minimum, explicit);
    const sign = "/usr/bin/codesign";
    for (0..libs.len + @as(usize, @intFromBool(config.bridge))) |i| {
        const lib = if (i == libs.len) options.bridge.? else libs[i];
        const filename = if (i == libs.len) "bridge.dylib" else try fmt(a, "adapter-{d}.dylib", .{i});
        const to = try path.join(a, &.{ stage, "Contents/Frameworks", filename });
        try cwd.copyFile(lib, cwd, to, io, .{ .make_path = true, .permissions = .fromMode(0o755) });
        try deployment.include(io, cwd, to, true, &minimum, explicit);
        try tool(init, &.{ sign, "--force", "--sign", options.identity, to });
    }
    const Document = struct {
        CFBundleTypeName: Str,
        CFBundleTypeRole: Str,
        CFBundleTypeExtensions: ?[]const Str,
        CFBundleTypeMIMETypes: ?[]const Str,
        LSItemContentTypes: ?[]const Str,
        LSHandlerRank: Str = "Alternate",
    };
    const kinds = try mini.core.file_types.parse(a, m.fileTypes);
    const docs = try a.alloc(Document, kinds.len);
    for (kinds, docs) |kind, *doc| doc.* = .{
        .CFBundleTypeName = kind.name,
        .CFBundleTypeRole = if (kind.editor) "Editor" else "Viewer",
        .CFBundleTypeExtensions = if (kind.extensions.len == 0) null else kind.extensions,
        .CFBundleTypeMIMETypes = if (kind.mime_types.len == 0) null else kind.mime_types,
        .LSItemContentTypes = if (kind.content_types.len == 0) null else kind.content_types,
    };
    const Url = struct { CFBundleURLName: Str, CFBundleURLSchemes: []const Str };
    const urls = [_]Url{.{ .CFBundleURLName = config.identifier, .CFBundleURLSchemes = m.schemes }};
    const plist = try std.json.Stringify.valueAlloc(a, .{
        .CFBundleDevelopmentRegion = "en",
        .CFBundleName = name,
        .CFBundleDisplayName = name,
        .CFBundleIdentifier = config.identifier,
        .CFBundleExecutable = "mini-nsh-app",
        .CFBundleInfoDictionaryVersion = "6.0",
        .CFBundlePackageType = "APPL",
        .CFBundleShortVersionString = info.version.?,
        .CFBundleVersion = try fmt(a, "{d}", .{info.build.?}),
        .LSMinimumSystemVersion = try deployment.string(a, minimum),
        .NSHighResolutionCapable = true,
        .NSPrincipalClass = "NSApplication",
        .CFBundleLocalizations = resources.locales,
        .NSMicrophoneUsageDescription = options.microphone,
        .CFBundleDocumentTypes = if (docs.len == 0) null else @as(?[]const Document, docs),
        .CFBundleURLTypes = if (m.schemes.len != 0) @as(?[]const Url, &urls) else null,
    }, .{ .emit_null_optional_fields = false });
    try app.writeFile(io, .{ .sub_path = "Contents/Info.plist", .data = plist });
    try tool(init, &.{ "/usr/bin/plutil", "-convert", "xml1", try path.join(a, &.{ stage, "Contents/Info.plist" }) });
    try app.setPermissions(io, .fromMode(0o755));
    try tool(init, &.{ sign, "--force", "--sign", options.identity, stage });
    try tool(init, &.{ sign, "--verify", "--deep", "--strict", stage });
    try cwd.renamePreserve(stage, cwd, output, io);
    std.debug.print("[package] {s}\n", .{output});
}
