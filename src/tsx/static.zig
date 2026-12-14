//! Closed subset of JSX props that can safely move to module scope.
//! Never evaluate a user expression here. Unsupported literals simply keep
//! the ordinary JSX path, including getters, spreads and computed keys.
const std = @import("std");
const mem = std.mem;
const Str = []const u8;

// Keep in sync with qjs_template.inc. A class and style can coexist and
// their source order is significant.
const Prop = enum(u8) { style = 1, class = 2, test_id = 3, disabled = 4 };

pub fn props(alloc: mem.Allocator, out: *std.ArrayList(u8), attrs: anytype) !bool {
    if (attrs.len == 0) {
        try out.appendSlice(alloc, "null");
        return true;
    }
    if (attrs.len > 4) return false;
    var seen = std.EnumSet(Prop).empty;
    for (attrs, 0..) |attr, i| {
        const kind: Prop = if (mem.eql(u8, attr.name, "style"))
            .style
        else if (mem.eql(u8, attr.name, "class") or mem.eql(u8, attr.name, "className"))
            .class
        else if (mem.eql(u8, attr.name, "testID"))
            .test_id
        else if (mem.eql(u8, attr.name, "disabled"))
            .disabled
        else
            return false;
        if (seen.contains(kind)) return false;
        seen.insert(kind);
        const raw = mem.trim(u8, attr.original orelse attr.value_expr.bytes, " \r\n\t");
        var literal = Literal{ .rest = raw };
        const valid = switch (kind) {
            .style => literal.object(0) and literal.rest.len == 0,
            .class, .test_id => literal.string() and literal.rest.len == 0,
            .disabled => mem.eql(u8, raw, "true") or mem.eql(u8, raw, "false"),
        };
        if (!valid) return false;
        try out.append(alloc, if (i == 0) '[' else ',');
        try out.append(alloc, '0' + @backingInt(kind));
        try out.append(alloc, ',');
        try out.appendSlice(alloc, raw);
    }
    try out.append(alloc, ']');
    return true;
}

const Literal = struct {
    rest: Str,

    fn eat(self: *Literal, c: u8) bool {
        if (self.rest.len == 0 or self.rest[0] != c) return false;
        self.rest = self.rest[1..];
        return true;
    }

    fn ws(self: *Literal) void {
        self.rest = mem.trimStart(u8, self.rest, " \t\n\r");
    }

    fn string(self: *Literal) bool {
        if (self.rest.len == 0) return false;
        const quote = self.rest[0];
        if (quote != '"' and quote != '\'') return false;
        self.rest = self.rest[1..];
        while (self.rest.len > 0) {
            if (self.eat(quote)) return true;
            if (self.eat('\\') and self.rest.len == 0) return false;
            self.rest = self.rest[1..];
        }
        return false;
    }

    fn value(self: *Literal, depth: u8) bool {
        if (self.rest.len == 0) return false;
        switch (self.rest[0]) {
            '"', '\'' => return self.string(),
            '{' => return self.object(depth + 1),
            else => {},
        }
        _ = self.eat('-');
        const before = self.rest.len;
        while (self.rest.len > 0 and std.ascii.isDigit(self.rest[0])) self.rest = self.rest[1..];
        if (before == self.rest.len) return false;
        if (self.eat('.')) {
            while (self.rest.len > 0 and std.ascii.isDigit(self.rest[0])) self.rest = self.rest[1..];
        }
        return true;
    }

    fn object(self: *Literal, depth: u8) bool {
        if (depth > 8 or !self.eat('{')) return false;
        self.ws();
        while (!self.eat('}')) {
            if (self.rest.len == 0 or !std.ascii.isAlphabetic(self.rest[0])) return false;
            while (self.rest.len > 0 and std.ascii.isAlphanumeric(self.rest[0])) self.rest = self.rest[1..];
            self.ws();
            if (!self.eat(':')) return false;
            self.ws();
            if (!self.value(depth)) return false;
            self.ws();
            if (!self.eat(',')) return self.eat('}');
            self.ws();
        }
        return true;
    }
};
