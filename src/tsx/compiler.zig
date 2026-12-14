//! Pure-Zig TSX Compiler (`mini-nsh-zig` Phase 2, zero Node.js dependency).
//!
//! Strips TypeScript type annotations and lowers JSX into fine-grained `nsh:rt` calls:
//! - `<View ...>`, `<Text ...>`, `<Input ...>` -> `__rt.element("view" | "text" | "input")`
//! - `<If when={cond} else={...}>...</If>` -> `__rt.cond(parent, () => (cond), () => (...), () => (...))`
//! - `<CustomComp ... />` -> `__rt.component(CustomComp, { ... })`
//! - Constant View/Text subtrees -> one module-level template and a clone per mount
//! - Static props -> `__rt.prop(el, "name", val)`
//! - Reactive props (expressions containing `(` or `.` outside nested functions) -> `__rt.bindProp(el, "name", () => (expr))`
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
        .mapping = anchors != null and std.mem.indexOfScalar(u8, src, 0) == null,
    };
    defer {
        for (p.templates.keys()) |key| alloc.free(key);
        p.templates.deinit(alloc);
    }
    defer p.tags.deinit(alloc);
    defer p.nesting.deinit(alloc);
    var body: std.ArrayList(u8) = .empty;
    errdefer body.deinit(alloc);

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
    // JSX lowering can reorder children and props. Carry temporary token offsets
    // through those buffers and remove them before handing the code to QuickJS.
    if (p.mapping) {
        var row: u32 = @intCast(1 + std.mem.countScalar(u8, out.items, '\n'));
        var col: u32 = 1;
        var i: usize = 0;
        while (i < body.items.len) : (i += 1) {
            const c = body.items[i];
            if (c == 0) {
                const end = std.mem.indexOfScalarPos(u8, body.items, i + 1, 0) orelse return error.InvalidSyntax;
                const original = std.fmt.parseInt(u32, body.items[i + 1 .. end], 10) catch return error.InvalidSyntax;
                try anchors.?.append(alloc, .{ .line = row, .column = col, .original = original });
                i = end;
                continue;
            }
            try out.append(alloc, c);
            if (c == '\n') {
                row += 1;
                col = 1;
            } else if (c & 0xc0 != 0x80) col += 1;
        }
    } else try out.appendSlice(alloc, body.items);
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
    nesting: std.ArrayList(struct { kind: u8, declaring: bool = false }) = .empty,
    mapping: bool = false,
    jsx_allowed: bool = true,

    fn mark(self: *Parser, out: *std.ArrayList(u8)) !void {
        if (self.mapping) try out.print(self.alloc, "\x00{d}\x00", .{self.pos});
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
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == ' ' or c == '\t' or c == '\n' or c == '\r') {
                if (out) |o| try o.append(self.alloc, c);
                self.pos += 1;
            } else if (self.startsWith("//")) {
                while (self.pos < self.src.len and self.src[self.pos] != '\n') {
                    if (out) |o| try o.append(self.alloc, self.src[self.pos]);
                    self.pos += 1;
                }
            } else if (self.startsWith("/*")) {
                if (out) |o| try o.appendSlice(self.alloc, "/*");
                self.pos += 2;
                while (self.pos < self.src.len and !self.startsWith("*/")) {
                    if (out) |o| try o.append(self.alloc, self.src[self.pos]);
                    self.pos += 1;
                }
                if (self.startsWith("*/")) {
                    if (out) |o| try o.appendSlice(self.alloc, "*/");
                    self.pos += 2;
                }
            } else break;
        }
    }

    fn copyStringLiteral(self: *Parser, out: *std.ArrayList(u8)) !void {
        const quote = self.src[self.pos];
        try out.append(self.alloc, quote);
        self.pos += 1;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            try out.append(self.alloc, c);
            self.pos += 1;
            if (c == '\\' and self.pos < self.src.len) {
                try out.append(self.alloc, self.src[self.pos]);
                self.pos += 1;
            } else if (c == quote) {
                break;
            }
        }
        self.jsx_allowed = false;
    }

    fn copyTemplateLiteral(self: *Parser, out: *std.ArrayList(u8)) CompileError!void {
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
                try self.compileUntil(out, '}');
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
        const star = importing and self.peek() == '*';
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
                ' ', '\t', '\r' => self.pos += 1,
                '\n' => {
                    const save = self.pos;
                    self.skipWs();
                    if (!constraint and conditional_depth == 0 and self.peek() != '|' and self.peek() != '&') {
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
                '/' => {
                    if (self.peekAt(1) != '/' and self.peekAt(1) != '*') return;
                    self.skipWsAndComments(null) catch unreachable;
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
                },
                '=' => if (self.peekAt(1) == '>') {
                    self.pos += 1;
                },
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
                ';', ')', ']', '}' => break,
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
    fn enumBody(self: *Parser, out: *std.ArrayList(u8), name: []const u8) CompileError!void {
        var previous: ?[]const u8 = null;
        while (true) {
            try self.skipWsAndComments(null);
            if (self.peek() == '}') return;
            try self.mark(out);
            const quote = self.peek() == '"' or self.peek() == '\'';
            if (quote) self.pos += 1;
            if (!isIdentStart(self.peek() orelse 0)) return error.InvalidSyntax;
            const key = self.word();
            if (quote) {
                if (self.peek() != self.src[self.pos - key.len - 1]) return error.InvalidSyntax;
                self.pos += 1;
            }
            try self.skipWsAndComments(null);
            try out.print(self.alloc, "const {s}=", .{key});
            if (self.peek() == '=') {
                self.pos += 1;
                self.jsx_allowed = true;
                try self.compileUntil(out, ',');
            } else if (previous) |last| {
                try out.print(self.alloc, "{s}+1", .{last});
            } else try out.append(self.alloc, '0');
            try out.print(self.alloc, ";{s}.{s}={s};if(typeof {s}==='number'){s}[{s}]='{s}';", .{ name, key, key, key, name, key, key });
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
        try self.mark(out);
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
        var exported_names: std.StringHashMapUnmanaged(void) = .empty;
        defer exported_names.deinit(self.alloc);
        // Recursion into templates and JSX expressions borrows a suffix of
        // the same stack. Reuse storage across the whole source module.
        const base = self.nesting.items.len;
        defer self.nesting.shrinkRetainingCapacity(base);
        var top_declaration = false;
        var variable = false;
        var previous: u8 = 0;
        var can_assert = false;
        var class_header = false;
        var control = false;
        var derived = false;
        var next_paren: u8 = '(';
        var props: std.ArrayList([]const u8) = .empty;
        defer props.deinit(self.alloc);

        while (self.pos < self.src.len) {
            const gap = self.pos;
            try self.skipWsAndComments(out);
            if (self.pos >= self.src.len) break;

            const c = self.src[self.pos];
            // Postfix ! has a no-line-terminator restriction. Keep prefix
            // negation and the != / !== operators intact, including in JSX.
            if (c == '!' and can_assert and self.peekAt(1) != '=' and
                std.mem.indexOfAny(u8, self.src[gap..self.pos], "\r\n") == null)
            {
                self.pos += 1;
                continue;
            }
            can_assert = false;
            const prev = previous;
            previous = c;
            const binding = variable;
            variable = false;
            const condition = control;
            control = false;
            if (stop_char != 0 and (c == stop_char or (stop_char == ',' and c == '}')) and self.nesting.items.len == base) {
                return;
            }

            // A comma starts another declaration only in the scope of the
            // original let/const/var. Nested object keys stay JavaScript.
            const stack = self.nesting.items;
            const scope: ?u8 = if (stack.len > base) stack[stack.len - 1].kind else null;
            const declaring = if (scope != null) &stack[stack.len - 1].declaring else &top_declaration;
            if (c == ';') declaring.* = false;
            if (c == ',' and declaring.*) variable = true;
            const in_class = scope == 'C' or scope == 'D';
            if (self.nesting.items.len == base and (self.looksLikeTypeDecl("declare") or self.looksLikeTypeDecl("export") or self.looksLikeTypeDecl("function")) and try self.skipDeclaration()) {
                self.jsx_allowed = true;
                continue;
            }

            if (scope == '{' and prev != '.' and (c == 't' or c == 'i') and
                (prev == '{' or prev == ';' or prev == '}' or std.mem.indexOfAny(u8, self.src[gap..self.pos], "\r\n") != null) and
                try self.localTypeDeclaration())
            {
                previous = ';';
                declaring.* = false;
                self.jsx_allowed = true;
                continue;
            }
            if (prev != '.' and self.nesting.items.len == base and (c == 'i' or c == 'e' or c == 't')) {
                if (try self.namedBindings(out)) continue;
                if (self.skipInterfaceOrTypeDecl()) {
                    self.jsx_allowed = true;
                    continue;
                }
            }

            if (self.nesting.items.len == base and (c == 'e' or c == 'n' or c == 'c') and
                (self.looksLikeTypeDecl("enum") or self.looksLikeTypeDecl("namespace") or self.looksLikeTypeDecl("export") or self.startsWith("const enum")) and
                try self.valueDeclaration(out, ns, &exported_names)) continue;

            if (c == '"' or c == '\'') {
                try self.copyStringLiteral(out);
                can_assert = true;
                continue;
            }
            if (c == '`') {
                try self.copyTemplateLiteral(out);
                can_assert = true;
                continue;
            }
            if (c == '/' and self.jsx_allowed) {
                if (self.regexEnd()) |end| {
                    try out.appendSlice(self.alloc, self.src[self.pos..end]);
                    self.pos = end;
                    self.jsx_allowed = false;
                    can_assert = true;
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
                        previous = '(';
                        continue;
                    }
                }
            }

            // A rest binding shares the parameter annotation path. Preserve
            // the ellipsis for JS calls and all ordinary object/array spreads.
            if (c == '.' and (prev == '(' or prev == ',') and self.startsWith("...") and
                (scope == '(' or scope == 'P'))
            {
                try out.appendSlice(self.alloc, "...");
                self.pos += 3;
                variable = true;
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
                    can_assert = true;
                    self.jsx_allowed = false;
                    continue;
                }
            }

            if (isIdentStart(c) or c == ';') try self.mark(out);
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
                if (scope == 'P' and property) try props.append(self.alloc, ident);
                if (field) {
                    var probe = self.*;
                    try probe.skipWsAndComments(null);
                    if (probe.peek() == '(' or probe.peek() == '<') {
                        if (probe.skipSignature()) {
                            self.pos = probe.pos;
                            previous = ';';
                            continue;
                        }
                        if (std.mem.eql(u8, ident, "constructor")) next_paren = 'P';
                    }
                }
                if (props.items.len > 0 and prev != '.' and std.mem.eql(u8, ident, "super")) {
                    var probe = self.*;
                    try probe.skipWsAndComments(null);
                    if (probe.peek() == '(') next_paren = 'B';
                }
                if (class_header and std.mem.eql(u8, ident, "extends")) derived = true;
                if (prev != '.' and (!self.jsx_allowed or prev == '}') and (std.mem.eql(u8, ident, "as") or std.mem.eql(u8, ident, "satisfies"))) {
                    const save = self.pos;
                    self.skipWs();
                    if (self.peek() != null and (isIdentChar(self.peek().?) or std.mem.indexOfScalar(u8, "{[(\"'`-", self.peek().?) != null)) {
                        self.skipTypeExpr(.assertion);
                        continue;
                    }
                    self.pos = save;
                }
                if (prev != '.' and (std.mem.eql(u8, ident, "const") or std.mem.eql(u8, ident, "let") or std.mem.eql(u8, ident, "var"))) {
                    var look = self.*;
                    try look.skipWsAndComments(null);
                    const next = look.peek() orelse 0;
                    variable = isIdentStart(next) or next == '[' or next == '{';
                    if (variable) declaring.* = true;
                }
                if (prev != '.' and std.mem.eql(u8, ident, "class")) {
                    const save = self.pos;
                    try self.skipWsAndComments(null);
                    class_header = self.peek() == '{' or isIdentStart(self.peek() orelse 0);
                    self.pos = save;
                }
                control = prev != '.' and (std.mem.eql(u8, ident, "if") or
                    std.mem.eql(u8, ident, "while") or std.mem.eql(u8, ident, "for"));
                try out.appendSlice(self.alloc, ident);
                if (class_header) {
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
                    can_assert = true;
                }
                continue;
            }

            if (c == '(') {
                try self.nesting.append(self.alloc, .{ .kind = if (condition) 'S' else next_paren });
                next_paren = '(';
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
                if (scope == 'P' and props.items.len > 0 and self.nesting.items.len > base and self.nesting.items[self.nesting.items.len - 1].kind == 'C') {
                    try self.skipWsAndComments(out);
                    if (self.peek() != '{') return error.InvalidSyntax;
                    self.pos += 1;
                    try out.append(self.alloc, '{');
                    try self.nesting.append(self.alloc, .{ .kind = '{' });
                    try self.assignProperties(out, &props);
                    previous = '{';
                    self.jsx_allowed = true;
                    continue;
                }
                if (scope == 'B') {
                    try out.append(self.alloc, ';');
                    try self.assignProperties(out, &props);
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
                self.jsx_allowed = statement;
                can_assert = !statement;
                continue;
            }
            if (c == '{' or c == '[') {
                // Mark possible binding patterns once, on entry. Their inner
                // property renames and default expressions remain JS.
                const pattern = binding or ((scope == '(' or scope == 'P') and (prev == '(' or prev == ','));
                const kind: u8 = if (c == '{' and class_header) (if (derived) 'D' else 'C') else if (pattern) 'p' else c;
                try self.nesting.append(self.alloc, .{ .kind = kind });
                if (c == '{') {
                    derived = false;
                    class_header = false;
                }
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = true;
                continue;
            }
            if (c == '}' or c == ']') {
                if (self.nesting.items.len > base) _ = self.nesting.pop();
                try out.append(self.alloc, c);
                self.pos += 1;
                if (scope == 'p') {
                    const save = self.pos;
                    self.skipWs();
                    if (self.peek() == ':') {
                        self.pos += 1;
                        self.skipWs();
                        self.skipTypeExpr(.annotation);
                    } else self.pos = save;
                }
                self.jsx_allowed = c == '}';
                can_assert = c == ']';
                continue;
            }

            if (self.startsWith("=>")) {
                try out.appendSlice(self.alloc, "=>");
                self.pos += 2;
                self.jsx_allowed = true;
                continue;
            }

            try out.append(self.alloc, c);
            self.pos += 1;
            can_assert = std.ascii.isDigit(c);
            self.jsx_allowed = switch (c) {
                '=', ',', '?', ':', ';', '&', '|', '!', '+' => true,
                else => false,
            };
        }
    }

    const Attr = struct {
        name: []const u8,
        value_expr: []u8,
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
        expr: []u8,
        jsx: []u8,
        span: []u8,
        region: []u8,
        statement: []u8,

        fn release(children: *std.ArrayList(ChildNode), alloc: std.mem.Allocator) void {
            for (children.items) |ch| switch (ch) {
                .text => {},
                .tree => |tree| alloc.free(tree.desc),
                .span, .jsx, .region, .expr, .statement => |code| alloc.free(code),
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
            .expr => |expr| if (hasCodeContent(expr)) return null,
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
        if (self.mapping) try out.print(self.alloc, "\x00{d}\x00", .{tree.source});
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
        const start = out.items.len;
        try self.mark(out);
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
            for (attrs.items) |a| self.alloc.free(a.value_expr);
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
                try self.compileUntil(&expr, '}');
                if (self.peek() != '}') return error.UnexpectedEof;
                if (!hasCodeContent(expr.items)) return error.InvalidSyntax;
                self.pos += 1;
                has_spread = true;
                try attrs.ensureUnusedCapacity(self.alloc, 1);
                attrs.appendAssumeCapacity(.{ .name = "", .value_expr = try expr.toOwnedSlice(self.alloc), .is_string = false });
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
                    try attrs.append(self.alloc, .{ .name = aname, .value_expr = try vbuf.toOwnedSlice(self.alloc), .is_string = true });
                } else if (self.peek() == '{') {
                    self.pos += 1;
                    var vbuf: std.ArrayList(u8) = .empty;
                    defer vbuf.deinit(self.alloc);
                    self.jsx_allowed = true;
                    const value_start = self.pos;
                    try self.compileUntil(&vbuf, '}');
                    if (std.mem.eql(u8, aname, "ref")) try self.lowerRef(&vbuf, self.src[value_start..self.pos]);
                    if (self.peek() != '}') return error.UnexpectedEof;
                    self.pos += 1;
                    try attrs.append(self.alloc, .{ .name = aname, .value_expr = try vbuf.toOwnedSlice(self.alloc), .is_string = false, .original = self.src[value_start .. self.pos - 1] });
                } else {
                    return error.InvalidSyntax;
                }
            } else {
                try attrs.append(self.alloc, .{ .name = aname, .value_expr = try self.alloc.dupe(u8, "true"), .is_string = false });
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
                    if (parent != null) return .{ .tree = tree };
                    defer self.alloc.free(tree.desc);
                    try self.cloneTree(out, tree);
                    return .jsx;
                }
            }
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"{s}\");\n", .{ id, prim });

            var bar: ?[]const u8 = null;
            var horizontal: []const u8 = "false";
            if (scroll) {
                if (has_spread) self.themed_scroll = true;
                for (attrs.items) |attr| {
                    if (std.mem.eql(u8, attr.name, "horizontal")) horizontal = attr.value_expr;
                    if (std.mem.eql(u8, attr.name, "scrollbar")) {
                        bar = attr.value_expr;
                        if (!std.mem.eql(u8, bar.?, "true") and !std.mem.eql(u8, bar.?, "false")) self.themed_scroll = true;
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
                    if (scroll and std.mem.eql(u8, attr.name, "scrollbar") and !std.mem.eql(u8, attr.value_expr, "false")) continue;
                    if (styled) {
                        if (scrollPart(attr.name)) |part| {
                            var inner = attr;
                            inner.name = part;
                            try self.emitHostProp(out, target_id.?, inner);
                            continue;
                        }
                    }
                    if (std.mem.eql(u8, prim, "scroll") and std.mem.eql(u8, attr.name, "ref")) {
                        try out.print(self.alloc, "  __rt.prop(_el{d}, \"ref\", {s}, \"scroll\");\n", .{ id, attr.value_expr });
                    } else if (std.mem.eql(u8, prim, "input") and std.mem.eql(u8, attr.name, "ref")) {
                        try out.print(self.alloc, "  __rt.prop(_el{d}, \"ref\", {s}, 2);\n", .{ id, attr.value_expr });
                    } else try self.emitHostProp(out, id, attr);
                }
            }

            if (scroll and !has_spread and !std.mem.eql(u8, bar orelse "", "false")) {
                if (bar == null and std.mem.eql(u8, horizontal, "false"))
                    try out.print(self.alloc, "  __rt.scrollbars(_el{d});\n", .{id})
                else
                    try out.print(self.alloc, "  __rt.scrollbars(_el{d}, {{get scrollbar(){{return ({s})}}, get horizontal(){{return ({s})}}}});\n", .{ id, bar orelse "true", horizontal });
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
                        .jsx => |j| try out.print(self.alloc, "  __rt.insert(_el{d}, {s});\n", .{ target_id.?, j }),
                        .expr => |e| {
                            if (hasCodeContent(e)) {
                                const trimmed = std.mem.trim(u8, e, " \t\r\n");
                                if (isZeroArgArrow(trimmed) or isReactiveExpr(trimmed)) {
                                    try out.print(self.alloc, "  __rt.child(_el{d}, ", .{target_id.?});
                                    if (isZeroArgArrow(trimmed)) {
                                        try out.appendSlice(self.alloc, trimmed);
                                    } else try out.print(self.alloc, "() => ({s})", .{trimmed});
                                    try out.appendSlice(self.alloc, if (children.items.len == 1) ", true);\n" else ");\n");
                                } else try out.print(self.alloc, "  __rt.insert(_el{d}, {s});\n", .{ target_id.?, trimmed });
                            }
                        },
                        .span, .region => unreachable,
                        .statement => |code| try out.appendSlice(self.alloc, code),
                        .text => {},
                    }
                }
            }

            try out.print(self.alloc, "  return _el{d};\n}})()", .{id});
        } else if (std.mem.eql(u8, tag_name, "If")) {
            const id = parent orelse self.nextTemp();
            var cond_expr: []const u8 = "false";
            var else_expr: ?[]const u8 = null;
            for (attrs.items) |attr| {
                if (std.mem.eql(u8, attr.name, "when")) cond_expr = attr.value_expr else if (std.mem.eql(u8, attr.name, "else")) else_expr = attr.value_expr;
            }
            const then_expr = try self.collapseChildrenExpr(children.items);
            defer self.alloc.free(then_expr);
            try self.regionBuilder(out, id, parent == null, child_value);
            if (else_expr) |ee| {
                try out.print(self.alloc, ".cond(_el{d}, () => ({s}), () => ({s}), () => ({s}));\n", .{ id, cond_expr, then_expr, ee });
            } else {
                try out.print(self.alloc, ".cond(_el{d}, () => ({s}), () => ({s}), null);\n", .{ id, cond_expr, then_expr });
            }
            if (parent != null) return .statement;
            try out.print(self.alloc, "  return _el{d};\n}})", .{id});
            if (child_value) return .region;
            try out.appendSlice(self.alloc, "()");
        } else if (std.mem.eql(u8, tag_name, "Each")) {
            const id = parent orelse self.nextTemp();
            var of_expr: []const u8 = "[]";
            var key_expr: ?[]const u8 = null;
            for (attrs.items) |attr| {
                if (std.mem.eql(u8, attr.name, "of")) of_expr = attr.value_expr else if (std.mem.eql(u8, attr.name, "key")) key_expr = attr.value_expr;
            }
            const render_expr = try self.collapseEachRenderExpr(children.items);
            defer self.alloc.free(render_expr);
            try self.regionBuilder(out, id, parent == null, child_value);
            // NSH's global Each supplies row accessors. Preserve the original
            // explicitly imported mini-nsh API for existing applications.
            const accessors = std.mem.eql(u8, spelling, "Each") and !self.tags.contains(spelling);
            try out.print(self.alloc, ".each(_el{d}, () => ({s}), {s}, {s}, {});\n", .{ id, of_expr, key_expr orelse "null", render_expr, accessors });
            if (parent != null) return .statement;
            try out.print(self.alloc, "  return _el{d};\n}})", .{id});
            if (child_value) return .region;
            try out.appendSlice(self.alloc, "()");
        } else if (std.mem.eql(u8, tag_name, "List")) {
            const id = self.nextTemp();
            var of_expr: []const u8 = "[]";
            var item_h_expr: ?[]const u8 = null;
            var estimate: []const u8 = "48";
            var key: []const u8 = "undefined";
            var on_visible: ?[]const u8 = null;
            var visibility: []const u8 = "undefined";
            var start_load: []const u8 = "undefined";
            var end_load: []const u8 = "undefined";
            var start_threshold: []const u8 = "1";
            var end_threshold: []const u8 = "1";
            var initial_end: []const u8 = "false";
            var initial_index: []const u8 = "undefined";
            const roles = [_][]const u8{ "header", "footer", "empty", "separator" };
            var slots: [roles.len]?[]const u8 = @splat(null);
            var overscan_expr: []const u8 = "undefined";
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"list\");\n", .{id});
            if (has_class_list) try self.emitClasses(out, id, attrs.items);
            var bar: ?[]const u8 = null;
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
                    if (std.mem.eql(u8, bar.?, "false")) try self.emitHostProp(out, id, attr);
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
                    try out.print(self.alloc, "  __rt.prop(_el{d}, \"ref\", {s}, true);\n", .{ id, attr.value_expr });
                } else try self.emitHostProp(out, id, attr);
            }
            const render_expr = try self.collapseEachRenderExpr(children.items);
            defer self.alloc.free(render_expr);
            try out.print(self.alloc, "  __rt.list(_el{d}, () => ({s}), {s}, {s}, {s}, {}, {s}, {s}, {s}, {s}, {s}, {s}, {s}", .{ id, of_expr, item_h_expr orelse estimate, overscan_expr, render_expr, item_h_expr == null, initial_end, initial_index, key, start_load, start_threshold, end_load, end_threshold });
            if (slots[3]) |expr| {
                try out.appendSlice(self.alloc, ", ");
                try self.emitListFactory(out, expr);
            }
            try out.appendSlice(self.alloc, ");\n");
            if (bar == null or std.mem.eql(u8, bar.?, "true")) {
                try out.print(self.alloc, "  __rt.scrollbars(_el{d});\n", .{id});
            } else if (!std.mem.eql(u8, bar.?, "false")) {
                self.themed_scroll = true;
                try out.print(self.alloc, "  __rt.scrollbars(_el{d}, {{get scrollbar(){{return ({s})}}}});\n", .{ id, bar.? });
            }
            if (on_visible) |handler| {
                self.has_viewability = true;
                try out.print(self.alloc, "  __nsh_viewable(_el{d}, {s}, {s});\n", .{ id, handler, visibility });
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
    fn emitListFactory(self: *Parser, out: *std.ArrayList(u8), expr: []const u8) !void {
        // Defer JSX until this slot has its own owner. A separator factory
        // must produce a fresh node for every pooled cell.
        try out.print(self.alloc, "() => (s => typeof s === 'function' ? s() : s)({s})", .{expr});
    }

    fn lowerRef(self: *Parser, buf: *std.ArrayList(u8), expr: []const u8) CompileError!void {
        var p = Parser{ .alloc = self.alloc, .src = std.mem.trim(u8, expr, " \r\n\t") };
        if (!isIdentStart(p.peek() orelse 0)) return;
        const first = p.word();
        for ([_][]const u8{ "undefined", "null", "true", "false", "this", "super", "arguments", "eval" }) |word_| {
            if (std.mem.eql(u8, first, word_)) return;
        }
        var base: ?[]const u8 = null;
        var key: []const u8 = "";
        var dot = false;
        while (p.peek()) |ch| {
            base = p.src[0..p.pos];
            p.pos += 1;
            dot = ch == '.';
            if (dot) {
                if (!isIdentStart(p.peek() orelse 0)) return;
                key = p.word();
            } else if (ch == '[') {
                p.skipWs();
                const start = p.pos;
                switch (p.peek() orelse return) {
                    '"', '\'' => p.skipQuoted(),
                    else => _ = p.word(),
                }
                key = p.src[start..p.pos];
                p.skipWs();
                if (key.len == 0 or p.peek() != ']') return;
                p.pos += 1;
            } else return;
        }
        self.has_refs = true;
        buf.clearRetainingCapacity();
        try self.mark(buf);
        if (base) |object| {
            try buf.print(self.alloc, "__nsh_field({s},", .{object});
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
                try out.print(self.alloc, "({s}){s}", .{ attr.value_expr, if (isZeroArgArrow(attr.value_expr)) "()" else "" });
                break;
            } else try out.appendSlice(self.alloc, "undefined");
        }
        try out.appendSlice(self.alloc, "));\n");
    }

    // nsh-bundler/jsx.rs binds an event expression unless it is a
    // function or an identifier. Never evaluate an arrow as an accessor.
    fn dynamicHandler(self: *Parser, expr: []const u8) bool {
        var value = std.mem.trim(u8, expr, " \n\t\r");
        // Source anchors are stripped after lowering. Ignore the prefix
        // when classifying a direct identifier or function.
        if (self.mapping) while (value.len > 1 and value[0] == 0) {
            const end = std.mem.indexOfScalarPos(u8, value, 1, 0) orelse break;
            value = std.mem.trimStart(u8, value[end + 1 ..], " \n\t\r");
        };
        var p = Parser{ .alloc = self.alloc, .src = value };
        if (p.startsWith("async") and p.src.len > 5 and !isIdentChar(p.src[5])) {
            p.pos = 5;
            p.skipWs();
        }
        if (p.peek() == '(') {
            p.skipBalanced('(', ')');
        } else {
            const start = p.pos;
            while (p.peek()) |c| {
                if (!isIdentChar(c)) break;
                p.pos += 1;
            }
            if (std.mem.eql(u8, p.src[start..p.pos], "function")) return false;
            if (p.pos == p.src.len) return false;
        }
        p.skipWs();
        return !p.startsWith("=>");
    }

    fn emitHostProp(self: *Parser, out: *std.ArrayList(u8), id: u32, attr: Attr) CompileError!void {
        if (std.mem.eql(u8, attr.name, "tooltip")) {
            self.has_tooltips = true;
            try out.print(self.alloc, "  __nsh_tooltip(_el{d}, () => ({s}));\n", .{ id, attr.value_expr });
        } else if (isEventAttr(attr.name) and !attr.is_string and self.dynamicHandler(attr.value_expr)) {
            try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", () => ({s}));\n", .{ id, attr.name, attr.value_expr });
        } else if (isEventAttr(attr.name) or attr.is_string or std.mem.eql(u8, attr.name, "ref")) {
            try out.print(self.alloc, "  __rt.prop(_el{d}, \"{s}\", {s});\n", .{ id, attr.name, attr.value_expr });
        } else if (isZeroArgArrow(attr.value_expr)) {
            try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", {s});\n", .{ id, attr.name, attr.value_expr });
        } else if (isReactiveExpr(attr.value_expr)) {
            try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", () => ({s}));\n", .{ id, attr.name, attr.value_expr });
        } else {
            try out.print(self.alloc, "  __rt.prop(_el{d}, \"{s}\", {s});\n", .{ id, attr.name, attr.value_expr });
        }
    }

    // Only spreads need a descriptor merge. Adjacent explicit attributes form
    // one object, preserving getter laziness and left-to-right precedence.
    fn emitProps(self: *Parser, out: *std.ArrayList(u8), attrs: []const Attr, children: []const ChildNode, spread: bool, host: bool) CompileError!void {
        if (spread and attrs.len == 1 and children.len == 0) {
            try out.print(self.alloc, "({s})", .{attrs[0].value_expr});
            return;
        }
        if (spread) try out.appendSlice(self.alloc, "__rt.merge(");
        var open = false;
        var first = true;
        for (attrs) |attr| {
            if (attr.name.len == 0) {
                if (open) try out.appendSlice(self.alloc, " }");
                if (!first) try out.appendSlice(self.alloc, ", ");
                try out.print(self.alloc, "({s})", .{attr.value_expr});
                open = false;
            } else {
                if (!first) try out.appendSlice(self.alloc, ", ");
                if (!open) try out.appendSlice(self.alloc, "{ ");
                open = true;
                if (std.mem.eql(u8, attr.name, "ref")) {
                    try out.print(self.alloc, "ref: {s}", .{attr.value_expr});
                } else if (host and isZeroArgArrow(attr.value_expr) and !isEventAttr(attr.name)) {
                    try out.print(self.alloc, "get {s}() {{ return ({s})(); }}", .{ attr.name, attr.value_expr });
                } else if (!attr.is_string and (if (isEventAttr(attr.name))
                    self.dynamicHandler(attr.value_expr)
                else
                    !isZeroArgArrow(attr.value_expr) and isReactiveExpr(attr.value_expr)))
                {
                    try out.print(self.alloc, "get {s}() {{ return ({s}); }}", .{ attr.name, attr.value_expr });
                } else try out.print(self.alloc, "{s}: {s}", .{ attr.name, attr.value_expr });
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

    fn collapseChildrenExpr(self: *Parser, children: []const ChildNode) CompileError![]u8 {
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        try self.emitValues(children, &buf, false, false);
        return buf.toOwnedSlice(self.alloc);
    }

    fn emitValues(self: *Parser, children: []const ChildNode, out: *std.ArrayList(u8), fragment: bool, prop_getter: bool) CompileError!void {
        var count: usize = 0;
        for (children) |ch| switch (ch) {
            .text => |raw| count += @intFromBool(std.mem.trim(u8, raw, " \r\n\t").len != 0),
            .expr => |e| count += @intFromBool(hasCodeContent(e)),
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
                .expr => |e| if (hasCodeContent(e)) std.mem.trim(u8, e, " \t\r\n") else continue,
                .text => |raw| if (std.mem.trim(u8, raw, " \r\n\t").len != 0) raw else continue,
                else => continue,
            };
            if (emitted) try out.appendSlice(self.alloc, ", ");
            if (ch == .text) {
                const normalized = try normalizeJsxText(self.alloc, value);
                defer self.alloc.free(normalized);
                try appendJsString(out, self.alloc, normalized);
            } else try out.appendSlice(self.alloc, value);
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
                    const child = try self.compileJsxElement(&cbuf, parent, true, in_text);
                    children.appendAssumeCapacity(switch (child) {
                        .span => .{ .span = try cbuf.toOwnedSlice(self.alloc) },
                        .tree => |tree| .{ .tree = tree },
                        .region => .{ .region = try cbuf.toOwnedSlice(self.alloc) },
                        .statement => .{ .statement = try cbuf.toOwnedSlice(self.alloc) },
                        .jsx => .{ .jsx = try cbuf.toOwnedSlice(self.alloc) },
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
                try self.compileUntil(&ebuf, '}');
                if (self.peek() != '}') return error.UnexpectedEof;
                self.pos += 1;
                try children.ensureUnusedCapacity(self.alloc, 1);
                if (in_text and before != self.inline_expressions) {
                    const expr = try std.fmt.allocPrint(self.alloc, "__nsh_inline(() => ({s}))", .{ebuf.items});
                    ebuf.deinit(self.alloc);
                    children.appendAssumeCapacity(.{ .span = expr });
                } else children.appendAssumeCapacity(.{ .expr = try ebuf.toOwnedSlice(self.alloc) });
                continue;
            }
            const txt_start = self.pos;
            while (self.pos < self.src.len and self.src[self.pos] != '<' and self.src[self.pos] != '{') : (self.pos += 1) {}
            try children.append(self.alloc, .{ .text = self.src[txt_start..self.pos] });
        }
        return error.UnexpectedEof;
    }

    fn collapseEachRenderExpr(self: *Parser, children: []const ChildNode) CompileError![]u8 {
        var expr_item: ?[]const u8 = null;
        var count: usize = 0;
        for (children) |ch| {
            switch (ch) {
                .expr => |e| {
                    if (hasCodeContent(e)) {
                        expr_item = std.mem.trim(u8, e, " \t\r\n");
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
            return self.alloc.dupe(u8, expr_item.?);
        }
        const inner = try self.collapseChildrenExpr(children);
        defer self.alloc.free(inner);
        return std.fmt.allocPrint(self.alloc, "() => ({s})", .{inner});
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
                .span, .jsx => |code| try out.appendSlice(self.alloc, code),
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
        var parts: std.ArrayList([]u8) = .empty;
        defer {
            for (parts.items) |p| self.alloc.free(p);
            parts.deinit(self.alloc);
        }

        for (children) |ch| {
            switch (ch) {
                .text => |raw| {
                    const norm = try normalizeJsxText(self.alloc, raw);
                    defer self.alloc.free(norm);
                    if (norm.len > 0) {
                        var lit: std.ArrayList(u8) = .empty;
                        try appendJsString(&lit, self.alloc, norm);
                        try parts.append(self.alloc, try lit.toOwnedSlice(self.alloc));
                    }
                },
                .expr => |e| {
                    if (hasCodeContent(e)) {
                        const trimmed = std.mem.trim(u8, e, " \t\r\n");
                        has_expr = true;
                        var wrapped: std.ArrayList(u8) = .empty;
                        // NSH accepts an explicit reactive getter as a Text
                        // child. Keep the function itself for a sole binding.
                        if (isZeroArgArrow(trimmed) and children.len == 1) {
                            try out.print(self.alloc, "  __rt.bindText(_el{d}, {s});\n", .{ id, trimmed });
                            return;
                        }
                        if (children.len == 1) {
                            // bindText handles a missing value without allocating
                            // an intermediate string or evaluating it twice.
                            try out.print(self.alloc, "  __rt.bindText(_el{d}, () => ({s}));\n", .{ id, trimmed });
                            return;
                        }
                        try wrapped.print(self.alloc, "(({s}){s} ?? \"\")", .{ trimmed, if (isZeroArgArrow(trimmed)) "()" else "" });
                        try parts.append(self.alloc, try wrapped.toOwnedSlice(self.alloc));
                    }
                },
                else => {},
            }
        }

        if (parts.items.len == 0) return;
        if (!has_expr and parts.items.len == 1) {
            try out.print(self.alloc, "  __rt.setText(_el{d}, {s});\n", .{ id, parts.items[0] });
            return;
        }

        if (has_expr) {
            try out.print(self.alloc, "  __rt.bindText(_el{d}, () => \"\"", .{id});
            for (parts.items) |p| {
                try out.print(self.alloc, " + {s}", .{p});
            }
            try out.appendSlice(self.alloc, ");\n");
        } else {
            try out.print(self.alloc, "  __rt.setText(_el{d}, \"\"", .{id});
            for (parts.items) |p| {
                try out.print(self.alloc, " + {s}", .{p});
            }
            try out.appendSlice(self.alloc, ");\n");
        }
    }
};

fn isEventAttr(name: []const u8) bool {
    return name.len >= 3 and std.mem.startsWith(u8, name, "on") and name[2] >= 'A' and name[2] <= 'Z';
}

fn isZeroArgArrow(expr: []const u8) bool {
    const t = std.mem.trim(u8, expr, " \t\r\n");
    if (t.len < 4 or t[0] != '(') return false;
    const rest = std.mem.trimStart(u8, t[1..], " \t\r\n");
    return rest.len != 0 and rest[0] == ')' and std.mem.startsWith(u8, std.mem.trimStart(u8, rest[1..], " \t\r\n"), "=>");
}

/// SolidJS/NSH heuristic: an expression is reactive if at its top level
/// (outside nested `=>` or `function`) it calls a function `(` or reads a member `.`.
fn isReactiveExpr(expr: []const u8) bool {
    var i: usize = 0;
    while (i < expr.len) : (i += 1) {
        const c = expr[i];
        if (c == '"' or c == '\'' or c == '`') {
            const q = c;
            i += 1;
            while (i < expr.len) : (i += 1) {
                if (expr[i] == '\\') {
                    i += 1;
                } else if (q == '`' and expr[i] == '$' and i + 1 < expr.len and expr[i + 1] == '{') {
                    // An interpolation may read a signal, including through a
                    // getter on a recycled list row. Let the graph track it.
                    return true;
                } else if (expr[i] == q) break;
            }
            continue;
        }
        if (c == '=' and i + 1 < expr.len and expr[i + 1] == '>') return false;
        // Accessors in style objects (e.g. { color: props.theme.text }) must track too.
        if (c == '(' or (c == '.' and i + 1 < expr.len and (expr[i + 1] == 0 or Parser.isIdentStart(expr[i + 1])))) return true;
    }
    return false;
}

fn hasCodeContent(s: []const u8) bool {
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (c == ' ' or c == '\t' or c == '\r' or c == '\n') {
            i += 1;
        } else if (i + 1 < s.len and s[i] == '/' and s[i + 1] == '*') {
            i += 2;
            while (i + 1 < s.len and !(s[i] == '*' and s[i + 1] == '/')) : (i += 1) {}
            if (i + 1 < s.len) i += 2;
        } else if (i + 1 < s.len and s[i] == '/' and s[i + 1] == '/') {
            while (i < s.len and s[i] != '\n') : (i += 1) {}
        } else {
            return true;
        }
    }
    return false;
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
