//! Pure-Zig TSX Compiler (`mini-nsh-zig` Phase 2, zero Node.js dependency).
//!
//! Strips TypeScript type annotations and lowers JSX into fine-grained `nsh:rt` calls:
//! - `<View ...>`, `<Text ...>`, `<Input ...>` -> `__rt.element("view" | "text" | "input")`
//! - `<If when={cond} else={...}>...</If>` -> `__rt.cond(parent, () => (cond), () => (...), () => (...))`
//! - `<CustomComp ... />` -> `__rt.component(CustomComp, { ... })`
//! - Constant View/Text subtrees -> one module-level template and a clone per mount
//! - Static props -> `__rt.prop(el, "name", val)`
//! - Reactive props (reads and calls outside nested functions) -> `__rt.bindProp(el, "name", () => (expr))`
//! - `<Text>` children -> `__rt.setText(el, ...)` or `__rt.bindText(el, () => ...)`

const std = @import("std");

pub const CompileError = error{
    UnexpectedEof,
    InvalidSyntax,
    MismatchedClosingTag,
    OutOfMemory,
};

const Anchor = @import("../core/diagnostic.zig").Anchor;

pub fn compile(alloc: std.mem.Allocator, src: []const u8) CompileError![]u8 {
    var offset: usize = 0;
    return compileLocated(alloc, src, &offset, null);
}

pub fn compileLocated(alloc: std.mem.Allocator, src: []const u8, offset: *usize, anchors: ?*std.ArrayList(Anchor)) CompileError![]u8 {
    var p = Parser{
        .alloc = alloc,
        .src = src,
        .mapping = anchors != null,
    };
    defer {
        for (p.templates.keys()) |key| alloc.free(key);
        p.templates.deinit(alloc);
    }
    defer p.tags.deinit(alloc);
    defer p.offsets.deinit(alloc);
    defer p.saved.deinit(alloc);
    defer p.bindings.deinit(alloc);
    defer p.nesting.deinit(alloc);
    var body: std.ArrayList(u8) = .empty;
    errdefer body.deinit(alloc);
    try body.ensureTotalCapacity(alloc, src.len);
    if (p.mapping) try p.offsets.ensureTotalCapacity(alloc, src.len / 16);

    p.compileProgram(&body) catch |err| {
        offset.* = p.pos;
        return err;
    };

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.appendSlice(alloc, "import * as __rt from \"nsh:rt\";\n");
    if (p.has_overlay) try out.appendSlice(alloc, @embedFile("overlay.js"));
    if (p.has_tooltips) try out.appendSlice(alloc, "import { __tooltip as __nsh_tooltip } from \"nsh/base\";\n");
    if (p.themed_scroll) try out.appendSlice(alloc, "import \"nsh/base\";\n");
    if (p.has_class_lists) try out.appendSlice(alloc, @embedFile("../js/classes.js"));
    if (p.inline_expressions != 0) try out.appendSlice(alloc, @embedFile("inline_text.js"));
    if (p.has_viewability) try out.appendSlice(alloc, @embedFile("viewability.js"));
    if (p.has_refs) {
        try out.appendSlice(alloc,
            \\function __nsh_ref(get,put){return n=>{if(n!=null){put(n);__rt.cleanup(()=>{if(get()===n)put(undefined)})}}}
            \\function __nsh_field(o,k){const v=o[k];return typeof v==='function'?v:__nsh_ref(()=>o[k],n=>o[k]=n)}
            \\
        );
    }
    for (p.templates.keys(), 0..) |desc, index| {
        try out.print(alloc, "const __nsh_t{d}=__rt.template([{s}]);\n", .{ index, desc });
    }
    try out.ensureUnusedCapacity(alloc, body.items.len);
    if (anchors) |map| {
        var row: u32 = @intCast(1 + std.mem.countScalar(u8, out.items, '\n'));
        var col: u32 = 1;
        var i: usize = 0;
        try map.ensureUnusedCapacity(alloc, p.offsets.items.len);
        for (p.offsets.items) |point| {
            for (body.items[i..point.out_offset]) |c| {
                if (c == '\n') {
                    row += 1;
                    col = 1;
                } else if (c & 0xc0 != 0x80) col += 1;
            }
            i = point.out_offset;
            map.appendAssumeCapacity(.{ .line = row, .column = col, .original = point.src_offset });
        }
    }
    try out.appendSlice(alloc, body.items);
    body.deinit(alloc);
    return out.toOwnedSlice(alloc);
}

/// The module resolver gets a specifier but no location from QuickJS. Only
/// scan after a failed lookup, skipping comments, types and unrelated strings.
pub fn importOffset(src: []const u8, request: []const u8) ?usize {
    var p = Parser{ .alloc = std.heap.page_allocator, .src = src };
    var expect_path = false;
    while (p.pos < src.len) {
        p.skipWsAndComments(null) catch unreachable;
        const c = p.peek() orelse break;
        if (p.startsWith("import type ") and p.skipInterfaceOrTypeDecl()) {
            expect_path = false;
            continue;
        }
        if (Parser.isIdentStart(c)) {
            const start = p.pos;
            while (p.peek()) |ch| {
                if (!Parser.isIdentChar(ch)) break;
                p.pos += 1;
            }
            const token = src[start..p.pos];
            expect_path = std.mem.eql(u8, token, "from") or std.mem.eql(u8, token, "import");
            continue;
        }
        p.pos += 1;
        if (c == '"' or c == '\'' or c == '`') {
            const start = p.pos;
            while (p.peek()) |ch| {
                p.pos += 1;
                if (ch == c) {
                    if (expect_path and std.mem.eql(u8, src[start .. p.pos - 1], request)) return start;
                    break;
                }
                if (ch == '\\' and p.pos < src.len) p.pos += 1;
            }
        }
        expect_path = false;
    }
    return null;
}

