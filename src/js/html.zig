//! Read the body of a non-executing html5ever document. The parser owns
//! all tag, attribute and text bytes until the QuickJS builder has copied
//! them. No browser, fetch, or intermediate JSON document is involved.
const std = @import("std");
const md = @import("markdown.zig");
const Doc = md.Document;
const Span = md.Span;
const Str = []const u8;
const Key = ?[*:0]const u8;
const Error = error{ InvalidDocument, OutOfMemory };
const Raw = opaque {};
const ws = " \r\n\t\x0c";

extern fn nsh_html_parse([*]const u8, usize, *Node) ?*Raw;
extern fn nsh_html_free(*Raw) void;
extern fn nsh_html_child(*const Raw, usize, *Node) void;
extern fn nsh_html_attr(*const Raw, usize, *Span, *Span) void;

fn eq(a: Str, b: Str) bool {
    return std.mem.eql(u8, a, b);
}
fn oneOf(s: Str, comptime names: Str) bool {
    var parts = std.mem.tokenizeScalar(u8, names, ' ');
    while (parts.next()) |name| if (eq(name, s)) return true;
    return false;
}
fn trim(s: Str) Str {
    return std.mem.trim(u8, s, ws);
}

const block_tags = "address article aside blockquote center dd details dialog dir div dl dt fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6 header hgroup hr legend li main menu nav ol p pre section table ul";
const other_tags = "a abbr area audio b base bdi bdo br button canvas caption cite code col colgroup data datalist del dfn em embed font i iframe img input ins kbd label link map mark math meta meter noscript object option output param picture progress q rp rt ruby s samp script select slot small source span strike strong style sub summary sup svg tbody td template textarea tfoot th thead time title tr track tt u var video wbr";

pub fn recognized(d: *Doc, src: Str) ?Str {
    if (d.flags & 256 != 0) return null;
    const text = trim(src);
    if (text.len < 3 or text[0] != '<') return null;
    const end = std.mem.findAny(u8, text, ws ++ "/>") orelse return null;
    const t = text[1..end];
    if (t.len == 0) return null;
    if (d.ext.lookup("tag", t) != null) return t;
    var parts = std.mem.tokenizeScalar(u8, block_tags ++ " " ++ other_tags, ' ');
    while (parts.next()) |tag| if (std.ascii.eqlIgnoreCase(t, tag)) return tag;
    return null;
}

