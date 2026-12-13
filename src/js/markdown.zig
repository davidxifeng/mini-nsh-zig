//! Convert borrowed markdown-rs nodes to the nsh/base TextViewDocument contract.
//! A document-local arena holds only indexes, anchors and normalized strings.
const std = @import("std");
const Str = []const u8;
const Raw = opaque {};
const Key = ?[*:0]const u8;
const Error = error{ OutOfMemory, InvalidDocument };
pub const Span = extern struct {
    ptr: ?[*]const u8,
    len: usize,
    pub fn slice(self: Span) Str {
        return if (self.ptr) |p| p[0..self.len] else "";
    }
};

// Shared with vendor/taffy_ffi/src/markdown_bridge.rs.
const Kind = enum(u32) {
    skip,
    root,
    paragraph,
    heading,
    blockquote,
    list,
    item,
    codeBlock,
    math,
    table,
    row,
    cell,
    rule,
    definition,
    footnote,
    text,
    strong,
    emphasis,
    strikethrough,
    code,
    inlineMath,
    @"break",
    link,
    image,
    linkRef,
    imageRef,
    footnoteReference,
    html,
    frontmatter,
};
const View = extern struct {
    children: *const Raw,
    count: usize,
    offset: usize,
    text: Span,
    extra: Span,
    title: Span,
    kind: Kind,
    flags: u32,
    number: u32,
    fn child(self: View, index: usize) View {
        std.debug.assert(index < self.count);
        return read(self.children, index);
    }
    fn label(self: View) Str {
        return if (self.extra.len > 0) self.extra.slice() else self.text.slice();
    }
};
fn read(base: *const Raw, i: usize) View {
    var result: View = undefined;
    nsh_md_read(base, i, &result);
    return result;
}
extern fn nsh_md_parse([*]const u8, usize, u32) ?*Raw;
extern fn nsh_md_read(*const Raw, usize, *View) void;
extern fn nsh_md_free(*Raw) void;
extern fn nsh_md_align(*const Raw, usize, usize) u8;
extern fn nsh_md_slug([*]const u8, usize, [*]u8, usize) usize;
extern fn nsh_md_push(*anyopaque, Key, bool) bool;
extern fn nsh_md_pop(*anyopaque) void;
extern fn nsh_md_string(*anyopaque, Key, [*]const u8, usize) bool;
extern fn nsh_md_number(*anyopaque, Key, u32) bool;
extern fn nsh_md_bool(*anyopaque, Key, bool) bool;

const html = @import("html.zig");
const Ext = @import("markdown_extensions.zig");

pub fn parse(alloc: std.mem.Allocator, builder: *anyopaque, src: Str, flags: u32, extensions: Str) Error!void {
    var doc = Document{ .a = alloc, .b = builder, .flags = flags };
    if (extensions.len != 0) doc.ext = try Ext.init(alloc, extensions);
    defer doc.ext.deinit();
    if (flags & 128 != 0) return @import("html.zig").parse(&doc, src);
    const text = if (std.mem.findScalar(u8, src, '\r') == null) src else try normalize(alloc, src);
    doc.source = text;
    defer for (doc.fragments.items) |raw| nsh_md_free(raw);
    if (doc.ext.has_containers and std.mem.find(u8, text, ":::") != null) {
        try doc.push("blocks", true);
        try doc.ext.containers(&doc, text);
        doc.pop();
    } else {
        const raw = nsh_md_parse(text.ptr, text.len, flags) orelse return error.InvalidDocument;
        defer nsh_md_free(raw);
        const root = read(raw, 0);
        try doc.index(root, 0);
        try doc.blocks("blocks", root, null);
        if (flags & 64 != 0) try doc.streamBoundary(root, src);
        return writeNotes(&doc);
    }
    try writeNotes(&doc);
}

