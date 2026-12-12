//! A TextMate checkpoint after each parsed newline. A document owns no
//! backing text. The caller lends a bounded slice starting at next(), and
//! holds exclusive access until the worker returns it.
const std = @import("std");
const mem = std.mem;
const alloc = std.heap.c_allocator;
const now = @import("trace.zig").now;
const State = opaque {};
const Str = []const u8;
const Kind = enum(u8) { none, comment, keyword, string, number, title, attr, built, deletion, bold, italic, operator, storage };
// Index 0 inherits the editor's ink. Font-only spans have no color.
export fn nsh_syntax_color(kind: u8, dark: bool) u32 {
    const light = [_]u32{ 0, 0x6e7781, 0x8250df, 0x116329, 0x953800, 0x0550ae, 0x7d4e00, 0x0a7285, 0xcf222e };
    const night = [_]u32{ 0, 0x7d7a72, 0xc4a7ff, 0x9fd68a, 0xf5b27a, 0x82b8ff, 0xf0c674, 0x6fd3d8, 0xf87171 };
    return if (kind >= light.len) 0 else if (dark) night[kind] else light[kind];
}
const Span = extern struct { start: usize, end: usize, kind: Kind };
const Mark = struct { at: usize, state: *State };

extern fn nsh_grammar_open([*]const u8, usize) ?*State;
extern fn nsh_grammar_free(*State) void;
extern fn nsh_grammar_equal(*const State, *const State) bool;
extern fn nsh_grammar_line(*const State, [*]const u8, usize, *Writer, *const @TypeOf(classify), *const @TypeOf(emit)) *State;

fn matches(name: Str, comptime scopes: []const Str) bool {
    inline for (scopes) |scope| {
        if (mem.startsWith(u8, name, scope) and (name.len == scope.len or name[scope.len] == '.')) return true;
    }
    return false;
}

// Match the same TextMate scope families and reading colors as nsh-base.
// The grammar bridge caches this classification by interned scope.
fn classify(ptr: [*]const u8, len: usize) callconv(.c) Kind {
    const name = ptr[0..len];
    if (matches(name, &.{"comment"})) return .comment;
    if (matches(name, &.{ "string", "constant.character.escape", "markup.inserted" })) return .string;
    if (matches(name, &.{ "constant", "support.constant", "variable.other.constant", "entity.name.constant" })) return .number;
    if (matches(name, &.{ "meta.mapping.key", "meta.object-literal.key", "support.type.property-name", "entity.other.attribute-name", "variable.parameter", "variable.language", "variable.other.property", "variable.other.object.property", "variable.other.member", "entity.name.tag.yaml", "entity.name.tag.toml" }) or
        (matches(name, &.{"variable.other"}) and mem.endsWith(u8, name, ".shell"))) return .attr;
    if (matches(name, &.{ "support.function.builtin", "support.macro", "support.type", "entity.name.tag" })) return .built;
    if (matches(name, &.{"keyword.operator"})) return .operator;
    if (matches(name, &.{"storage.type"})) {
        if (mem.countScalar(u8, name, '.') < 3) return .storage;
        if (matches(name[13..], &.{ "class", "enum", "function", "impl", "interface", "module", "namespace", "struct", "trait", "type.type", "union", "def", "fn" })) return .keyword;
        return .built;
    }
    if (matches(name, &.{ "keyword", "storage", "entity.name.section", "markup.heading" })) return .keyword;
    if (matches(name, &.{ "entity.name", "entity.other.inherited-class", "support.function", "support.class", "variable.function" })) return .title;
    if (matches(name, &.{"markup.deleted"})) return .deletion;
    if (matches(name, &.{"markup.bold"})) return .bold;
    if (matches(name, &.{"markup.italic"})) return .italic;
    return .none;
}

fn settle(kind: Kind, text: Str) Kind {
    if (kind == .operator) {
        for (text) |ch| if (!std.ascii.isAlphabetic(ch)) return .none;
        return .keyword;
    }
    if (kind != .storage) return kind;
    for ([_]Str{ "let", "const", "var", "static", "mut", "fn", "func", "function", "def", "class", "struct", "enum", "union", "trait", "impl", "type", "interface", "module", "mod", "namespace", "typedef", "val", "extern", "async" }) |s| {
        if (mem.eql(u8, text, s)) return .keyword;
    }
    return .built;
}

