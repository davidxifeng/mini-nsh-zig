//! Process grants are exact executable names. PATH lookup must only happen
//! after authorization, and never changes a grant for a name into one for a path.
const std = @import("std");
const Bytes = []const u8;

pub const Rules = struct {
    execute: []const Bytes = &.{},
    env: []const Bytes = &.{},
    exit: bool = false,

    pub fn validate(self: Rules) !void {
        for (self.execute) |cmd| {
            if (cmd.len == 0 or std.mem.indexOfAny(u8, cmd, "\x00*") != null) return error.InvalidProcessCapability;
            if (std.fs.path.isAbsolutePosix(cmd) or std.mem.startsWith(u8, cmd, "asset:/")) continue;
            if (std.mem.indexOfAny(u8, cmd, "/\\:") != null or std.mem.eql(u8, cmd, ".") or std.mem.eql(u8, cmd, ".."))
                return error.InvalidProcessCapability;
        }
        for (self.env) |name| if (name.len == 0 or std.mem.indexOfAny(u8, name, "=\x00") != null) return error.InvalidProcessCapability;
    }

    pub fn allows(self: Rules, name: Bytes) bool {
        for (self.execute) |item| if (std.mem.eql(u8, item, name)) return true;
        return false;
    }

    // NSH exposes only presentation metadata to JS. Children additionally
    // need OS search paths, home and temporary directories, not all JS defaults.
    pub fn environment(self: Rules, name: Bytes, child: bool) bool {
        const metadata = [_]Bytes{
            "LANG",                   "LANGUAGE",    "LC_ALL",      "LC_ADDRESS", "LC_COLLATE",          "LC_CTYPE",         "LC_IDENTIFICATION",
            "LC_MEASUREMENT",         "LC_MESSAGES", "LC_MONETARY", "LC_NAME",    "LC_NUMERIC",          "LC_PAPER",         "LC_TELEPHONE",
            "LC_TIME",                "TZ",          "TERM",        "COLORTERM",  "XDG_CURRENT_DESKTOP", "XDG_SESSION_TYPE", "DESKTOP_SESSION",
            "PROCESSOR_ARCHITECTURE",
        };
        const inherited = [_]Bytes{ "PATH", "HOME", "USERPROFILE", "SYSTEMROOT", "TEMP", "TMP", "TMPDIR", "LANG", "APPDATA", "LOCALAPPDATA", "PATHEXT", "COMSPEC", "PROGRAMFILES" };
        if (child and std.ascii.startsWithIgnoreCase(name, "LC_")) return true;
        const defaults: []const Bytes = if (child) &inherited else &metadata;
        for (defaults) |item| if (std.ascii.eqlIgnoreCase(item, name)) return true;
        for (self.env) |item| if (std.ascii.eqlIgnoreCase(item, name)) return true;
        return false;
    }
};

test "process command path and environment grants stay distinct" {
    const rules = Rules{ .execute = &.{"tool"}, .env = &.{"CUSTOM"} };
    try rules.validate();
    try std.testing.expect(rules.allows("tool") and !rules.allows("/bin/tool"));
    try std.testing.expect(rules.environment("Custom", true) and rules.environment("custom", false));
    try std.testing.expect(!rules.environment("PATH", false) and rules.environment("PATH", true));
    try std.testing.expect(!rules.environment("TOKEN", true) and !rules.environment("TOKEN", false));
    for ([_]Bytes{ "", "*", "../tool", "./bin/tool", "a\x00b", "C:relative" }) |bad| {
        try std.testing.expectError(error.InvalidProcessCapability, (Rules{ .execute = &.{bad} }).validate());
    }
    try std.testing.expectError(error.InvalidProcessCapability, (Rules{ .env = &.{"KEY=value"} }).validate());
}
