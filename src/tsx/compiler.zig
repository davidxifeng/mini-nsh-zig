//! Pure-Zig TSX Compiler (`mini-nsh-zig` Phase 2, zero Node.js dependency).
//!
//! Strips TypeScript type annotations and lowers JSX into fine-grained `nsh:rt` calls:
//! - `<View ...>`, `<Text ...>`, `<Input ...>` -> `__rt.element("view" | "text" | "input")`
//! - `<If when={cond} else={...}>...</If>` -> `__rt.cond(parent, () => (cond), () => (...), () => (...))`
//! - `<CustomComp ... />` -> `__rt.component(CustomComp, { ... })`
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
    defer p.tags.deinit(alloc);
    var body: std.ArrayList(u8) = .empty;
    errdefer body.deinit(alloc);

    p.compileProgram(&body) catch |err| {
        offset.* = p.pos;
        return err;
    };

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.appendSlice(alloc, "import * as __rt from \"nsh:rt\";\n");
    // JSX lowering can reorder children and props. Carry temporary token offsets
    // through those buffers and remove them before handing the code to QuickJS.
    if (p.mapping) {
        var row: u32 = 2;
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
    tags: std.StringHashMapUnmanaged([]const u8) = .empty,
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

    fn skipBalanced(self: *Parser, open: u8, close: u8) void {
        if (self.peek() != open) return;
        var depth: usize = 0;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == '"' or c == '\'' or c == '`') {
                const q = c;
                self.pos += 1;
                while (self.pos < self.src.len) {
                    if (self.src[self.pos] == '\\') {
                        self.pos += 2;
                    } else if (self.src[self.pos] == q) {
                        self.pos += 1;
                        break;
                    } else {
                        self.pos += 1;
                    }
                }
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
            while (self.pos < self.src.len and self.src[self.pos] != '{') : (self.pos += 1) {}
            self.skipBalanced('{', '}');
            return true;
        }
        if (self.looksLikeTypeDecl("type")) {
            self.pos += "type".len;
            var brace_depth: usize = 0;
            while (self.pos < self.src.len) {
                const c = self.src[self.pos];
                if (c == '{') brace_depth += 1 else if (c == '}' and brace_depth > 0) brace_depth -= 1 else if (c == ';' and brace_depth == 0) {
                    self.pos += 1;
                    break;
                } else if (c == '\n' and brace_depth == 0) {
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
        if (elided and bindings.items.len == 0) {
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
        try out.appendSlice(self.alloc, if (star) " " else " { ");
        for (bindings.items, 0..) |b, i| {
            if (i != 0) try out.appendSlice(self.alloc, ", ");
            try out.appendSlice(self.alloc, b.name);
            if (!std.mem.eql(u8, b.name, b.local)) try out.print(self.alloc, " as {s}", .{b.local});
            if (importing and isUpper(b.local[0])) try self.tags.put(self.alloc, b.local, if (native) b.name else "");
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
        const start = self.pos;
        while (self.peek()) |c| {
            switch (c) {
                ' ', '\t', '\r' => self.pos += 1,
                '\n' => {
                    const save = self.pos;
                    self.skipWs();
                    if (self.peek() != '|' and self.peek() != '&') {
                        self.pos = save;
                        return;
                    }
                },
                '{' => {
                    if (context == .result and self.pos != start) return;
                    self.skipBalanced('{', '}');
                },
                '[' => self.skipBalanced('[', ']'),
                '(' => self.skipBalanced('(', ')'),
                '<' => if (!self.skipTypeArgs()) return,
                '"', '\'', '`' => {
                    self.pos += 1;
                    while (self.peek()) |ch| {
                        self.pos += 1;
                        if (ch == c) break;
                        if (ch == '\\' and self.peek() != null) self.pos += 1;
                    }
                },
                '=' => {
                    if (context != .annotation or self.peekAt(1) != '>') return;
                    self.pos += 2;
                },
                '&', '|' => {
                    if (self.peekAt(1) == c) return;
                    self.pos += 1;
                },
                '.' => self.pos += 1,
                else => {
                    if (!isIdentChar(c)) return;
                    _ = self.word();
                },
            }
        }
    }

    fn skipTypeArgs(self: *Parser) bool {
        if (self.peek() != '<') return false;
        var i = self.pos + 1;
        var depth: usize = 1;
        while (i < self.src.len) : (i += 1) {
            const c = self.src[i];
            if (c == '<') depth += 1 else if (c == '>' and self.src[i - 1] != '=') {
                depth -= 1;
                if (depth == 0) {
                    self.pos = i + 1;
                    return true;
                }
            } else if (c == ';' or c == '/') return false;
        }
        return false;
    }

    fn tryStripCallTypeArgs(self: *Parser) bool {
        const start = self.pos;
        if (!self.skipTypeArgs()) return false;
        self.skipWs();
        if (self.peek() == '(') return true;
        self.pos = start;
        return false;
    }

    fn compileProgram(self: *Parser, out: *std.ArrayList(u8)) CompileError!void {
        try self.compileUntil(out, 0);
    }

    fn compileUntil(self: *Parser, out: *std.ArrayList(u8), stop_char: u8) CompileError!void {
        var nesting: std.ArrayList(u8) = .empty;
        defer nesting.deinit(self.alloc);
        var variable = false;
        var previous: u8 = 0;

        while (self.pos < self.src.len) {
            try self.skipWsAndComments(out);
            if (self.pos >= self.src.len) break;

            const c = self.src[self.pos];
            const prev = previous;
            previous = c;
            const binding = variable;
            variable = false;
            if (stop_char != 0 and c == stop_char and nesting.items.len == 0) {
                return;
            }

            if (nesting.items.len == 0) {
                if (try self.namedBindings(out)) continue;
                if (self.skipInterfaceOrTypeDecl()) {
                    self.jsx_allowed = true;
                    continue;
                }
            }

            if (c == '"' or c == '\'') {
                try self.copyStringLiteral(out);
                continue;
            }
            if (c == '`') {
                try self.copyTemplateLiteral(out);
                continue;
            }

            if (c == '<' and self.jsx_allowed) {
                if (self.peekAt(1)) |next_c| {
                    if (isIdentStart(next_c)) {
                        const start = self.pos;
                        if (self.tryStripCallTypeArgs()) {
                            const params = self.src[start..self.pos];
                            if (std.mem.indexOfScalar(u8, params, ',') != null or std.mem.indexOf(u8, params, " extends ") != null) continue;
                            self.pos = start;
                        }
                    }
                    if (isUpper(next_c)) {
                        try self.compileJsxElement(out);
                        self.jsx_allowed = false;
                        continue;
                    }
                }
            }

            if (isIdentStart(c) or c == ';') try self.mark(out);
            if (isIdentStart(c)) {
                const start = self.pos;
                while (self.pos < self.src.len and isIdentChar(self.src[self.pos])) : (self.pos += 1) {}
                const ident = self.src[start..self.pos];
                if (prev != '.' and (!self.jsx_allowed or prev == '}') and (std.mem.eql(u8, ident, "as") or std.mem.eql(u8, ident, "satisfies"))) {
                    const save = self.pos;
                    self.skipWs();
                    if (self.peek() != null and (isIdentStart(self.peek().?) or self.peek() == '{' or self.peek() == '[')) {
                        self.skipTypeExpr(.assertion);
                        continue;
                    }
                    self.pos = save;
                }
                variable = std.mem.eql(u8, ident, "const") or std.mem.eql(u8, ident, "let") or std.mem.eql(u8, ident, "var");
                try out.appendSlice(self.alloc, ident);
                _ = self.tryStripCallTypeArgs();
                // Only bindings can have type annotations. Object properties
                // and ternary alternatives must keep their colons.
                if (binding or (nesting.getLastOrNull() == '(' and (prev == '(' or prev == ','))) {
                    const save = self.pos;
                    self.skipWs();
                    if (self.peek() == '?' and self.peekAt(1) == ':') self.pos += 1;
                    if (self.peek() == ':') {
                        self.pos += 1;
                        self.skipWs();
                        self.skipTypeExpr(.annotation);
                    } else self.pos = save;
                }

                if (std.mem.eql(u8, ident, "return") or
                    std.mem.eql(u8, ident, "else") or
                    std.mem.eql(u8, ident, "case") or
                    std.mem.eql(u8, ident, "export") or
                    std.mem.eql(u8, ident, "default"))
                {
                    self.jsx_allowed = true;
                } else {
                    self.jsx_allowed = false;
                }
                continue;
            }

            if (c == '(') {
                try nesting.append(self.alloc, '(');
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = true;
                continue;
            }
            if (c == ')') {
                _ = nesting.pop();
                try out.append(self.alloc, c);
                self.pos += 1;
                // Strip function return type `): ReturnType {` or `): ReturnType =>`
                const save = self.pos;
                self.skipWs();
                if (self.peek() == ':') {
                    self.pos += 1;
                    self.skipWs();
                    self.skipTypeExpr(.result);
                    if (self.peek() != '{' and !self.startsWith("=>")) self.pos = save;
                } else self.pos = save;
                self.jsx_allowed = false;
                continue;
            }
            if (c == '{') {
                try nesting.append(self.alloc, '{');
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = true;
                continue;
            }
            if (c == '}') {
                _ = nesting.pop();
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = true;
                continue;
            }
            if (c == '[') {
                try nesting.append(self.alloc, '[');
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = true;
                continue;
            }
            if (c == ']') {
                _ = nesting.pop();
                try out.append(self.alloc, c);
                self.pos += 1;
                self.jsx_allowed = false;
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
    };

    const ChildNode = union(enum) {
        text: []const u8,
        expr: []u8,
        jsx: []u8,
        if_node: struct {
            cond: []u8,
            then_code: []u8,
            else_code: ?[]u8,
        },
        each_node: struct {
            of: []u8,
            key_fn: ?[]u8,
            render_fn: []u8,
        },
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

    fn compileJsxElement(self: *Parser, out: *std.ArrayList(u8)) CompileError!void {
        try self.mark(out);
        if (self.peek() != '<') return error.InvalidSyntax;
        self.pos += 1;

        const spelling = try self.parseTagName();
        const tag_name = self.tagBinding(spelling);
        if (self.peek() == '<' and !self.skipTypeArgs()) return error.InvalidSyntax;

        var attrs: std.ArrayList(Attr) = .empty;
        defer {
            for (attrs.items) |a| self.alloc.free(a.value_expr);
            attrs.deinit(self.alloc);
        }

        while (self.pos < self.src.len) {
            self.skipWs();
            if (self.startsWith("/>") or self.peek() == '>') break;

            const aname_start = self.pos;
            while (self.pos < self.src.len and isIdentChar(self.src[self.pos])) : (self.pos += 1) {}
            const aname = self.src[aname_start..self.pos];
            if (aname.len == 0) return error.InvalidSyntax;

            self.skipWs();
            if (self.peek() == '=') {
                self.pos += 1;
                self.skipWs();
                if (self.peek() == '"' or self.peek() == '\'') {
                    var vbuf: std.ArrayList(u8) = .empty;
                    try self.copyStringLiteral(&vbuf);
                    try attrs.append(self.alloc, .{ .name = aname, .value_expr = try vbuf.toOwnedSlice(self.alloc), .is_string = true });
                } else if (self.peek() == '{') {
                    self.pos += 1;
                    var vbuf: std.ArrayList(u8) = .empty;
                    self.jsx_allowed = true;
                    try self.compileUntil(&vbuf, '}');
                    if (self.peek() != '}') return error.UnexpectedEof;
                    self.pos += 1;
                    try attrs.append(self.alloc, .{ .name = aname, .value_expr = try vbuf.toOwnedSlice(self.alloc), .is_string = false });
                } else {
                    return error.InvalidSyntax;
                }
            } else {
                try attrs.append(self.alloc, .{ .name = aname, .value_expr = try self.alloc.dupe(u8, "true"), .is_string = false });
            }
        }

        var children: std.ArrayList(ChildNode) = .empty;
        defer {
            for (children.items) |ch| switch (ch) {
                .text => {},
                .expr => |e| self.alloc.free(e),
                .jsx => |j| self.alloc.free(j),
                .if_node => |inf| {
                    self.alloc.free(inf.cond);
                    self.alloc.free(inf.then_code);
                    if (inf.else_code) |ec| self.alloc.free(ec);
                },
                .each_node => |en| {
                    self.alloc.free(en.of);
                    if (en.key_fn) |kf| self.alloc.free(kf);
                    self.alloc.free(en.render_fn);
                },
            };
            children.deinit(self.alloc);
        }

        if (self.startsWith("/>")) {
            self.pos += 2;
        } else if (self.peek() == '>') {
            self.pos += 1;
            try self.parseJsxChildren(spelling, &children);
        } else {
            return error.UnexpectedEof;
        }

        if (std.mem.eql(u8, tag_name, "View") or
            std.mem.eql(u8, tag_name, "Text") or
            std.mem.eql(u8, tag_name, "Input") or
            std.mem.eql(u8, tag_name, "Scroll") or
            std.mem.eql(u8, tag_name, "Image") or
            std.mem.eql(u8, tag_name, "Overlay"))
        {
            const prim = if (std.mem.eql(u8, tag_name, "View"))
                "view"
            else if (std.mem.eql(u8, tag_name, "Text"))
                "text"
            else if (std.mem.eql(u8, tag_name, "Input"))
                "input"
            else if (std.mem.eql(u8, tag_name, "Scroll"))
                "scroll"
            else if (std.mem.eql(u8, tag_name, "Image"))
                "image"
            else
                "overlay";
            const id = self.nextTemp();
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"{s}\");\n", .{ id, prim });

            for (attrs.items) |attr| {
                if (isEventAttr(attr.name) or attr.is_string or std.mem.eql(u8, attr.name, "ref")) {
                    try out.print(self.alloc, "  __rt.prop(_el{d}, \"{s}\", {s});\n", .{ id, attr.name, attr.value_expr });
                } else if (isZeroArgArrow(attr.value_expr)) {
                    try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", {s});\n", .{ id, attr.name, attr.value_expr });
                } else if (isReactiveExpr(attr.value_expr)) {
                    try out.print(self.alloc, "  __rt.bindProp(_el{d}, \"{s}\", () => ({s}));\n", .{ id, attr.name, attr.value_expr });
                } else {
                    try out.print(self.alloc, "  __rt.prop(_el{d}, \"{s}\", {s});\n", .{ id, attr.name, attr.value_expr });
                }
            }

            if (std.mem.eql(u8, tag_name, "Text")) {
                try self.emitTextChildren(id, children.items, out);
            } else {
                for (children.items) |ch| {
                    switch (ch) {
                        .jsx => |j| try out.print(self.alloc, "  __rt.insert(_el{d}, {s});\n", .{ id, j }),
                        .expr => |e| {
                            if (hasCodeContent(e)) {
                                const trimmed = std.mem.trim(u8, e, " \t\r\n");
                                try out.print(self.alloc, "  __rt.insert(_el{d}, {s});\n", .{ id, trimmed });
                            }
                        },
                        .if_node => |inf| {
                            if (inf.else_code) |ec| {
                                try out.print(self.alloc, "  __rt.cond(_el{d}, () => ({s}), () => ({s}), () => ({s}));\n", .{ id, inf.cond, inf.then_code, ec });
                            } else {
                                try out.print(self.alloc, "  __rt.cond(_el{d}, () => ({s}), () => ({s}), null);\n", .{ id, inf.cond, inf.then_code });
                            }
                        },
                        .each_node => |en| {
                            try out.print(self.alloc, "  __rt.each(_el{d}, () => ({s}), {s}, {s});\n", .{ id, en.of, en.key_fn orelse "null", en.render_fn });
                        },
                        .text => {},
                    }
                }
            }

            try out.print(self.alloc, "  return _el{d};\n}})()", .{id});
        } else if (std.mem.eql(u8, tag_name, "If")) {
            // Standalone `<If>` (outside a parent container) or handled via parent above;
            // if used as root/expression, wrap in a column View.
            const id = self.nextTemp();
            var cond_expr: []const u8 = "false";
            var else_expr: ?[]const u8 = null;
            for (attrs.items) |attr| {
                if (std.mem.eql(u8, attr.name, "when")) cond_expr = attr.value_expr else if (std.mem.eql(u8, attr.name, "else")) else_expr = attr.value_expr;
            }
            const then_expr = try self.collapseChildrenExpr(children.items);
            defer self.alloc.free(then_expr);
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"view\");\n", .{id});
            if (else_expr) |ee| {
                try out.print(self.alloc, "  __rt.cond(_el{d}, () => ({s}), () => ({s}), () => ({s}));\n", .{ id, cond_expr, then_expr, ee });
            } else {
                try out.print(self.alloc, "  __rt.cond(_el{d}, () => ({s}), () => ({s}), null);\n", .{ id, cond_expr, then_expr });
            }
            try out.print(self.alloc, "  return _el{d};\n}})()", .{id});
        } else if (std.mem.eql(u8, tag_name, "Each")) {
            const id = self.nextTemp();
            var of_expr: []const u8 = "[]";
            var key_expr: ?[]const u8 = null;
            for (attrs.items) |attr| {
                if (std.mem.eql(u8, attr.name, "of")) of_expr = attr.value_expr else if (std.mem.eql(u8, attr.name, "key")) key_expr = attr.value_expr;
            }
            const render_expr = try self.collapseEachRenderExpr(children.items);
            defer self.alloc.free(render_expr);
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"view\");\n", .{id});
            try out.print(self.alloc, "  __rt.each(_el{d}, () => ({s}), {s}, {s});\n", .{ id, of_expr, key_expr orelse "null", render_expr });
            try out.print(self.alloc, "  return _el{d};\n}})()", .{id});
        } else if (std.mem.eql(u8, tag_name, "List")) {
            const id = self.nextTemp();
            var of_expr: []const u8 = "[]";
            var item_h_expr: []const u8 = "48";
            var overscan_expr: []const u8 = "3";
            try out.print(self.alloc, "(() => {{\n  const _el{d} = __rt.element(\"list\");\n", .{id});
            for (attrs.items) |attr| {
                if (std.mem.eql(u8, attr.name, "of")) {
                    of_expr = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "itemHeight")) {
                    item_h_expr = attr.value_expr;
                } else if (std.mem.eql(u8, attr.name, "overscan")) {
                    overscan_expr = attr.value_expr;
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
            const render_expr = try self.collapseEachRenderExpr(children.items);
            defer self.alloc.free(render_expr);
            try out.print(self.alloc, "  __rt.list(_el{d}, () => ({s}), {s}, {s}, {s});\n", .{ id, of_expr, item_h_expr, overscan_expr, render_expr });
            try out.print(self.alloc, "  return _el{d};\n}})()", .{id});
        } else {
            // Custom PascalCase component: `__rt.component(Tag, { ... })`
            try out.print(self.alloc, "__rt.component({s}, {{ ", .{spelling});
            var first = true;
            for (attrs.items) |attr| {
                if (!first) try out.appendSlice(self.alloc, ", ");
                first = false;
                // A component runs once. Read dynamic values inside the consuming binding.
                if (!attr.is_string and !isEventAttr(attr.name) and !isZeroArgArrow(attr.value_expr) and isReactiveExpr(attr.value_expr)) {
                    try out.print(self.alloc, "get {s}() {{ return ({s}); }}", .{ attr.name, attr.value_expr });
                } else {
                    try out.print(self.alloc, "{s}: {s}", .{ attr.name, attr.value_expr });
                }
            }
            if (children.items.len > 0) {
                const ch_expr = try self.collapseChildrenExpr(children.items);
                defer self.alloc.free(ch_expr);
                if (!first) try out.appendSlice(self.alloc, ", ");
                // Construct descendants only after the provider installs its scope.
                if (std.mem.endsWith(u8, spelling, ".Provider")) {
                    try out.print(self.alloc, "get children() {{ return ({s}); }}", .{ch_expr});
                } else {
                    try out.print(self.alloc, "children: {s}", .{ch_expr});
                }
            }
            try out.appendSlice(self.alloc, " })");
        }
    }

    fn collapseChildrenExpr(self: *Parser, children: []const ChildNode) CompileError![]u8 {
        var list: std.ArrayList([]const u8) = .empty;
        defer list.deinit(self.alloc);
        for (children) |ch| {
            switch (ch) {
                .jsx => |j| try list.append(self.alloc, j),
                .expr => |e| {
                    const t = std.mem.trim(u8, e, " \t\r\n");
                    if (t.len > 0) try list.append(self.alloc, t);
                },
                else => {},
            }
        }
        if (list.items.len == 0) return self.alloc.dupe(u8, "null");
        if (list.items.len == 1) return self.alloc.dupe(u8, list.items[0]);
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        try buf.append(self.alloc, '[');
        for (list.items, 0..) |item, idx| {
            if (idx > 0) try buf.appendSlice(self.alloc, ", ");
            try buf.appendSlice(self.alloc, item);
        }
        try buf.append(self.alloc, ']');
        return buf.toOwnedSlice(self.alloc);
    }

    fn parseJsxChildren(self: *Parser, tag_name: []const u8, children: *std.ArrayList(ChildNode)) CompileError!void {
        while (self.pos < self.src.len) {
            if (self.startsWith("</")) {
                self.pos += 2;
                const close_name = try self.parseTagName();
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
                if (self.startsWith("<If") and self.pos + 3 < self.src.len and !isIdentChar(self.src[self.pos + 3])) {
                    try self.parseIfChild(children);
                } else if (self.startsWith("<Each") and self.pos + 5 < self.src.len and !isIdentChar(self.src[self.pos + 5])) {
                    try self.parseEachChild(children);
                } else {
                    var cbuf: std.ArrayList(u8) = .empty;
                    errdefer cbuf.deinit(self.alloc);
                    try self.compileJsxElement(&cbuf);
                    try children.append(self.alloc, .{ .jsx = try cbuf.toOwnedSlice(self.alloc) });
                }
                continue;
            }
            if (self.peek() == '{') {
                self.pos += 1;
                var ebuf: std.ArrayList(u8) = .empty;
                errdefer ebuf.deinit(self.alloc);
                self.jsx_allowed = true;
                try self.compileUntil(&ebuf, '}');
                if (self.peek() != '}') return error.UnexpectedEof;
                self.pos += 1;
                try children.append(self.alloc, .{ .expr = try ebuf.toOwnedSlice(self.alloc) });
                continue;
            }
            const txt_start = self.pos;
            while (self.pos < self.src.len and self.src[self.pos] != '<' and self.src[self.pos] != '{') : (self.pos += 1) {}
            try children.append(self.alloc, .{ .text = self.src[txt_start..self.pos] });
        }
        return error.UnexpectedEof;
    }

    fn parseIfChild(self: *Parser, children: *std.ArrayList(ChildNode)) CompileError!void {
        // Parse <If when={...} else={...}>...</If>
        self.pos += 3; // skip "<If"
        var cond_expr: ?[]u8 = null;
        var else_expr: ?[]u8 = null;
        errdefer {
            if (cond_expr) |ce| self.alloc.free(ce);
            if (else_expr) |ee| self.alloc.free(ee);
        }

        while (self.pos < self.src.len) {
            self.skipWs();
            if (self.startsWith("/>") or self.peek() == '>') break;
            const an_start = self.pos;
            while (self.pos < self.src.len and isIdentChar(self.src[self.pos])) : (self.pos += 1) {}
            const aname = self.src[an_start..self.pos];
            self.skipWs();
            if (self.peek() == '=') {
                self.pos += 1;
                self.skipWs();
                if (self.peek() == '{') {
                    self.pos += 1;
                    var vbuf: std.ArrayList(u8) = .empty;
                    self.jsx_allowed = true;
                    try self.compileUntil(&vbuf, '}');
                    if (self.peek() != '}') return error.UnexpectedEof;
                    self.pos += 1;
                    if (std.mem.eql(u8, aname, "when")) {
                        cond_expr = try vbuf.toOwnedSlice(self.alloc);
                    } else if (std.mem.eql(u8, aname, "else")) {
                        else_expr = try vbuf.toOwnedSlice(self.alloc);
                    } else {
                        vbuf.deinit(self.alloc);
                    }
                } else return error.InvalidSyntax;
            }
        }

        var sub_children: std.ArrayList(ChildNode) = .empty;
        defer {
            for (sub_children.items) |ch| switch (ch) {
                .text => {},
                .expr => |e| self.alloc.free(e),
                .jsx => |j| self.alloc.free(j),
                .if_node => |inf| {
                    self.alloc.free(inf.cond);
                    self.alloc.free(inf.then_code);
                    if (inf.else_code) |ec| self.alloc.free(ec);
                },
                .each_node => |en| {
                    self.alloc.free(en.of);
                    if (en.key_fn) |kf| self.alloc.free(kf);
                    self.alloc.free(en.render_fn);
                },
            };
            sub_children.deinit(self.alloc);
        }

        if (self.startsWith("/>")) {
            self.pos += 2;
        } else if (self.peek() == '>') {
            self.pos += 1;
            try self.parseJsxChildren("If", &sub_children);
        } else return error.UnexpectedEof;

        const then_code = try self.collapseChildrenExpr(sub_children.items);
        try children.append(self.alloc, .{ .if_node = .{
            .cond = cond_expr orelse try self.alloc.dupe(u8, "false"),
            .then_code = then_code,
            .else_code = else_expr,
        } });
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
                .jsx => {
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
                .if_node, .each_node => count += 1,
            }
        }
        if (count == 1 and expr_item != null) {
            return self.alloc.dupe(u8, expr_item.?);
        }
        const inner = try self.collapseChildrenExpr(children);
        defer self.alloc.free(inner);
        return std.fmt.allocPrint(self.alloc, "() => ({s})", .{inner});
    }

    fn parseEachChild(self: *Parser, children: *std.ArrayList(ChildNode)) CompileError!void {
        self.pos += 5; // skip "<Each"
        var of_expr: ?[]u8 = null;
        var key_expr: ?[]u8 = null;
        errdefer {
            if (of_expr) |o| self.alloc.free(o);
            if (key_expr) |k| self.alloc.free(k);
        }

        while (self.pos < self.src.len) {
            self.skipWs();
            if (self.startsWith("/>") or self.peek() == '>') break;
            const ns = self.pos;
            while (self.pos < self.src.len and isIdentChar(self.src[self.pos])) : (self.pos += 1) {}
            const aname = self.src[ns..self.pos];
            self.skipWs();
            if (self.peek() == '=') {
                self.pos += 1;
                self.skipWs();
                if (self.peek() == '{') {
                    self.pos += 1;
                    var vbuf: std.ArrayList(u8) = .empty;
                    errdefer vbuf.deinit(self.alloc);
                    self.jsx_allowed = true;
                    try self.compileUntil(&vbuf, '}');
                    if (self.peek() != '}') return error.UnexpectedEof;
                    self.pos += 1;
                    if (std.mem.eql(u8, aname, "of")) {
                        if (of_expr) |old| self.alloc.free(old);
                        of_expr = try vbuf.toOwnedSlice(self.alloc);
                    } else if (std.mem.eql(u8, aname, "key")) {
                        if (key_expr) |old| self.alloc.free(old);
                        key_expr = try vbuf.toOwnedSlice(self.alloc);
                    } else {
                        vbuf.deinit(self.alloc);
                    }
                } else return error.InvalidSyntax;
            }
        }

        var sub_children: std.ArrayList(ChildNode) = .empty;
        defer {
            for (sub_children.items) |ch| switch (ch) {
                .text => {},
                .expr => |e| self.alloc.free(e),
                .jsx => |j| self.alloc.free(j),
                .if_node => |inf| {
                    self.alloc.free(inf.cond);
                    self.alloc.free(inf.then_code);
                    if (inf.else_code) |ec| self.alloc.free(ec);
                },
                .each_node => |en| {
                    self.alloc.free(en.of);
                    if (en.key_fn) |kf| self.alloc.free(kf);
                    self.alloc.free(en.render_fn);
                },
            };
            sub_children.deinit(self.alloc);
        }

        if (self.startsWith("/>")) {
            self.pos += 2;
        } else if (self.peek() == '>') {
            self.pos += 1;
            try self.parseJsxChildren("Each", &sub_children);
        } else return error.UnexpectedEof;

        const render_fn = try self.collapseEachRenderExpr(sub_children.items);
        try children.append(self.alloc, .{ .each_node = .{
            .of = of_expr orelse try self.alloc.dupe(u8, "[]"),
            .key_fn = key_expr,
            .render_fn = render_fn,
        } });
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
                        try wrapped.print(self.alloc, "({s})", .{trimmed});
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
    return std.mem.startsWith(u8, t, "()") and std.mem.indexOf(u8, t, "=>") != null;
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
