//! Static ES module projects. QuickJS walks imports, Zig owns resolution, TSX
//! lowering, watch inputs and the portable names in the bytecode archive.
const std = @import("std");
const diag = @import("../core/diagnostic.zig");
const tsx = @import("../tsx/compiler.zig");
const Allocator = std.mem.Allocator;
const path = std.fs.path;
const cwd = std.Io.Dir.cwd;
const extensions = [_][]const u8{ ".tsx", ".ts", ".js" };
const assets = @import("assets.zig");
const theme = @import("../core/theme.zig");
const Store = @import("../core/assets.zig").Store;
const max_code = 16 * 1024 * 1024;
pub const max_bytes = 512 * 1024 * 1024;
const bundled = "NSHB\x03\x00\x00\x00";
const magic = "NSHB\x02\x00\x00\x00";

pub const base_code = @embedFile("base_code");

const ModuleKind = enum(c_int) { source, embedded, bytecode };

const Hooks = extern struct {
    ctx: *Graph,
    resolve: *const fn (*Graph, [*:0]const u8, [*:0]const u8) callconv(.c) ?[*:0]const u8 = Graph.resolve,
    load: *const fn (*Graph, [*:0]const u8, *usize, *ModuleKind) callconv(.c) ?[*]const u8 = Graph.load,
    save: ?*const fn (*Graph, [*:0]const u8, [*]const u8, usize) callconv(.c) c_int = null,
    issue: ?*const fn (*Graph, [*:0]const u8, [*:0]const u8, [*:0]const u8, [*:0]const u8) callconv(.c) void = null,
};
extern fn qjs_compile_project(hooks: *const Hooks, entry: [*:0]const u8, err: [*]u8, cap: usize) c_int;
extern fn qjs_rt_eval_project(rt: *anyopaque, hooks: *const Hooks, entry: [*:0]const u8, err: [*]u8, cap: usize) c_int;

/// Keep missing candidates too, so adding a module after a failed build retries it.
pub const Watch = struct {
    alloc: Allocator,
    files: std.StringHashMapUnmanaged(?i96) = .empty,

    pub fn deinit(self: *Watch) void {
        var it = self.files.keyIterator();
        while (it.next()) |key| self.alloc.free(key.*);
        self.files.deinit(self.alloc);
        self.files = .empty;
    }

    fn stamp(io: std.Io, file: []const u8) ?i96 {
        const stat = cwd().statFile(io, file, .{}) catch return null;
        return stat.mtime.nanoseconds;
    }

    pub fn record(self: *Watch, io: std.Io, file: []const u8) !void {
        if (self.files.contains(file)) return;
        const key = try self.alloc.dupe(u8, file);
        errdefer self.alloc.free(key);
        try self.files.put(self.alloc, key, stamp(io, file));
    }

    pub fn refresh(self: *Watch, io: std.Io) void {
        var it = self.files.iterator();
        while (it.next()) |e| e.value_ptr.* = stamp(io, e.key_ptr.*);
    }

    pub fn changed(self: *const Watch, io: std.Io) bool {
        var it = self.files.iterator();
        while (it.next()) |e| {
            if (stamp(io, e.key_ptr.*) != e.value_ptr.*) return true;
        }
        return false;
    }
};

const Source = struct {
    io: std.Io,
    root: []const u8,
    dependency_roots: []const []const u8,
    watch: ?*Watch,
    alloc: Allocator,
    report: *diag.Report,
    sources: ?*diag.Sources,
};

const Module = struct {
    name: [:0]const u8,
    source: ?[:0]const u8 = null,
    raw: []const u8 = &.{},
    embedded: bool = false,
    lowered: bool = false,
    bytes: []const u8 = &.{},
};

