//! Desktop commands cross the engine boundary as owned bytes and an ID.
//! Arbitrary replies, including stale ones after reload, never carry VM pointers.
const std = @import("std");
const Bytes = []const u8;

// Launch policy is independent of capabilities.application. In particular
// an explicitly configured platform mode also retains a plain macOS root.
pub const QuitMode = enum {
    platform,
    lastWindowClosed,
    explicit,

    pub fn fromApplication(value: std.json.Value) !?QuitMode {
        if (value != .object) return error.InvalidApplication;
        if (value.object.count() == 0) return null;
        if (value.object.count() != 1) return error.InvalidApplication;
        const mode = value.object.get("quitMode") orelse return error.InvalidApplication;
        if (mode != .string) return error.InvalidQuitMode;
        return std.meta.stringToEnum(QuitMode, mode.string) orelse error.InvalidQuitMode;
    }
};

pub const Op = enum(u8) { write_text, write_item, read_text, has_text, read_files, open_url, write_image, has_image, read_image, pick_files, pick_images, alert, app_menu, popup_menu, menu_role, shell, register_shortcut, dismiss_keyboard, announce, module_op, close_alert, menu_locale, pick_save_path, open_path, reveal_path, move_to_trash, login_status, login_set, tray, notification, screen_color };
pub const Request = struct {
    id: u64,
    op: Op,
    value: Bytes,
    extra: Bytes, // HTML fragment or the MIME type of an image

    pub fn deinit(self: Request, alloc: std.mem.Allocator) void {
        alloc.free(self.value);
        alloc.free(self.extra);
    }
};
pub const Pick = struct {
    data: *anyopaque,
    release: *const fn (*anyopaque) callconv(.c) void,
};
pub const Reply = struct {
    menu: ?u32 = null,
    pick: ?Pick = null,
    id: u64,
    status: i32,
    width: u32 = 0,
    height: u32 = 0,
    value: Bytes,
};

// No capabilities section means a standalone app, as in NSH. Once an app
// declares capabilities, the permissions are opt-in independently.
pub const WindowGrant = struct {
    kinds: []const Bytes = &.{},
    levels: []const Bytes = &.{},
    max: ?u32 = null,
    overlay: bool = false,

    fn has(values: []const Bytes, name: Bytes) bool {
        for (values) |v| if (std.mem.eql(u8, v, name)) return true;
        return false;
    }
    pub fn parse(alloc: std.mem.Allocator, value: std.json.Value) !?WindowGrant {
        if (value == .bool) return if (value.bool) .{} else null;
        if (value != .object) return error.InvalidWindowGrant;
        const grant = try std.json.parseFromValueLeaky(WindowGrant, alloc, value, .{});
        try grant.validate();
        return grant;
    }
    pub fn validate(self: WindowGrant) !void {
        for (self.kinds) |kind| if (!has(&.{ "normal", "dialog", "panel", "popup", "overlay" }, kind)) return error.InvalidWindowGrant;
        for (self.levels) |level| if (!has(&.{ "normal", "floating", "aboveDock", "desktopIcon", "screenSaver" }, level)) return error.InvalidWindowGrant;
    }
    pub fn allows(self: WindowGrant, kind: Bytes, level: Bytes, pass: bool, open: usize) bool {
        // An empty kind is an update to an existing window.
        if (kind.len != 0) {
            if (self.max) |max| if (open >= max) return false;
            if (self.kinds.len != 0 and !has(self.kinds, kind)) return false;
        }
        if (!self.overlay and (pass or std.mem.eql(u8, kind, "overlay"))) return false;
        if (level.len == 0) return true;
        return if (self.levels.len == 0) !std.mem.eql(u8, level, "screenSaver") else has(self.levels, level);
    }
};

test "secondary window grants constrain opens and later pointer or level changes" {
    const grant = WindowGrant{ .kinds = &.{"popup"}, .levels = &.{"floating"}, .max = 2 };
    try std.testing.expect(grant.allows("popup", "floating", false, 1));
    try std.testing.expect(!grant.allows("popup", "", false, 2));
    try std.testing.expect(!grant.allows("panel", "", false, 1));
    try std.testing.expect(!grant.allows("", "aboveDock", false, 2));
    try std.testing.expect(!grant.allows("", "", true, 2));
    try std.testing.expect((WindowGrant{ .overlay = true }).allows("overlay", "", true, 2));
}