const Parser = struct {
    alloc: std.mem.Allocator,
    src: []const u8,
    pos: usize = 0,
    temp_id: u32 = 0,
    templates: std.array_hash_map.String(void) = .empty,
    has_viewability: bool = false,
    has_refs: bool = false,
    has_overlay: bool = false,
    has_tooltips: bool = false,
    themed_scroll: bool = false,
    has_class_lists: bool = false,
    text_expr: bool = false,
    inline_expressions: u32 = 0,
    templates_enabled: ?bool = null,
    tags: std.StringHashMapUnmanaged([]const u8) = .empty,
    nesting: std.ArrayList(struct {
        kind: u8,
        declaring: bool = false,
        writable: bool = false,
        pattern: RefBinding.Kind = .candidate,
        pattern_depth: u32 = 0,
    }) = .empty,
    mapping: bool = false,
    jsx_allowed: bool = true,

    offsets: std.ArrayList(Offset) = .empty,
    saved: std.ArrayList(Offset) = .empty,
    bindings: std.ArrayList(RefBinding) = .empty,
    mutable_initials: u64 = 0,

    const RefBinding = struct {
        name: []const u8,
        depth: u32,
        questions: u32 = 0,
        kind: Kind,

        const Kind = enum { writable, readonly, candidate, concise };
    };

    fn initial(name: []const u8) u64 {
        return @as(u64, 1) << @truncate(name[0]);
    }

    fn bind(self: *Parser, name: []const u8, depth: usize, kind: RefBinding.Kind) !void {
        if (name.len == 0) return;
        // Readonly bindings matter only when shadowing a mutable ref.
        // The bitset may overestimate, never hide a writable target.
        if (kind != .writable and self.mutable_initials & initial(name) == 0) return;
        if (kind == .writable) self.mutable_initials |= initial(name);
        try self.bindings.append(self.alloc, .{ .name = name, .depth = @intCast(depth), .kind = kind });
    }

    // Parenthesized arguments become shadowing bindings only when
    // followed by a function body or arrow. Never shadow inside a call.
    fn finishParams(self: *Parser, depth: usize) void {
        const last = self.bindings.getLastOrNull() orelse return;
        if (last.depth != depth or last.kind != .candidate) return;
        var look = self.*;
        look.skipWsAndComments(null) catch unreachable;
        const arrow = look.startsWith("=>");
        if (arrow) {
            look.pos += 2;
            look.skipWsAndComments(null) catch unreachable;
        }
        const block = look.peek() == '{';
        var end = self.bindings.items.len;
        while (end > 0) {
            const b = &self.bindings.items[end - 1];
            if (b.depth != depth or b.kind != .candidate) break;
            end -= 1;
            if (block) {
                b.kind = .readonly;
            } else if (arrow) {
                b.kind = .concise;
                b.depth -= 1;
            }
        }
        if (!block and !arrow) self.bindings.shrinkRetainingCapacity(end);
    }

    const Offset = struct { out_offset: u32, src_offset: u32 };
    fn anchor(self: *Parser, out: *std.ArrayList(u8), pos: usize) !void {
        if (self.mapping) try self.offsets.append(self.alloc, .{ .out_offset = @intCast(out.items.len), .src_offset = @intCast(pos) });
    }

    // JSX can reorder and duplicate fragments (e.g. Scroll). Offsets on the
    // active output stack are relative to its current buffer. Detached spans
    // use indices, so growing either array cannot invalidate an earlier span.
    const Code = struct {
        bytes: []const u8,
        parser: ?*Parser = null,
        start: u32 = 0,
        end: u32 = 0,
        meta: ExprMeta = .{ .shape = .literal },

        fn raw(bytes: []const u8) Code {
            return .{ .bytes = bytes };
        }

        // Only used with ArrayList.print, whose Allocating writer retains
        // the whole prefix, including bytes written before this format call.
        pub fn format(code: Code, w: *std.Io.Writer) std.Io.Writer.Error!void {
            if (code.parser) |p| {
                const marks = p.saved.items[code.start..code.end];
                p.offsets.ensureUnusedCapacity(p.alloc, marks.len) catch return error.WriteFailed;
                for (marks) |m| p.offsets.appendAssumeCapacity(.{ .src_offset = m.src_offset, .out_offset = m.out_offset + @as(u32, @intCast(w.end)) });
            }
            try w.writeAll(code.bytes);
        }
    };

    fn detach(self: *Parser, buf: *std.ArrayList(u8), base: usize, meta: ExprMeta) !Code {
        const start = self.saved.items.len;
        const marks = self.offsets.items[base..];
        if (marks.len != 0) try self.saved.appendSlice(self.alloc, marks);
        self.offsets.shrinkRetainingCapacity(base);
        return .{ .bytes = try buf.toOwnedSlice(self.alloc), .meta = meta, .parser = if (marks.len == 0) null else self, .start = @intCast(start), .end = @intCast(self.saved.items.len) };
    }

    fn nextTemp(self: *Parser) u32 {
        const id = self.temp_id;
        self.temp_id += 1;
        return id;
    }

    fn peek(self: *const Parser) ?u8 {
        return if (self.pos < self.src.len) self.src[self.pos] else null;
    }

    fn peekAt(self: *const Parser, offset: usize) ?u8 {
        const idx = self.pos + offset;
        return if (idx < self.src.len) self.src[idx] else null;
    }

    fn startsWith(self: *const Parser, s: []const u8) bool {
        return self.pos + s.len <= self.src.len and std.mem.eql(u8, self.src[self.pos .. self.pos + s.len], s);
    }

    fn isIdentStart(c: u8) bool {
        return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '$';
    }

    fn isIdentChar(c: u8) bool {
        return isIdentStart(c) or (c >= '0' and c <= '9');
    }

    fn isUpper(c: u8) bool {
        return c >= 'A' and c <= 'Z';
    }

    fn skipWs(self: *Parser) void {
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == ' ' or c == '\t' or c == '\n' or c == '\r') {
                self.pos += 1;
            } else break;
        }
    }

    fn skipWsAndComments(self: *Parser, out: ?*std.ArrayList(u8)) !void {
        const start = self.pos;
        while (true) {
            self.skipWs();
            if (self.peek() != '/') break;
            switch (self.peekAt(1) orelse break) {
                '/' => self.pos = std.mem.indexOfScalarPos(u8, self.src, self.pos + 2, '\n') orelse self.src.len,
                '*' => self.pos = if (std.mem.indexOfPos(u8, self.src, self.pos + 2, "*/")) |i| i + 2 else self.src.len,
                else => break,
            }
        }
        if (self.pos != start) if (out) |o| try o.appendSlice(self.alloc, self.src[start..self.pos]);
    }

    fn copyStringLiteral(self: *Parser, out: *std.ArrayList(u8)) !void {
        const start = self.pos;
        self.skipQuoted();
        try out.appendSlice(self.alloc, self.src[start..self.pos]);
        self.jsx_allowed = false;
    }

    fn copyTemplateLiteral(self: *Parser, out: *std.ArrayList(u8)) CompileError!bool {
        var tracks = false;
        try out.append(self.alloc, '`');
        self.pos += 1;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == '\\' and self.pos + 1 < self.src.len) {
                try out.append(self.alloc, c);
                try out.append(self.alloc, self.src[self.pos + 1]);
                self.pos += 2;
            } else if (self.startsWith("${")) {
                try out.appendSlice(self.alloc, "${");
                self.pos += 2;
                self.jsx_allowed = true;
                tracks = (try self.expression(out)).may_track or tracks;
                if (self.peek() == '}') {
                    try out.append(self.alloc, '}');
                    self.pos += 1;
                }
            } else if (c == '`') {
                try out.append(self.alloc, '`');
                self.pos += 1;
                break;
            } else {
                try out.append(self.alloc, c);
                self.pos += 1;
            }
        }
        self.jsx_allowed = false;
        return tracks;
    }

    fn looksLikeTypeDecl(self: *const Parser, kw: []const u8) bool {
        if (!self.startsWith(kw)) return false;
        const after = self.pos + kw.len;
        if (after >= self.src.len) return false;
        const c = self.src[after];
        return c == ' ' or c == '\t' or c == '\n';
    }

    fn skipQuoted(self: *Parser) void {
        const quote = self.src[self.pos];
        self.pos += 1;
        while (self.peek()) |c| {
            self.pos += 1;
            if (c == quote) break;
            if (c == '\\' and self.peek() != null) self.pos += 1;
        }
    }

    fn skipBalanced(self: *Parser, open: u8, close: u8) void {
        if (self.peek() != open) return;
        var depth: usize = 0;
        while (self.peek()) |c| {
            if (c == '"' or c == '\'' or c == '`') {
                self.skipQuoted();
                continue;
            }
            if (c == '/' and (self.peekAt(1) == '/' or self.peekAt(1) == '*')) {
                self.skipWsAndComments(null) catch unreachable;
                continue;
            }
            if (c == open) depth += 1 else if (c == close) {
                depth -= 1;
                if (depth == 0) {
                    self.pos += 1;
                    return;
                }
            }
            self.pos += 1;
        }
    }

    // A block and an object literal both use '{'. Check the declaration
    // header before consuming a contextual keyword such as `type`.
    fn localTypeDeclaration(self: *Parser) CompileError!bool {
        var probe = self.*;
        const alias = probe.takeKeyword("type");
        if (!alias and !probe.takeKeyword("interface")) return false;
        if (!isIdentStart(probe.peek() orelse return false)) return false;
        _ = probe.word();
        try probe.skipWsAndComments(null);
        if (probe.peek() == '<') {
            if (!probe.skipTypeArgs()) return false;
            try probe.skipWsAndComments(null);
        }
        if (alias) {
            if (probe.peek() != '=') return false;
        } else if (probe.peek() != '{' and !probe.looksLikeTypeDecl("extends")) return false;
        return self.skipInterfaceOrTypeDecl();
    }

    fn skipInterfaceOrTypeDecl(self: *Parser) bool {
        const start = self.pos;
        if (self.looksLikeTypeDecl("export")) {
            self.pos += "export".len;
            self.skipWs();
            if (!self.looksLikeTypeDecl("interface") and !self.looksLikeTypeDecl("type")) {
                self.pos = start;
                return false;
            }
        }
        if (self.looksLikeTypeDecl("interface")) {
            self.pos += "interface".len;
            while (self.peek()) |c| {
                if (c == '{') break;
                if (c == '<' and self.skipTypeArgs()) continue;
                self.pos += 1;
            }
            self.skipBalanced('{', '}');
            return true;
        }
        if (self.looksLikeTypeDecl("type")) {
            self.pos += "type".len;
            while (self.pos < self.src.len) {
                const c = self.src[self.pos];
                switch (c) {
                    '(', '[', '{' => {
                        self.skipBalanced(c, if (c == '(') ')' else if (c == '[') ']' else '}');
                        continue;
                    },
                    '<' => if (self.skipTypeArgs()) continue,
                    '}' => break,
                    '"', '\'', '`' => {
                        self.skipQuoted();
                        continue;
                    },
                    ';' => {
                        self.pos += 1;
                        break;
                    },
                    else => {},
                }
                if (c == '\n') {
                    // Check if next non-space starts a new statement or `|`.
                    var look = self.pos + 1;
                    while (look < self.src.len and (self.src[look] == ' ' or self.src[look] == '\t')) : (look += 1) {}
                    if (look < self.src.len and self.src[look] != '|' and self.src[look] != '&') {
                        self.pos += 1;
                        break;
                    }
                }
                self.pos += 1;
            }
            return true;
        }
        if (self.startsWith("import type ")) {
            self.pos += "import type ".len;
            self.skipWs();
            if (self.peek() == '{') self.skipBalanced('{', '}');
            self.skipWs();
            while (self.pos < self.src.len and self.src[self.pos] != ';' and self.src[self.pos] != '\n') : (self.pos += 1) {}
            if (self.pos < self.src.len) self.pos += 1;
            return true;
        }
        return false;
    }

    fn word(self: *Parser) []const u8 {
        const start = self.pos;
        while (self.peek()) |c| {
            if (!isIdentChar(c)) break;
            self.pos += 1;
        }
        return self.src[start..self.pos];
    }

    // Keep the value import in the module graph, elide inline type specifiers,
    // and remember which local names stand for nsh host elements.
    fn namedBindings(self: *Parser, out: *std.ArrayList(u8)) CompileError!bool {
        const importing = self.looksLikeTypeDecl("import") or self.startsWith("import{");
        if (!importing and !self.looksLikeTypeDecl("export") and !self.startsWith("export{")) return false;
        const start = self.pos;
        self.pos += 6;
        try self.skipWsAndComments(null);
        var default: ?[]const u8 = null;
        if (importing and isIdentStart(self.peek() orelse 0)) {
            const name = self.word();
            try self.skipWsAndComments(null);
            if (self.peek() != ',') {
                self.pos = start;
                return false;
            }
            default = name;
            self.pos += 1;
            try self.skipWsAndComments(null);
        }
        const star = self.peek() == '*';
        if (!star and self.peek() != '{') {
            self.pos = start;
            return false;
        }
        const Binding = struct { name: []const u8, local: []const u8 };
        var bindings: std.ArrayList(Binding) = .empty;
        defer bindings.deinit(self.alloc);
        var elided = false;
        if (!star) self.pos += 1;
        while (true) {
            try self.skipWsAndComments(null);
            if (!star and self.peek() == '}') {
                self.pos += 1;
                break;
            }
            var name = if (star) blk: {
                self.pos += 1;
                break :blk self.src[self.pos - 1 .. self.pos];
            } else self.word();
            if (name.len == 0) return error.InvalidSyntax;
            try self.skipWsAndComments(null);
            const type_only = std.mem.eql(u8, name, "type") and self.peek() != null and isIdentStart(self.peek().?) and !self.looksLikeTypeDecl("as");
            if (type_only) {
                elided = true;
                name = self.word();
                try self.skipWsAndComments(null);
            }
            var local = name;
            if (self.looksLikeTypeDecl("as")) {
                self.pos += 2;
                try self.skipWsAndComments(null);
                local = self.word();
                if (local.len == 0) return error.InvalidSyntax;
                try self.skipWsAndComments(null);
            }
            if (!type_only) try bindings.append(self.alloc, .{ .name = name, .local = local });
            if (star) break;
            if (self.peek() == ',') self.pos += 1 else if (self.peek() != '}') return error.InvalidSyntax;
        }
        const end = self.pos;
        try self.skipWsAndComments(null);
        const from = self.startsWith("from") and (self.peekAt(4) == null or !isIdentChar(self.peekAt(4).?));
        if (importing and !from) return error.InvalidSyntax;
        if (from) {
            self.pos += 4;
            try self.skipWsAndComments(null);
        }
        const native = importing and (self.startsWith("\"nsh\"") or self.startsWith("'nsh'"));
        if (default == null and elided and bindings.items.len == 0) {
            if (from) {
                const quote = self.peek() orelse return error.UnexpectedEof;
                if (quote != '\'' and quote != '"') return error.InvalidSyntax;
                self.pos += 1;
                while (self.peek()) |ch| {
                    self.pos += 1;
                    if (ch == quote) break;
                    if (ch == '\\' and self.peek() != null) self.pos += 1;
                } else return error.UnexpectedEof;
            } else self.pos = end;
            self.jsx_allowed = true;
            return true;
        }
        self.pos = end;
        try out.appendSlice(self.alloc, self.src[start .. start + 6]);
        if (default) |name| {
            if (isUpper(name[0])) try self.tags.put(self.alloc, name, "");
            try out.print(self.alloc, " {s}", .{name});
            if (bindings.items.len == 0) {
                self.jsx_allowed = false;
                return true;
            }
            try out.append(self.alloc, ',');
        }
        try out.appendSlice(self.alloc, if (star) " " else " { ");
        for (bindings.items, 0..) |b, i| {
            if (i != 0) try out.appendSlice(self.alloc, ", ");
            try out.appendSlice(self.alloc, b.name);
            if (!std.mem.eql(u8, b.name, b.local)) try out.print(self.alloc, " as {s}", .{b.local});
            if (importing and (star or isUpper(b.local[0]))) {
                // Most imports use the canonical name, which already resolves
                // without a lookup entry. Retain aliases and external shadows.
                if (!native or std.mem.eql(u8, b.name, "Each") or !std.mem.eql(u8, b.name, b.local))
                    try self.tags.put(self.alloc, b.local, if (native) b.name else "");
            }
        }
        try out.appendSlice(self.alloc, if (star) " " else " }");
        self.jsx_allowed = false;
        return true;
    }

    fn tagBinding(self: *const Parser, name: []const u8) []const u8 {
        if (std.mem.indexOfScalar(u8, name, '.')) |dot| {
            const ns = self.tags.get(name[0..dot]) orelse return name;
            return if (std.mem.eql(u8, ns, "*")) name[dot + 1 ..] else name;
        }
        return self.tags.get(name) orelse name;
    }

    const TypeContext = enum { annotation, result, assertion };
    // Skip balanced type constructs without consuming the next JS operator,
    // arrow body, JSX delimiter or automatic semicolon.
    fn skipTypeExpr(self: *Parser, context: TypeContext) void {
        var operand = true;
        var function_params = false;
        var constraint = false;
        var conditional_depth: usize = 0;
        while (self.peek()) |c| {
            switch (c) {
                ' ', '\t' => self.pos += 1,
                '\n', '\r', '/' => {
                    if (c == '/' and self.peekAt(1) != '/' and self.peekAt(1) != '*') return;
                    const save = self.pos;
                    self.skipWsAndComments(null) catch unreachable;
                    // Leave a terminating newline (including one hidden in a
                    // comment) for the JS scanner and its declaration scope.
                    if (!operand and !constraint and conditional_depth == 0 and self.peek() != '|' and self.peek() != '&' and
                        (c != '/' or std.mem.indexOfAny(u8, self.src[save..self.pos], "\r\n") != null))
                    {
                        self.pos = save;
                        return;
                    }
                },
                '{' => {
                    if (context == .result and !operand) return;
                    self.skipBalanced('{', '}');
                    operand = false;
                    function_params = false;
                },
                '[' => {
                    self.skipBalanced('[', ']');
                    operand = false;
                    function_params = false;
                },
                '(' => {
                    const pos = self.pos;
                    self.skipBalanced('(', ')');
                    // A function returning a callback and an arrow annotated
                    // with a parenthesized result both have a following =>.
                    const args = self.src[pos + 1 .. @max(pos + 1, self.pos - 1)];
                    function_params = std.mem.trim(u8, args, " \t\r\n").len == 0 or std.mem.indexOfScalar(u8, args, ':') != null;
                    operand = false;
                },
                '<' => if (!self.skipTypeArgs()) return,
                '"', '\'', '`' => {
                    self.skipQuoted();
                    operand = false;
                    function_params = false;
                },
                '-' => {
                    if (!operand or !std.ascii.isDigit(self.peekAt(1) orelse 0)) return;
                    self.pos += 1;
                },
                '=' => {
                    if (self.peekAt(1) != '>' or (context != .annotation and !function_params)) return;
                    self.pos += 2;
                    operand = true;
                    function_params = false;
                },
                '&', '|' => {
                    if (self.peekAt(1) == c) return;
                    self.pos += 1;
                    operand = true;
                    function_params = false;
                },
                // Only a top-level extends owns a question mark. Leave a
                // following value ternary (x as boolean ? a : b) intact.
                '?', ':' => {
                    if (c == '?') {
                        if (!constraint) return;
                        constraint = false;
                        conditional_depth += 1;
                    } else {
                        if (conditional_depth == 0) return;
                        conditional_depth -= 1;
                    }
                    self.pos += 1;
                    self.skipWs();
                    operand = true;
                    function_params = false;
                },
                '.' => {
                    self.pos += 1;
                    operand = true;
                },
                else => {
                    if (!isIdentChar(c)) return;
                    const word_type = self.word();
                    if (!operand and (std.mem.eql(u8, word_type, "instanceof") or std.mem.eql(u8, word_type, "in") or std.mem.eql(u8, word_type, "of"))) {
                        self.pos -= word_type.len;
                        while (self.pos > 0 and std.ascii.isWhitespace(self.src[self.pos - 1])) self.pos -= 1;
                        return;
                    }
                    if (!operand and std.mem.eql(u8, word_type, "extends")) {
                        constraint = true;
                        operand = true;
                    } else {
                        operand = std.mem.eql(u8, word_type, "is");
                    }
                    function_params = false;
                },
            }
        }
    }

    // Speculative scan. Object members may use semicolons, callback arrows,
    // literal keys and comments containing >. Skip each balanced region once.
    fn skipTypeArgs(self: *Parser) bool {
        if (self.peek() != '<') return false;
        const start = self.pos;
        self.pos += 1;
        var depth: usize = 1;
        while (self.peek()) |c| {
            switch (c) {
                '<' => depth += 1,
                '>' => {
                    depth -= 1;
                    if (depth == 0) {
                        self.pos += 1;
                        return true;
                    }
                    // In f<<T>(x:T)=>T>(id) the inner type parameters
                    // introduce a signature. a<<b>>(c) is two shifts.
                    if (depth == 1 and self.src[start + 1] == '<') {
                        var look = self.*;
                        look.pos += 1;
                        look.skipWsAndComments(null) catch unreachable;
                        if (look.peek() != '(') break;
                    }
                },
                '=' => if (self.peekAt(1) == '>') {
                    self.pos += 1;
                } else if (self.peekAt(1) == '=' or self.src[self.pos - 1] == '<') break,
                '{', '[', '(' => {
                    self.skipBalanced(c, switch (c) {
                        '{' => '}',
                        '[' => ']',
                        else => ')',
                    });
                    continue;
                },
                '"', '\'', '`' => {
                    self.skipQuoted();
                    continue;
                },
                '/' => {
                    if (self.peekAt(1) != '*' and self.peekAt(1) != '/') break;
                    self.skipWsAndComments(null) catch unreachable;
                    continue;
                },
                '&', '|' => if (self.peekAt(1) == c) break,
                '+', '*', '%', '!', '^', '~', ';', ')', ']', '}' => break,
                '-' => if (!std.ascii.isDigit(self.peekAt(1) orelse 0)) break,
                else => {},
            }
            self.pos += 1;
        }
        self.pos = start;
        return false;
    }

    fn tryStripCallTypeArgs(self: *Parser) bool {
        const start = self.pos;
        if (!self.skipTypeArgs()) return false;
        self.skipWsAndComments(null) catch unreachable;
        if (self.peek() == '(') return true;
        self.pos = start;
        return false;
    }

    // A regexp body can contain arbitrary bangs, JSX delimiters and braces.
    // Only try to read one where a new expression can start.
    fn regexEnd(self: *const Parser) ?usize {
        var i = self.pos + 1;
        var in_class = false;
        while (i < self.src.len) : (i += 1) switch (self.src[i]) {
            '\\' => i += 1,
            '\n', '\r' => return null,
            '[' => in_class = true,
            ']' => in_class = false,
            '/' => if (!in_class) {
                i += 1;
                while (i < self.src.len and isIdentChar(self.src[i])) : (i += 1) {}
                return i;
            },
            else => {},
        };
        return null;
    }

    fn takeKeyword(self: *Parser, keyword: []const u8) bool {
        if (!self.startsWith(keyword) or isIdentChar(self.peekAt(keyword.len) orelse 0)) return false;
        self.pos += keyword.len;
        self.skipWsAndComments(null) catch unreachable;
        return true;
    }

    // Probe with a cursor copy. A typed function followed by a body is an
    // implementation, even if its opening brace is on the next line.
    fn skipSignature(self: *Parser) bool {
        _ = self.skipTypeArgs();
        self.skipWs();
        if (self.peek() != '(') return false;
        self.skipBalanced('(', ')');
        self.skipWsAndComments(null) catch unreachable;
        if (self.peek() == ':') {
            self.pos += 1;
            self.skipWs();
            self.skipTypeExpr(.result);
        }
        const end = self.pos;
        self.skipWsAndComments(null) catch unreachable;
        if (self.peek() == ';') {
            self.pos += 1;
            return true;
        }
        if (self.peek() == '{' or std.mem.indexOfScalar(u8, self.src[end..self.pos], '\n') == null) return false;
        self.pos = end;
        return true;
    }

    fn skipDeclaration(self: *Parser) CompileError!bool {
        var p = self.*;
        _ = p.takeKeyword("export");
        if (p.takeKeyword("declare")) {
            if (p.skipInterfaceOrTypeDecl()) {
                self.pos = p.pos;
                return true;
            }
            _ = p.takeKeyword("abstract");
            const block = p.takeKeyword("namespace") or p.takeKeyword("module") or p.takeKeyword("class") or
                p.takeKeyword("enum") or p.takeKeyword("global");
            if (!block and !(p.takeKeyword("const") or p.takeKeyword("let") or p.takeKeyword("var") or p.takeKeyword("function"))) return false;
            while (p.peek()) |c| {
                switch (c) {
                    '{' => {
                        p.skipBalanced('{', '}');
                        if (block) break;
                    },
                    '(', '[' => p.skipBalanced(c, if (c == '(') ')' else ']'),
                    '"', '\'', '`' => p.skipQuoted(),
                    ';' => {
                        p.pos += 1;
                        break;
                    },
                    '\n', '}' => if (!block) break else {
                        p.pos += 1;
                    },
                    '/' => if (p.startsWith("/*") or p.startsWith("//")) {
                        if (!block and p.startsWith("//")) break;
                        try p.skipWsAndComments(null);
                    } else {
                        p.pos += 1;
                    },
                    else => p.pos += 1,
                }
            }
        } else {
            _ = p.takeKeyword("default");
            if (!p.takeKeyword("function") or p.word().len == 0) return false;
            try p.skipWsAndComments(null);
            if (!p.skipSignature()) return false;
        }
        self.pos = p.pos;
        return true;
    }

    fn modifier(self: *Parser) bool {
        var p = self.*;
        if (!(p.takeKeyword("public") or p.takeKeyword("protected") or p.takeKeyword("private") or
            p.takeKeyword("readonly") or p.takeKeyword("override"))) return false;
        if (!isIdentStart(p.peek() orelse 0)) return false;
        self.pos = p.pos;
        return true;
    }

    fn assignProperties(self: *Parser, out: *std.ArrayList(u8), props: *std.ArrayList([]const u8)) CompileError!void {
        for (props.items) |name| try out.print(self.alloc, "this.{s}={s};", .{ name, name });
        props.clearRetainingCapacity();
    }

    // A const per member lets later initializers use unqualified earlier
    // members. Evaluate each expression once, including computed numbers.
    fn isReserved(name: []const u8) bool {
        for ([_][]const u8{ "arguments", "eval", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default", "delete", "do", "else", "enum", "export", "extends", "false", "finally", "for", "function", "if", "implements", "import", "in", "instanceof", "interface", "let", "new", "null", "package", "private", "protected", "public", "return", "static", "super", "switch", "this", "throw", "true", "try", "typeof", "var", "void", "while", "with", "yield" }) |word_| if (std.mem.eql(u8, name, word_)) return true;
        return false;
    }

    fn enumBody(self: *Parser, out: *std.ArrayList(u8), name: []const u8) CompileError!void {
        var previous: ?[]const u8 = null;
        while (true) {
            try self.skipWsAndComments(null);
            if (self.peek() == '}') return;
            try self.anchor(out, self.pos);
            const quote = self.peek() == '"' or self.peek() == '\'';
            if (quote) self.pos += 1;
            if (!isIdentStart(self.peek() orelse 0)) return error.InvalidSyntax;
            const key = self.word();
            if (quote) {
                if (self.peek() != self.src[self.pos - key.len - 1]) return error.InvalidSyntax;
                self.pos += 1;
            }
            try self.skipWsAndComments(null);
            const reserved = isReserved(key);
            if (reserved) try out.print(self.alloc, "{s}.{s}=", .{ name, key }) else try out.print(self.alloc, "const {s}=", .{key});
            if (self.peek() == '=') {
                self.pos += 1;
                self.jsx_allowed = true;
                try self.compileUntil(out, ',');
            } else if (previous) |last| {
                try out.print(self.alloc, "{s}.{s}+1", .{ name, last });
            } else try out.append(self.alloc, '0');
            if (!reserved) try out.print(self.alloc, ";{s}.{s}={s}", .{ name, key, key });
            try out.print(self.alloc, ";if(typeof {0s}.{1s}==='number'){0s}[{0s}.{1s}]='{1s}';", .{ name, key });
            previous = key;
            if (self.peek() == ',') self.pos += 1 else if (self.peek() != '}') return error.InvalidSyntax;
        }
    }

    // Namespace exports stay live across mutations and closure calls. Only
    // define accessors for value declarations, never for erased signatures.
    fn expose(self: *Parser, out: *std.ArrayList(u8), ns: []const u8, key: []const u8, mutable: bool) !void {
        try out.print(self.alloc, "Object.defineProperty({s},'{s}',{{configurable:true,enumerable:true,get:()=>{s}", .{ ns, key, key });
        if (mutable) try out.print(self.alloc, ",set:__v=>{s}=__v", .{key});
        try out.appendSlice(self.alloc, "});");
    }

    fn valueDeclaration(self: *Parser, out: *std.ArrayList(u8), ns: ?[]const u8, exported_names: *std.StringHashMapUnmanaged(void)) CompileError!bool {
        var p = self.*;
        const exported = p.takeKeyword("export");
        const start = p.pos;
        const is_const = p.takeKeyword("const");
        const is_enum = p.takeKeyword("enum");
        const namespace = !is_const and !is_enum and p.takeKeyword("namespace");
        if (!namespace and !is_enum) {
            if (!exported or ns == null) return false;
            const mutable = p.takeKeyword("let") or p.takeKeyword("var");
            _ = p.takeKeyword("async");
            if (!(mutable or is_const or p.takeKeyword("function") or p.takeKeyword("class"))) return error.InvalidSyntax;
            const key = p.word();
            if (key.len == 0) return error.InvalidSyntax;
            try self.expose(out, ns.?, key, mutable);
            self.pos = start;
            return true;
        }
        const name = p.word();
        if (name.len == 0) return false;
        try p.skipWsAndComments(null);
        if (p.peek() != '{') return error.InvalidSyntax;
        try self.anchor(out, self.pos);
        if (exported and !(try exported_names.getOrPut(self.alloc, name)).found_existing) {
            if (ns) |parent| try self.expose(out, parent, name, false) else try out.appendSlice(self.alloc, "export ");
        }
        try out.print(self.alloc, "var {s};(function({s}){{", .{ name, name });
        self.pos = p.pos + 1;
        self.jsx_allowed = true;
        if (is_enum) try self.enumBody(out, name) else try self.compileBlock(out, '}', name);
        if (self.peek() != '}') return error.UnexpectedEof;
        self.pos += 1;
        try out.print(self.alloc, "}})({s}||({s}={{}}));", .{ name, name });
        self.jsx_allowed = true;
        return true;
    }

    fn compileProgram(self: *Parser, out: *std.ArrayList(u8)) CompileError!void {
        try self.compileUntil(out, 0);
    }

    fn compileUntil(self: *Parser, out: *std.ArrayList(u8), stop_char: u8) CompileError!void {
        return self.compileBlock(out, stop_char, null);
    }

    fn compileBlock(self: *Parser, out: *std.ArrayList(u8), stop_char: u8, ns: ?[]const u8) CompileError!void {
        var b = Block{ .base = self.nesting.items.len, .binding_base = self.bindings.items.len };
        defer b.deinit(self);
        _ = try self.scan(out, stop_char, ns, &b, false);
    }

    const Block = struct {
        base: usize,
        binding_base: usize = 0,
        last_ident: []const u8 = "",
        top_declaration: bool = false,
        writable: bool = false,
        variable: bool = false,
        previous: u8 = 0,
        can_assert: bool = false,
        class_header: bool = false,
        control: bool = false,
        derived: bool = false,
        next_paren: u8 = '(',
        props: std.ArrayList([]const u8) = .empty,
        exported_names: std.StringHashMapUnmanaged(void) = .empty,
        fn deinit(b: *Block, p: *Parser) void {
            p.nesting.shrinkRetainingCapacity(b.base);
            p.bindings.shrinkRetainingCapacity(b.binding_base);
            b.props.deinit(p.alloc);
            b.exported_names.deinit(p.alloc);
        }
    };

    // One scanner emits JS and, only inside JSX holes, supplies the Pratt
    // parser one token at a time. TS-only constructs produce no token.
    fn scan(self: *Parser, out: *std.ArrayList(u8), stop_char: u8, ns: ?[]const u8, b: *Block, comptime folding: bool) CompileError!Token {
        const base = b.base;
        var token: Token = .end;
        while (self.pos < self.src.len) {
            if (folding and token != .end) return token;
            const gap = self.pos;
            if (self.src[gap] <= ' ' or self.src[gap] == '/') try self.skipWsAndComments(out);
            if (self.pos >= self.src.len) break;

            const c = self.src[self.pos];
            const operand = self.jsx_allowed;
            // Postfix ! has a no-line-terminator restriction. Keep prefix
            // negation and the != / !== operators intact, including in JSX.
            if (c == '!' and b.can_assert and self.peekAt(1) != '=' and
                std.mem.indexOfAny(u8, self.src[gap..self.pos], "\r\n") == null)
            {
                self.pos += 1;
                continue;
            }
            b.can_assert = false;
            const prev = b.previous;
            b.previous = c;
            const binding = b.variable;
            b.variable = false;
            const condition = b.control;
            b.control = false;
            if (stop_char != 0 and (c == stop_char or (stop_char == ',' and c == '}')) and self.nesting.items.len == base) {
                return .end;
            }

            // A comma starts another declaration only in the scope of the
            // original let/const/var. Nested object keys stay JavaScript.
            const stack = self.nesting.items;
            const scope: ?u8 = if (stack.len > base) stack[stack.len - 1].kind else null;
            const declaring = if (scope != null) &stack[stack.len - 1].declaring else &b.top_declaration;
            const writable = if (scope != null) &stack[stack.len - 1].writable else &b.writable;
            // A newline ends a declaration only if the next token cannot
            // continue its initializer. Preserve multiline calls, members,
            // binary operators and comma-separated declarations.
            const concise = self.bindings.items.len > b.binding_base and self.bindings.items[self.bindings.items.len - 1].kind == .concise;
            const asi = (declaring.* or concise) and !binding and (!operand or prev == '}') and self.pos != gap and
                std.mem.indexOfAny(u8, self.src[gap..self.pos], "\r\n") != null and
                ((isIdentStart(c) and !self.looksLikeTypeDecl("in") and !self.looksLikeTypeDecl("instanceof")) or
                    std.ascii.isDigit(c) or c == '{' or c == '"' or c == '\'' or
                    (c == '!' and self.peekAt(1) != '=') or ((c == '+' or c == '-') and self.peekAt(1) == c));
            if (c == ';' or asi) declaring.* = false;
            if (concise and (asi or c == ';' or c == ',' or c == ')' or c == ']' or c == '}' or c == ':')) {
                while (self.bindings.items.len > b.binding_base) {
                    const top = &self.bindings.items[self.bindings.items.len - 1];
                    if (top.kind != .concise or top.depth != stack.len) break;
                    // A ternary inside the body owns its colon. An outer
                    // ternary ends this arrow before the alternate branch.
                    if (c == ':' and top.questions > 0) {
                        top.questions -= 1;
                        break;
                    }
                    _ = self.bindings.pop();
                }
            }
            if (c == ',' and declaring.*) b.variable = true;
            const in_class = scope == 'C' or scope == 'D';
            if (!folding and self.nesting.items.len == base and (c == 'd' or c == 'e' or c == 'f') and (self.looksLikeTypeDecl("declare") or self.looksLikeTypeDecl("export") or self.looksLikeTypeDecl("function")) and try self.skipDeclaration()) {
                self.jsx_allowed = true;
                continue;
            }

            if ((c == '+' or c == '-') and self.peekAt(1) == c) {
                const prefix = operand or std.mem.indexOfAny(u8, self.src[gap..self.pos], "\r\n") != null;
                try out.appendSlice(self.alloc, self.src[self.pos..][0..2]);
                self.pos += 2;
                self.jsx_allowed = prefix;
                if (folding) token = if (prefix) .prefix else .postfix;
                continue;
            }
            if (scope == '{' and prev != '.' and (c == 't' or c == 'i') and
                (prev == '{' or prev == ';' or prev == '}' or std.mem.indexOfAny(u8, self.src[gap..self.pos], "\r\n") != null) and
                try self.localTypeDeclaration())
            {
                b.previous = ';';
                declaring.* = false;
                self.jsx_allowed = true;
                continue;
            }
            if (!folding and prev != '.' and self.nesting.items.len == base and (c == 'i' or c == 'e' or c == 't')) {
                if (try self.namedBindings(out)) continue;
                if (self.skipInterfaceOrTypeDecl()) {
                    self.jsx_allowed = true;
                    continue;
                }
            }

            if (!folding and self.nesting.items.len == base and (c == 'e' or c == 'n' or c == 'c') and
                (self.looksLikeTypeDecl("enum") or self.looksLikeTypeDecl("namespace") or self.looksLikeTypeDecl("export") or self.startsWith("const enum")) and
                try self.valueDeclaration(out, ns, &b.exported_names)) continue;

            if (c == '"' or c == '\'') {
                try self.copyStringLiteral(out);
                if (folding) token = .literal;
                b.can_assert = true;
                continue;
            }
            if (c == '`') {
                const tracks = try self.copyTemplateLiteral(out);
                if (folding) token = if (tracks) .interpolation else .template;
                b.can_assert = true;
                continue;
            }
            if (c == '/' and self.jsx_allowed) {
                if (self.regexEnd()) |end| {
                    try out.appendSlice(self.alloc, self.src[self.pos..end]);
                    self.pos = end;
                    if (folding) token = .literal;
                    self.jsx_allowed = false;
                    b.can_assert = true;
                    continue;
                }
            }

            // TypeScript's leading receiver has no runtime parameter. Leave
            // the opening paren as the previous token for a typed rest or
            // destructured first argument. Ordinary calls like f(this, x)
            // have no colon and pass through untouched.
            if (scope == '(' and prev == '(' and c == 't' and self.startsWith("this")) {
                var probe = self.*;
                probe.pos += 4;
                try probe.skipWsAndComments(null);
                if (probe.peek() == ':') {
                    probe.pos += 1;
                    try probe.skipWsAndComments(null);
                    probe.skipTypeExpr(.annotation);
                    try probe.skipWsAndComments(null);
                    if (probe.peek() == ',' or probe.peek() == ')') {
                        if (probe.peek() == ',') probe.pos += 1;
                        self.pos = probe.pos;
                        b.previous = '(';
                        continue;
                    }
                }
            }

            // A rest binding shares the parameter annotation path. Preserve
            // the ellipsis for JS calls and all ordinary object/array spreads.
            if (c == '.' and self.startsWith("...")) {
                try out.appendSlice(self.alloc, "...");
                self.pos += 3;
                self.jsx_allowed = true;
                if (folding) token = .spread;
                b.variable = (scope == '(' or scope == 'P') and (prev == '(' or prev == ',');
                continue;
            }
            if (c == '<' and (prev == ')' or prev == ']' or prev == '.' or
                (self.pos > 0 and self.src[self.pos - 1] == '!')) and self.tryStripCallTypeArgs()) continue;

            if (c == '<' and self.jsx_allowed) {
                const start = self.pos;
                self.pos += 1;
                const name = self.word();
                const member = self.peek() == '.';
                const fragment = self.pos == start + 1 and self.peek() == '>';
                self.skipWs();
                // A TSX generic arrow needs a comma or a constraint after
                // its first parameter. Commas in JSX props do not count.
                const generic = name.len > 0 and (self.peek() == ',' or self.looksLikeTypeDecl("extends"));
                self.pos = start;
                if (generic and self.tryStripCallTypeArgs()) continue;
                if (fragment or (name.len > 0 and (isUpper(name[0]) or member))) {
                    const span = self.text_expr and !fragment;
                    if (span) {
                        self.inline_expressions += 1;
                        // Distinguish a node from a numeric child of a ternary.
                        try out.appendSlice(self.alloc, "({span:");
                    }
                    _ = try self.compileJsxElement(out, null, false, span);
                    if (span) try out.appendSlice(self.alloc, "})");
                    if (folding) token = .jsx;
                    b.can_assert = true;
                    self.jsx_allowed = false;
                    continue;
                }
            }

            if (isIdentStart(c) or c == ';') try self.anchor(out, self.pos);
            if (isIdentStart(c)) {
                const parameter = (scope == '(' or scope == 'P') and (prev == '(' or prev == ',');
                // A call in a field initializer can also end in ");".
                // Probe overloads only at the beginning of a class member.
                const field = in_class and (prev == '{' or prev == ';' or prev == '}' or
                    (prev != '.' and !self.jsx_allowed and std.mem.indexOfAny(u8, self.src[gap..self.pos], "\r\n") != null));
                var property = false;
                if (field or (scope == 'P' and parameter)) {
                    while (self.modifier()) property = true;
                }
                const ident = self.word();
                if (self.mutable_initials != 0 or (binding and writable.*) or scope == 'p' or scope == 'a') {
                    b.last_ident = ident;
                    if (binding and declaring.*) {
                        try self.bind(ident, stack.len, if (writable.*) .writable else .readonly);
                    } else if (parameter or (binding and prev == '.')) {
                        try self.bind(ident, stack.len, .candidate);
                    } else if ((scope == 'p' or scope == 'a') and (prev == '{' or prev == '[' or prev == ',' or prev == ':' or binding)) {
                        // In {field: local}, only local is a binding.
                        const pattern = stack[stack.len - 1];
                        var look = self.*;
                        try look.skipWsAndComments(null);
                        if (look.peek() != ':') try self.bind(ident, pattern.pattern_depth, pattern.pattern);
                    }
                }
                if (folding) token = if (prev == '.') .ident else Token.word(ident);
                // Common JSX property/key and read path. No statement or TS
                // declaration can begin at an ordinary member access.
                if (prev == '.' and !binding and !field and !b.class_header) {
                    try out.appendSlice(self.alloc, ident);
                    if (self.peek() == '<') _ = self.tryStripCallTypeArgs();
                    self.jsx_allowed = false;
                    b.can_assert = true;
                    continue;
                }
                // A module can define its own List, Text, If, etc. Keep
                // those names on the same path as shadowing imports, before
                // JSX lowering or static template extraction sees the tag.
                if (stop_char == 0 and scope == null and isUpper(ident[0]) and binding)
                    try self.tags.put(self.alloc, ident, "");
                if (stop_char == 0 and scope == null and prev != '.' and
                    (std.mem.eql(u8, ident, "function") or std.mem.eql(u8, ident, "class")))
                {
                    var probe = self.*;
                    try probe.skipWsAndComments(null);
                    if (isUpper(probe.peek() orelse 0)) try self.tags.put(self.alloc, probe.word(), "");
                }
                if (scope == 'P' and property) try b.props.append(self.alloc, ident);
                if (field) {
                    var probe = self.*;
                    try probe.skipWsAndComments(null);
                    if (probe.peek() == '(' or probe.peek() == '<') {
                        if (probe.skipSignature()) {
                            self.pos = probe.pos;
                            b.previous = ';';
                            continue;
                        }
                        if (std.mem.eql(u8, ident, "constructor")) b.next_paren = 'P';
                    }
                }
                if (b.props.items.len > 0 and prev != '.' and std.mem.eql(u8, ident, "super")) {
                    var probe = self.*;
                    try probe.skipWsAndComments(null);
                    if (probe.peek() == '(') b.next_paren = 'B';
                }
                if (b.class_header and std.mem.eql(u8, ident, "extends")) b.derived = true;
                if (prev != '.' and (!self.jsx_allowed or prev == '}') and (std.mem.eql(u8, ident, "as") or std.mem.eql(u8, ident, "satisfies"))) {
                    const save = self.pos;
                    try self.skipWsAndComments(null);
                    if (self.peek() != null and (isIdentChar(self.peek().?) or std.mem.indexOfScalar(u8, "{[(\"'`-<|&", self.peek().?) != null)) {
                        self.skipTypeExpr(.assertion);
                        // An assertion ends a value, even after an object literal.
                        self.jsx_allowed = false;
                        token = .end;
                        b.can_assert = true;
                        b.previous = prev;
                        continue;
                    }
                    self.pos = save;
                }
                if (prev != '.' and (std.mem.eql(u8, ident, "const") or std.mem.eql(u8, ident, "let") or std.mem.eql(u8, ident, "var"))) {
                    var look = self.*;
                    try look.skipWsAndComments(null);
                    const next = look.peek() orelse 0;
                    b.variable = isIdentStart(next) or next == '[' or next == '{';
                    if (b.variable) {
                        declaring.* = true;
                        writable.* = !std.mem.eql(u8, ident, "const");
                    }
                }
                if (prev != '.' and std.mem.eql(u8, ident, "class")) {
                    const save = self.pos;
                    try self.skipWsAndComments(null);
                    b.class_header = self.peek() == '{' or isIdentStart(self.peek() orelse 0);
                    self.pos = save;
                }
                b.control = prev != '.' and (std.mem.eql(u8, ident, "if") or
                    std.mem.eql(u8, ident, "while") or std.mem.eql(u8, ident, "for"));
                try out.appendSlice(self.alloc, ident);
                if (b.class_header) {
                    _ = self.skipTypeArgs();
                } else _ = self.tryStripCallTypeArgs();
                // Only bindings can have type annotations. Object properties
                // and ternary alternatives must keep their colons.
                if (binding or parameter or field) {
                    const save = self.pos;
                    self.skipWs();
                    if ((binding or field) and self.peek() == '!' and self.peekAt(1) != '=') {
                        self.pos += 1;
                        self.skipWs();
                    } else if (self.peek() == '?' and self.peekAt(1) == ':') self.pos += 1;
                    if (self.peek() == ':') {
                        self.pos += 1;
                        self.skipWs();
                        self.skipTypeExpr(.annotation);
                    } else self.pos = save;
                }

                if (prev != '.' and (std.mem.eql(u8, ident, "return") or
                    std.mem.eql(u8, ident, "throw") or
                    std.mem.eql(u8, ident, "typeof") or
                    std.mem.eql(u8, ident, "void") or
                    std.mem.eql(u8, ident, "delete") or
                    std.mem.eql(u8, ident, "await") or
                    std.mem.eql(u8, ident, "yield") or
                    std.mem.eql(u8, ident, "in") or
                    std.mem.eql(u8, ident, "instanceof") or
                    std.mem.eql(u8, ident, "else") or
                    std.mem.eql(u8, ident, "case") or
                    std.mem.eql(u8, ident, "export") or
                    std.mem.eql(u8, ident, "default")))
                {
                    self.jsx_allowed = true;
                } else {
                    self.jsx_allowed = false;
                    b.can_assert = true;
                }
                continue;
            }

            if (folding) token = Token.punctuation(c, operand);
            if (c == '(') {
                try self.nesting.append(self.alloc, .{ .kind = if (condition) 'S' else b.next_paren });
                b.next_paren = '(';
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = true;
                continue;
            }
            if (c == ')') {
                if (scope != null) _ = self.nesting.pop();
                const statement = scope == 'S';
                try out.append(self.alloc, c);
                self.pos += 1;
                if (scope == 'P' and b.props.items.len > 0 and self.nesting.items.len > base and self.nesting.items[self.nesting.items.len - 1].kind == 'C') {
                    try self.skipWsAndComments(out);
                    if (self.peek() != '{') return error.InvalidSyntax;
                    self.finishParams(stack.len);
                    self.pos += 1;
                    try out.append(self.alloc, '{');
                    try self.nesting.append(self.alloc, .{ .kind = '{' });
                    try self.assignProperties(out, &b.props);
                    b.previous = '{';
                    self.jsx_allowed = true;
                    continue;
                }
                if (scope == 'B') {
                    try out.append(self.alloc, ';');
                    try self.assignProperties(out, &b.props);
                }
                // Strip function return type `): ReturnType {` or `): ReturnType =>`
                const save = self.pos;
                self.skipWs();
                if (self.peek() == ':') {
                    self.pos += 1;
                    self.skipWs();
                    self.skipTypeExpr(.result);
                    try self.skipWsAndComments(null);
                    if (self.peek() != '{' and !self.startsWith("=>")) self.pos = save;
                } else self.pos = save;
                if (self.mutable_initials != 0 and (scope == '(' or scope == 'P')) self.finishParams(stack.len);
                self.jsx_allowed = statement;
                b.can_assert = !statement;
                continue;
            }
            if (c == '{' or c == '[') {
                // Mark possible binding patterns once, on entry. Their inner
                // property renames and default expressions remain JS.
                // Object patterns ('p') bind property values, never their
                // computed keys. Array patterns ('a') bind each element.
                const nested = (scope == 'p' and prev == ':') or (scope == 'a' and (prev == '[' or prev == ','));
                const pattern = nested or binding or ((scope == '(' or scope == 'P') and (prev == '(' or prev == ','));
                const kind: u8 = if (c == '{' and b.class_header) (if (b.derived) 'D' else 'C') else if (pattern) (if (c == '[') 'a' else 'p') else c;
                try self.nesting.append(self.alloc, .{
                    .kind = kind,
                    .pattern = if (nested) stack[stack.len - 1].pattern else if (!binding or !declaring.*) .candidate else if (writable.*) .writable else .readonly,
                    .pattern_depth = if (nested) stack[stack.len - 1].pattern_depth else @intCast(stack.len),
                });
                if (c == '{') {
                    b.derived = false;
                    b.class_header = false;
                }
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = true;
                continue;
            }
            if (c == '}' or c == ']') {
                // An annotation can follow the whole pattern only. Inside
                // { [key]: value } the colon always belongs to JavaScript.
                const annotated = (scope == 'p' or scope == 'a') and stack[stack.len - 1].pattern_depth == stack.len - 1;
                if (self.nesting.items.len > base) _ = self.nesting.pop();
                while (self.bindings.getLastOrNull()) |v| {
                    if (v.depth <= self.nesting.items.len) break;
                    _ = self.bindings.pop();
                }
                try out.append(self.alloc, c);
                self.pos += 1;
                if (annotated) {
                    const save = self.pos;
                    self.skipWs();
                    if (self.peek() == ':') {
                        self.pos += 1;
                        self.skipWs();
                        self.skipTypeExpr(.annotation);
                    } else self.pos = save;
                }
                self.jsx_allowed = c == '}';
                b.can_assert = c == ']';
                continue;
            }

            if (self.startsWith("=>")) {
                if (isIdentStart(prev) and b.last_ident.len != 0 and self.mutable_initials & initial(b.last_ident) != 0) {
                    // Single-parameter arrow without parentheses.
                    try self.bind(b.last_ident, stack.len + 1, .candidate);
                    self.finishParams(stack.len + 1);
                }
                if (folding) token = .arrow;
                try out.appendSlice(self.alloc, "=>");
                self.pos += 2;
                self.jsx_allowed = true;
                continue;
            }

            if (std.ascii.isDigit(c) or (c == '.' and std.ascii.isDigit(self.peekAt(1) orelse 0))) {
                const numberStart = self.pos;
                while (self.peek()) |ch| {
                    if (!isIdentChar(ch) and ch != '.') break;
                    self.pos += 1;
                }
                try out.appendSlice(self.alloc, self.src[numberStart..self.pos]);
                b.can_assert = true;
                self.jsx_allowed = false;
                if (folding) token = .literal;
                continue;
            }
            if (self.startsWith("?.") and !std.ascii.isDigit(self.peekAt(2) orelse 0)) {
                try out.appendSlice(self.alloc, "?.");
                self.pos += 2;
                self.jsx_allowed = false;
                b.previous = '.';
                if (folding) token = .member;
                continue;
            }
            if (self.peekAt(1)) |next| {
                // Longest match. Type arguments consumed their own closing
                // angles above. Keep an entire shift, comparison or compound
                // assignment together, even at the end of an arrow body.
                const doubled = next == c and switch (c) {
                    '<', '>', '&', '|', '?', '*' => true,
                    else => false,
                };
                if (doubled or (next == '=' and std.mem.indexOfScalar(u8, "=!<>+-*/%&|^", c) != null)) {
                    const comparison = !doubled and (c == '=' or c == '!' or c == '<' or c == '>');
                    var len: usize = 2;
                    if (doubled and c == '>' and self.peekAt(2) == '>') len += 1;
                    if ((doubled or c == '=' or c == '!') and self.peekAt(len) == '=') len += 1;
                    const op = self.src[self.pos..][0..len];
                    try out.appendSlice(self.alloc, op);
                    self.pos += len;
                    self.jsx_allowed = true;
                    if (folding) token = if (!comparison and op[len - 1] == '=') .assign else .binary;
                    continue;
                }
            }
            if (c == '?' and self.bindings.items.len > b.binding_base) {
                const top = &self.bindings.items[self.bindings.items.len - 1];
                if (top.kind == .concise and top.depth == stack.len) top.questions += 1;
            }
            try out.append(self.alloc, c);
            self.pos += 1;
            self.jsx_allowed = switch (c) {
                '=', ',', '?', ':', ';', '&', '|', '!', '+', '-', '*', '/', '%', '^', '~', '<', '>' => true,
                else => false,
            };
        }
        return token;
    }

    const Token = enum {
        end,
        ident,
        literal,
        jsx,
        template,
        interpolation,
        function,
        asynchronous,
        paren,
        bracket,
        brace,
        close,
        comma,
        colon,
        arrow,
        member,
        spread,
        prefix,
        postfix,
        construct,
        binary,
        sum,
        product,
        assign,
        question,
        fn word(id: []const u8) Token {
            if (std.mem.eql(u8, id, "function")) return .function;
            if (std.mem.eql(u8, id, "async")) return .asynchronous;
            if (std.mem.eql(u8, id, "new")) return .construct;
            if (std.mem.eql(u8, id, "instanceof") or std.mem.eql(u8, id, "in")) return .binary;
            for ([_][]const u8{ "typeof", "void", "delete", "await", "yield" }) |k| if (std.mem.eql(u8, id, k)) return .prefix;
            for ([_][]const u8{ "null", "true", "false" }) |k| if (std.mem.eql(u8, id, k)) return .literal;
            return .ident;
        }
        fn punctuation(c: u8, operand: bool) Token {
            return switch (c) {
                '(' => .paren,
                '[' => .bracket,
                '{' => .brace,
                ')', ']', '}' => .close,
                ',' => .comma,
                ':' => .colon,
                '.' => .member,
                '?' => .question,
                '+', '-' => if (operand) .prefix else .sum,
                '*', '/', '%' => .product,
                '!', '~' => .prefix,
                '=' => .assign,
                else => .binary,
            };
        }
        fn bp(t: Token) u8 {
            return switch (t) {
                .comma => 1,
                .arrow, .assign => 2,
                .question => 3,
                .binary => 4,
                .sum => 5,
                .product => 6,
                .member, .postfix, .paren, .bracket, .template, .interpolation => 8,
                else => 0,
            };
        }
    };
    const ExprMeta = struct {
        shape: enum { literal, identifier, zero_arg_arrow, fn_value, other } = .other,
        may_track: bool = false,
        empty: bool = false,
        async_arrow: bool = false,

        fn dynamic(m: ExprMeta, name: []const u8) bool {
            return if (isEventAttr(name)) m.shape == .other or m.shape == .literal else m.may_track;
        }
        fn getter(m: ExprMeta, name: []const u8) bool {
            if (m.shape != .zero_arg_arrow or isEventAttr(name) or std.mem.startsWith(u8, name, "render")) return false;
            for ([_][]const u8{ "ref", "keyExtractor", "fallback", "filter", "children", "component", "componentSlot", "selectionMenu", "panActivation" }) |k| if (std.mem.eql(u8, name, k)) return false;
            return true;
        }
    };

    fn expression(self: *Parser, out: *std.ArrayList(u8)) CompileError!ExprMeta {
        var f = Fold{ .p = self, .out = out, .block = .{ .base = self.nesting.items.len, .binding_base = self.bindings.items.len } };
        defer f.block.deinit(self);
        try f.advance();
        if (f.t == .end) return .{ .empty = true };
        return f.sequence();
    }

    // The lexer owns all lowering, including inside sealed bodies. This
    // consumer retains only one lookahead and the current binding powers.
    const Fold = struct {
        p: *Parser,
        out: *std.ArrayList(u8),
        block: Block,
        t: Token = .end,
        fn advance(f: *Fold) CompileError!void {
            f.t = try f.p.scan(f.out, '}', null, &f.block, true);
        }
        fn sealed(f: *Fold) CompileError!void {
            var depth: usize = 1;
            while (depth > 0) {
                try f.advance();
                switch (f.t) {
                    .paren, .brace, .bracket => depth += 1,
                    .close => depth -= 1,
                    .end => return error.UnexpectedEof,
                    else => {},
                }
            }
            try f.advance();
        }
        fn sequence(f: *Fold) CompileError!ExprMeta {
            var m = try f.parse(1);
            while (f.t != .end and f.t != .close) {
                if (f.t == .colon or f.t == .comma) try f.advance();
                const rhs = try f.parse(1);
                m = .{ .may_track = m.may_track or rhs.may_track };
            }
            return m;
        }
        fn parse(f: *Fold, min: u8) CompileError!ExprMeta {
            const first = f.t;
            if (first == .end or first == .close) return .{};
            try f.advance();
            var m: ExprMeta = .{};
            var empty_params = false;
            switch (first) {
                .ident => m.shape = .identifier,
                .literal, .template => m.shape = .literal,
                .jsx, .interpolation => m.may_track = true,
                .prefix, .spread, .construct => {
                    const operand = try f.parse(7);
                    m.may_track = first != .prefix or operand.may_track;
                },
                .function => {
                    if (f.t == .product) try f.advance();
                    if (f.t == .ident) try f.advance();
                    if (f.t == .paren) try f.sealed();
                    if (f.t == .brace) try f.sealed();
                    m.shape = .fn_value;
                },
                .asynchronous => {
                    if (f.t == .function) return f.parse(7);
                    if (f.t == .ident) try f.advance();
                    if (f.t == .paren) {
                        try f.advance();
                        // async() is a call unless an arrow follows. Even
                        // empty async arrows are values, never sync getters.
                        _ = try f.sequence();
                        if (f.t == .close) try f.advance();
                        m.may_track = true;
                    } else m.shape = .identifier;
                },
                .paren, .bracket, .brace => {
                    empty_params = first == .paren and f.t == .close;
                    m = try f.sequence();
                    if (f.t == .close) try f.advance();
                    if (first != .paren) m.shape = .other;
                },
                else => {},
            }
            while (f.t.bp() >= min) {
                const op = f.t;
                switch (op) {
                    .paren, .bracket => {
                        try f.sealed();
                        // A method or accessor owns the parameter defaults
                        // and body. Computed names were folded outside it.
                        if (op == .paren and f.t == .brace) {
                            try f.sealed();
                            m.shape = .other;
                        } else m = .{ .may_track = true };
                    },
                    .member => {
                        try f.advance();
                        if (f.t == .ident) try f.advance();
                        m = .{ .may_track = true };
                    },
                    .template, .interpolation, .postfix => {
                        try f.advance();
                        m = .{ .may_track = op != .postfix or m.may_track };
                    },
                    .arrow => {
                        try f.advance();
                        if (f.t == .brace) try f.sealed() else _ = try f.parse(2);
                        m = .{ .shape = if (empty_params) .zero_arg_arrow else .fn_value, .async_arrow = first == .asynchronous };
                    },
                    else => {
                        try f.advance();
                        const rhs = try f.parse(if (op == .assign or op == .question) 2 else op.bp() + 1);
                        m = .{ .may_track = m.may_track or rhs.may_track };
                        if (op == .question and f.t == .colon) {
                            try f.advance();
                            const alt = try f.parse(2);
                            m.may_track = m.may_track or alt.may_track;
                        }
                    },
                }
                empty_params = false;
            }
            return m;
        }
    };

    const Attr = struct {
        name: []const u8,
        value_expr: Code,
        is_string: bool,
        // Before source anchors or any lowering. Only raw literals are hoistable.
        original: ?[]const u8 = null,
    };

    const Tree = struct {
        desc: []u8,
        depth: u8,
        source: usize,
        bare: ?[]const u8,
    };
    const Lowered = union(enum) { span, jsx, region, statement, tree: Tree };

    const ChildNode = union(enum) {
        tree: Tree,
        text: []const u8,
        expr: Code,
        jsx: Code,
        span: Code,
        region: Code,
        statement: Code,

        fn release(children: *std.ArrayList(ChildNode), alloc: std.mem.Allocator) void {
            for (children.items) |ch| switch (ch) {
                .text => {},
                .tree => |tree| alloc.free(tree.desc),
                .span, .jsx, .region, .expr, .statement => |code| alloc.free(code.bytes),
            };
            children.deinit(alloc);
        }
    };

    fn parseTagName(self: *Parser) CompileError![]const u8 {
        const start = self.pos;
        while (true) {
            if (self.peek() == null or !isIdentStart(self.peek().?)) return error.InvalidSyntax;
            while (self.pos < self.src.len and isIdentChar(self.src[self.pos])) : (self.pos += 1) {}
            if (self.peek() != '.') break;
            self.pos += 1;
        }
        return self.src[start..self.pos];
    }

    // Build descriptors bottom up. A dynamic boundary materializes only the
    // maximal constant children. No speculative JSX reparse or child hoists.
    fn staticTree(self: *Parser, source: usize, text: bool, attrs: []const Attr, children: []const ChildNode) CompileError!?Tree {
        if (self.templates_enabled == null)
            self.templates_enabled = std.mem.indexOf(u8, self.src, "__nsh_t") == null;
        if (!self.templates_enabled.?) return null;
        var count: usize = 0;
        var depth: u8 = 0;
        var content: std.ArrayList(u8) = .empty;
        defer content.deinit(self.alloc);
        for (children) |child| switch (child) {
            .tree => |tree| {
                if (text or tree.depth >= 64) return null;
                depth = @max(depth, tree.depth + 1);
                count += 1;
            },
            .text => |raw| {
                if (text) {
                    const value = try normalizeJsxText(self.alloc, raw);
                    defer self.alloc.free(value);
                    try content.appendSlice(self.alloc, value);
                } else if (std.mem.trim(u8, raw, " \t\r\n").len != 0) return null;
            },
            .expr => |expr| if (!expr.meta.empty) return null,
            else => return null,
        };
        const bare = attrs.len == 0 and content.items.len == 0 and count == 0;
        var desc: std.ArrayList(u8) = .empty;
        defer desc.deinit(self.alloc);
        if (!text) {
            try desc.print(self.alloc, "{d}", .{count});
        } else if (content.items.len == 0) {
            try desc.appendSlice(self.alloc, "null");
        } else try appendJsString(&desc, self.alloc, content.items);
        try desc.append(self.alloc, ',');
        if (!try @import("static.zig").props(self.alloc, &desc, attrs)) return null;
        for (children) |child| if (child == .tree) {
            try desc.append(self.alloc, ',');
            try desc.appendSlice(self.alloc, child.tree.desc);
        };
        return .{
            .desc = try desc.toOwnedSlice(self.alloc),
            .depth = depth,
            .source = source,
            .bare = if (!bare) null else if (text) "text" else "view",
        };
    }

    fn cloneTree(self: *Parser, out: *std.ArrayList(u8), tree: Tree) CompileError!void {
        try self.anchor(out, tree.source);
        // Bare nodes belong in a larger template but cost just one direct
        // element call at a dynamic boundary.
        if (tree.bare) |tag| return out.print(self.alloc, "__rt.element(\"{s}\")", .{tag});
        const index = self.templates.getIndex(tree.desc) orelse blk: {
            const key = try self.alloc.dupe(u8, tree.desc);
            errdefer self.alloc.free(key);
            const index = self.templates.count();
            try self.templates.putNoClobber(self.alloc, key, {});
            break :blk index;
        };
        try out.print(self.alloc, "__rt.clone(__nsh_t{d})", .{index});
    }

    // Direct If/Each children write a statement against the existing host.
    // In value positions every tag produces an expression.
    fn regionBuilder(self: *Parser, out: *std.ArrayList(u8), id: u32, standalone: bool, child_value: bool) CompileError!void {
        if (standalone and child_value) {
            try out.print(self.alloc, "((_el{d} = __rt.element(\"region\"), _children{d} = __rt) => {{\n  _children{d}", .{ id, id, id });
        } else {
            if (standalone) try out.print(self.alloc, "((_el{d} = __rt.element(\"region\")) => {{\n", .{id});
            try out.appendSlice(self.alloc, "  __rt");
        }
    }

    fn compileJsxElement(self: *Parser, out: *std.ArrayList(u8), parent: ?u32, child_value: bool, in_text: bool) CompileError!Lowered {
        const prev_text = self.text_expr;
        self.text_expr = false;
        defer self.text_expr = prev_text;
        const source = self.pos;
        const marks = self.offsets.items.len;
        const start = out.items.len;
        try self.anchor(out, self.pos);
        if (self.peek() != '<') return error.InvalidSyntax;
        self.pos += 1;

        var children: std.ArrayList(ChildNode) = .empty;
        defer ChildNode.release(&children, self.alloc);
        if (self.peek() == '>') {
            self.pos += 1;
            try self.parseJsxChildren("", &children, null, false);
            try self.emitValues(children.items, out, true, false);
            return .jsx;
        }
        const spelling = try self.parseTagName();
        const tag_name = self.tagBinding(spelling);
        if (self.peek() == '<' and !self.skipTypeArgs()) return error.InvalidSyntax;

        var has_spread = false;
        var has_class_list = false;
        var attrs: std.ArrayList(Attr) = .empty;
        defer {
            for (attrs.items) |a| self.alloc.free(a.value_expr.bytes);
            attrs.deinit(self.alloc);
        }

        while (self.pos < self.src.len) {
            try self.skipWsAndComments(null);
            if (self.startsWith("/>") or self.peek() == '>') break;

            if (self.peek() == '{') {
                if (std.mem.eql(u8, tag_name, "Each") or std.mem.eql(u8, tag_name, "If") or std.mem.eql(u8, tag_name, "List")) return error.InvalidSyntax;
                self.pos += 1;
                try self.skipWsAndComments(null);
                if (!self.startsWith("...")) return error.InvalidSyntax;
                self.pos += 3;
                var expr: std.ArrayList(u8) = .empty;
                defer expr.deinit(self.alloc);
                self.jsx_allowed = true;
                const at = self.offsets.items.len;
                const meta = try self.expression(&expr);
                if (self.peek() != '}') return error.UnexpectedEof;
                if (meta.empty) return error.InvalidSyntax;
                self.pos += 1;
                has_spread = true;
                try attrs.ensureUnusedCapacity(self.alloc, 1);
                attrs.appendAssumeCapacity(.{ .name = "", .value_expr = try self.detach(&expr, at, meta), .is_string = false });
                continue;
            }
            const aname_start = self.pos;
            while (self.pos < self.src.len and isIdentChar(self.src[self.pos])) : (self.pos += 1) {}
            const aname = self.src[aname_start..self.pos];
            if (aname.len == 0) return error.InvalidSyntax;
            if (std.mem.eql(u8, aname, "classList")) has_class_list = true;

            self.skipWs();
            if (self.peek() == '=') {
                self.pos += 1;
                self.skipWs();
                if (self.peek() == '"' or self.peek() == '\'') {
                    var vbuf: std.ArrayList(u8) = .empty;
                    defer vbuf.deinit(self.alloc);
                    try self.copyStringLiteral(&vbuf);
                    try attrs.append(self.alloc, .{ .name = aname, .value_expr = Code.raw(try vbuf.toOwnedSlice(self.alloc)), .is_string = true });
                } else if (self.peek() == '{') {
                    self.pos += 1;
                    var vbuf: std.ArrayList(u8) = .empty;
                    defer vbuf.deinit(self.alloc);
                    self.jsx_allowed = true;
                    const value_start = self.pos;
                    const at = self.offsets.items.len;
                    const meta = try self.expression(&vbuf);
                    if (std.mem.eql(u8, aname, "ref")) try self.lowerRef(&vbuf, value_start, at);
                    if (self.peek() != '}') return error.UnexpectedEof;
                    self.pos += 1;
                    try attrs.append(self.alloc, .{ .name = aname, .value_expr = try self.detach(&vbuf, at, meta), .is_string = false, .original = self.src[value_start .. self.pos - 1] });
                } else {
                    return error.InvalidSyntax;
                }
            } else {
                try attrs.append(self.alloc, .{ .name = aname, .value_expr = Code.raw(try self.alloc.dupe(u8, "true")), .is_string = false });
            }
        }

        const is_text = std.mem.eql(u8, tag_name, "Text");
        const span = in_text and is_text;
        const host: ?[]const u8 = if (span) "span" else @import("../js/api.zig").hostTag(tag_name);
        const host_id = if (host != null) self.nextTemp() else null;
        // Only a styled Scroll needs an extra view. Reserve the children’s
        // target before parsing so If/Each anchors mount inside it as well.
        const scroll = host != null and std.mem.eql(u8, host.?, "scroll");
        const styled = scroll and (has_spread or for (attrs.items) |attr| {
            if (scrollPart(attr.name) != null) break true;
        } else false);
        const target_id = if (styled) self.nextTemp() else host_id;
        if (self.startsWith("/>")) {
            self.pos += 2;
        } else if (self.peek() == '>') {
            self.pos += 1;
            try self.parseJsxChildren(spelling, &children, target_id, is_text);
        } else {
            return error.UnexpectedEof;
        }

        if (host_id) |id| {
            const prim = host.?;
            const text = std.mem.eql(u8, prim, "text");
            if (!has_spread and (text or std.mem.eql(u8, prim, "view"))) {
                if (try self.staticTree(source, text, attrs.items, children.items)) |tree| {
                    out.shrinkRetainingCapacity(start);
                    self.offsets.shrinkRetainingCapacity(marks);
                    if (parent != null) return .{ .tree = tree };
                    defer self.alloc.free(tree.desc);
                    try self.cloneTree(out, tree);
                    return .jsx;
                }
            }
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"{s}\");\n", .{ id, prim });

            var bar: ?Code = null;
            var horizontal: Code = Code.raw("false");
            if (scroll) {
                if (has_spread) self.themed_scroll = true;
                for (attrs.items) |attr| {
                    if (std.mem.eql(u8, attr.name, "horizontal")) horizontal = attr.value_expr;
                    if (std.mem.eql(u8, attr.name, "scrollbar")) {
                        bar = attr.value_expr;
                        if (!std.mem.eql(u8, bar.?.bytes, "true") and !std.mem.eql(u8, bar.?.bytes, "false")) self.themed_scroll = true;
                    }
                }
            }
            if (std.mem.eql(u8, prim, "overlay")) {
                self.has_overlay = true;
                self.has_class_lists = true;
                try out.print(self.alloc, "  __nsh_overlay(_el{d}, __nsh_classProps(", .{id});
                try self.emitProps(out, attrs.items, &.{}, has_spread, true);
                try out.appendSlice(self.alloc, "));\n");
            } else if (has_spread) {
                if (styled) try out.print(self.alloc, "  const _el{d} = ", .{target_id.?});
                self.has_class_lists = true;
                try out.print(self.alloc, "  __rt.spread(_el{d}, __nsh_classProps(", .{id});
                try self.emitProps(out, attrs.items, &.{}, true, true);
                try out.append(self.alloc, ')');
                if (std.mem.eql(u8, prim, "scroll")) try out.appendSlice(self.alloc, ", \"scroll\"");
                if (std.mem.eql(u8, prim, "input")) try out.appendSlice(self.alloc, ", 2");
                try out.appendSlice(self.alloc, ");\n");
            } else {
                if (styled) {
                    try out.print(self.alloc, "  const _el{d} = __rt.element(\"view\");\n  __rt.insert(_el{d}, _el{d});\n", .{ target_id.?, id, target_id.? });
                }
                if (has_class_list) try self.emitClasses(out, id, attrs.items);
                for (attrs.items) |attr| {
                    if (has_class_list and isClassAttr(attr.name)) continue;
                    if (scroll and std.mem.eql(u8, attr.name, "scrollbar") and !std.mem.eql(u8, attr.value_expr.bytes, "false")) continue;
                    if (styled) {
                        if (scrollPart(attr.name)) |part| {
                            var inner = attr;
                            inner.name = part;
                            try self.emitHostProp(out, target_id.?, inner);
                            continue;
                        }
                    }
                    if (std.mem.eql(u8, prim, "scroll") and std.mem.eql(u8, attr.name, "ref")) {
                        try out.print(self.alloc, "  __rt.prop(_el{d}, \"ref\", {f}, \"scroll\");\n", .{ id, attr.value_expr });
                    } else if (std.mem.eql(u8, prim, "input") and std.mem.eql(u8, attr.name, "ref")) {
                        try out.print(self.alloc, "  __rt.prop(_el{d}, \"ref\", {f}, 2);\n", .{ id, attr.value_expr });
                    } else try self.emitHostProp(out, id, attr);
                }
            }

            if (scroll and !has_spread and !std.mem.eql(u8, if (bar) |v| v.bytes else "", "false")) {
                if (bar == null and std.mem.eql(u8, horizontal.bytes, "false"))
                    try out.print(self.alloc, "  __rt.scrollbars(_el{d});\n", .{id})
                else
                    try out.print(self.alloc, "  __rt.scrollbars(_el{d}, {{get scrollbar(){{return ({f})}}, get horizontal(){{return ({f})}}}});\n", .{ id, bar orelse Code.raw("true"), horizontal });
            }
            if (std.mem.eql(u8, tag_name, "Text")) {
                try self.emitParagraph(id, children.items, out);
            } else {
                for (children.items) |ch| {
                    switch (ch) {
                        .tree => |tree| {
                            try out.print(self.alloc, "  __rt.insert(_el{d}, ", .{target_id.?});
                            try self.cloneTree(out, tree);
                            try out.appendSlice(self.alloc, ");\n");
                        },
                        .jsx => |j| try out.print(self.alloc, "  __rt.insert(_el{d}, {f});\n", .{ target_id.?, j }),
                        .expr => |e| {
                            if (!e.meta.empty) {
                                const trimmed = e;
                                if (trimmed.meta.shape == .zero_arg_arrow or trimmed.meta.may_track) {
                                    try out.print(self.alloc, "  __rt.child(_el{d}, ", .{target_id.?});
                                    if (trimmed.meta.shape == .zero_arg_arrow) {
                                        try out.print(self.alloc, "{f}", .{trimmed});
                                    } else try out.print(self.alloc, "() => ({f})", .{trimmed});
                                    try out.appendSlice(self.alloc, if (children.items.len == 1) ", true);\n" else ");\n");
                                } else try out.print(self.alloc, "  __rt.insert(_el{d}, {f});\n", .{ target_id.?, trimmed });
                            }
                        },
                        .span, .region => unreachable,
                        .statement => |code| try out.print(self.alloc, "{f}", .{code}),
                        .text => {},
                    }
                }
            }

            try out.print(self.alloc, "  return _el{d};\n}})()", .{id});
        } else if (std.mem.eql(u8, tag_name, "If")) {
            const id = parent orelse self.nextTemp();
            var cond_expr: Code = Code.raw("false");
            var else_expr: ?Code = null;
            for (attrs.items) |attr| {
                if (std.mem.eql(u8, attr.name, "when")) cond_expr = attr.value_expr else if (std.mem.eql(u8, attr.name, "else")) else_expr = attr.value_expr;
            }
            const then_expr = try self.collapseChildrenExpr(children.items);
            defer self.alloc.free(then_expr.bytes);
            try self.regionBuilder(out, id, parent == null, child_value);
            if (else_expr) |ee| {
                try out.print(self.alloc, ".cond(_el{d}, () => ({f}), () => ({f}), () => ({f}));\n", .{ id, cond_expr, then_expr, ee });
            } else {
                try out.print(self.alloc, ".cond(_el{d}, () => ({f}), () => ({f}), null);\n", .{ id, cond_expr, then_expr });
            }
            if (parent != null) return .statement;
            try out.print(self.alloc, "  return _el{d};\n}})", .{id});
            if (child_value) return .region;
            try out.appendSlice(self.alloc, "()");
        } else if (std.mem.eql(u8, tag_name, "Each")) {
            const id = parent orelse self.nextTemp();
            var of_expr: Code = Code.raw("[]");
            var key_expr: ?Code = null;
            for (attrs.items) |attr| {
                if (std.mem.eql(u8, attr.name, "of")) of_expr = attr.value_expr else if (std.mem.eql(u8, attr.name, "key")) key_expr = attr.value_expr;
            }
            const render_expr = try self.collapseEachRenderExpr(children.items);
            defer self.alloc.free(render_expr.bytes);
            try self.regionBuilder(out, id, parent == null, child_value);
            // NSH's global Each supplies row accessors. Preserve the original
            // explicitly imported mini-nsh API for existing applications.
            const accessors = std.mem.eql(u8, spelling, "Each") and !self.tags.contains(spelling);
            try out.print(self.alloc, ".each(_el{d}, () => ({f}), {f}, {f}, {});\n", .{ id, of_expr, key_expr orelse Code.raw("null"), render_expr, accessors });
            if (parent != null) return .statement;
            try out.print(self.alloc, "  return _el{d};\n}})", .{id});
            if (child_value) return .region;
            try out.appendSlice(self.alloc, "()");
        } else if (std.mem.eql(u8, tag_name, "List")) {
            const id = self.nextTemp();
            var of_expr: Code = Code.raw("[]");
            var item_h_expr: ?Code = null;
            var estimate: Code = Code.raw("48");
            var key: Code = Code.raw("undefined");
            var on_visible: ?Code = null;
            var visibility: Code = Code.raw("undefined");
            var start_load: Code = Code.raw("undefined");
            var end_load: Code = Code.raw("undefined");
            var start_threshold: Code = Code.raw("1");
            var end_threshold: Code = Code.raw("1");
            var initial_end: Code = Code.raw("false");
            var initial_index: Code = Code.raw("undefined");
            const roles = [_][]const u8{ "header", "footer", "empty", "separator" };
            var slots: [roles.len]?Code = @splat(null);
            var overscan_expr: Code = Code.raw("undefined");
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"list\");\n", .{id});
            if (has_class_list) try self.emitClasses(out, id, attrs.items);
            var bar: ?Code = null;
            list_attrs: for (attrs.items) |attr| {
                if (has_class_list and isClassAttr(attr.name)) continue;
                for (roles, 0..) |name, role| {
                    if (std.mem.eql(u8, attr.name, name)) {
                        slots[role] = attr.value_expr;
                        continue :list_attrs;
                    }
                }
                if (std.mem.eql(u8, attr.name, "scrollbar")) {
                    bar = attr.value_expr;
                    if (std.mem.eql(u8, bar.?.bytes, "false")) try self.emitHostProp(out, id, attr);
                } else if (std.mem.eql(u8, attr.name, "of") or std.mem.eql(u8, attr.name, "each")) {
                    of_expr = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "itemHeight")) {
                    item_h_expr = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "estimatedItemSize")) {
                    estimate = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "overscan")) {
                    overscan_expr = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "initialScrollAtEnd")) {
                    initial_end = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "keyExtractor")) {
                    key = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "onViewableItemsChange")) {
                    on_visible = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "viewabilityConfig")) {
                    visibility = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "onLoadMoreAtStart")) {
                    start_load = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "onLoadMore")) {
                    end_load = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "loadMoreAtStartThreshold")) {
                    start_threshold = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "loadMoreThreshold")) {
                    end_threshold = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "initialScrollIndex")) {
                    initial_index = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "ref")) {
                    try out.print(self.alloc, "  __rt.prop(_el{d}, \"ref\", {f}, true);\n", .{ id, attr.value_expr });
                } else try self.emitHostProp(out, id, attr);
            }
            const render_expr = try self.collapseEachRenderExpr(children.items);
            defer self.alloc.free(render_expr.bytes);
            try out.print(self.alloc, "  __rt.list(_el{d}, () => ({f}), {f}, {f}, {f}, {}, {f}, {f}, {f}, {f}, {f}, {f}, {f}", .{ id, of_expr, item_h_expr orelse estimate, overscan_expr, render_expr, item_h_expr == null, initial_end, initial_index, key, start_load, start_threshold, end_load, end_threshold });
            if (slots[3]) |expr| {
                try out.appendSlice(self.alloc, ", ");
                try self.emitListFactory(out, expr);
            }
            try out.appendSlice(self.alloc, ");\n");
            if (bar == null or std.mem.eql(u8, bar.?.bytes, "true")) {
                try out.print(self.alloc, "  __rt.scrollbars(_el{d});\n", .{id});
            } else if (!std.mem.eql(u8, bar.?.bytes, "false")) {
                self.themed_scroll = true;
                try out.print(self.alloc, "  __rt.scrollbars(_el{d}, {{get scrollbar(){{return ({f})}}}});\n", .{ id, bar.? });
            }
            if (on_visible) |handler| {
                self.has_viewability = true;
                try out.print(self.alloc, "  __nsh_viewable(_el{d}, {f}, {f});\n", .{ id, handler, visibility });
            }
            for (slots[0..3], 0..) |value, role| {
                if (value) |expr| {
                    try out.print(self.alloc, "  __rt.listSlot(_el{d}, {d}, ", .{ id, role });
                    try self.emitListFactory(out, expr);
                    try out.appendSlice(self.alloc, ");\n");
                }
            }
            try out.print(self.alloc, "  return _el{d};\n}})()", .{id});
        } else {
            try out.print(self.alloc, "__rt.component({s}, ", .{spelling});
            try self.emitProps(out, attrs.items, children.items, has_spread, false);
            try out.append(self.alloc, ')');
        }
        return if (span) .span else .jsx;
    }

    // Keep plain signals and callbacks intact. Capture the base and key of a
    // field once, including when a component forwards the resulting ref.
    fn emitListFactory(self: *Parser, out: *std.ArrayList(u8), expr: Code) !void {
        // Defer JSX until this slot has its own owner. A separator factory
        // must produce a fresh node for every pooled cell.
        try out.print(self.alloc, "() => (s => typeof s === 'function' ? s() : s)({f})", .{expr});
    }

    // Only simple lvalues are assignable refs. Use the lowered spelling:
    // TS assertions are gone, and grouping and comments are transparent.
    fn lowerRef(self: *Parser, buf: *std.ArrayList(u8), value_start: usize, mark_base: usize) CompileError!void {
        var p = Parser{ .alloc = self.alloc, .src = buf.items };
        try p.skipWsAndComments(null);
        const start = p.pos;
        var parens: usize = 0;
        while (p.peek() == '(') {
            parens += 1;
            p.pos += 1;
            try p.skipWsAndComments(null);
        }
        if (!isIdentStart(p.peek() orelse 0)) return;
        const first = p.word();
        for ([_][]const u8{ "undefined", "null", "true", "false", "this", "super", "arguments", "eval" }) |word_| {
            if (std.mem.eql(u8, first, word_)) return;
        }
        var base_end: usize = 0;
        var wrappers: usize = 0;
        var key: []const u8 = "";
        var dot = false;
        while (true) {
            const end = p.pos;
            try p.skipWsAndComments(null);
            const ch = p.peek() orelse break;
            p.pos += 1;
            if (ch == ')' and parens > 0) {
                parens -= 1;
                continue;
            }
            base_end = end;
            wrappers = parens;
            try p.skipWsAndComments(null);
            dot = ch == '.';
            if (dot) {
                if (!isIdentStart(p.peek() orelse 0)) return;
                key = p.word();
            } else if (ch == '[') {
                const key_start = p.pos;
                switch (p.peek() orelse return) {
                    '"', '\'' => p.skipQuoted(),
                    else => _ = p.word(),
                }
                key = p.src[key_start..p.pos];
                try p.skipWsAndComments(null);
                if (key.len == 0 or p.peek() != ']') return;
                p.pos += 1;
            } else return;
        }
        if (parens != 0) return;
        if (base_end != 0) {
            if (std.mem.eql(u8, key, "ref") or std.mem.eql(u8, key, "\"ref\"") or std.mem.eql(u8, key, "'ref'")) return;
        } else {
            var it = std.mem.reverseIterator(self.bindings.items);
            while (it.next()) |binding| {
                if (!std.mem.eql(u8, binding.name, first)) continue;
                if (binding.kind == .candidate) continue;
                if (binding.kind != .writable) return;
                break;
            } else return;
        }
        // first, base and key borrow the original buffer until emission ends.
        self.has_refs = true;
        const original = if (self.offsets.items.len > mark_base) self.offsets.items[mark_base].src_offset else value_start;
        self.offsets.shrinkRetainingCapacity(mark_base);
        var input = buf.*;
        defer input.deinit(self.alloc);
        buf.* = .empty;
        try self.anchor(buf, original);
        if (base_end != 0) {
            // Strip only the parentheses around the entire target. Keep the
            // ones belonging to the base in e.g. ((holder).field).
            p.pos = start;
            while (wrappers > 0) : (wrappers -= 1) {
                p.pos += 1;
                try p.skipWsAndComments(null);
            }
            try buf.print(self.alloc, "__nsh_field({s},", .{p.src[p.pos..base_end]});
            if (dot) try appendJsString(buf, self.alloc, key) else try buf.appendSlice(self.alloc, key);
            try buf.append(self.alloc, ')');
        } else {
            const arg = if (std.mem.eql(u8, first, "__v")) "__n" else "__v";
            try buf.print(self.alloc, "(typeof {s}==='function'?{s}:__nsh_ref(()=>{s},{s}=>{s}={s}))", .{ first, first, first, arg, first, arg });
        }
    }

    fn scrollPart(name: []const u8) ?[]const u8 {
        if (std.mem.eql(u8, name, "contentClass")) return "class";
        if (std.mem.eql(u8, name, "contentStyle")) return "style";
        return null;
    }

    fn isClassAttr(name: []const u8) bool {
        return std.mem.eql(u8, name, "class") or std.mem.eql(u8, name, "className") or std.mem.eql(u8, name, "classList");
    }

    fn emitClasses(self: *Parser, out: *std.ArrayList(u8), id: u32, attrs: []const Attr) CompileError!void {
        self.has_class_lists = true;
        // No temporary props object on the direct host path. Bind both
        // reads in one effect even if classList appears before class.
        try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"class\", () => __nsh_joinClasses(", .{id});
        for ([_][]const u8{ "class", "className", "classList" }, 0..) |name, i| {
            if (i == 1) try out.appendSlice(self.alloc, " ?? ");
            if (i == 2) try out.appendSlice(self.alloc, ", ");
            for (attrs) |attr| {
                if (!std.mem.eql(u8, name, attr.name)) continue;
                try out.print(self.alloc, "({f}){s}", .{ attr.value_expr, if (attr.value_expr.meta.getter(attr.name)) "()" else "" });
                break;
            } else try out.appendSlice(self.alloc, "undefined");
        }
        try out.appendSlice(self.alloc, "));\n");
    }

    fn emitHostProp(self: *Parser, out: *std.ArrayList(u8), id: u32, attr: Attr) CompileError!void {
        if (std.mem.eql(u8, attr.name, "tooltip")) {
            self.has_tooltips = true;
            try out.print(self.alloc, "  __nsh_tooltip(_el{d}, () => ({f}));\n", .{ id, attr.value_expr });
        } else if (isEventAttr(attr.name) and !attr.is_string and attr.value_expr.meta.dynamic(attr.name)) {
            try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", () => ({f}));\n", .{ id, attr.name, attr.value_expr });
        } else if (isEventAttr(attr.name) or attr.is_string or std.mem.eql(u8, attr.name, "ref")) {
            try out.print(self.alloc, "  __rt.prop(_el{d}, \"{s}\", {f});\n", .{ id, attr.name, attr.value_expr });
        } else if (attr.value_expr.meta.getter(attr.name)) {
            try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", {f});\n", .{ id, attr.name, attr.value_expr });
        } else if (attr.value_expr.meta.may_track) {
            try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", () => ({f}));\n", .{ id, attr.name, attr.value_expr });
        } else {
            try out.print(self.alloc, "  __rt.prop(_el{d}, \"{s}\", {f});\n", .{ id, attr.name, attr.value_expr });
        }
    }

    // Only spreads need a descriptor merge. Adjacent explicit attributes form
    // one object, preserving getter laziness and left-to-right precedence.
    fn emitProps(self: *Parser, out: *std.ArrayList(u8), attrs: []const Attr, children: []const ChildNode, spread: bool, host: bool) CompileError!void {
        if (spread and attrs.len == 1 and children.len == 0) {
            try out.print(self.alloc, "({f})", .{attrs[0].value_expr});
            return;
        }
        if (spread) try out.appendSlice(self.alloc, "__rt.merge(");
        var open = false;
        var first = true;
        for (attrs) |attr| {
            if (attr.name.len == 0) {
                if (open) try out.appendSlice(self.alloc, " }");
                if (!first) try out.appendSlice(self.alloc, ", ");
                try out.print(self.alloc, "({f})", .{attr.value_expr});
                open = false;
            } else {
                if (!first) try out.appendSlice(self.alloc, ", ");
                if (!open) try out.appendSlice(self.alloc, "{ ");
                open = true;
                if (std.mem.eql(u8, attr.name, "ref")) {
                    try out.print(self.alloc, "ref: {f}", .{attr.value_expr});
                } else if (host and attr.value_expr.meta.getter(attr.name) and !isEventAttr(attr.name)) {
                    try out.print(self.alloc, "get {s}() {{ return ({f})(); }}", .{ attr.name, attr.value_expr });
                } else if (!attr.is_string and (if (isEventAttr(attr.name))
                    attr.value_expr.meta.dynamic(attr.name)
                else
                    !attr.value_expr.meta.getter(attr.name) and attr.value_expr.meta.may_track))
                {
                    try out.print(self.alloc, "get {s}() {{ return ({f}); }}", .{ attr.name, attr.value_expr });
                } else try out.print(self.alloc, "{s}: {f}", .{ attr.name, attr.value_expr });
            }
            first = false;
        }
        if (children.len > 0) {
            if (!first) try out.appendSlice(self.alloc, ", ");
            if (!open) try out.appendSlice(self.alloc, "{ ");
            open = true;
            try out.appendSlice(self.alloc, "get children() { return (");
            try self.emitValues(children, out, false, true);
            try out.appendSlice(self.alloc, "); }");
        }
        if (open) try out.appendSlice(self.alloc, " }");
        if (first and !open) try out.appendSlice(self.alloc, "{}");
        if (spread) try out.append(self.alloc, ')');
    }

    fn collapseChildrenExpr(self: *Parser, children: []const ChildNode) CompileError!Code {
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        const at = self.offsets.items.len;
        try self.emitValues(children, &buf, false, false);
        return self.detach(&buf, at, .{});
    }

    fn emitValues(self: *Parser, children: []const ChildNode, out: *std.ArrayList(u8), fragment: bool, prop_getter: bool) CompileError!void {
        var count: usize = 0;
        for (children) |ch| switch (ch) {
            .text => |raw| count += @intFromBool(std.mem.trim(u8, raw, " \r\n\t").len != 0),
            .expr => |e| count += @intFromBool(!e.meta.empty),
            .jsx, .region => count += 1,
            else => {},
        };
        if (!fragment and count == 0) return out.appendSlice(self.alloc, "null");
        const array = fragment or count != 1;
        if (array) try out.append(self.alloc, '[');
        var emitted = false;
        for (children) |ch| {
            const value = switch (ch) {
                .jsx, .region => |j| j,
                .expr => |e| if (!e.meta.empty) e else continue,
                .text => |raw| if (std.mem.trim(u8, raw, " \r\n\t").len != 0) Code.raw(raw) else continue,
                else => continue,
            };
            if (emitted) try out.appendSlice(self.alloc, ", ");
            if (ch == .text) {
                const normalized = try normalizeJsxText(self.alloc, value.bytes);
                defer self.alloc.free(normalized);
                try appendJsString(out, self.alloc, normalized);
            } else try out.print(self.alloc, "{f}", .{value});
            // A control can supply its host and child projection for a
            // single Each/If. Ordinary reads create a standalone region.
            if (ch == .region) try out.appendSlice(self.alloc, if (prop_getter and count == 1) "(arguments[0],arguments[1])" else "()");
            emitted = true;
        }
        if (array) try out.append(self.alloc, ']');
    }

    fn parseJsxChildren(self: *Parser, tag_name: []const u8, children: *std.ArrayList(ChildNode), parent: ?u32, in_text: bool) CompileError!void {
        while (self.pos < self.src.len) {
            if (self.startsWith("</")) {
                self.pos += 2;
                const close_name = if (self.peek() == '>') "" else try self.parseTagName();
                if (!std.mem.eql(u8, close_name, tag_name)) {
                    self.pos -= close_name.len;
                    return error.MismatchedClosingTag;
                }
                self.skipWs();
                if (self.peek() != '>') return error.InvalidSyntax;
                self.pos += 1;
                return;
            }
            if (self.peek() == '<') {
                if (self.startsWith("<>")) {
                    // Flatten directly nested fragments at compile time.
                    self.pos += 2;
                    try self.parseJsxChildren("", children, parent, in_text);
                } else {
                    var cbuf: std.ArrayList(u8) = .empty;
                    defer cbuf.deinit(self.alloc);
                    try children.ensureUnusedCapacity(self.alloc, 1);
                    const at = self.offsets.items.len;
                    const child = try self.compileJsxElement(&cbuf, parent, true, in_text);
                    children.appendAssumeCapacity(switch (child) {
                        .span => .{ .span = try self.detach(&cbuf, at, .{}) },
                        .tree => |tree| .{ .tree = tree },
                        .region => .{ .region = try self.detach(&cbuf, at, .{}) },
                        .statement => .{ .statement = try self.detach(&cbuf, at, .{}) },
                        .jsx => .{ .jsx = try self.detach(&cbuf, at, .{}) },
                    });
                }
                continue;
            }
            if (self.peek() == '{') {
                self.pos += 1;
                var ebuf: std.ArrayList(u8) = .empty;
                errdefer ebuf.deinit(self.alloc);
                self.jsx_allowed = true;
                const before = self.inline_expressions;
                const prev_text = self.text_expr;
                self.text_expr = in_text;
                defer self.text_expr = prev_text;
                const at = self.offsets.items.len;
                const meta = try self.expression(&ebuf);
                if (self.peek() != '}') return error.UnexpectedEof;
                self.pos += 1;
                // An async arrow has no synchronous text representation.
                // Do not stringify its source, including in mixed text.
                if (in_text and meta.async_arrow) {
                    self.offsets.shrinkRetainingCapacity(at);
                    ebuf.deinit(self.alloc);
                    continue;
                }
                try children.ensureUnusedCapacity(self.alloc, 1);
                const value = try self.detach(&ebuf, at, meta);
                if (in_text and before != self.inline_expressions) {
                    defer self.alloc.free(value.bytes);
                    try ebuf.print(self.alloc, "__nsh_inline(() => ({f}))", .{value});
                    children.appendAssumeCapacity(.{ .span = try self.detach(&ebuf, at, .{}) });
                } else children.appendAssumeCapacity(.{ .expr = value });
                continue;
            }
            const txt_start = self.pos;
            while (self.pos < self.src.len and self.src[self.pos] != '<' and self.src[self.pos] != '{') : (self.pos += 1) {}
            try children.append(self.alloc, .{ .text = self.src[txt_start..self.pos] });
        }
        return error.UnexpectedEof;
    }

    fn collapseEachRenderExpr(self: *Parser, children: []const ChildNode) CompileError!Code {
        var expr_item: ?Code = null;
        var count: usize = 0;
        for (children) |ch| {
            switch (ch) {
                .expr => |e| {
                    if (!e.meta.empty) {
                        expr_item = e;
                        count += 1;
                    }
                },
                .jsx, .region => {
                    count += 1;
                },
                .text => |raw| {
                    for (raw) |c| {
                        if (c != ' ' and c != '\t' and c != '\r' and c != '\n') {
                            count += 1;
                            break;
                        }
                    }
                },
                .span, .tree, .statement => unreachable,
            }
        }
        if (count == 1 and expr_item != null) {
            var result = expr_item.?;
            result.bytes = try self.alloc.dupe(u8, result.bytes);
            return result;
        }
        const inner = try self.collapseChildrenExpr(children);
        defer self.alloc.free(inner.bytes);
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(self.alloc);
        const at = self.offsets.items.len;
        try buf.print(self.alloc, "() => ({f})", .{inner});
        return self.detach(&buf, at, .{});
    }

    // Adjacent raw values share a binding. A plain Text keeps its original
    // single setText/bindText path, including the static template fast path.
    fn emitParagraph(self: *Parser, id: u32, children: []const ChildNode, out: *std.ArrayList(u8)) CompileError!void {
        var start: usize = 0;
        for (children, 0..) |child, i| {
            if (child != .span and child != .tree and child != .jsx) continue;
            try self.emitRawSpan(id, children[start..i], out);
            try out.print(self.alloc, "  __rt.insert(_el{d}, ", .{id});
            switch (child) {
                .tree => |tree| try self.cloneTree(out, tree),
                .span, .jsx => |code| try out.print(self.alloc, "{f}", .{code}),
                else => unreachable,
            }
            try out.appendSlice(self.alloc, ");\n");
            start = i + 1;
        }
        if (start == 0) return self.emitTextChildren(id, children, out);
        try self.emitRawSpan(id, children[start..], out);
    }

    fn emitRawSpan(self: *Parser, parent: u32, children: []const ChildNode, out: *std.ArrayList(u8)) CompileError!void {
        if (children.len == 0) return;
        const start = out.items.len;
        const id = self.nextTemp();
        try out.print(self.alloc, "  const _el{d} = __rt.element(\"span\");\n", .{id});
        const before = out.items.len;
        try self.emitTextChildren(id, children, out);
        if (before == out.items.len) return out.shrinkRetainingCapacity(start);
        try out.print(self.alloc, "  __rt.insert(_el{d}, _el{d});\n", .{ parent, id });
    }

    fn emitTextChildren(self: *Parser, id: u32, children: []const ChildNode, out: *std.ArrayList(u8)) CompileError!void {
        var has_expr = false;
        for (children) |ch| if (ch == .expr and !ch.expr.meta.empty) {
            has_expr = true;
            break;
        };
        if (children.len == 1 and has_expr) {
            const e = children[0].expr;
            if (e.meta.shape == .zero_arg_arrow) return out.print(self.alloc, "  __rt.bindText(_el{d}, {f});\n", .{ id, e });
            return out.print(self.alloc, "  __rt.bindText(_el{d}, () => ({f}));\n", .{ id, e });
        }
        const start = out.items.len;
        if (has_expr) try out.print(self.alloc, "  __rt.bindText(_el{d}, () => \"\"", .{id}) else try out.print(self.alloc, "  __rt.setText(_el{d}, ", .{id});
        var emitted = has_expr;
        for (children) |ch| switch (ch) {
            .text => |raw| {
                const norm = try normalizeJsxText(self.alloc, raw);
                defer self.alloc.free(norm);
                if (norm.len == 0) continue;
                if (emitted) try out.appendSlice(self.alloc, " + ");
                try appendJsString(out, self.alloc, norm);
                emitted = true;
            },
            .expr => |e| if (!e.meta.empty) {
                try out.print(self.alloc, " + (({f}){s} ?? \"\")", .{ e, if (e.meta.shape == .zero_arg_arrow) "()" else "" });
            },
            else => {},
        };
        if (!emitted) return out.shrinkRetainingCapacity(start);
        try out.appendSlice(self.alloc, ");\n");
    }
};