const Graph = struct {
    arena: Allocator,
    source: ?Source = null,
    mounts: std.StringHashMapUnmanaged([]const u8) = .empty,
    dependencies: ?std.json.Value = null,
    package_exports: std.StringHashMapUnmanaged(std.json.Value) = .empty,
    archive: ?*const Store = null,
    modules: std.StringArrayHashMapUnmanaged(Module) = .empty,
    failure: ?anyerror = null,
    issue_count: usize = 0,
    byte_count: usize = 0,
    asset_bytes: usize = 0,
    files: std.StringArrayHashMapUnmanaged([]const u8) = .empty,

    // Synthetic first component in portable module and asset names. It can
    // only be entered through the declared exports of a mounted package.
    const dep_prefix = "nsh-dep:";

    fn mountName(name: []const u8) ?[]const u8 {
        if (!std.mem.startsWith(u8, name, dep_prefix)) return null;
        return name[0 .. std.mem.indexOfScalar(u8, name, '/') orelse name.len];
    }

    fn packageRoot(self: *Graph, dir: []const u8) ![]const u8 {
        const local_root = try path.resolveAllocPosix(self.arena, &.{dir});
        if (mountName(local_root) != null) return error.OutsideProject;
        if (!outside(local_root)) return local_root;
        const src = self.source.?;
        if (src.dependency_roots.len == 0) return error.OutsideProject;
        const file = if (path.isAbsolutePosix(dir)) dir else try path.join(self.arena, &.{ src.root, dir });
        const real = try cwd().realPathFileAlloc(src.io, file, self.arena);
        for (src.dependency_roots, 0..) |allowed, index| {
            if (!std.mem.eql(u8, real, allowed)) continue;
            const mount = try std.fmt.allocPrint(self.arena, dep_prefix ++ "{d}", .{index});
            try self.mounts.put(self.arena, mount, allowed);
            return mount;
        }
        return error.OutsideProject;
    }

    fn resolveFile(self: *Graph, src: Source, name: []const u8) ![]const u8 {
        const mount = mountName(name);
        const root = if (mount) |m| self.mounts.get(m) orelse return error.OutsideProject else src.root;
        const relative = if (mount) |m| name[@min(name.len, m.len + 1)..] else name;
        const file = try path.join(self.arena, &.{ root, relative });
        if (src.watch) |w| try w.record(src.io, file);
        const real = try cwd().realPathFileAlloc(src.io, file, self.arena);
        if (!std.mem.startsWith(u8, real, root) or
            (root.len > 1 and (real.len <= root.len or real[root.len] != '/'))) return error.OutsideProject;
        return real;
    }

    pub fn readResource(self: *Graph, name: []const u8, limit: usize) ![]const u8 {
        const src = self.source orelse return error.FileNotFound;
        const real = try self.resolveFile(src, name);
        return cwd().readFileAlloc(src.io, real, self.arena, .limited(limit));
    }

    pub fn ship(self: *Graph, name: []const u8) !struct { url: []const u8, bytes: []const u8 } {
        const url = try std.mem.concat(self.arena, u8, &.{ "asset:/", name });
        if (self.files.get(url)) |bytes| return .{ .url = url, .bytes = bytes };
        const bytes = try self.readResource(name, max_bytes - self.asset_bytes);
        self.asset_bytes += 8 + url.len + bytes.len;
        if (self.asset_bytes > max_bytes) return error.ProjectTooLarge;
        try self.files.put(self.arena, url, bytes);
        return .{ .url = url, .bytes = bytes };
    }

    // Both forms go through the same token validation, declarations and
    // archive record. File references still use the project's read boundary.
    fn readTheme(self: *Graph, value: std.json.Value) ![]const u8 {
        return switch (value) {
            .string => |file| self.readResource(file, 1024 * 1024),
            .object => std.json.Stringify.valueAlloc(self.arena, value, .{}),
            else => error.InvalidTheme,
        };
    }

    extern fn nsh_pack_i18n([*]const u8, usize, *Graph, *const fn (*Graph, bool, [*]const u8, usize) callconv(.c) bool) bool;

    fn receiveLocales(self: *Graph, ok: bool, ptr: [*]const u8, len: usize) callconv(.c) bool {
        if (!ok) {
            self.source.?.report.append("locales: {s}", .{ptr[0..len]});
            return false;
        }
        if (len > Store.locale_limit) return false;
        const key = "nsh:i18n";
        const data = self.arena.dupe(u8, ptr[0..len]) catch return false;
        self.files.put(self.arena, key, data) catch return false;
        self.asset_bytes += 8 + key.len + len;
        return true;
    }

    fn packLocales(self: *Graph, locales: ?[]const []const u8, zones: []const []const u8) !void {
        if (@import("builtin").os.tag != .macos) return;
        const src = self.source.?;
        const folder = try path.join(self.arena, &.{ src.root, "locales" });
        if (src.watch) |w| try w.record(src.io, folder);
        var names: std.ArrayList([]const u8) = .empty;
        if (cwd().openDir(src.io, folder, .{ .iterate = true, .follow_symlinks = false })) |dir| {
            defer dir.close(src.io);
            var entries = try dir.walk(self.arena);
            defer entries.deinit();
            var remaining: u64 = Store.locale_limit;
            while (try entries.next(src.io)) |item| {
                if (item.kind == .sym_link) return error.OutsideProject;
                const file = try path.join(self.arena, &.{ folder, item.path });
                if (src.watch) |w| try w.record(src.io, file);
                if (item.kind != .file) continue;
                const ext = path.extension(item.basename);
                for ([_][]const u8{ ".yml", ".yaml", ".json", ".toml" }) |format| {
                    if (!std.mem.eql(u8, ext, format)) continue;
                    const stat = try item.dir.statFile(src.io, item.basename, .{ .follow_symlinks = false });
                    if (stat.kind != .file or stat.size > remaining) return error.ProjectTooLarge;
                    remaining -= stat.size;
                    try names.append(self.arena, file);
                    break;
                }
            }
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
        if (names.items.len == 0 and (locales == null or locales.?.len == 0) and zones.len == 0) return;
        const request = try std.json.Stringify.valueAlloc(self.arena, .{ folder, names.items, locales, zones }, .{});
        if (!nsh_pack_i18n(request.ptr, request.len, self, receiveLocales)) return error.InvalidLocales;
    }

    fn settings(self: *Graph, options: Options) !void {
        const development = options.development;
        const raw = self.readResource("nsh.json", 1024 * 1024) catch |err| switch (err) {
            error.FileNotFound => "{}",
            else => return err,
        };
        const Manifest = struct {
            id: std.json.Value = .null,
            name: std.json.Value = .null,
            version: std.json.Value = .null,
            build: std.json.Value = .null,
            locales: ?[]const []const u8 = null,
            timeZones: []const []const u8 = &.{},
            fileTypes: std.json.Value = .null,
            schemes: []const []const u8 = &.{},
            links: []const @import("../core/links.zig").Web = &.{},
            statusBar: std.json.Value = .null,
            tailwind: ?std.json.Value = null,
            theme: ?std.json.Value = null,
            capabilities: ?struct { application: bool = false, webview: ?std.json.Value = null, windows: ?std.json.Value = null, clipboard: bool = false, notifications: bool = false, picker: bool = false, openUrl: ?std.json.Value = null, process: ?@import("../core/process.zig").Rules = null, fs: ?@import("../core/file_access.zig").Rules = null, network: ?std.json.Value = null, homeDir: bool = false, audio: bool = false, host: ?std.json.Value = null } = null,
            application: std.json.Value = .{ .object = .empty },
            appearance: ?theme.Scheme = null,
            dependencies: ?std.json.Value = null,
        };
        const config = try std.json.parseFromSliceLeaky(Manifest, self.arena, manifestBytes(raw), .{ .ignore_unknown_fields = true });
        self.dependencies = config.dependencies;
        try self.packLocales(config.locales, config.timeZones);
        const documents = (try @import("../core/file_types.zig").parse(self.arena, config.fileTypes)).len != 0;
        if (documents or config.schemes.len != 0 or config.links.len != 0) {
            const claims = @import("../core/links.zig").Claims{ .documents = documents, .schemes = config.schemes, .links = config.links };
            try claims.validate();
            const data = try std.json.Stringify.valueAlloc(self.arena, claims, .{});
            try self.files.put(self.arena, "nsh:links", data);
            self.asset_bytes += 8 + "nsh:links".len + data.len;
        }
        if (@import("../core/status_bar.zig").Setting.manifest(config.statusBar)) |setting| {
            const data = try std.json.Stringify.valueAlloc(self.arena, setting, .{ .emit_null_optional_fields = false });
            try self.files.put(self.arena, "nsh:statusBar", data);
            self.asset_bytes += 8 + "nsh:statusBar".len + data.len;
        }
        var info = @import("../core/assets.zig").AppInfo{ .development = development };
        inline for (.{ "id", "name", "version" }) |field| {
            const item = @field(config, field);
            if (item == .string) @field(info, field) = item.string;
        }
        info.build = switch (config.build) {
            .integer => |i| std.math.cast(u64, i),
            .number_string => |n| std.fmt.parseInt(u64, n, 10) catch null,
            else => null,
        };
        if (options.app_info) |override| info = override;
        if (!development or info.id != null or info.name != null or info.version != null or info.build != null) {
            const data = try std.json.Stringify.valueAlloc(self.arena, info, .{});
            try self.files.put(self.arena, "nsh:appInfo", data);
            self.asset_bytes += 8 + "nsh:appInfo".len + data.len;
        }
        if (try @import("../core/desktop.zig").QuitMode.fromApplication(config.application)) |mode| {
            try self.files.put(self.arena, "nsh:quitMode", @tagName(mode));
            self.asset_bytes += 8 + "nsh:quitMode".len + @tagName(mode).len;
        }
        if (config.capabilities) |caps| {
            var rules = try @import("../core/desktop.zig").Rules.fromManifest(caps.clipboard, caps.picker, caps.openUrl, self.arena);
            rules.application = caps.application;
            rules.notifications = caps.notifications;
            if (caps.webview) |web| rules.webview = try @import("../core/desktop.zig").WebGrant.parse(self.arena, web);
            if (caps.windows) |windows| rules.windows = try @import("../core/desktop.zig").WindowGrant.parse(self.arena, windows);
            const bytes = try std.json.Stringify.valueAlloc(self.arena, rules, .{});
            try self.files.put(self.arena, "nsh:desktop", bytes);
            self.asset_bytes += 8 + "nsh:desktop".len + bytes.len;
        }
        if (config.capabilities) |caps| if (caps.fs) |rules| {
            try rules.validate();
            const bytes = try std.json.Stringify.valueAlloc(self.arena, rules, .{});
            try self.files.put(self.arena, "nsh:fs", bytes);
            self.asset_bytes += 8 + "nsh:fs".len + bytes.len;
        };
        if (config.capabilities) |caps| if (caps.process) |rules| {
            try rules.validate();
            const bytes = try std.json.Stringify.valueAlloc(self.arena, rules, .{});
            try self.files.put(self.arena, "nsh:process", bytes);
            self.asset_bytes += 8 + "nsh:process".len + bytes.len;
        };
        if (config.capabilities) |caps| if (caps.network) |network| {
            _ = try @import("../core/network.zig").Rules.parse(self.arena, network);
            const bytes = try std.json.Stringify.valueAlloc(self.arena, network, .{});
            try self.files.put(self.arena, "nsh:network", bytes);
            self.asset_bytes += 8 + "nsh:network".len + bytes.len;
        };
        if (config.capabilities) |caps| if (caps.audio) {
            try self.files.put(self.arena, "nsh:audio", "1");
            self.asset_bytes += 8 + "nsh:audio".len + 1;
        };
        if (config.capabilities) |caps| if (caps.homeDir) {
            try self.files.put(self.arena, "nsh:homeDir", "1");
            self.asset_bytes += 8 + "nsh:homeDir".len + 1;
        };
        if (config.capabilities) |caps| if (caps.host) |value| {
            var rules: std.ArrayList(u8) = .empty;
            switch (value) {
                .bool => if (value.bool) try rules.append(self.arena, '*'),
                .array => for (value.array.items) |rule| {
                    if (rule != .string or !@import("../core/host.zig").validRule(rule.string)) return error.InvalidHostCapability;
                    if (rules.items.len != 0) try rules.append(self.arena, '\n');
                    try rules.appendSlice(self.arena, rule.string);
                },
                else => return error.InvalidHostCapability,
            }
            if (rules.items.len != 0) {
                try self.files.put(self.arena, "nsh:host", rules.items);
                self.asset_bytes += 8 + "nsh:host".len + rules.items.len;
            }
        };
        if (config.tailwind) |value| {
            const bytes = try std.json.Stringify.valueAlloc(self.arena, value, .{});
            try self.files.put(self.arena, "nsh:tailwind", bytes);
            self.asset_bytes += 8 + "nsh:tailwind".len + bytes.len;
        }
        if (config.theme) |value| {
            const bytes = try self.readTheme(value);
            const file = if (value == .string) value.string else "nsh.json (theme)";
            var check = theme.Theme{};
            defer check.deinit();
            var bad: []const u8 = "";
            check.install(self.arena, bytes, &bad) catch |err| {
                self.source.?.report.append("{s}: {s} {s}", .{ file, @errorName(err), bad });
                return err;
            };
            try self.files.put(self.arena, "nsh:theme", bytes);
            self.asset_bytes += 8 + "nsh:theme".len + bytes.len;
        }
        if (config.appearance) |mode| {
            try self.files.put(self.arena, "nsh:appearance", @tagName(mode));
            self.asset_bytes += 8 + "nsh:appearance".len + @tagName(mode).len;
        }
    }

    fn addFile(self: *Graph, name: []const u8, lower: bool) ![:0]const u8 {
        if (self.modules.get(name)) |m| return m.name;
        const src = self.source orelse return error.FileNotFound;
        const real = try self.resolveFile(src, name);
        const raw = try cwd().readFileAllocOptions(src.io, real, self.arena, .limited(4 * 1024 * 1024), .of(u8), 0);
        var offset: usize = 0;
        var anchors: std.ArrayList(diag.Anchor) = .empty;
        const code = if (lower) blk: {
            const js = tsx.compileLocated(self.arena, raw, &offset, if (src.sources != null) &anchors else null) catch |err| {
                src.report.syntax(name, raw, offset, err);
                return err;
            };
            break :blk try self.arena.dupeSentinel(u8, js, 0);
        } else raw;
        if (src.sources) |sources| try sources.put(src.alloc, name, raw, lower, anchors.items);
        const key = try self.arena.dupeSentinel(u8, name, 0);
        try self.modules.put(self.arena, key, .{ .name = key, .source = code, .raw = raw, .lowered = lower });
        return key;
    }

    fn packageName(request: []const u8) []const u8 {
        const slash = std.mem.indexOfScalar(u8, request, '/') orelse request.len;
        const end = if (slash < request.len and request[0] == '@')
            std.mem.indexOfScalarPos(u8, request, slash + 1, '/') orelse request.len
        else
            slash;
        return request[0..end];
    }

    // Only read a package manifest when an import names that dependency.
    // Native modules need host registration. Never infer one from a Cargo
    // project or expose files that the package did not explicitly export.
    fn packageExport(self: *Graph, request: []const u8) ![:0]const u8 {
        if (self.archive) |store| {
            const target = store.aliases.get(request) orelse return error.UnsupportedModule;
            return (self.modules.get(target) orelse return error.InvalidArchive).name;
        }
        const deps = self.dependencies orelse return error.UnsupportedModule;
        if (deps != .object) return error.InvalidDependencies;
        const dep = deps.object.get(packageName(request)) orelse return error.UnsupportedModule;
        if (dep != .object) return error.UnsupportedModule;
        const dir = dep.object.get("path") orelse return error.UnsupportedModule;
        if (dir != .string or dir.string.len == 0) return error.InvalidDependencies;
        const key = try std.mem.concat(self.arena, u8, &.{ Store.alias_prefix, request });
        if (self.files.get(key)) |target| return self.modules.get(target).?.name;
        const root = try self.packageRoot(dir.string);
        const entries = try self.loadExports(root);
        const entry = entries.object.get(request) orelse return error.UnsupportedModule;
        const target = try self.local(try self.exportName(root, entry));
        self.asset_bytes += 8 + key.len + target.len;
        if (self.asset_bytes > max_bytes) return error.ProjectTooLarge;
        try self.files.put(self.arena, key, target);
        return target;
    }

    fn exportName(self: *Graph, root: []const u8, entry: std.json.Value) ![]const u8 {
        if (entry != .string or entry.string.len == 0) return error.InvalidExports;
        const file = try path.resolveAllocPosix(self.arena, &.{entry.string});
        if (outside(file)) return error.OutsideProject;
        return path.join(self.arena, &.{ root, file });
    }

    fn loadExports(self: *Graph, root: []const u8) !std.json.Value {
        if (self.package_exports.get(root)) |entries| return entries;
        const manifest = try path.join(self.arena, &.{ root, "nsh.json" });
        const raw = self.readResource(manifest, 1024 * 1024) catch |err| switch (err) {
            error.FileNotFound => return error.UnsupportedModule,
            else => return err,
        };
        const Package = struct { exports: ?std.json.Value = null };
        const config = try std.json.parseFromSliceLeaky(Package, self.arena, raw, .{ .ignore_unknown_fields = true });
        const entries = config.exports orelse return error.UnsupportedModule;
        if (entries != .object) return error.InvalidExports;
        try self.package_exports.put(self.arena, root, entries);
        return entries;
    }

    fn outside(name: []const u8) bool {
        return std.mem.startsWith(u8, name, "/") or std.mem.eql(u8, name, "..") or std.mem.startsWith(u8, name, "../");
    }

    fn lookup(self: *Graph, base: []const u8, request: []const u8) ![:0]const u8 {
        inline for (.{
            .{ "nsh/desktop", "desktop" },                .{ "nsh/base", "base" },                            .{ "nsh/keymap", "standard/keymap" },
            .{ "nsh/picker", "standard/picker" },         .{ "nsh/accessibility", "standard/accessibility" }, .{ "nsh/clipboard", "standard/clipboard" },
            .{ "nsh/device", "standard/device" },         .{ "fs/promises", "standard/fs" },                  .{ "path", "standard/path" },
            .{ "buffer", "standard/buffer" },             .{ "crypto", "standard/crypto" },                   .{ "os", "standard/os" },
            .{ "url", "standard/url" },                   .{ "net", "standard/net" },                         .{ "console", "standard/console" },
            .{ "process", "standard/process" },           .{ "websocket", "standard/websocket" },             .{ "nsh/mobile", "standard/mobile" },
            .{ "nsh/web", "standard/web" },               .{ "nsh/ios", "standard/ios" },                     .{ "nsh/android", "standard/android" },
            .{ "nsh/extensions", "standard/extensions" }, .{ "nsh/updater", "standard/updater" },             .{ "nsh/i18n", "standard/i18n" },
            .{ "nsh/base/plot", "plot" },                 .{ "zlib", "standard/zlib" },
        }) |spec| {
            const name = spec[0];
            const module = spec[1];
            if (std.mem.eql(u8, request, name)) {
                if (self.modules.get(request)) |m| return m.name;
                if (self.source == null) return error.FileNotFound;
                if (comptime std.mem.eql(u8, name, "nsh/base")) {
                    try self.accountModule(name, base_code.len);
                    try self.modules.put(self.arena, name, .{ .name = name, .bytes = base_code });
                    return name;
                }
                const code = if (comptime std.mem.eql(u8, name, "nsh/base/plot"))
                    @embedFile("classes.js") ++ @embedFile("component_host.js") ++ @embedFile("plot.js")
                else if (comptime std.mem.eql(u8, name, "nsh/desktop"))
                    @embedFile("menu.js") ++ @embedFile("desktop.js")
                else
                    @embedFile(module ++ ".js");
                try self.modules.put(self.arena, name, .{ .name = name, .source = code, .raw = code, .embedded = true });
                return name;
            }
        }
        if (!std.mem.startsWith(u8, request, "./") and !std.mem.startsWith(u8, request, "../")) return self.packageExport(request);
        const mount = mountName(base);
        const relative = if (mount) |m| base[@min(base.len, m.len + 1)..] else base;
        const name = try path.resolveAllocPosix(self.arena, &.{ path.dirnamePosix(relative) orelse ".", request });
        if (outside(name) or mountName(name) != null) return error.OutsideProject;
        return self.local(if (mount) |m| try path.join(self.arena, &.{ m, name }) else name);
    }

    fn local(self: *Graph, name: []const u8) ![:0]const u8 {
        if (assets.classify(name)) |kind| {
            if (self.modules.get(name)) |m| return m.name;
            if (self.source == null) return error.FileNotFound;
            const code = try assets.module(self, name, kind);
            const key = try self.arena.dupeSentinel(u8, name, 0);
            try self.modules.put(self.arena, key, .{ .name = key, .source = code });
            return key;
        }
        for (extensions) |ext| {
            if (std.mem.endsWith(u8, name, ext)) return self.addFile(name, !std.mem.eql(u8, ext, ".js"));
        }
        for ([_][]const u8{ "", "/index" }) |suffix| {
            for (extensions) |ext| {
                const candidate = try std.mem.concat(self.arena, u8, &.{ name, suffix, ext });
                return self.addFile(candidate, !std.mem.eql(u8, ext, ".js")) catch |err| switch (err) {
                    error.FileNotFound, error.NotDir => continue,
                    else => return err,
                };
            }
        }
        return error.FileNotFound;
    }

    fn resolve(self: *Graph, base: [*:0]const u8, request: [*:0]const u8) callconv(.c) ?[*:0]const u8 {
        const name = self.lookup(std.mem.span(base), std.mem.span(request)) catch |err| {
            self.failure = err;
            if (self.source) |src| {
                const from = std.mem.span(base);
                const specifier = std.mem.span(request);
                if (src.report.len == 0) {
                    if (self.modules.get(from)) |parent| {
                        if (tsx.importOffset(parent.raw, specifier)) |offset| {
                            src.report.append("Cannot resolve '{s}' from '{s}'\n", .{ specifier, from });
                            if (err == error.UnsupportedModule and packageName(specifier).len == specifier.len) {
                                if (self.dependencies) |deps| {
                                    if (deps == .object and deps.object.contains(specifier))
                                        src.report.append("Check the dependency's nsh.json exports. For a native module, load its adapter with --native <library> or the app's \"zig\" field.\n", .{});
                                }
                            }
                            src.report.syntax(from, parent.raw, offset, err);
                        }
                    }
                }
            }
            return null;
        };
        return name.ptr;
    }

    // Archive builds don't keep source maps. Reconstruct only the module
    // named in the syntax error, from the same in-memory input.
    fn explain(self: *Graph, msg: []const u8) void {
        const src = self.source.?;
        if (src.report.len != 0) return;
        if (src.sources) |sources| return src.report.exception(msg, sources);
        var files = diag.Sources{};
        for (self.modules.values()) |m| {
            if (std.mem.indexOf(u8, msg, m.name) == null) continue;
            const lowered = m.lowered;
            var anchors: std.ArrayList(diag.Anchor) = .empty;
            if (lowered) {
                var offset: usize = 0;
                _ = tsx.compileLocated(self.arena, m.raw, &offset, &anchors) catch continue;
            }
            files.files.put(self.arena, m.name, .{ .raw = m.raw, .lowered = lowered, .anchors = anchors.items }) catch break;
        }
        src.report.exception(msg, &files);
    }

    fn load(self: *Graph, name: [*:0]const u8, len: *usize, kind: *ModuleKind) callconv(.c) ?[*]const u8 {
        const m = self.modules.get(std.mem.span(name)) orelse return null;
        const data: []const u8 = m.source orelse m.bytes;
        len.* = data.len;
        kind.* = if (m.source == null) .bytecode else if (m.embedded) .embedded else .source;
        return data.ptr;
    }

    fn issue(self: *Graph, from: [*:0]const u8, module: [*:0]const u8, binding: [*:0]const u8, kind: [*:0]const u8) callconv(.c) void {
        self.issue_count += 1;
        std.debug.print("[imports] {s}: {s} export '{s}' from '{s}'\n", .{ from, kind, binding, module });
    }

    fn accountModule(self: *Graph, name: []const u8, size: usize) !void {
        self.byte_count += size + 8 + name.len;
        if (self.byte_count > max_code) return error.ProjectTooLarge;
    }

    fn save(self: *Graph, name: [*:0]const u8, bytes: [*]const u8, size: usize) callconv(.c) c_int {
        const m = self.modules.getPtr(std.mem.span(name)) orelse return -1;
        self.accountModule(m.name, size) catch |err| {
            self.failure = err;
            return -1;
        };
        m.bytes = self.arena.dupe(u8, bytes[0..size]) catch |err| {
            self.failure = err;
            return -1;
        };
        return 0;
    }
};

/// v1 remains the single-module format. v2 stores records in discovery order
/// (entry first): name length, bytecode length (u32 LE), name, bytecode.
pub fn compile(alloc: Allocator, io: std.Io, entry: []const u8, lower: bool, watch: ?*Watch) ![]u8 {
    return (Options{}).compile(alloc, io, entry, lower, watch);
}

pub fn build(alloc: Allocator, io: std.Io, entry: []const u8, lower: bool, watch: ?*Watch, sources: ?*diag.Sources, report: *diag.Report) ![]u8 {
    return (Options{}).build(alloc, io, entry, lower, watch, sources, report);
}

pub fn checkImports(alloc: Allocator, io: std.Io, entry: []const u8) !void {
    return (Options{}).checkImports(alloc, io, entry);
}

pub fn manifestBytes(bytes: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, bytes, "\xef\xbb\xbf")) bytes[3..] else bytes;
}