fn language(input: Str) Str {
    const name = mem.trim(u8, input, " \n\t\r");
    for ([_]Str{ "", "text", "txt", "plain", "plaintext" }) |s| if (std.ascii.eqlIgnoreCase(name, s)) return "";
    const aliases = [_][2]Str{
        .{ "shell", "sh" },              .{ "console", "sh" },       .{ "shellscript", "sh" },  .{ "shellsession", "sh" }, .{ "golang", "go" },
        .{ "jsx", "tsx" },               .{ "mjs", "js" },           .{ "cjs", "js" },          .{ "c++", "cpp" },         .{ "c#", "cs" },
        .{ "csharp", "cs" },             .{ "fsharp", "F#" },        .{ "jsonc", "json" },      .{ "json5", "json" },      .{ "objective-c", "m" },
        .{ "objc", "m" },                .{ "obj-c", "m" },          .{ "objectivec", "m" },    .{ "obj-c++", "mm" },      .{ "docker", "Dockerfile" },
        .{ "make", "Makefile" },         .{ "vue", "html" },         .{ "svelte", "html" },     .{ "plist", "xml" },       .{ "xsl", "xml" },
        .{ "atom", "xml" },              .{ "xjb", "xml" },          .{ "wsf", "xml" },         .{ "mkd", "md" },          .{ "mkdown", "md" },
        .{ "ipython", "py" },            .{ "php-template", "php" }, .{ "nginxconf", "nginx" }, .{ "apache", "htaccess" }, .{ "apacheconf", "htaccess" },
        .{ "fortran", "f90" },           .{ "scheme", "scm" },       .{ "delphi", "pas" },      .{ "x86asm", "asm" },      .{ "dos", "bat" },
        .{ "osascript", "applescript" }, .{ "django", "jinja" },
    };
    for (aliases) |a| if (std.ascii.eqlIgnoreCase(name, a[0])) return a[1];
    return name;
}

fn open(name: Str) ?*State {
    if (name.len == 0) return null;
    if (nsh_grammar_open(name.ptr, name.len)) |state| return state;
    const n = mem.findAny(u8, name, ", \t") orelse return null;
    const first = language(name[0..n]);
    return if (first.len == 0) null else nsh_grammar_open(first.ptr, first.len);
}

const Writer = struct {
    line: Str,
    units: usize,
    byte: usize = 0,
    spans: *std.ArrayList(Span),
    failed: bool = false,

    fn advance(self: *Writer, to: usize) usize {
        self.units += std.unicode.calcUtf16LeLen(self.line[self.byte..to]) catch unreachable;
        self.byte = to;
        return self.units;
    }
};
fn emit(w: *Writer, start: usize, end: usize, raw: Kind) callconv(.c) void {
    const kind = settle(raw, mem.trim(u8, w.line[start..end], " \t"));
    if (kind == .none) return;
    const a = w.advance(start);
    const b = w.advance(end);
    if (w.spans.getLastOrNull()) |prev| {
        if (prev.end == a and prev.kind == kind) {
            w.spans.items[w.spans.items.len - 1].end = b;
            return;
        }
    }
    w.spans.append(alloc, .{ .start = a, .end = b, .kind = kind }) catch {
        w.failed = true;
    };
}