fn writeNotes(doc: *Document) Error!void {
    if (doc.notes.items.len > 0) {
        try doc.push("footnotes", true);
        defer doc.pop();
        // One note may refer to others. Mark each before visiting its children.
        var i: usize = 0;
        while (i < doc.notes.items.len) : (i += 1) {
            const note = doc.notes.items[i];
            try doc.push(null, false);
            defer doc.pop();
            try doc.string("label", note.label());
            try doc.number("index", @intCast(i + 1));
            try doc.blocks("children", note, null);
        }
    }
}

fn normalize(a: std.mem.Allocator, src: Str) !Str {
    const out = try a.alloc(u8, src.len);
    var len: usize = 0;
    for (src, 0..) |c, i| {
        if (c == '\n' and i > 0 and src[i - 1] == '\r') continue;
        out[len] = if (c == '\r') '\n' else c;
        len += 1;
    }
    return out[0..len];
}

const Alert = struct { name: Str, start: usize, rest: Str };
fn alert(v: View) ?Alert {
    if (v.count == 0) return null;
    const p = v.child(0);
    if (p.kind != .paragraph or p.count == 0) return null;
    const first = p.child(0);
    const t = first.text.slice();
    if (first.kind != .text or !std.mem.startsWith(u8, t, "[!")) return null;
    const end = std.mem.findScalar(u8, t, ']') orelse return null;
    const rest = std.mem.trimStart(u8, t[end + 1 ..], " \t");
    for ([_]Str{ "note", "warning", "tip", "important", "caution" }) |name| {
        if (!std.ascii.eqlIgnoreCase(name, t[2..end])) continue;
        if (rest.len != 0) return if (rest[0] == '\n') .{ .name = name, .rest = rest[1..], .start = 1 } else null;
        if (p.count > 1 and p.child(1).kind != .@"break") return null;
        return .{ .name = name, .rest = "", .start = @min(p.count, 2) };
    }
    return null;
}

