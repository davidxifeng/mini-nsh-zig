//! Static HTTP grants. Match the authority and path of the request handed
//! to the platform transport, including every proposed redirect.
const std = @import("std");
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const Value = std.json.Value;
const invalid = error.InvalidNetworkCapability;

pub const Target = struct {
    method: Bytes,
    scheme: Bytes,
    host: Bytes,
    port: u16,
    path: Bytes,
};

const Grant = struct {
    host: Bytes,
    port: ?u16,
    methods: []const Bytes,
    schemes: []const Bytes,
    paths: []const Bytes,
    prefixes: []const Bytes,

    fn allows(self: Grant, target: Target) bool {
        if (!hostMatch(self.host, target.host)) return false;
        if (self.port) |port| if (port != target.port) return false;
        if (!contains(self.methods, target.method) or !contains(self.schemes, target.scheme)) return false;
        if (self.paths.len == 0 and self.prefixes.len == 0) return true;
        if (!safePath(target.path)) return false;
        for (self.paths) |path| if (std.mem.eql(u8, path, target.path)) return true;
        for (self.prefixes) |prefix| {
            if (!std.mem.startsWith(u8, target.path, prefix)) continue;
            if (target.path.len == prefix.len or prefix[prefix.len - 1] == '/' or target.path[prefix.len] == '/') return true;
        }
        return false;
    }
};

fn safePath(path: Bytes) bool {
    if (path.len == 0 or path[0] != '/' or std.mem.indexOfAny(u8, path, "\\?#\x00") != null) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        var i: usize = 0;
        while (i < part.len) : (i += 1) {
            if (part[i] != '%') continue;
            if (part.len - i < 3) return false;
            const byte = std.fmt.parseInt(u8, part[i + 1 ..][0..2], 16) catch return false;
            if (byte == '.' or byte == '/' or byte == '\\' or byte == 0 or byte == '%') return false;
            i += 2;
        }
    }
    return true;
}

fn validateHost(pattern: Bytes) !void {
    if (std.mem.eql(u8, pattern, "*")) return;
    const host = if (std.mem.startsWith(u8, pattern, "*.")) pattern[2..] else pattern;
    if (host.len == 0 or host[0] == '.' or std.mem.indexOf(u8, host, "..") != null) return invalid;
    for (host) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, ".-_:[]", c) == null) return invalid;
}

fn hostMatch(pattern: Bytes, host: Bytes) bool {
    if (std.mem.eql(u8, pattern, "*")) return true;
    if (std.mem.startsWith(u8, pattern, "*.")) {
        const suffix = pattern[1..];
        return host.len > suffix.len and std.ascii.eqlIgnoreCase(host[host.len - suffix.len ..], suffix);
    }
    return std.ascii.eqlIgnoreCase(pattern, host);
}

fn contains(values: []const Bytes, value: Bytes) bool {
    for (values) |v| if (std.ascii.eqlIgnoreCase(v, value)) return true;
    return values.len == 0;
}

fn list(alloc: Allocator, object: Value, keys: []const Bytes) ![]const Bytes {
    var items: std.ArrayList(Bytes) = .empty;
    for (keys) |key| {
        const value = object.object.get(key) orelse continue;
        switch (value) {
            .string => try items.append(alloc, value.string),
            .array => |array| for (array.items) |item| {
                if (item != .string) return invalid;
                try items.append(alloc, item.string);
            },
            else => return invalid,
        }
    }
    return items.items;
}

const SocketGrant = struct {
    host: Bytes,
    port: u16,

    fn parse(raw: Bytes) !SocketGrant {
        const value = std.mem.trim(u8, raw, " \t\n\r");
        const i = std.mem.lastIndexOfScalar(u8, value, ':') orelse return invalid;
        const digits = value[i + 1 ..];
        for (digits) |ch| if (!std.ascii.isDigit(ch)) return invalid;
        const port = std.fmt.parseInt(u16, digits, 10) catch return invalid;
        if (port == 0) return invalid;
        var host = value[0..i];
        if (host.len >= 2 and host[0] == '[' and host[host.len - 1] == ']') {
            host = host[1 .. host.len - 1];
            for (host) |ch| if (!std.ascii.isHex(ch) and ch != ':' and ch != '.') return invalid;
        } else {
            host = std.mem.trimEnd(u8, host, ".");
            for (host) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-' and ch != '.') return invalid;
        }
        if (host.len == 0) return invalid;
        return .{ .host = host, .port = port };
    }
};