const Document = struct {
    name: Str,
    initial: ?*State = null,
    unavailable: bool = false,
    marks: std.ArrayList(Mark) = .empty,
    spans: std.ArrayList(Span) = .empty,
    line: std.ArrayList(u8) = .empty,
    cursor: usize = 0,
    required: usize = 0,
    through: usize = 0,

    fn upper(self: *Document, at: usize) usize {
        var lo: usize = 0;
        var hi = self.marks.items.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (self.marks.items[mid].at > at) hi = mid else lo = mid + 1;
        }
        return lo;
    }
    fn remove(self: *Document, start: usize, end: usize) void {
        for (self.marks.items[start..end]) |mark| nsh_grammar_free(mark.state);
        if (end > start) self.marks.replaceRangeAssumeCapacity(start, end - start, &.{});
    }
    fn moved(at: usize, a: usize, b: usize, len: usize) usize {
        if (at <= a) return at;
        return a + len + (at -| b);
    }
    fn edit(self: *Document, a: usize, b: usize, len: usize) void {
        const i = self.upper(a);
        self.remove(i, self.upper(b));
        if (b - a != len) for (self.marks.items[i..]) |*m| {
            m.at = moved(m.at, a, b, len);
        };
        // A time slice can end before propagation has converged. An edit
        // before that boundary must not skip the unfinished suffix.
        if (self.cursor < self.through) self.required = @max(self.required, self.cursor);
        self.cursor = @min(self.cursor, if (i == 0) 0 else self.marks.items[i - 1].at);
        self.required = @max(a + len, moved(self.required, a, b, len));
        self.through = moved(self.through, a, b, len);
    }

    fn parse(self: *Document, text: Str, budget: u64) !Result {
        const started = now();
        self.spans.clearRetainingCapacity();
        const start = self.cursor;
        if (self.initial == null) self.initial = open(self.name);
        var state = self.initial orelse {
            self.unavailable = true;
            return .{ .start = start, .end = start, .count = 0, .lines = 0, .spans = null };
        };
        const first = self.upper(start);
        if (first != 0) state = self.marks.items[first - 1].state;
        var parsed: std.ArrayList(Mark) = .empty;
        defer parsed.deinit(alloc);
        errdefer for (parsed.items) |m| nsh_grammar_free(m.state);
        var remaining = text;
        var offset = start;
        var lines: usize = 0;
        var converged = false;
        var last = first;
        while (remaining.len > 0) {
            const lf = mem.findScalar(u8, remaining, '\n');
            const length = if (lf) |n| n + 1 else remaining.len;
            const line = if (lf != null) remaining[0..length] else blk: {
                self.line.clearRetainingCapacity();
                try self.line.appendSlice(alloc, remaining);
                try self.line.append(alloc, '\n');
                break :blk self.line.items;
            };
            try parsed.ensureUnusedCapacity(alloc, 1);
            var w: Writer = .{ .line = line, .units = offset, .spans = &self.spans };
            state = nsh_grammar_line(state, line.ptr, line.len, &w, classify, emit);
            offset = w.advance(length);
            lines += 1;
            if (lf != null) parsed.appendAssumeCapacity(.{ .at = offset, .state = state }) else nsh_grammar_free(state);
            if (w.failed) return error.OutOfMemory;
            while (last < self.marks.items.len and self.marks.items[last].at <= offset) last += 1;
            if (lf != null and offset > self.required and last > first and self.marks.items[last - 1].at == offset and
                nsh_grammar_equal(self.marks.items[last - 1].state, state))
            {
                converged = true;
                break;
            }
            remaining = remaining[length..];
            if (budget != 0 and now() -| started >= budget) break;
        }
        try self.marks.ensureUnusedCapacity(alloc, parsed.items.len -| (last - first));
        for (self.marks.items[first..last]) |mark| nsh_grammar_free(mark.state);
        self.marks.replaceRangeAssumeCapacity(first, last - first, parsed.items);
        self.through = @max(offset, self.through);
        self.cursor = if (converged) self.through else offset;
        if (offset >= self.required) self.required = 0;
        return .{ .start = start, .end = offset, .lines = lines, .count = self.spans.items.len, .spans = self.spans.items.ptr };
    }
};

const Result = extern struct { start: usize, end: usize, lines: usize, count: usize, spans: ?[*]const Span };
export fn nsh_syntax_new(ptr: [*]const u8, len: usize) ?*Document {
    const name = language(ptr[0..len]);
    if (name.len == 0) return null;
    const doc = alloc.create(Document) catch return null;
    doc.* = .{ .name = alloc.dupe(u8, name) catch {
        alloc.destroy(doc);
        return null;
    } };
    return doc;
}
export fn nsh_syntax_free(doc: *Document) void {
    if (doc.initial) |s| nsh_grammar_free(s);
    doc.remove(0, doc.marks.items.len);
    doc.marks.deinit(alloc);
    doc.spans.deinit(alloc);
    doc.line.deinit(alloc);
    alloc.free(doc.name);
    alloc.destroy(doc);
}
export fn nsh_syntax_edit(doc: *Document, start: usize, old: usize, len: usize) void {
    doc.edit(start, start + old, len);
}
// The first unparsed character after all known checkpoints. A local preview
// may only cover new territory: a converging edit can skip a cached suffix.
export fn nsh_syntax_through(doc: *Document) usize {
    return doc.through;
}

// The host lends a bounded UTF-16 lookbehind ending at the first visible
// character. Require 500 skipped lines and seed with 40 lines of context.
export fn nsh_syntax_context(ptr: [*]const u16, len: usize) usize {
    var at = len;
    var lines: usize = 0;
    var start = len;
    while (at != 0) {
        at -= 1;
        if (ptr[at] != '\n') continue;
        lines += 1;
        if (lines == 41) start = at + 1;
        if (lines == 500) return start;
    }
    return len;
}
export fn nsh_syntax_next(doc: *Document) usize {
    return if (doc.unavailable) std.math.maxInt(usize) else doc.cursor;
}
export fn nsh_syntax_parse(doc: *Document, ptr: [*]const u8, len: usize, budget: u64, out: *Result) bool {
    out.* = doc.parse(ptr[0..len], budget) catch return false;
    return true;
}