pub const native_index = @import("../core/assets.zig").native_index;
pub const Options = struct {
    native_modules: ?[]const u8 = null,
    /// Canonical directory of nsh.json when the CLI resolves a nested entry.
    root: ?[]const u8 = null,
    development: bool = true,
    validate_imports: bool = false,
    app_info: ?@import("../core/assets.zig").AppInfo = null,
    /// Exact canonical package directories granted by the embedding host.
    dependency_roots: []const []const u8 = &.{},

    pub fn compile(opts: Options, alloc: Allocator, io: std.Io, entry: []const u8, lower: bool, watch: ?*Watch) ![]u8 {
        var report = diag.Report{};
        return opts.build(alloc, io, entry, lower, watch, null, &report);
    }

    pub fn build(opts: Options, alloc: Allocator, io: std.Io, entry: []const u8, lower: bool, watch: ?*Watch, sources: ?*diag.Sources, report: *diag.Report) ![]u8 {
        return buildImpl(opts, alloc, io, entry, lower, watch, sources, report, false) catch |err| {
            if (report.len == 0) report.append("{s}: {s}", .{ entry, @errorName(err) });
            std.debug.print("[compile] {s}\n", .{report.text()});
            return err;
        };
    }

    pub fn checkImports(opts: Options, alloc: Allocator, io: std.Io, entry: []const u8) !void {
        var report = diag.Report{};
        _ = buildImpl(opts, alloc, io, entry, !std.mem.endsWith(u8, entry, ".js"), null, null, &report, true) catch |err| {
            if (report.len > 0) std.debug.print("[imports] {s}\n", .{report.text()});
            return err;
        };
    }
};