pub const Document = struct {
    a: std.mem.Allocator,
    b: *anyopaque,
    flags: u32,
    definitions: std.StringHashMapUnmanaged(View) = .empty,
    footnotes: std.StringHashMapUnmanaged(View) = .empty,
    numbers: std.StringHashMapUnmanaged(u32) = .empty,
    notes: std.ArrayList(View) = .empty,
    anchors: std.StringHashMapUnmanaged(u32) = .empty,
    heading: std.ArrayList(u8) = .empty,
    in_heading: bool = false,
    in_link: bool = false,
    ext: Ext = .{},
    source: Str = "",
    fragments: std.ArrayList(*Raw) = .empty,

    pub fn fragment(d: *Document, s: Str) Error!void {
        if (std.mem.trim(u8, s, " \n\t").len == 0) return;
        try d.fragments.ensureUnusedCapacity(d.a, 1);
        const raw = nsh_md_parse(s.ptr, s.len, d.flags) orelse return error.InvalidDocument;
        d.fragments.appendAssumeCapacity(raw);
        d.source = s;
        defer d.source = "";
        const root = read(raw, 0);
        try d.index(root, 0);
        try d.blockContents(root, null);
    }

    // Internal metadata for an append-only TextView. No blank-line guesses
    // within lists, quotes, code or math. Only freeze through a completed
    // paragraph followed by another top-level paragraph with a complete line.
    fn streamBoundary(d: *Document, root: View, src: Str) Error!void {
        const coupled = d.definitions.count() != 0 or d.footnotes.count() != 0 or
            d.flags & 2 != 0 or std.mem.findScalar(u8, src, '\r') != null;
        if (coupled or d.anchors.count() != 0) try d.boolean("_global", true);
        if (coupled) return;
        if (root.count < 2) return;
        var i = root.count - 1;
        while (i > 0) : (i -= 1) {
            const node = root.child(i);
            const at = node.offset;
            if (node.kind != .paragraph or root.child(i - 1).kind != .paragraph or at < 2 or at >= src.len) continue;
            if (!std.mem.eql(u8, src[at - 2 .. at], "\n\n") or std.mem.findScalar(u8, src[at..], '\n') == null) continue;
            const units = std.unicode.calcUtf16LeLen(src[0..at]) catch return error.InvalidDocument;
            try d.number("_offset", @intCast(units));
            try d.number("_keep", @intCast(i));
            return;
        }
    }
    pub fn push(d: *Document, key: Key, array: bool) Error!void {
        if (!nsh_md_push(d.b, key, array)) return error.InvalidDocument;
    }
    pub fn pop(d: *Document) void {
        nsh_md_pop(d.b);
    }
    pub fn string(d: *Document, key: Key, s: Str) Error!void {
        if (!nsh_md_string(d.b, key, s.ptr, s.len)) return error.OutOfMemory;
    }
    pub fn number(d: *Document, key: Key, n: u32) Error!void {
        if (!nsh_md_number(d.b, key, n)) return error.OutOfMemory;
    }
    pub fn boolean(d: *Document, key: Key, v: bool) Error!void {
        if (!nsh_md_bool(d.b, key, v)) return error.OutOfMemory;
    }
    pub fn object(d: *Document, kind: Str) Error!void {
        try d.push(null, false);
        try d.string("type", kind);
    }
    pub fn visible(d: *Document, key: Key, s: Str) Error!void {
        if (d.in_heading) try d.heading.appendSlice(d.a, s);
        try d.string(key, s);
    }
    fn index(d: *Document, node: View, depth: usize) Error!void {
        if (depth > 96) return error.InvalidDocument;
        if (node.kind == .definition or node.kind == .footnote) {
            const map = if (node.kind == .definition) &d.definitions else &d.footnotes;
            const g = try map.getOrPut(d.a, node.text.slice());
            if (!g.found_existing) g.value_ptr.* = node;
        }
        for (0..node.count) |i| {
            const ch = node.child(i);
            if (ch.count > 0 or ch.kind == .definition or ch.kind == .footnote) try d.index(ch, depth + 1);
        }
    }
    pub fn anchor(d: *Document) Error!void {
        const label = d.heading.items;
        const buf = try d.a.alloc(u8, label.len * 3);
        const base = buf[0..nsh_md_slug(label.ptr, label.len, buf.ptr, buf.len)];
        var name: Str = base;
        const g = try d.anchors.getOrPut(d.a, base);
        if (!g.found_existing) g.value_ptr.* = 0 else {
            while (true) {
                g.value_ptr.* += 1;
                name = try std.fmt.allocPrint(d.a, "{s}-{d}", .{ base, g.value_ptr.* });
                if (!d.anchors.contains(name)) break;
            }
            try d.anchors.put(d.a, name, 0);
        }
        if (name.len != 0) try d.string("anchor", name);
    }
    fn blocks(d: *Document, key: Key, parent: View, marker: ?Alert) Error!void {
        try d.push(key, true);
        defer d.pop();
        try d.blockContents(parent, marker);
    }
    fn blockContents(d: *Document, parent: View, marker: ?Alert) Error!void {
        for (0..parent.count) |i| {
            const v = parent.child(i);
            const prefix = if (i == 0) marker else null;
            if (prefix) |m| if (m.rest.len == 0 and m.start >= v.count) continue;
            if (v.kind == .html and html.recognized(d, v.text.slice()) != null) {
                try html.fragment(d, v.text.slice(), false);
                continue;
            }
            if (v.kind == .codeBlock and v.extra.len > 0) {
                if (d.ext.lookup("language", v.extra.slice())) |name| {
                    try d.object("custom");
                    defer d.pop();
                    try d.string("name", name);
                    try d.string("text", v.text.slice());
                    if (v.title.len != 0) {
                        try d.push("attributes", false);
                        try d.string("meta", v.title.slice());
                        d.pop();
                    }
                    continue;
                }
            }
            switch (v.kind) {
                .skip, .footnote, .definition => continue,
                .html => try d.object("paragraph"),
                .frontmatter => try d.object("custom"),
                else => try d.object(@tagName(v.kind)),
            }
            defer d.pop();
            switch (v.kind) {
                .frontmatter => {
                    try d.string("name", "frontmatter");
                    try d.string("text", v.text.slice());
                },
                .paragraph => try d.content(v, prefix),
                .html => {
                    try d.push("content", true);
                    defer d.pop();
                    try d.text(v.text.slice());
                },
                .heading => {
                    try d.number("level", v.number);
                    d.heading.clearRetainingCapacity();
                    d.in_heading = true;
                    try d.content(v, null);
                    d.in_heading = false;
                    try d.anchor();
                },
                .blockquote => {
                    const m = if (d.flags & 4 != 0) alert(v) else null;
                    if (m) |a| try d.string("alert", a.name);
                    try d.blocks("children", v, m);
                },
                .list => {
                    try d.boolean("ordered", v.flags & 1 != 0);
                    try d.number("start", v.number);
                    var loose = v.flags & 2 != 0;
                    try d.push("items", true);
                    for (0..v.count) |j| {
                        const item = v.child(j);
                        loose = loose or item.flags & 4 != 0;
                        try d.push(null, false);
                        defer d.pop();
                        if (item.flags & 3 != 0) try d.boolean("checked", item.flags & 3 == 2);
                        try d.blocks("children", item, null);
                    }
                    d.pop();
                    try d.boolean("loose", loose);
                },
                .table => {
                    try d.push("align", true);
                    const names = [_]Str{ "none", "left", "center", "right" };
                    for (0..v.number) |col| try d.string(null, names[nsh_md_align(parent.children, i, col)]);
                    d.pop();
                    try d.row("head", v.child(0));
                    try d.push("rows", true);
                    defer d.pop();
                    for (1..v.count) |j| try d.row(null, v.child(j));
                },
                .math => try d.string("tex", v.text.slice()),
                .codeBlock => {
                    try d.string("code", v.text.slice());
                    if (v.extra.len > 0) try d.string("language", v.extra.slice());
                    if (v.title.len > 0) try d.string("meta", v.title.slice());
                },
                .rule => {},
                else => return error.InvalidDocument,
            }
        }
    }
    fn row(d: *Document, key: Key, v: View) Error!void {
        try d.push(key, true);
        defer d.pop();
        for (0..v.count) |j| {
            try d.push(null, false);
            defer d.pop();
            try d.content(v.child(j), null);
        }
    }
    fn content(d: *Document, v: View, marker: ?Alert) Error!void {
        try d.push("content", true);
        defer d.pop();
        var pending = Pending{};
        if (marker) |m| try pending.add(d, m.rest);
        try d.inlines(v, if (marker) |m| m.start else 0, &pending);
        try pending.flush(d);
    }
    pub fn textNode(d: *Document, s: Str) Error!void {
        if (!d.in_link and d.ext.patterns.len != 0 and s.len != 0) return d.ext.split(d, s);
        return d.literal(s);
    }
    pub fn literal(d: *Document, s: Str) Error!void {
        if (s.len == 0) return;
        try d.object("text");
        defer d.pop();
        try d.visible("text", s);
    }
    fn text(d: *Document, s: Str) Error!void {
        if (std.mem.findScalar(u8, s, '\n') == null) return d.textNode(s);
        if (d.in_heading or d.flags & 8 == 0) return d.textNode(try std.mem.replaceOwned(u8, d.a, s, "\n", " "));
        var lines = std.mem.splitScalar(u8, s, '\n');
        while (lines.next()) |line| {
            try d.textNode(line);
            if (lines.peek() != null) {
                try d.object("break");
                d.pop();
            }
        }
    }
    // Disabling a link splices its contents into the surrounding paragraph.
    // Borrow the first fragment. Only allocate when another piece joins it.
    const Pending = struct {
        first: Str = "",
        joined: std.ArrayList(u8) = .empty,
        fn add(p: *Pending, d: *Document, s: Str) Error!void {
            if (s.len == 0) return;
            if (p.first.len == 0) {
                p.first = s;
                return;
            }
            if (p.joined.items.len == 0) try p.joined.appendSlice(d.a, p.first);
            try p.joined.appendSlice(d.a, s);
        }
        fn flush(p: *Pending, d: *Document) Error!void {
            if (p.first.len == 0) return;
            try d.text(if (p.joined.items.len == 0) p.first else p.joined.items);
            p.first = "";
            p.joined.clearRetainingCapacity();
        }
    };
    fn inlines(d: *Document, parent: View, start: usize, pending: *Pending) Error!void {
        var i = start;
        var budget = parent.count * 2;
        while (i < parent.count) : (i += 1) {
            const v = parent.child(i);
            const s = v.text.slice();
            if (v.kind == .text or (v.kind == .html and html.recognized(d, s) == null)) {
                try pending.add(d, s);
                continue;
            }
            if (d.flags & 32 == 0 and (v.kind == .image or v.kind == .imageRef)) {
                try pending.add(d, v.extra.slice());
                continue;
            }
            if (d.flags & 16 == 0 and (v.kind == .link or v.kind == .linkRef)) {
                try d.inlines(v, 0, pending);
                continue;
            }
            try pending.flush(d);
            switch (v.kind) {
                .html => {
                    const name = html.recognized(d, s).?;
                    const single = std.mem.endsWith(u8, s, "/>") or std.mem.eql(u8, name, "img") or std.mem.eql(u8, name, "br");
                    if (single) {
                        try html.fragment(d, s, true);
                        continue;
                    }
                    var nested: usize = 0;
                    var j = i + 1;
                    while (j < parent.count and budget > 0) : (j += 1) {
                        budget -= 1;
                        const other = parent.child(j);
                        if (other.kind != .html) continue;
                        const tag = other.text.slice();
                        if (std.mem.startsWith(u8, tag, "</") and std.mem.endsWith(u8, tag, ">") and std.ascii.eqlIgnoreCase(std.mem.trim(u8, tag[2 .. tag.len - 1], " \t\n"), name)) {
                            if (nested > 0) {
                                nested -= 1;
                                continue;
                            }
                            const end = other.offset + tag.len;
                            if (v.offset < end and end <= d.source.len) {
                                try html.fragment(d, d.source[v.offset..end], true);
                                i = j;
                            } else try d.text(s);
                            break;
                        }
                        if (!std.mem.endsWith(u8, tag, "/>") and std.ascii.eqlIgnoreCase(name, html.recognized(d, tag) orelse continue)) nested += 1;
                    } else try d.text(s);
                },
                .strong, .emphasis, .strikethrough, .@"break", .code, .inlineMath => {
                    try d.object(if (v.kind == .inlineMath) "math" else @tagName(v.kind));
                    defer d.pop();
                    switch (v.kind) {
                        .code => try d.visible("code", s),
                        .inlineMath => try d.visible("tex", s),
                        .@"break" => {},
                        else => try d.content(v, null),
                    }
                },
                .link, .image, .linkRef, .imageRef => {
                    const image = v.kind == .image or v.kind == .imageRef;
                    const ref = v.kind == .imageRef or v.kind == .linkRef;
                    const target = if (ref) d.definitions.get(s) orelse return error.InvalidDocument else v;
                    try d.object(if (image) "image" else "link");
                    defer d.pop();
                    try d.string(if (image) "src" else "url", if (ref) target.extra.slice() else s);
                    if (target.title.len > 0) try d.string("title", target.title.slice());
                    if (image) try d.visible("alt", v.extra.slice()) else {
                        const prior = d.in_link;
                        d.in_link = true;
                        try d.content(v, null);
                        d.in_link = prior;
                    }
                },
                .footnoteReference => {
                    const g = try d.numbers.getOrPut(d.a, s);
                    if (!g.found_existing) {
                        try d.notes.append(d.a, d.footnotes.get(s) orelse return error.InvalidDocument);
                        g.value_ptr.* = @intCast(d.notes.items.len);
                    }
                    try d.object("footnoteReference");
                    defer d.pop();
                    try d.string("label", v.label());
                    try d.number("index", g.value_ptr.*);
                    if (d.in_heading) try d.heading.print(d.a, "[{d}]", .{g.value_ptr.*});
                },
                else => return error.InvalidDocument,
            }
        }
    }
};
