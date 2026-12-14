//! Archives can narrow the directories supplied by the host. A path printed
//! by os.homedir() on its own never authorizes access.
const std = @import("std");
const Bytes = []const u8;
const Path = [:0]const u8;
const Allocator = std.mem.Allocator;

pub const Rules = struct {
    read: []const Bytes = &.{},
    write: []const Bytes = &.{},

    pub fn validate(self: Rules) !void {
        for ([_][]const Bytes{ self.read, self.write }) |set| {
            for (set) |item| {
                if (item.len == 0 or item.len > 4096 or std.mem.indexOfAny(u8, item, "\x00*") != null) return error.InvalidFileCapability;
                if (std.mem.startsWith(u8, item, "${") and placeholder(item) == null) return error.InvalidFileCapability;
                var parts = std.mem.tokenizeScalar(u8, item, '/');
                while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return error.InvalidFileCapability;
            }
        }
    }
};

const names = [_]Bytes{ "${dataDir}", "${homeDir}", "${cacheDir}", "${pluginDir}" };

fn placeholder(path: Bytes) ?usize {
    for (names, 0..) |prefix, i| {
        if (inside(prefix, path)) return i;
    }
    return null;
}

fn inside(base: Bytes, path: Bytes) bool {
    return std.mem.startsWith(u8, path, base) and (base.len == 1 and base[0] == '/' or base.len == path.len or path[base.len] == '/');
}

pub const Grant = struct {
    root: Path,
    relative: Path,
    create_base: bool,
    at_boundary: bool,
};

pub const Directories = struct {
    data: ?Path = null,
    home: ?Path = null,
    cache: ?Path = null,
    plugin: ?Path = null,
    // A source location for import.meta, never a filesystem grant.
    module_root: ?Bytes = null,
    home_files: bool = false,
    // A standalone app can accept user-selected files. Embedders and
    // explicitly scoped CLI runs keep their host boundaries.
    restrict_user_files: bool = true,
    cwd: Path = "/",
    io: ?std.Io = null,

    fn expand(self: Directories, a: Allocator, raw: Bytes, base: ?Bytes) !?Bytes {
        const roots = [_]?Path{ self.data, self.home, self.cache, self.plugin };
        if (placeholder(raw)) |i| {
            const root = roots[i] orelse return null;
            const tail = std.mem.trimStart(u8, raw[names[i].len..], "/");
            return try std.fs.path.resolveAllocPosix(a, &.{ root, tail });
        }
        if (std.mem.startsWith(u8, raw, "${")) return null;
        if (std.fs.path.isAbsolute(raw)) return try std.fs.path.resolveAllocPosix(a, &.{raw});
        return try std.fs.path.resolveAllocPosix(a, &.{ base orelse return null, raw });
    }

    pub fn expandRule(self: Directories, a: Allocator, rule: Bytes) !?Bytes {
        return self.expand(a, rule, self.plugin);
    }

    pub fn boundaries(self: Directories) [4]?Path {
        return .{ self.data, if (self.home_files) self.home else null, self.cache, self.plugin };
    }

    pub fn permitsUserFile(self: Directories, real: Bytes) bool {
        if (!self.restrict_user_files) return true;
        for (self.boundaries()) |root| {
            if (root) |path| if (inside(path, real)) return true;
        }
        return false;
    }

    /// Both the host boundary and the manifest must cover the normalized
    /// candidate. Return the entire path from the trusted descriptor, even
    /// for declarations restricted to a subdirectory.
    pub fn grant(self: Directories, a: Allocator, rules: Rules, raw: Bytes, writing: bool) !Grant {
        if (raw.len == 0 or raw.len > 4096 or std.mem.indexOfScalar(u8, raw, 0) != null) return error.InvalidPath;
        const roots = self.boundaries();
        for (if (writing) rules.write else rules.read) |rule| {
            const allowed = try self.expandRule(a, rule) orelse continue;
            const candidate = try self.expand(a, raw, allowed) orelse continue;
            if (!inside(allowed, candidate)) continue;
            for (roots, 0..) |maybe_root, i| {
                const root = maybe_root orelse continue;
                if (!inside(root, candidate)) continue;
                const rel = std.mem.trimStart(u8, candidate[root.len..], "/");
                return .{
                    .root = root,
                    .relative = try a.dupeSentinel(u8, rel, 0),
                    .create_base = writing and (i == 0 or i == 2),
                    .at_boundary = rel.len == 0 or candidate.len == allowed.len,
                };
            }
        }
        return error.AccessDenied;
    }
};