const TypeExport = struct { specifier: []const u8, file: []const u8 };

// An editor needs all declared exports before the first import. Reuse the
// loader's mount and symlink checks, without compiling dependency sources.
// Missing native-only packages have no TSX entry to declare.
fn typeExports(graph: *Graph, dependencies: ?std.json.Value) ![]const TypeExport {
    const deps = dependencies orelse return &.{};
    if (deps != .object) return &.{};
    var result: std.ArrayList(TypeExport) = .empty;
    var iter = deps.object.iterator();
    while (iter.next()) |dep| {
        if (dep.value_ptr.* != .object or std.mem.eql(u8, dep.key_ptr.*, "nsh")) continue;
        const dir = dep.value_ptr.object.get("path") orelse continue;
        if (dir != .string or dir.string.len == 0) continue;
        const root = graph.packageRoot(dir.string) catch |err| switch (err) {
            error.OutsideProject, error.FileNotFound => continue,
            else => return err,
        };
        const entries = graph.loadExports(root) catch |err| switch (err) {
            error.UnsupportedModule, error.InvalidExports, error.OutsideProject, error.NotDir => continue,
            else => return err,
        };
        var exports = entries.object.iterator();
        while (exports.next()) |entry| {
            const spec = entry.key_ptr.*;
            if (!std.mem.eql(u8, Graph.packageName(spec), dep.key_ptr.*) or
                std.mem.indexOfScalar(u8, spec, '*') != null) continue;
            const name = graph.exportName(root, entry.value_ptr.*) catch |err| switch (err) {
                error.InvalidExports, error.OutsideProject => continue,
                else => return err,
            };
            if (!std.mem.endsWith(u8, name, ".tsx") and !std.mem.endsWith(u8, name, ".ts")) continue;
            const real = graph.resolveFile(graph.source.?, name) catch |err| switch (err) {
                error.FileNotFound, error.OutsideProject => continue,
                else => return err,
            };
            try result.append(graph.arena, .{ .specifier = spec, .file = real });
        }
    }
    return result.items;
}