const Node = extern struct {
    raw: *const Raw,
    name: Span,
    text: Span,
    count: usize,
    attributes: usize,

    fn child(n: Node, i: usize) Node {
        std.debug.assert(i < n.count);
        var out: Node = undefined;
        nsh_html_child(n.raw, i, &out);
        return out;
    }
    fn first(n: Node, wanted: Str) ?Node {
        for (0..n.count) |i| {
            const c = n.child(i);
            if (eq(c.name.slice(), wanted)) return c;
        }
        return null;
    }
    fn attr(n: Node, wanted: Str) ?Str {
        for (0..n.attributes) |i| {
            var key: Span = undefined;
            var value: Span = undefined;
            nsh_html_attr(n.raw, i, &key, &value);
            if (eq(key.slice(), wanted)) return value.slice();
        }
        return null;
    }
    fn css(n: Node, property: Str) ?Str {
        var parts = std.mem.tokenizeScalar(u8, n.attr("style") orelse return null, ';');
        while (parts.next()) |part| {
            const key, const value = std.mem.cut(u8, part, ":") orelse continue;
            if (std.ascii.eqlIgnoreCase(trim(key), property)) return trim(value);
        }
        return null;
    }
    fn hidden(n: Node) bool {
        if (n.name.len == 0) return n.text.len == 0;
        return oneOf(n.name.slice(), "audio base canvas colgroup datalist embed head iframe input link meta noscript object option param script select source style svg template textarea title track video") or
            n.attr("hidden") != null or eq(trim(n.attr("aria-hidden") orelse ""), "true") or std.ascii.eqlIgnoreCase(n.css("display") orelse "", "none");
    }
    fn alignment(n: Node) ?Str {
        const s = trim(n.attr("align") orelse n.css("text-align") orelse return null);
        if (std.ascii.eqlIgnoreCase(s, "center")) return "center";
        if (std.ascii.eqlIgnoreCase(s, "left") or std.ascii.eqlIgnoreCase(s, "start")) return "left";
        if (std.ascii.eqlIgnoreCase(s, "right") or std.ascii.eqlIgnoreCase(s, "end")) return "right";
        return null;
    }
    fn isBlock(n: Node) bool {
        return oneOf(n.name.slice(), block_tags);
    }
    fn custom(n: Node, d: *Doc, name: Str, depth: usize) Error!void {
        try d.string("name", name);
        var raw: std.ArrayList(u8) = .empty;
        try n.collect(d, &raw, depth);
        var collapsed = Run{};
        try collapsed.text(d, raw.items);
        if (collapsed.bytes.items.len != 0) try d.string("text", collapsed.bytes.items);
        if (n.attributes == 0) return;
        try d.push("attributes", false);
        defer d.pop();
        for (0..n.attributes) |i| {
            var key: Span = undefined;
            var value: Span = undefined;
            nsh_html_attr(n.raw, i, &key, &value);
            try d.string(try d.a.dupeSentinel(u8, key.slice(), 0), value.slice());
        }
    }
    fn collect(n: Node, d: *Doc, out: *std.ArrayList(u8), depth: usize) Error!void {
        if (depth > 96) return error.InvalidDocument;
        if (n.hidden()) return;
        if (n.text.len > 0) try out.appendSlice(d.a, n.text.slice());
        for (0..n.count) |i| try n.child(i).collect(d, out, depth + 1);
    }
    fn language(n: Node) ?Str {
        var classes = std.mem.tokenizeAny(u8, n.attr("class") orelse "", ws);
        while (classes.next()) |class| {
            for ([_]Str{ "language-", "lang-" }) |prefix| if (std.mem.startsWith(u8, class, prefix)) return class[prefix.len..];
        }
        return n.attr("lang") orelse n.attr("data-lang");
    }
    fn span(n: Node) u32 {
        return std.math.clamp(std.fmt.parseInt(u32, n.attr("colspan") orelse return 1, 10) catch 1, 1, 64);
    }
};

