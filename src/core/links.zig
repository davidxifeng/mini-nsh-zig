//! Incoming app links are claimed by the manifest. They are independent
//! of the user's grant for opening a URL in another application.
const std = @import("std");
const checkAddress = @import("desktop.zig").checkAddress;
const Bytes = []const u8;

pub const Claims = struct {
    documents: bool = false,
    schemes: []const Bytes = &.{},
    links: []const Web = &.{},

    pub fn validate(self: Claims) !void {
        for (self.schemes) |scheme| {
            if (scheme.len == 0 or !std.ascii.isAlphabetic(scheme[0])) return error.InvalidUrlScheme;
            for (scheme[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '+' and c != '-' and c != '.') return error.InvalidUrlScheme;
            for ([_]Bytes{ "http", "https", "ws", "wss", "file", "ftp", "mailto", "tel", "sms", "javascript", "vbscript", "data", "blob", "about", "asset", "content", "intent", "nsh" }) |reserved|
                if (std.ascii.eqlIgnoreCase(scheme, reserved)) return error.InvalidUrlScheme;
        }
        for (self.links) |web| {
            const host = if (std.mem.startsWith(u8, web.host, "*.")) web.host[2..] else web.host;
            if (!domain(host)) return error.InvalidLinkHost;
            for (web.paths) |path| {
                try checkAddress(path);
                if (path.len == 0 or path[0] != '/' or std.mem.indexOfAny(u8, path, "?#%\\") != null) return error.InvalidLinkPath;
                if (std.mem.indexOfScalar(u8, path, '*')) |i| if (i != path.len - 1) return error.InvalidLinkPath;
            }
        }
    }

    pub fn accepts(self: Claims, url: Bytes) bool {
        checkAddress(url) catch return false;
        const uri = std.Uri.parse(url) catch return false;
        if (!std.ascii.eqlIgnoreCase(uri.scheme, "https")) {
            for (self.schemes) |s| if (std.ascii.eqlIgnoreCase(s, uri.scheme)) return true;
            return false;
        }
        if (uri.user != null or uri.password != null or (uri.port orelse 443) != 443) return false;
        var buf: [253]u8 = undefined;
        const host = (uri.host orelse return false).toRaw(&buf) catch return false;
        if (!domain(host)) return false;
        var decoded: [16 * 1024]u8 = undefined;
        const path = if (uri.path.isEmpty()) "/" else uri.path.toRaw(&decoded) catch return false;
        // A raw link passed by an embedding host may not have gone through
        // the system's path normalization. Do not widen a path prefix.
        if (std.mem.indexOfScalar(u8, path, '\\') != null) return false;
        var parts = std.mem.splitScalar(u8, path, '/');
        while (parts.next()) |part| if (std.mem.eql(u8, part, "..") or std.mem.eql(u8, part, ".")) return false;
        for (self.links) |link| if (link.matches(host, path)) return true;
        return false;
    }
};

fn domain(host: Bytes) bool {
    if (host.len > 253 or std.mem.indexOfScalar(u8, host, '.') == null) return false;
    var labels = std.mem.splitScalar(u8, host, '.');
    var top = false;
    while (labels.next()) |label| {
        if (label.len == 0 or label.len > 63 or label[0] == '-' or label[label.len - 1] == '-') return false;
        top = false;
        for (label) |c| {
            if (std.ascii.isAlphabetic(c)) top = true else if (!std.ascii.isDigit(c) and c != '-') return false;
        }
    }
    return top;
}

pub const Web = struct {
    host: Bytes,
    paths: []const Bytes = &.{},

    fn matches(self: Web, host: Bytes, path: Bytes) bool {
        if (std.mem.startsWith(u8, self.host, "*.")) {
            if (host.len < self.host.len or !std.ascii.endsWithIgnoreCase(host, self.host[1..])) return false;
        } else if (!std.ascii.eqlIgnoreCase(host, self.host)) return false;
        if (self.paths.len == 0) return true;
        for (self.paths) |rule| {
            if (rule[rule.len - 1] == '*') {
                if (std.mem.startsWith(u8, path, rule[0 .. rule.len - 1])) return true;
            } else if (std.mem.eql(u8, path, rule)) return true;
        }
        return false;
    }
};

test "incoming links match claimed schemes and decoded web paths independently of openUrl" {
    const claims = Claims{ .schemes = &.{"Store+app"}, .links = &.{.{ .host = "*.shop.example", .paths = &.{ "/orders/*", "/花" } }} };
    try claims.validate();
    for ([_]Bytes{ "store+APP:orders", "https://a.b.shop.example:443/orders/1?shipping", "https://www.shop.example/%E8%8A%B1" }) |url| try std.testing.expect(claims.accepts(url));
    for ([_]Bytes{ "store:orders", "store+app:bad path", "http://a.shop.example/orders/1", "https://shop.example/orders/1", "https://a..shop.example/orders/1", "https://user@a.shop.example/orders/1", "https://a.shop.example:444/orders/1", "https://a.shop.example/orders", "https://a.shop.example/orders/%2e%2e/private" }) |url| try std.testing.expect(!claims.accepts(url));
    try std.testing.expectError(error.InvalidUrlScheme, (Claims{ .schemes = &.{"HttpS"} }).validate());
    try std.testing.expectError(error.InvalidLinkHost, (Claims{ .links = &.{.{ .host = "127.0.0.1" }} }).validate());
    try std.testing.expectError(error.InvalidLinkPath, (Claims{ .links = &.{.{ .host = "shop.example", .paths = &.{"/a/*/b"} }} }).validate());
}