/// Use the bundler's bounded reads without linking or executing the project.
pub fn projectDeclarations(arena: Allocator, io: std.Io, dir: []const u8, roots: []const []const u8) !struct { tokens: []const u8, translations: []const u8, exports: []const TypeExport } {
    var report = diag.Report{};
    var graph = Graph{ .arena = arena, .source = .{
        .io = io,
        .root = try cwd().realPathFileAlloc(io, dir, arena),
        .dependency_roots = roots,
        .watch = null,
        .alloc = arena,
        .report = &report,
        .sources = null,
    } };
    var palette = theme.Theme{};
    defer palette.deinit();
    const raw = graph.readResource("nsh.json", 1024 * 1024) catch |err| switch (err) {
        error.FileNotFound => "{}",
        else => return err,
    };
    const config = try std.json.parseFromSliceLeaky(struct { theme: ?std.json.Value = null, dependencies: ?std.json.Value = null }, arena, manifestBytes(raw), .{ .ignore_unknown_fields = true });
    if (config.theme) |value| {
        const bytes = try graph.readTheme(value);
        var bad: []const u8 = "";
        try palette.install(arena, bytes, &bad);
    }
    // No Intl data is needed to infer translation keys and parameters.
    graph.packLocales(&.{}, &.{}) catch |err| switch (err) {
        error.InvalidLocales => {}, // Bundling reports malformed input.
        else => return err,
    };
    return .{
        .exports = try typeExports(&graph, config.dependencies),
        .tokens = try palette.declarations(arena),
        .translations = try @import("translations.zig").declarations(arena, graph.files.get("nsh:i18n")),
    };
}