const Edit = extern struct { start: usize, old: usize, len: usize };

// The worker parsed a snapshot while the main thread continued editing.
// Commit only full unchanged lines before the first pending change. Force
// the next pass through the discarded suffix, even if its parser states
// already match: those tokens have not reached TextKit yet.
export fn nsh_syntax_replay(doc: *Document, result: *Result, edits: [*]const Edit, count: usize) void {
    var changed: usize = std.math.maxInt(usize);
    for (edits[0..count]) |e| changed = @min(changed, e.start);
    if (changed <= result.end and result.end > result.start) {
        const before = doc.upper(result.start);
        const after = doc.upper(changed);
        const keep = if (after <= before) result.start else doc.marks.items[after - 1].at;
        if (keep < result.end) {
            doc.required = @max(doc.required, result.end - 1);
            result.end = keep;
            result.lines = after -| before;
            while (result.count > 0 and doc.spans.items[result.count - 1].end > keep) result.count -= 1;
        }
    }
    for (edits[0..count]) |e| doc.edit(e.start, e.start + e.old, e.len);
}

const testing = std.testing;

fn tokenAt(doc: *Document, at: usize) Kind {
    for (doc.spans.items) |span| if (span.start <= at and at < span.end) return span.kind;
    return .none;
}

test "syntax: UTF-16 spans, name aliases, fenced language options and plain fallback" {
    for ([_]Str{ "ts title=\"demo.ts\"", "TypeScript", "demo.ts", "tsx" }) |name| {
        const doc = nsh_syntax_new(name.ptr, name.len).?;
        defer nsh_syntax_free(doc);
        const result = try doc.parse("const a = \"🍎\"; // 桜", 0);
        try testing.expectEqual(@as(usize, 20), result.end);
        try testing.expectEqual(Kind.keyword, tokenAt(doc, 0));
        try testing.expectEqual(Kind.string, tokenAt(doc, 12));
        try testing.expectEqual(Kind.comment, tokenAt(doc, 19));
    }
    try testing.expect(nsh_syntax_new("plaintext", 9) == null);
    const unknown = nsh_syntax_new("not-a-real-grammar", 18).?;
    defer nsh_syntax_free(unknown);
    _ = try unknown.parse("let a = 1;", 0);
    try testing.expectEqual(std.math.maxInt(usize), nsh_syntax_next(unknown));
}

test "syntax: incremental lines converge and multiline comments propagate until the old state returns" {
    const doc = nsh_syntax_new("rs", 2).?;
    defer nsh_syntax_free(doc);
    const source = "let a = 1;\nlet b = 2;\nlet c = 3;\nlet d = 4;";
    const first = try doc.parse(source, 1);
    try testing.expectEqual(@as(usize, 1), first.lines);
    try testing.expectEqual(@as(usize, 11), first.end);
    try testing.expectEqual(@as(usize, 3), (try doc.parse(source[11..], 0)).lines);
    doc.edit(19, 20, 2);
    try testing.expectEqual(@as(usize, 11), doc.cursor);
    const small = try doc.parse("let b = 22;\nlet c = 3;\nlet d = 4;", 0);
    try testing.expectEqual(@as(usize, 1), small.lines);
    try testing.expectEqual(source.len + 1, doc.cursor);
    doc.edit(11, 11, 2);
    const comment = try doc.parse("/*let b = 22;\nlet c = 3;\nlet d = 4;", 0);
    try testing.expectEqual(@as(usize, 3), comment.lines);
    try testing.expectEqual(Kind.comment, tokenAt(doc, 25));
    doc.edit(25, 25, 2);
    const close = try doc.parse("*/let c = 3;\nlet d = 4;", 0);
    try testing.expectEqual(@as(usize, 2), close.lines);
    try testing.expectEqual(Kind.keyword, tokenAt(doc, 27));
    try testing.expectEqual(Kind.keyword, tokenAt(doc, 38));
}