fn isEventAttr(name: []const u8) bool {
    return name.len >= 3 and std.mem.startsWith(u8, name, "on") and name[2] >= 'A' and name[2] <= 'Z';
}

fn appendDecodedEntities(alloc: std.mem.Allocator, buf: *std.ArrayList(u8), s: []const u8) !void {
    var idx: usize = 0;
    while (idx < s.len) {
        if (std.mem.startsWith(u8, s[idx..], "&gt;")) {
            try buf.append(alloc, '>');
            idx += 4;
        } else if (std.mem.startsWith(u8, s[idx..], "&lt;")) {
            try buf.append(alloc, '<');
            idx += 4;
        } else if (std.mem.startsWith(u8, s[idx..], "&amp;")) {
            try buf.append(alloc, '&');
            idx += 5;
        } else if (std.mem.startsWith(u8, s[idx..], "&quot;")) {
            try buf.append(alloc, '"');
            idx += 6;
        } else {
            try buf.append(alloc, s[idx]);
            idx += 1;
        }
    }
}

fn normalizeJsxText(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    if (std.mem.indexOfScalar(u8, raw, '\n') == null) {
        try appendDecodedEntities(alloc, &buf, raw);
        return buf.toOwnedSlice(alloc);
    }

    // Babel/React multi-line JSX text normalization:
    // - Line 0: keep leading space (follows inline `{expr}`), trim trailing space.
    // - Middle lines: trim both sides.
    // - Last line: trim leading indentation, keep trailing space (precedes inline `{expr}`)
    //   unless the whole last line is whitespace (closing-tag indentation).
    var lines: std.ArrayList([]const u8) = .empty;
    defer lines.deinit(alloc);
    var it = std.mem.splitScalar(u8, raw, '\n');
    while (it.next()) |line| {
        try lines.append(alloc, line);
    }

    var emitted_any = false;
    for (lines.items, 0..) |line, idx| {
        const is_first = (idx == 0);
        const is_last = (idx + 1 == lines.items.len);

        var cleaned = line;
        if (!is_first) {
            cleaned = std.mem.trimStart(u8, cleaned, " \t\r");
        }
        if (!is_last) {
            cleaned = std.mem.trimEnd(u8, cleaned, " \t\r");
        } else if (std.mem.trim(u8, cleaned, " \t\r").len == 0) {
            cleaned = "";
        }

        if (cleaned.len == 0) continue;
        if (emitted_any) {
            try buf.append(alloc, ' ');
        }
        try appendDecodedEntities(alloc, &buf, cleaned);
        emitted_any = true;
    }
    return buf.toOwnedSlice(alloc);
}

fn appendJsString(out: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
    try out.append(alloc, '"');
    for (s) |c| {
        switch (c) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            else => try out.append(alloc, c),
        }
    }
    try out.append(alloc, '"');
}

test "JSX operator tokens distinguish assignments from comparisons" {
    const a = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    for ([_]struct { Parser.Token, []const u8 }{
        .{ .assign, "+= -= *= /= %= **= &= |= ^= &&= ||= ??= <<= >>= >>>=" },
        .{ .binary, "== != === !== <= >= << >> >>>" },
    }) |group| {
        var ops = std.mem.tokenizeScalar(u8, group[1], ' ');
        while (ops.next()) |op| {
            var p = Parser{ .alloc = a, .src = op, .jsx_allowed = false };
            var b = Parser.Block{ .base = 0 };
            try std.testing.expectEqual(group[0], try p.scan(&out, '}', null, &b, true));
            try std.testing.expectEqual(op.len, p.pos);
        }
    }
}