pub const Rules = struct {
    hosts: []const Bytes = &.{},
    http: []const Grant = &.{},
    sockets: []const SocketGrant = &.{},

    pub fn allowsSocket(self: Rules, input: Bytes, port: u16) bool {
        var host = input;
        if (host.len >= 2 and host[0] == '[' and host[host.len - 1] == ']')
            host = host[1 .. host.len - 1];
        host = std.mem.trimEnd(u8, host, ".");
        for (self.sockets) |g| {
            if (port == g.port and std.ascii.eqlIgnoreCase(host, g.host)) return true;
        }
        return false;
    }

    // Both the compiler and archive loader supply their own arena.
    pub fn parse(alloc: Allocator, obj: Value) !Rules {
        if (obj != .object) return invalid;
        const hosts = try list(alloc, obj, &.{"hosts"});
        for (hosts) |host| try validateHost(host);
        const addresses = try list(alloc, obj, &.{"sockets"});
        const sockets = try alloc.alloc(SocketGrant, addresses.len);
        for (addresses, sockets) |address, *grant| grant.* = try SocketGrant.parse(address);
        const http = obj.object.get("http") orelse return .{ .hosts = hosts, .sockets = sockets };
        if (http != .array) return invalid;
        const rules = try alloc.alloc(Grant, http.array.items.len);
        for (http.array.items, rules) |item, *rule| {
            if (item != .object) return invalid;
            for (item.object.keys()) |key| {
                for ([_]Bytes{ "host", "methods", "scheme", "schemes", "port", "paths", "pathPrefix", "pathPrefixes", "path_prefixes" }) |known| {
                    if (std.mem.eql(u8, key, known)) break;
                } else return invalid;
            }
            const host = item.object.get("host") orelse return invalid;
            if (host != .string) return invalid;
            try validateHost(host.string);
            const port = item.object.get("port");
            if (port) |p| if (p != .integer or p.integer < 1 or p.integer > 65535) return invalid;
            rule.* = .{
                .host = host.string,
                .port = if (port) |p| @intCast(p.integer) else null,
                .methods = try list(alloc, item, &.{"methods"}),
                .schemes = try list(alloc, item, &.{ "scheme", "schemes" }),
                .paths = try list(alloc, item, &.{"paths"}),
                .prefixes = try list(alloc, item, &.{ "pathPrefix", "pathPrefixes", "path_prefixes" }),
            };
            for (rule.methods) |method| {
                if (method.len == 0) return invalid;
                for (method) |c| if (!std.ascii.isAlphabetic(c) and c != '-') return invalid;
            }
            for (rule.schemes) |scheme| if (!contains(&.{ "http", "https", "ws", "wss" }, scheme)) return invalid;
            for (rule.paths) |path| if (!safePath(path)) return invalid;
            for (rule.prefixes) |path| if (!safePath(path)) return invalid;
        }
        return .{ .hosts = hosts, .http = rules, .sockets = sockets };
    }

    pub fn allows(self: Rules, target: Target) bool {
        if (target.host.len == 0) return false;
        if (contains(&.{ "ws", "wss" }, target.scheme)) {
            if (!std.ascii.eqlIgnoreCase(target.method, "GET")) return false;
            var upgrade = target;
            upgrade.scheme = if (target.scheme.len == 2) "http" else "https";
            if (self.allows(upgrade)) return true;
        } else if (!contains(&.{ "http", "https" }, target.scheme)) return false;
        for (self.hosts) |host| if (hostMatch(host, target.host)) return true;
        for (self.http) |grant| if (grant.allows(target)) return true;
        return false;
    }
};

test "network hosts and scoped HTTP rules" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rules = try Rules.parse(a, try std.json.parseFromSliceLeaky(Value, a,
        \\{"hosts":["*.example.org"],"http":[{"host":"api.example.com","methods":"GET","scheme":"https","port":443,"paths":["/health"],"pathPrefix":"/v1"}]}
    , .{}));
    var req = Target{ .method = "GET", .host = "API.example.com", .scheme = "https", .port = 443, .path = "/v1/models" };
    try t.expect(rules.allows(req));
    for ([_]Bytes{ "/v10", "/v1/../other", "/v1/%2E./other", "/v1/%2fsecret", "/health/" }) |path| {
        req.path = path;
        try t.expect(!rules.allows(req));
    }
    req.path = "/health";
    try t.expect(rules.allows(req));
    req.port = 8443;
    try t.expect(!rules.allows(req));
    req.port = 443;
    req.method = "POST";
    try t.expect(!rules.allows(req));
    req.host = "x.y.EXAMPLE.org";
    try t.expect(rules.allows(req));
    req.host = "example.org";
    try t.expect(!rules.allows(req));
    try t.expectError(invalid, Rules.parse(a, try std.json.parseFromSliceLeaky(Value, a,
        \\{"http":[{"host":"*","method":"GET"}]}
    , .{})));
}

test "WebSocket handshakes use GET and preserve scheme, host, port and path constraints" {
    const rules = Rules{ .http = &.{
        .{ .host = "stream.test", .methods = &.{"GET"}, .schemes = &.{"https"}, .port = 443, .paths = &.{"/feed"}, .prefixes = &.{} },
        .{ .host = "stream.test", .methods = &.{}, .schemes = &.{"ws"}, .port = null, .paths = &.{"/legacy"}, .prefixes = &.{} },
    } };
    var req = Target{ .scheme = "wss", .method = "GET", .host = "stream.test", .port = 443, .path = "/feed" };
    try std.testing.expect(rules.allows(req));
    req.scheme = "ws";
    try std.testing.expect(!rules.allows(req));
    req.path = "/legacy";
    try std.testing.expect(rules.allows(req));
    req.scheme = "http";
    try std.testing.expect(!rules.allows(req));
    req.scheme = "ws";
    req.method = "POST";
    try std.testing.expect(!rules.allows(req));
}

test "raw sockets require exact endpoints independent of HTTP" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rules = try Rules.parse(a, try std.json.parseFromSliceLeaky(Value, a,
        \\{"hosts":["*"],"sockets":["Api.example:8080","[::1]:9000"]}
    , .{}));
    try t.expect(rules.allowsSocket("api.EXAMPLE.", 8080));
    try t.expect(rules.allowsSocket("::1", 9000));
    try t.expect(rules.allowsSocket("[::1]", 9000));
    try t.expect(!rules.allowsSocket("other.example", 8080));
    try t.expect(!rules.allowsSocket("api.example", 80));
    try t.expect(!rules.allowsSocket("api.example\x00other", 8080));
    for ([_]Bytes{ "*.example:80", "api.example", "api:0", "[::1]:99999", "::1:80" }) |bad|
        try t.expectError(invalid, SocketGrant.parse(bad));
}