// Keep pending HTML whitespace outside inline marks. A break discards
// it. Transparent elements contribute to the same contiguous text run.
const Part = struct {
    kind: Str,
    value: Str = "",
    node: ?Node = null,
    children: []const Part = &.{},
};
const Run = struct {
    parts: std.ArrayList(Part) = .empty,
    bytes: std.ArrayList(u8) = .empty,
    leading: bool = false,
    pending: bool = false,

    fn space(r: *Run, d: *Doc) Error!void {
        if (!r.pending) return;
        if (r.bytes.items.len > 0 or (r.parts.items.len > 0 and !eq(r.parts.items[r.parts.items.len - 1].kind, "break"))) {
            try r.bytes.append(d.a, ' ');
        } else if (r.parts.items.len == 0) r.leading = true;
        r.pending = false;
    }
    fn text(r: *Run, d: *Doc, src: Str) Error!void {
        for (src) |c| {
            if (std.mem.findScalar(u8, ws, c) != null) {
                r.pending = true;
                continue;
            }
            try r.space(d);
            try r.bytes.append(d.a, c);
        }
    }
    fn flush(r: *Run, d: *Doc) Error!void {
        if (r.bytes.items.len == 0) return;
        try r.parts.append(d.a, .{ .kind = "text", .value = r.bytes.items });
        r.bytes = .empty;
    }
    fn add(r: *Run, d: *Doc, p: Part) Error!void {
        if (eq(p.kind, "break")) r.pending = false else try r.space(d);
        try r.flush(d);
        try r.parts.append(d.a, p);
    }
    fn children(r: *Run, d: *Doc, n: Node, depth: usize) Error!void {
        for (0..n.count) |i| try r.read(d, n.child(i), depth + 1);
    }
    fn read(r: *Run, d: *Doc, n: Node, depth: usize) Error!void {
        if (depth > 96) return error.InvalidDocument;
        if (n.hidden()) return;
        if (n.text.len > 0) return r.text(d, n.text.slice());
        const t = n.name.slice();
        if (d.ext.lookup("tag", t)) |name| {
            var inner = Run{};
            try inner.children(d, n, depth);
            return r.add(d, .{ .kind = "custom", .value = name, .node = n, .children = try inner.finish(d) });
        }
        if (eq(t, "br")) return r.add(d, .{ .kind = "break" });
        if (eq(t, "img")) {
            if (d.flags & 32 == 0 or n.attr("src") == null) return r.text(d, n.attr("alt") orelse "");
            return r.add(d, .{ .kind = "image", .node = n });
        }
        if (eq(t, "q")) {
            try r.text(d, "“");
            try r.children(d, n, depth);
            return r.text(d, "”");
        }
        if (oneOf(t, "code tt samp kbd")) {
            var raw: std.ArrayList(u8) = .empty;
            try n.collect(d, &raw, depth);
            var code = Run{};
            try code.text(d, raw.items);
            return r.add(d, .{ .kind = if (eq(t, "kbd")) "keyboard" else "code", .value = code.bytes.items });
        }
        const color = if (eq(t, "mark")) n.css("background-color") orelse n.css("background") else if (oneOf(t, "span font")) n.css("color") orelse n.attr("color") else null;
        const kind: ?Str = if (oneOf(t, "b strong")) "strong" else if (oneOf(t, "em i cite dfn var")) "emphasis" else if (oneOf(t, "del strike s")) "strikethrough" else if (oneOf(t, "u ins")) "underline" else if (eq(t, "sup")) "superscript" else if (eq(t, "sub")) "subscript" else if (eq(t, "small")) "small" else if (eq(t, "mark")) "highlight" else if (color != null) "textStyle" else if (eq(t, "a") and d.flags & 16 != 0 and n.attr("href") != null) "link" else null;
        if (kind) |mark| {
            var inner = Run{};
            try inner.children(d, n, depth);
            try inner.flush(d);
            r.pending = r.pending or inner.leading;
            if (inner.parts.items.len > 0) try r.add(d, .{ .kind = mark, .value = color orelse "", .children = inner.parts.items, .node = n });
            r.pending = r.pending or inner.pending;
            return;
        }
        if (n.isBlock() and (r.bytes.items.len != 0 or r.parts.items.len != 0)) try r.add(d, .{ .kind = "break" });
        try r.children(d, n, depth);
    }
    fn finish(r: *Run, d: *Doc) Error![]const Part {
        try r.flush(d);
        const parts = r.parts.items;
        r.* = .{};
        if (parts.len == 1 and eq(parts[0].kind, "break")) return &.{};
        return parts;
    }
};

fn writeParts(d: *Doc, key: Key, parts: []const Part) Error!void {
    try d.push(key, true);
    defer d.pop();
    try emitParts(d, parts);
}
fn emitParts(d: *Doc, parts: []const Part) Error!void {
    for (parts) |part| {
        if (eq(part.kind, "text")) {
            try d.textNode(part.value);
            continue;
        }
        try d.object(part.kind);
        defer d.pop();
        if (eq(part.kind, "keyboard")) try d.visible("text", part.value) else if (eq(part.kind, "code")) try d.visible("code", part.value) else if (part.node) |n| {
            if (eq(part.kind, "custom")) try n.custom(d, part.value, 0) else if (eq(part.kind, "image")) {
                try d.string("src", n.attr("src").?);
                try d.visible("alt", n.attr("alt") orelse "");
                inline for (.{ "width", "height" }) |axis| {
                    if (n.css(axis) orelse n.attr(axis)) |raw| {
                        const value = trim(raw);
                        if (std.mem.endsWith(u8, value, "%")) {
                            const percent = std.fmt.parseFloat(f32, value[0 .. value.len - 1]) catch -1;
                            if (std.math.isFinite(percent) and percent >= 0) try d.string(axis, value);
                        } else {
                            const num = if (std.mem.endsWith(u8, value, "px")) value[0 .. value.len - 2] else value;
                            if (std.fmt.parseInt(u32, num, 10)) |v| try d.number(axis, v) else |_| {}
                        }
                    }
                }
            } else if (eq(part.kind, "link")) try d.string("url", n.attr("href").?) else if (part.value.len > 0) try d.string("color", part.value);
            if (oneOf(part.kind, "image link")) if (n.attr("title")) |title| try d.string("title", title);
            if (part.children.len > 0) {
                const prior = d.in_link;
                if (eq(part.kind, "link")) d.in_link = true;
                try writeParts(d, "content", part.children);
                d.in_link = prior;
            }
        }
    }
}

