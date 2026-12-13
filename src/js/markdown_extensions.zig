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
has_containers: bool = false,

pub fn init(a: std.mem.Allocator, source: Str) Error!Self {
    const specs = std.json.parseFromSliceLeaky([]const Spec, a, source, .{ .ignore_unknown_fields = true }) catch return error.InvalidDocument;
    const patterns = try a.alloc(Pattern, specs.len);
    var count: usize = 0;
    var containers_declared = false;
    for (specs) |spec| {
        if (spec.container != null) containers_declared = true;
        const s = spec.pattern orelse continue;
        const re = nsh_md_pattern(.{ .ptr = s.ptr, .len = s.len }) orelse continue;
        patterns[count] = .{ .name = spec.name, .re = re };
        count += 1;
    }
    return .{ .specs = specs, .patterns = patterns[0..count], .has_containers = containers_declared };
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

const ws = " \t";
const Directive = struct {
    count: usize,
    name: Str,
    label: ?Str = null,
    attributes: Str = "",

    fn parse(str: Str, n: usize) ?Directive {
        var tail = std.mem.trim(u8, str[n..], ws);
        if (tail.len == 0) return .{ .count = n, .name = "" };
        if (!std.ascii.isAlphabetic(tail[0])) return null;
        var i: usize = 1;
        while (i < tail.len and (std.ascii.isAlphanumeric(tail[i]) or tail[i] == '-' or tail[i] == '_')) i += 1;
        var result = Directive{ .count = n, .name = tail[0..i] };
        tail = tail[i..];
        if (tail.len != 0 and tail[0] == '[') {
            const end = std.mem.findScalar(u8, tail, ']') orelse return null;
            result.label = tail[1..end];
            tail = tail[end + 1 ..];
        }
        tail = std.mem.trimStart(u8, tail, ws);
        if (tail.len != 0 and tail[0] == '{') {
            const end = std.mem.findScalar(u8, tail, '}') orelse return null;
            result.attributes = tail[1..end];
            tail = std.mem.trimStart(u8, tail[end + 1 ..], ws);
        }
        return if (tail.len == 0) result else null;
    }
    fn attrs(self: Directive, d: *Doc) Error!void {
        if (self.attributes.len == 0 and self.label == null) return;
        try d.push("attributes", false);
        defer d.pop();
        var s = std.mem.trim(u8, self.attributes, ws);
        var classes: std.ArrayList(u8) = .empty;
        while (s.len != 0) {
            const end = std.mem.findAny(u8, s, "= \t") orelse s.len;
            if (end == 0) break;
            const key = s[0..end];
            s = std.mem.trimStart(u8, s[end..], ws);
            var val: Str = "";
            if (s.len != 0 and s[0] == '=') {
                s = std.mem.trimStart(u8, s[1..], ws);
                if (s.len != 0 and (s[0] == '"' or s[0] == '\'')) {
                    const quote = s[0];
                    s = s[1..];
                    const j = std.mem.findScalar(u8, s, quote) orelse s.len;
                    val = s[0..j];
                    s = s[@min(j + 1, s.len)..];
                } else {
                    const j = std.mem.findAny(u8, s, ws) orelse s.len;
                    val = s[0..j];
                    s = s[j..];
                }
                s = std.mem.trimStart(u8, s, ws);
            }
            if (key[0] == '.') {
                if (key.len == 1) continue;
                if (classes.items.len != 0) try classes.append(d.a, ' ');
                try classes.appendSlice(d.a, key[1..]);
            } else if (key[0] == '#') {
                if (key.len != 1) try d.string("id", key[1..]);
            } else if (std.mem.findScalar(u8, key, 0) == null) try d.string(try d.a.dupeSentinel(u8, key, 0), val);
        }
        if (classes.items.len != 0) try d.string("class", classes.items);
        if (self.label) |label| try d.string("label", label);
    }
};

// Open containers directly in the JS builder. Unknown directives inside
// one still balance their own closing fences, but remain Markdown text.
pub fn containers(self: Self, d: *Doc, s: Str) Error!void {
    const Frame = struct { count: usize, declared: bool };
    var stack: [96]Frame = undefined;
    var depth: usize = 0;
    var fence: u8 = 0;
    var width: usize = 0;
    var offset: usize = 0;
    var chunk: usize = 0;
    while (offset < s.len) {
        const start = offset;
        const end = std.mem.findScalarPos(u8, s, start, '\n') orelse s.len;
        offset = @min(end + 1, s.len);
        const line = std.mem.trimStart(u8, s[start..end], " ");
        if (line.len == 0 or end - start - line.len > 3) continue;
        const c = line[0];
        if (c != '`' and c != '~' and c != ':') continue;
        var n: usize = 1;
        while (n < line.len and line[n] == c) n += 1;
        if (n < 3) continue;
        if (fence != 0) {
            if (c == fence and n >= width and std.mem.trim(u8, line[n..], ws).len == 0) fence = 0;
            continue;
        }
        if (c != ':') {
            if (c == '`' and std.mem.findScalar(u8, line[n..], c) != null) continue;
            fence = c;
            width = n;
            continue;
        }
        const dir = Directive.parse(line, n) orelse continue;
        if (dir.name.len == 0) {
            if (depth == 0 or n < stack[depth - 1].count) continue;
            depth -= 1;
            if (!stack[depth].declared) continue;
            try d.fragment(s[chunk..start]);
            d.pop();
            d.pop();
        } else {
            const name = self.lookup("container", dir.name);
            if (name == null and depth == 0) continue;
            if (depth == stack.len) return error.InvalidDocument;
            stack[depth] = .{ .count = n, .declared = name != null };
            depth += 1;
            if (name == null) continue;
            try d.fragment(s[chunk..start]);
            try d.object("custom");
            try d.string("name", name.?);
            try dir.attrs(d);
            try d.push("children", true);
        }
        chunk = offset;
    }
    try d.fragment(s[chunk..]);
    while (depth > 0) {
        depth -= 1;
        if (stack[depth].declared) {
            d.pop();
            d.pop();
        }
    }
}