fn buildImpl(opts: Options, alloc: Allocator, io: std.Io, entry: []const u8, lower: bool, watch: ?*Watch, sources: ?*diag.Sources, report: *diag.Report, check: bool) ![]u8 {
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();
    if (watch) |w| {
        w.deinit();
        try w.record(io, entry);
    }
    const root = opts.root orelse try cwd().realPathFileAlloc(io, path.dirname(entry) orelse ".", a);
    var graph = Graph{ .arena = a, .source = .{ .io = io, .root = root, .dependency_roots = opts.dependency_roots, .watch = watch, .alloc = alloc, .report = report, .sources = sources } };
    graph.settings(opts) catch |err| {
        if (report.len == 0) report.append("nsh.json: {s}", .{@errorName(err)});
        return err;
    };
    if (opts.native_modules) |index| {
        try graph.files.put(a, native_index, index);
        graph.asset_bytes += 8 + native_index.len + index.len;
    }
    const entry_name = if (opts.root != null) try path.relativeAllocPosix(a, root, root, entry) else path.basename(entry);
    const key = try graph.addFile(entry_name, lower);
    const hooks = Hooks{
        .ctx = &graph,
        .save = if (check) null else Graph.save,
        .issue = if (check or opts.validate_imports) Graph.issue else null,
    };
    var err: [4096]u8 = @splat(0);
    if (qjs_compile_project(&hooks, key.ptr, &err, err.len) != 0) {
        graph.explain(std.mem.sliceTo(&err, 0));
        return graph.failure orelse error.JsCompileFailed;
    }
    if (check or graph.issue_count > 0) {
        std.debug.print("[imports] {s}: {d} modules, {d} binding errors\n", .{ entry, graph.modules.count(), graph.issue_count });
        if (graph.issue_count > 0) return error.InvalidImports;
        return &.{};
    }
    const modules = graph.modules.values();
    if (modules.len == 1 and graph.files.count() == 0) return std.mem.concat(alloc, u8, &.{ "NSHB\x01\x00\x00\x00", modules[0].bytes });
    // v3 has an explicit module section length followed by independent
    // name/data records. A binary asset is never interpreted as bytecode.
    const has_assets = graph.files.count() != 0;
    const header: usize = if (has_assets) 12 else magic.len;
    const total = header + graph.byte_count + graph.asset_bytes;
    if (total > max_bytes or graph.byte_count + magic.len > max_code) return error.ProjectTooLarge;
    const out = try alloc.alloc(u8, total);
    @memcpy(out[0..magic.len], if (has_assets) bundled else magic);
    if (has_assets) std.mem.writeInt(u32, out[8..12], @intCast(graph.byte_count), .little);
    var pos = header;
    for (modules) |m| {
        std.mem.writeInt(u32, out[pos..][0..4], @intCast(m.name.len), .little);
        std.mem.writeInt(u32, out[pos + 4 ..][0..4], @intCast(m.bytes.len), .little);
        pos += 8;
        @memcpy(out[pos..][0..m.name.len], m.name);
        pos += m.name.len;
        @memcpy(out[pos..][0..m.bytes.len], m.bytes);
        pos += m.bytes.len;
    }
    for (graph.files.keys(), graph.files.values()) |name, data| {
        std.mem.writeInt(u32, out[pos..][0..4], @intCast(name.len), .little);
        std.mem.writeInt(u32, out[pos + 4 ..][0..4], @intCast(data.len), .little);
        pos += 8;
        @memcpy(out[pos..][0..name.len], name);
        pos += name.len;
        @memcpy(out[pos..][0..data.len], data);
        pos += data.len;
    }
    std.debug.assert(pos == total);
    return out;
}

