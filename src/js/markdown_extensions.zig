//! Compile declarations once per parse. Each regex has one lookahead,
//! including the no-match result. Captures borrow a single text node.
const std = @import("std");
const md = @import("markdown.zig");
const Doc = md.Document;
const Span = md.Span;
const Str = []const u8;
const Error = error{ InvalidDocument, OutOfMemory };
const Self = @This();
const Spec = struct {
    name: Str,
    pattern: ?Str = null,
    language: ?Str = null,
    tag: ?Str = null,
    container: ?Str = null,
};
const Regex = opaque {};
const Pattern = struct {
    name: Str,
    re: *Regex,
    start: ?usize = null,
    end: usize = 0,
};
const Groups = struct {
    doc: *Doc,
    source: Str,
    opened: bool = false,

    fn emit(self: *Groups, index: usize, name: Span, first: usize, end: usize) callconv(.c) bool {
        const d = self.doc;
        if (!self.opened) {
            d.push("attributes", false) catch return false;
            self.opened = true;
        }
        const value = self.source[first..end];
        var buf: [32]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{d}\x00", .{index}) catch unreachable;
        d.string(@ptrCast(key.ptr), value) catch return false;
        if (name.len > 0) {
            const named = d.a.dupeSentinel(u8, name.slice(), 0) catch return false;
            d.string(named, value) catch return false;
        }
        return true;
    }
};
extern fn nsh_md_pattern(Span) ?*Regex;
extern fn nsh_md_drop_pattern(*Regex) void;
extern fn nsh_md_find(*Regex, Span, usize, *usize) usize;
extern fn nsh_md_groups(*Regex, *Groups, *const fn (*Groups, usize, Span, usize, usize) callconv(.c) bool) bool;

specs: []const Spec = &.{},
patterns: []Pattern = &.{},

pub fn init(a: std.mem.Allocator, source: Str) Error!Self {
    const specs = std.json.parseFromSliceLeaky([]const Spec, a, source, .{ .ignore_unknown_fields = true }) catch return error.InvalidDocument;
    const patterns = try a.alloc(Pattern, specs.len);
    var count: usize = 0;
    for (specs) |spec| {
        const s = spec.pattern orelse continue;
        const re = nsh_md_pattern(.{ .ptr = s.ptr, .len = s.len }) orelse continue;
        patterns[count] = .{ .name = spec.name, .re = re };
        count += 1;
    }
    return .{ .specs = specs, .patterns = patterns[0..count] };
}
pub fn deinit(self: Self) void {
    for (self.patterns) |p| nsh_md_drop_pattern(p.re);
}
pub fn lookup(self: Self, comptime field: Str, key: Str) ?Str {
    for (self.specs) |spec| {
        const match = @field(spec, field) orelse continue;
        if (std.ascii.eqlIgnoreCase(match, key)) return spec.name;
    }
    return null;
}

pub fn split(self: Self, d: *Doc, s: Str) Error!void {
    for (self.patterns) |*p| p.start = null;
    var pos: usize = 0;
    while (pos < s.len) {
        var best: ?*Pattern = null;
        var start = s.len;
        for (self.patterns) |*p| {
            if (p.start == null or p.start.? < pos)
                p.start = nsh_md_find(p.re, .{ .ptr = s.ptr, .len = s.len }, pos, &p.end);
            if (p.start.? < start) {
                best = p;
                start = p.start.?;
                if (pos == start) break;
            }
        }
        try d.literal(s[pos..start]);
        const p = best orelse break;
        try d.object("custom");
        defer d.pop();
        try d.string("name", p.name);
        try d.visible("text", s[start..p.end]);
        var groups = Groups{ .doc = d, .source = s };
        if (!nsh_md_groups(p.re, &groups, Groups.emit)) return error.InvalidDocument;
        if (groups.opened) d.pop();
        pos = p.end;
    }
}
