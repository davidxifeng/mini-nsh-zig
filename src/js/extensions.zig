const std = @import("std");

pub const Info = struct {
    id: []const u8,
    version: []const u8,
    build: u64,
    api: []const u8,
    state: enum { running, trial, failed, incompatible } = .running,

    fn byId(_: void, a: Info, b: Info) bool {
        return std.mem.lessThan(u8, a.id, b.id);
    }
};

pub const Package = struct {
    info: Info,
    source: ?[]const u8 = null,
};

/// Host-selected, verified modules. Never use an import name as a file path.
/// Own the source until VM teardown, parse it only on first activation.
pub const Registry = struct {
    arena: std.heap.ArenaAllocator,
    list: [:0]const u8,
    chunks: std.StringHashMapUnmanaged(?[:0]const u8) = .empty,

    pub fn init(alloc: std.mem.Allocator, packages: []const Package) !Registry {
        var self = Registry{ .arena = .init(alloc), .list = undefined };
        errdefer self.arena.deinit();
        const a = self.arena.allocator();
        const infos = try a.alloc(Info, packages.len);
        for (packages, infos) |package, *info| {
            info.* = package.info;
            if (info.id.len == 0 or info.id[0] == '.' or info.build > 9007199254740991 or
                !std.unicode.utf8ValidateSlice(info.version) or !std.unicode.utf8ValidateSlice(info.api))
                return error.InvalidExtension;
            const id = std.unicode.Utf8View.init(info.id) catch return error.InvalidExtension;
            var chars = id.iterator();
            while (chars.nextCodepoint()) |c| switch (c) {
                0...31, 127...159, '/', '\\', ':', '?', '#', '%' => return error.InvalidExtension,
                else => {},
            };
            const key = try std.fmt.allocPrint(a, "nsh:ext/{s}.js", .{info.id});
            const entry = try self.chunks.getOrPut(a, key);
            if (entry.found_existing) return error.DuplicateExtension;
            entry.value_ptr.* = switch (info.state) {
                .running, .trial => try a.dupeSentinel(u8, package.source orelse return error.MissingExtension, 0),
                .failed, .incompatible => null,
            };
        }
        std.mem.sort(Info, infos, {}, Info.byId);
        self.list = try a.dupeSentinel(u8, try std.json.Stringify.valueAlloc(a, infos, .{}), 0);
        return self;
    }

    pub fn deinit(self: *Registry) void {
        self.arena.deinit();
    }
};