/// Borrow asset slices from a freshly compiled NSHB without loading a VM
/// or copying potentially large model files into a second asset store.
pub fn visitResources(bytes: []const u8, visitor: anytype) !void {
    if (!std.mem.startsWith(u8, bytes, bundled)) return;
    if (bytes.len < 12) return error.InvalidArchive;
    const code_len = std.mem.readInt(u32, bytes[8..12], .little);
    if (code_len > bytes.len - 12) return error.InvalidArchive;
    var rest = bytes[12 + @as(usize, code_len) ..];
    while (rest.len != 0) {
        if (rest.len < 8) return error.InvalidArchive;
        const n: usize = std.mem.readInt(u32, rest[0..4], .little);
        const len: usize = std.mem.readInt(u32, rest[4..8], .little);
        rest = rest[8..];
        if (n + len > rest.len) return error.InvalidArchive;
        try visitor.resource(rest[0..n], rest[n..][0..len]);
        rest = rest[n + len ..];
    }
}

pub fn isProject(bytes: []const u8) bool {
    return std.mem.startsWith(u8, bytes, magic) or std.mem.startsWith(u8, bytes, bundled);
}

/// Parsed once per build. JS objects, the scratch resolver and the
/// theme are local to each evaluation. Modules and assets are immutable.
const Index = struct {
    arena: std.heap.ArenaAllocator,
    modules: std.StringArrayHashMapUnmanaged(Module),
    store: ?*Store,

    fn parse(alloc: Allocator, bytes: []const u8, owned: bool) !Index {
        var arena = std.heap.ArenaAllocator.init(alloc);
        errdefer arena.deinit();
        const a = arena.allocator();
        var modules: std.StringArrayHashMapUnmanaged(Module) = .empty;
        var asset_offset: ?usize = null;
        if (!isProject(bytes) or bytes.len > max_bytes) return error.InvalidArchive;
        var rest = bytes[magic.len..];
        if (std.mem.startsWith(u8, bytes, bundled)) {
            if (rest.len < 4) return error.InvalidArchive;
            const code_len = std.mem.readInt(u32, rest[0..4], .little);
            rest = rest[4..];
            if (code_len > max_code - magic.len or code_len > rest.len) return error.InvalidArchive;
            asset_offset = bytes.len - rest.len + code_len;
            rest = rest[0..code_len];
        } else if (bytes.len > max_code) return error.InvalidArchive;
        while (rest.len != 0) {
            if (rest.len < 8) return error.InvalidArchive;
            const n = std.mem.readInt(u32, rest[0..4], .little);
            const size = std.mem.readInt(u32, rest[4..8], .little);
            rest = rest[8..];
            if (n == 0 or n > rest.len or size == 0 or size > rest.len - n or
                std.mem.indexOfScalar(u8, rest[0..n], 0) != null or modules.contains(rest[0..n])) return error.InvalidArchive;
            const name = try a.dupeSentinel(u8, rest[0..n], 0);
            rest = rest[n..];
            try modules.put(a, name, .{ .name = name, .bytes = rest[0..size] });
            rest = rest[size..];
        }
        if (modules.count() == 0) return error.InvalidArchive;
        const store = if (asset_offset) |offset|
            if (owned) try Store.initOwned(alloc, bytes, offset) else try Store.init(alloc, bytes[offset..])
        else
            null;
        return .{ .arena = arena, .modules = modules, .store = store };
    }

    fn deinit(self: *Index) void {
        if (self.store) |store| store.release();
        self.arena.deinit();
    }

    fn evaluate(self: *const Index, alloc: Allocator, rt: *anyopaque, err: []u8, core: *@import("../core/core.zig").Core) !void {
        var scratch = std.heap.ArenaAllocator.init(alloc);
        defer scratch.deinit();
        // With source == null the resolver only reads the module map.
        var graph = Graph{ .arena = scratch.allocator(), .modules = self.modules };
        if (self.store) |store| {
            const next = store.retain();
            errdefer next.release();
            if (next.appearance) |mode| {
                const scheme = std.meta.stringToEnum(theme.Scheme, mode) orelse return error.InvalidArchive;
                core.scheme = scheme;
                if (scheme != .system) core.theme.dark = scheme == .dark;
            }
            if (next.theme) |bytes_json| {
                var bad: []const u8 = "";
                defer alloc.free(bad);
                try core.theme.install(alloc, bytes_json, &bad);
            }
            core.theme.utilities = if (next.utilities) |*cfg| &cfg.value else &.{};
            if (core.assets) |old| old.release();
            if (next.status_bar) |setting| {
                core.status_bars.base = setting;
                core.status_bars.dirty = true;
            }
            core.assets = next;
            graph.archive = next;
        }
        const hooks = Hooks{ .ctx = &graph };
        if (qjs_rt_eval_project(rt, &hooks, graph.modules.values()[0].name.ptr, err.ptr, err.len) != 0) {
            return error.JsEvalFailed;
        }
    }
};

