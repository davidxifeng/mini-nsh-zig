//! Immutable project assets. AppKit may still be applying an old mount when
//! the engine replaces its VM. Retain the store, never a pointer into the VM.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Asset = struct {
    bytes: []const u8,
    hash: u64,
};

// The engine owns the index. A mount can outlive the entry or the VM,
// so only the immutable payload crosses to the presentation thread.
pub const ImageCache = struct {
    const limit = 16 * 1024 * 1024;
    entries: std.StringHashMapUnmanaged(*Entry) = .empty,
    bytes: usize = 0,
    stamp: u64 = 0,

    pub const Entry = struct {
        refs: std.atomic.Value(usize) = .init(1),
        used: u64,
        size: [2]f64,
        asset: Asset,

        pub fn copy(alloc: Allocator, bytes: []const u8, size: [2]f64) !*Entry {
            if (bytes.len > 48 * 1024 * 1024) return error.ImageTooLarge;
            const entry = try alloc.create(Entry);
            errdefer alloc.destroy(entry);
            const data = try alloc.dupe(u8, bytes);
            entry.* = .{ .used = 0, .size = size, .asset = .{ .bytes = data, .hash = std.hash.Wyhash.hash(0, data) } };
            return entry;
        }

        pub fn retain(self: *Entry) *Entry {
            _ = self.refs.fetchAdd(1, .monotonic);
            return self;
        }

        pub fn release(self: *Entry, alloc: Allocator) void {
            if (self.refs.fetchSub(1, .acq_rel) != 1) return;
            alloc.free(self.asset.bytes);
            alloc.destroy(self);
        }
    };

    pub fn get(self: *ImageCache, url: []const u8) ?*Entry {
        const entry = self.entries.get(url) orelse return null;
        self.stamp += 1;
        entry.used = self.stamp;
        return entry;
    }

    pub fn put(self: *ImageCache, alloc: Allocator, url: []const u8, bytes: []const u8, size: [2]f64) !void {
        const cost = url.len + bytes.len;
        if (cost > limit or self.get(url) != null) return;
        const key = try alloc.dupe(u8, url);
        errdefer alloc.free(key);
        const entry = try Entry.copy(alloc, bytes, size);
        errdefer entry.release(alloc);
        while (self.bytes + cost > limit or self.entries.count() >= 128) {
            var it = self.entries.iterator();
            var oldest = it.next().?;
            while (it.next()) |item| {
                if (item.value_ptr.*.used < oldest.value_ptr.*.used) oldest = item;
            }
            const evicted = self.entries.fetchRemove(oldest.key_ptr.*).?;
            self.bytes -= evicted.key.len + evicted.value.asset.bytes.len;
            alloc.free(evicted.key);
            evicted.value.release(alloc);
        }
        self.stamp += 1;
        entry.used = self.stamp;
        try self.entries.put(alloc, key, entry);
        self.bytes += cost;
    }

    pub fn deinit(self: *ImageCache, alloc: Allocator) void {
        var it = self.entries.iterator();
        while (it.next()) |item| {
            alloc.free(item.key_ptr.*);
            item.value_ptr.*.release(alloc);
        }
        self.entries.deinit(alloc);
        self.* = .{};
    }
};

/// Immutable build metadata. These fields do not grant host permissions.
pub const native_index = "nsh:nativeModules";

pub const AppInfo = struct {
    id: ?[]const u8 = null,
    name: ?[]const u8 = null,
    version: ?[]const u8 = null,
    build: ?u64 = null,
    development: bool = true,
};