pub const WebGrant = struct {
    hosts: []const Bytes = &.{},
    input: bool = false,
    runtimeOrigin: bool = false,

    pub fn parse(alloc: std.mem.Allocator, value: std.json.Value) !WebGrant {
        if (value != .object) return error.InvalidWebGrant;
        const grant = try std.json.parseFromValueLeaky(WebGrant, alloc, value, .{ .ignore_unknown_fields = true });
        try grant.validate();
        return grant;
    }

    fn validate(self: WebGrant) !void {
        for (self.hosts) |pattern| {
            if (std.mem.eql(u8, pattern, "*")) continue;
            const host = std.mem.cutPrefix(u8, pattern, "*.") orelse pattern;
            if (host.len == 0 or std.mem.indexOfAny(u8, host, "*/@?# \t\r\n") != null) return error.InvalidWebGrant;
        }
    }
};

pub const Rules = struct {
    webview: ?WebGrant = null,
    windows: ?WindowGrant = null,
    application: bool = false,
    clipboard: bool = false,
    notifications: bool = false,
    picker: bool = false,
    schemes: []const Bytes = &.{},

    pub fn validate(self: Rules) !void {
        if (self.webview) |grant| try grant.validate();
        if (self.windows) |windows| try windows.validate();
        for (self.schemes) |name| {
            if (std.mem.eql(u8, name, "*")) continue;
            if (name.len < 2 or !std.ascii.isAlphabetic(name[0])) return error.InvalidScheme;
            for (name[1..]) |b| if (!std.ascii.isAlphanumeric(b) and b != '+' and b != '.' and b != '-') return error.InvalidScheme;
        }
    }

    pub fn fromManifest(clipboard: bool, picker: bool, open: ?std.json.Value, a: std.mem.Allocator) !Rules {
        var rules = Rules{ .clipboard = clipboard, .picker = picker };
        if (open) |v| switch (v) {
            .bool => if (v.bool) {
                rules.schemes = &.{"*"};
            },
            .object => {
                const list = v.object.get("schemes") orelse return error.InvalidScheme;
                if (list != .array) return error.InvalidScheme;
                const names = try a.alloc(Bytes, list.array.items.len);
                for (names, list.array.items) |*name, raw| {
                    if (raw != .string or std.mem.eql(u8, raw.string, "*")) return error.InvalidScheme;
                    name.* = raw.string;
                }
                rules.schemes = names;
            },
            else => return error.InvalidScheme,
        };
        try rules.validate();
        return rules;
    }

    pub fn allows(self: Rules, scheme: Bytes) bool {
        for (self.schemes) |s| if (std.mem.eql(u8, s, "*") or std.ascii.eqlIgnoreCase(s, scheme)) return true;
        return false;
    }
};

pub fn checkAddress(url: Bytes) !void {
    if (url.len > 16 * 1024) return error.InvalidUrl;
    const utf8 = std.unicode.Utf8View.init(url) catch return error.InvalidUrl;
    var it = utf8.iterator();
    while (it.nextCodepoint()) |ch| switch (ch) {
        0...0x20, 0x7f...0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => return error.InvalidUrl,
        else => {},
    };
}

pub fn urlScheme(url: Bytes) !Bytes {
    try checkAddress(url);
    const uri = std.Uri.parse(url) catch return error.InvalidUrl;
    if (uri.scheme.len <= 1) return error.InvalidUrl;
    for ([_]Bytes{ "javascript", "vbscript", "file", "blob", "asset", "data", "about" }) |bad|
        if (std.ascii.eqlIgnoreCase(bad, uri.scheme)) return error.InvalidUrl;
    if (std.ascii.eqlIgnoreCase("http", uri.scheme) or std.ascii.eqlIgnoreCase("https", uri.scheme)) {
        if (uri.host == null or uri.host.?.isEmpty()) return error.InvalidUrl;
    }
    return uri.scheme;
}

test "url grants cannot override refused schemes or malformed links" {
    const t = std.testing;
    const rules = Rules{ .schemes = &.{ "https", "mailto" } };
    try t.expect(rules.allows(try urlScheme("HTTPS://example.org/花")));
    try t.expect(rules.allows(try urlScheme("mailto:a@example.org")));
    try t.expect(!rules.allows(try urlScheme("tel:123")));
    for ([_]Bytes{ "FiLe:///tmp", "a:/b", "javascript:x", "blob:test", "data:text/plain,x", "about:blank", "asset:/id", "https:///a", "https://a\nb", "https://a\u{3000}b", "../uri" }) |url|
        try t.expectError(error.InvalidUrl, urlScheme(url));
}