fn paragraph(d: *Doc, r: *Run, alignment: ?Str, heading: ?Node) Error!void {
    const parts = try r.finish(d);
    if (parts.len == 0) return;
    try d.object(if (heading != null) "heading" else "paragraph");
    defer d.pop();
    if (alignment) |a| try d.string("align", a);
    if (heading) |h| {
        try d.number("level", h.name.slice()[1] - '0');
        d.in_heading = true;
        d.heading.clearRetainingCapacity();
    }
    try writeParts(d, "content", parts);
    if (heading) |h| {
        d.in_heading = false;
        const id = h.attr("id") orelse "";
        if (id.len == 0) try d.anchor() else try d.string("anchor", id);
    }
}

fn list(d: *Doc, n: Node, depth: usize) Error!void {
    try d.object("list");
    defer d.pop();
    try d.boolean("ordered", eq(n.name.slice(), "ol"));
    try d.number("start", std.fmt.parseInt(u32, n.attr("start") orelse "1", 10) catch 1);
    try d.push("items", true);
    defer d.pop();
    for (0..n.count) |i| {
        const item = n.child(i);
        if (!eq(item.name.slice(), "li") or item.hidden()) continue;
        try d.push(null, false);
        defer d.pop();
        if (item.first("input") orelse if (item.first("p")) |p| p.first("input") else null) |box| {
            if (std.ascii.eqlIgnoreCase(box.attr("type") orelse "", "checkbox"))
                try d.boolean("checked", box.attr("checked") != null);
        }
        try d.push("children", true);
        defer d.pop();
        try blocks(d, item, depth + 1, null);
    }
}

fn tableRow(d: *Doc, row: Node, key: Key, depth: usize) Error!void {
    try d.push(key, true);
    defer d.pop();
    for (0..row.count) |i| {
        const cell = row.child(i);
        if (!oneOf(cell.name.slice(), "th td") or cell.hidden()) continue;
        try d.push(null, false);
        defer d.pop();
        if (cell.span() > 1) try d.number("colspan", cell.span());
        var r = Run{};
        try r.children(d, cell, depth + 1);
        try writeParts(d, "content", try r.finish(d));
    }
}

fn table(d: *Doc, n: Node, depth: usize) Error!void {
    var rows: std.ArrayList(Node) = .empty;
    for (0..n.count) |i| {
        const group = n.child(i);
        if (group.hidden()) continue;
        if (eq(group.name.slice(), "caption")) try blocks(d, group, depth + 1, null);
        if (oneOf(group.name.slice(), "tbody thead tfoot")) for (0..group.count) |j| {
            const row = group.child(j);
            if (eq(row.name.slice(), "tr") and !row.hidden()) try rows.append(d.a, row);
        };
    }
    if (rows.items.len == 0) return;
    const head = rows.items[0].first("th") != null and rows.items[0].first("td") == null;
    var alignments: std.ArrayList(?Str) = .empty;
    for (rows.items, 0..) |row, j| {
        var col: usize = 0;
        for (0..row.count) |i| {
            const cell = row.child(i);
            if (!oneOf(cell.name.slice(), "th td") or cell.hidden()) continue;
            const alignment = cell.alignment();
            for (0..cell.span()) |_| {
                if (col == alignments.items.len) try alignments.append(d.a, null);
                if (j <= @intFromBool(head) and alignments.items[col] == null) alignments.items[col] = alignment;
                col += 1;
            }
        }
    }
    if (alignments.items.len == 0) return;
    try d.object("table");
    defer d.pop();
    try d.push("align", true);
    for (alignments.items) |a| try d.string(null, a orelse "none");
    d.pop();
    if (head) try tableRow(d, rows.items[0], "head", depth) else {
        try d.push("head", true);
        d.pop();
    }
    try d.push("rows", true);
    defer d.pop();
    for (rows.items[@intFromBool(head)..]) |row| try tableRow(d, row, null, depth);
}