pub const Store = struct {
    pub const locale_limit = 16 * 1024 * 1024;
    pub const alias_prefix = "nsh:export/";
    i18n: ?[]const u8 = null,
    refs: std.atomic.Value(usize) = .init(1),
    alloc: Allocator,
    backing: []const u8,
    aliases: std.StringHashMapUnmanaged([]const u8) = .empty,
    desktop_bytes: []const u8 = "",
    desktop: ?std.json.Parsed(@import("desktop.zig").Rules) = null,
    file_rules: ?std.json.Parsed(@import("file_access.zig").Rules) = null,
    process_rules: ?std.json.Parsed(@import("process.zig").Rules) = null,
    network_config: ?std.json.Parsed(std.json.Value) = null,
    network: @import("network.zig").Rules = .{},
    audio: bool = false,
    home_dir: bool = false,
    host_rules: ?[]const u8 = null,
    status_bar: ?@import("status_bar.zig").Setting = null,
    app_info: ?std.json.Parsed(AppInfo) = null,
    links: ?std.json.Parsed(@import("links.zig").Claims) = null,
    utilities: ?std.json.Parsed(@import("theme.zig").Utilities) = null,
    theme: ?[]const u8 = null,
    appearance: ?[]const u8 = null,
    quit_mode: ?@import("desktop.zig").QuitMode = null,
    files: std.StringHashMapUnmanaged(Asset) = .empty,

    pub fn init(alloc: Allocator, bytes: []const u8) !*Store {
        const copy = try alloc.dupe(u8, bytes);
        errdefer alloc.free(copy);
        return initOwned(alloc, copy, 0);
    }

    /// Parse a suffix in place. Ownership of the entire allocation transfers
    /// only on success. Mount batches can outlive the archive's module index.
    pub fn initOwned(alloc: Allocator, backing: []const u8, offset: usize) !*Store {
        if (offset >= backing.len) return error.InvalidArchive;
        const store = try alloc.create(Store);
        errdefer alloc.destroy(store);
        store.* = .{ .alloc = alloc, .backing = backing };
        errdefer if (store.desktop) |rules| rules.deinit();
        errdefer if (store.utilities) |config| config.deinit();
        errdefer if (store.links) |claims| claims.deinit();
        errdefer if (store.app_info) |info| info.deinit();
        errdefer if (store.network_config) |config| config.deinit();
        errdefer if (store.file_rules) |rules| rules.deinit();
        errdefer if (store.process_rules) |rules| rules.deinit();
        errdefer store.files.deinit(alloc);
        errdefer store.aliases.deinit(alloc);
        var rest = store.backing[offset..];
        while (rest.len > 0) {
            if (rest.len < 8) return error.InvalidArchive;
            const n = std.mem.readInt(u32, rest[0..4], .little);
            const len = std.mem.readInt(u32, rest[4..8], .little);
            rest = rest[8..];
            if (n > rest.len or len > rest.len - n) return error.InvalidArchive;
            const name = rest[0..n];
            // Private project metadata lives outside the addressable asset namespace.
            if (std.mem.startsWith(u8, name, alias_prefix)) {
                const key = name[alias_prefix.len..];
                const target = rest[n..][0..len];
                if (key.len == 0 or target.len == 0 or store.aliases.contains(key) or
                    std.mem.indexOfScalar(u8, key, 0) != null or std.mem.indexOfScalar(u8, target, 0) != null)
                    return error.InvalidArchive;
                try store.aliases.put(alloc, key, target);
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:tailwind")) {
                if (store.utilities != null or len > 2 * 1024 * 1024) return error.InvalidArchive;
                const arena = try alloc.create(std.heap.ArenaAllocator);
                arena.* = .init(alloc);
                store.utilities = .{ .arena = arena, .value = .{} };
                store.utilities.?.value = @import("theme.zig").Utilities.init(arena.allocator(), rest[n..][0..len]) catch return error.InvalidArchive;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:i18n")) {
                const content = rest[n..][0..len];
                if (store.i18n != null or len == 0 or len > locale_limit or content[0] != '{' or
                    !try std.json.Scanner.validate(alloc, content)) return error.InvalidArchive;
                store.i18n = content;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:links")) {
                if (store.links != null or len > 2 * 1024 * 1024) return error.InvalidArchive;
                store.links = std.json.parseFromSlice(@import("links.zig").Claims, alloc, rest[n..][0..len], .{}) catch return error.InvalidArchive;
                store.links.?.value.validate() catch return error.InvalidArchive;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:statusBar")) {
                if (store.status_bar != null or len > 256) return error.InvalidArchive;
                const config = std.json.parseFromSlice(@import("status_bar.zig").Setting, alloc, rest[n..][0..len], .{}) catch return error.InvalidArchive;
                defer config.deinit();
                if (config.value.animated != null) return error.InvalidArchive;
                store.status_bar = config.value;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:appInfo")) {
                if (store.app_info != null or len > 2 * 1024 * 1024) return error.InvalidArchive;
                store.app_info = std.json.parseFromSlice(AppInfo, alloc, rest[n..][0..len], .{}) catch return error.InvalidArchive;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:quitMode")) {
                if (store.quit_mode != null) return error.InvalidArchive;
                store.quit_mode = std.meta.stringToEnum(@import("desktop.zig").QuitMode, rest[n..][0..len]) orelse return error.InvalidArchive;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:desktop")) {
                if (store.desktop != null or len > 1024 * 1024) return error.InvalidArchive;
                store.desktop = try std.json.parseFromSlice(@import("desktop.zig").Rules, alloc, rest[n..][0..len], .{});
                try store.desktop.?.value.validate();
                store.desktop_bytes = rest[n..][0..len];
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:fs")) {
                if (store.file_rules != null or len > 1024 * 1024) return error.InvalidArchive;
                store.file_rules = try std.json.parseFromSlice(@import("file_access.zig").Rules, alloc, rest[n..][0..len], .{});
                try store.file_rules.?.value.validate();
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:process")) {
                if (store.process_rules != null or len > 1024 * 1024) return error.InvalidArchive;
                store.process_rules = try std.json.parseFromSlice(@import("process.zig").Rules, alloc, rest[n..][0..len], .{});
                try store.process_rules.?.value.validate();
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:network")) {
                if (store.network_config != null or len > 1024 * 1024) return error.InvalidArchive;
                const config = try std.json.parseFromSlice(std.json.Value, alloc, rest[n..][0..len], .{});
                store.network_config = config;
                store.network = try @import("network.zig").Rules.parse(config.arena.allocator(), config.value);
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:audio")) {
                if (store.audio or !std.mem.eql(u8, rest[n..][0..len], "1")) return error.InvalidArchive;
                store.audio = true;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:homeDir")) {
                if (store.home_dir or !std.mem.eql(u8, rest[n..][0..len], "1")) return error.InvalidArchive;
                store.home_dir = true;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:host")) {
                if (store.host_rules != null) return error.InvalidArchive;
                const rules = rest[n..][0..len];
                var it = std.mem.splitScalar(u8, rules, '\n');
                while (it.next()) |rule| if (!@import("host.zig").validRule(rule)) return error.InvalidArchive;
                store.host_rules = rules;
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, native_index)) {
                // CLI companion metadata is opaque to the runtime. Embedders
                // must explicitly supply their own native module registry.
                rest = rest[n + len ..];
                continue;
            }
            if (std.mem.eql(u8, name, "nsh:theme") or std.mem.eql(u8, name, "nsh:appearance")) {
                const slot = if (std.mem.eql(u8, name, "nsh:theme")) &store.theme else &store.appearance;
                if (slot.* != null) return error.InvalidArchive;
                slot.* = rest[n..][0..len];
                rest = rest[n + len ..];
                continue;
            }
            if (!std.mem.startsWith(u8, name, "asset:/") or !std.unicode.utf8ValidateSlice(name) or
                std.mem.indexOfScalar(u8, name, 0) != null or store.files.contains(name)) return error.InvalidArchive;
            var parts = std.mem.splitScalar(u8, name[7..], '/');
            while (parts.next()) |part| {
                if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return error.InvalidArchive;
            }
            rest = rest[n..];
            const data = rest[0..len];
            try store.files.put(alloc, name, .{ .bytes = data, .hash = std.hash.Wyhash.hash(0, data) });
            rest = rest[len..];
        }
        return store;
    }

    // A project without a capabilities table is a standalone application.
    pub fn webAccess(self: *const Store, headless: bool) u8 {
        // View, synthetic input, page evaluation, additional runtime origin.
        const view: u8 = if (headless) 1 else 5;
        const rules = self.desktop orelse return view | 8;
        const web = rules.value.webview orelse return 0;
        var access = view;
        if (web.input and !headless) access |= 2;
        if (web.runtimeOrigin) access |= 8;
        return access;
    }

    pub fn allowsApplication(self: *const Store) bool {
        return if (self.desktop) |rules| rules.value.application else true;
    }

    pub fn image(self: *const Store, url: []const u8, scale: f32) ?Asset {
        return self.files.get(self.imageName(url, scale));
    }

    // Return the immutable archive key so sources and placeholders select
    // the same density without allocating path strings on every mount.
    pub fn imageName(self: *const Store, url: []const u8, scale: f32) []const u8 {
        if (!std.mem.startsWith(u8, url, "asset:/")) return url;
        var best = self.files.getKey(url) orelse return url;
        const ext = std.fs.path.extension(url);
        if (scale <= 1 or std.ascii.eqlIgnoreCase(ext, ".svg")) return best;
        const stem = url[0 .. url.len - ext.len];
        var buf: [std.fs.max_path_bytes + 32]u8 = undefined;
        for ([_]f32{ 1.5, 2, 3, 4 }) |ratio| {
            const variant = std.fmt.bufPrint(&buf, "{s}@{d}x{s}", .{ stem, ratio, ext }) catch break;
            best = self.files.getKey(variant) orelse continue;
            if (ratio >= scale) break;
        }
        return best;
    }

    pub fn retain(self: *Store) *Store {
        _ = self.refs.fetchAdd(1, .monotonic);
        return self;
    }

    pub fn release(self: *Store) void {
        if (self.refs.fetchSub(1, .acq_rel) != 1) return;
        if (self.desktop) |rules| rules.deinit();
        if (self.utilities) |config| config.deinit();
        if (self.links) |claims| claims.deinit();
        if (self.app_info) |info| info.deinit();
        if (self.network_config) |config| config.deinit();
        if (self.file_rules) |rules| rules.deinit();
        if (self.process_rules) |rules| rules.deinit();
        self.files.deinit(self.alloc);
        self.aliases.deinit(self.alloc);
        self.alloc.free(self.backing);
        self.alloc.destroy(self);
    }
};