/// Takes the allocation returned by compile or readFileAlloc. First use
/// indexes on the engine thread. Join all users before calling deinit.
pub const Archive = struct {
    alloc: Allocator,
    bytes: []const u8,
    index: ?Index = null,
    mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,

    /// Consumes bytes even if allocation fails.
    pub fn createOwned(alloc: Allocator, bytes: []const u8) !*Archive {
        errdefer alloc.free(bytes);
        const self = try alloc.create(Archive);
        self.* = .{ .alloc = alloc, .bytes = bytes };
        return self;
    }

    pub fn destroy(self: *Archive) void {
        if (self.index == null or self.index.?.store == null) self.alloc.free(self.bytes);
        if (self.index) |*index| index.deinit();
        _ = std.c.pthread_mutex_destroy(&self.mu);
        self.alloc.destroy(self);
    }

    fn getIndex(self: *Archive) !*const Index {
        _ = std.c.pthread_mutex_lock(&self.mu);
        defer _ = std.c.pthread_mutex_unlock(&self.mu);
        if (self.index == null) self.index = try Index.parse(self.alloc, self.bytes, true);
        return &self.index.?;
    }

    pub fn evaluate(self: *Archive, rt: *anyopaque, err: []u8, core: *@import("../core/core.zig").Core) !void {
        const index = try self.getIndex();
        try index.evaluate(self.alloc, rt, err, core);
    }
};

/// Borrowed archives may be released as soon as this returns. Only their
/// asset section must be copied for the lifetime of the mounted UI.
pub fn eval(alloc: Allocator, rt: *anyopaque, bytes: []const u8, err: []u8, core: *@import("../core/core.zig").Core) !void {
    var index = try Index.parse(alloc, bytes, false);
    defer index.deinit();
    try index.evaluate(alloc, rt, err, core);
}