fn blocks(d: *Doc, parent: Node, depth: usize, inherited: ?Str) Error!void {
    if (depth > 96) return error.InvalidDocument;
    var r = Run{};
    for (0..parent.count) |i| {
        const n = parent.child(i);
        const t = n.name.slice();
        if (n.hidden() or (eq(parent.name.slice(), "details") and eq(t, "summary"))) continue;
        if (d.ext.lookup("tag", t)) |name| {
            const standalone = for (0..parent.count) |j| {
                if (i == j) continue;
                const sibling = parent.child(j);
                if (sibling.name.len != 0 or trim(sibling.text.slice()).len != 0) break false;
            } else true;
            if (standalone) {
                try paragraph(d, &r, inherited, null);
                try d.object("custom");
                defer d.pop();
                try n.custom(d, name, depth);
                try d.push("children", true);
                defer d.pop();
                try blocks(d, n, depth + 1, null);
                continue;
            }
        }
        if (!n.isBlock()) {
            try r.read(d, n, depth + 1);
            continue;
        }
        try paragraph(d, &r, inherited, null);
        const alignment = if (eq(t, "center")) "center" else n.alignment() orelse inherited;
        if (oneOf(t, "h1 h2 h3 h4 h5 h6 p dt")) {
            if (eq(t, "dt")) {
                var inner = Run{};
                try inner.children(d, n, depth);
                try r.add(d, .{ .kind = "strong", .node = n, .children = try inner.finish(d) });
            } else try r.children(d, n, depth);
            try paragraph(d, &r, alignment, if (t[0] == 'h') n else null);
        } else if (eq(t, "hr")) {
            try d.object("rule");
            d.pop();
        } else if (eq(t, "pre")) {
            var code: std.ArrayList(u8) = .empty;
            try n.collect(d, &code, depth);
            if (std.mem.endsWith(u8, code.items, "\n")) _ = code.pop();
            try d.object("codeBlock");
            defer d.pop();
            try d.string("code", code.items);
            const child_lang = if (n.first("code")) |c| c.language() else null;
            if (child_lang orelse n.language()) |lang| try d.string("language", lang);
        } else if (oneOf(t, "ul ol dir menu")) {
            try list(d, n, depth);
        } else if (eq(t, "table")) {
            try table(d, n, depth);
        } else if (oneOf(t, "blockquote details")) {
            try d.object(t);
            defer d.pop();
            if (eq(t, "details")) {
                try d.boolean("open", n.attr("open") != null);
                if (n.first("summary")) |c| try r.children(d, c, depth);
                try writeParts(d, "summary", try r.finish(d));
            }
            try d.push("children", true);
            defer d.pop();
            try blocks(d, n, depth + 1, alignment);
        } else try blocks(d, n, depth + 1, alignment);
    }
    try paragraph(d, &r, inherited, null);
}

pub fn parse(d: *Doc, src: Str) Error!void {
    try d.push("blocks", true);
    defer d.pop();
    try fragment(d, src, false);
}
pub fn fragment(d: *Doc, src: Str, in_text: bool) Error!void {
    var root: Node = undefined;
    const dom = nsh_html_parse(src.ptr, src.len, &root) orelse return error.InvalidDocument;
    defer nsh_html_free(dom);
    const html = root.first("html") orelse return;
    const body = html.first("body") orelse return;
    if (body.hidden()) return;
    if (in_text) {
        var run = Run{};
        try run.children(d, body, 0);
        try emitParts(d, try run.finish(d));
    } else try blocks(d, body, 0, body.alignment());
}