test "syntax: joining and splitting lines, disjoint pending edits and end-of-file" {
    const doc = nsh_syntax_new("js", 2).?;
    defer nsh_syntax_free(doc);
    _ = try doc.parse("a\nb\nc\nd\ne\n", 0);
    doc.edit(1, 2, 0);
    try testing.expectEqual(@as(usize, 1), (try doc.parse("ab\nc\nd\ne\n", 0)).lines);
    doc.edit(1, 1, 1);
    doc.edit(6, 7, 1);
    try testing.expectEqual(@as(usize, 4), (try doc.parse("a\nb\nc\nx\ne\n", 0)).lines);
    try testing.expectEqual(@as(usize, 10), doc.cursor);
    doc.edit(10, 10, 1);
    _ = try doc.parse("y", 0);
    doc.edit(0, 1, 1);
    try testing.expectEqual(@as(usize, 1), (try doc.parse("A\nb\nc\nx\ne\ny", 0)).lines);
}

test "syntax: local edit in a long file replays one line" {
    const doc = nsh_syntax_new("js", 2).?;
    defer nsh_syntax_free(doc);
    const line = "let i = 0;\n";
    const count = 4096;
    const source = try testing.allocator.alloc(u8, line.len * count);
    defer testing.allocator.free(source);
    for (0..count) |i| @memcpy(source[i * line.len ..][0..line.len], line);
    _ = try doc.parse(source, 0);
    const at = line.len * 2048;
    doc.edit(at + 8, at + 9, 1);
    const changed = try doc.parse("let i = 7;\n" ++ line ++ line, 0);
    try testing.expectEqual(@as(usize, 1), changed.lines);
    try testing.expectEqual(Kind.number, tokenAt(doc, at + 8));
    try testing.expectEqual(@as(usize, line.len * count), doc.cursor);
}

test "syntax: a second edit during propagation cannot skip unfinished lines" {
    const doc = nsh_syntax_new("rs", 2).?;
    defer nsh_syntax_free(doc);
    _ = try doc.parse("a\nb\nc\nd\n", 0);
    doc.edit(2, 2, 2);
    _ = try doc.parse("/*b\n", 0);
    doc.edit(0, 1, 1);
    const result = try doc.parse("A\n/*b\nc\nd\n", 0);
    try testing.expectEqual(@as(usize, 4), result.lines);
    try testing.expectEqual(Kind.comment, tokenAt(doc, 8));
}

test "syntax: replay edits queued while a slice runs, retain a stable prefix and repaint the suffix" {
    const doc = nsh_syntax_new("js", 2).?;
    defer nsh_syntax_free(doc);
    var result = try doc.parse("let a = 1;\nlet b = 2;\nlet c = 3;", 0);
    const edits = [_]Edit{ .{ .start = 19, .old = 1, .len = 2 }, .{ .start = 20, .old = 1, .len = 1 } };
    nsh_syntax_replay(doc, &result, &edits, edits.len);
    try testing.expectEqual(@as(usize, 1), result.lines);
    try testing.expectEqual(@as(usize, 11), result.end);
    try testing.expectEqual(result.end, doc.cursor);
    for (result.spans.?[0..result.count]) |span| try testing.expect(span.end <= result.end);
    const replayed = try doc.parse("let b = 24;\nlet c = 3;", 0);
    try testing.expectEqual(@as(usize, 2), replayed.lines);
    try testing.expectEqual(Kind.number, tokenAt(doc, 20));
    try testing.expectEqual(Kind.keyword, tokenAt(doc, 23));
}

test "syntax: appending to a pending stream keeps only its completed lines" {
    const doc = nsh_syntax_new("ts", 2).?;
    defer nsh_syntax_free(doc);
    var result = try doc.parse("let a = 1;\nlet b", 0);
    const append = [_]Edit{.{ .start = 16, .old = 0, .len = 5 }};
    nsh_syntax_replay(doc, &result, &append, 1);
    try testing.expectEqual(@as(usize, 1), result.lines);
    try testing.expectEqual(@as(usize, 11), doc.cursor);
    const rest = try doc.parse("let b = 3;", 0);
    try testing.expectEqual(@as(usize, 1), rest.lines);
    try testing.expectEqual(Kind.number, tokenAt(doc, 19));
}

test "syntax: preview starts forty lines before a distant viewport" {
    var lines: [1000]u16 = undefined;
    for (&lines, 0..) |*c, i| c.* = if (i % 2 == 0) 'a' else '\n';
    try testing.expectEqual(@as(usize, 998), nsh_syntax_context(&lines, 998));
    try testing.expectEqual(@as(usize, 920), nsh_syntax_context(&lines, 1000));
}
