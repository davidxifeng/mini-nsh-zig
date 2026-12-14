//! Zig extension SDK, embedded by the CLI as the "nsh" module.
//! Implements the synchronous flat-function subset of src/js/native.h.
//! No QuickJS symbols, allocator or Zig slices cross the dylib boundary.
const std = @import("std");
const Str = []const u8;
const Z = [*:0]const u8;
const Ctx = *anyopaque;
const Value = extern struct { payload: u64, tag: i64 };
const Api = extern struct {
    kind: *const fn (Ctx, Value) callconv(.c) u32,
    number: *const fn (Ctx, Value) callconv(.c) f64,
    string: *const fn (Ctx, *usize, Value) callconv(.c) ?[*]const u8,
    free_string: *const fn (Ctx, [*]const u8) callconv(.c) void,
    // bytes, len, index, field, keys, stringify, free
    readers: [7]*const anyopaque,
    make: *const fn (Ctx, u32, f64, ?[*]const u8, usize) callconv(.c) Value,
    // set, instance, wrap
    writers: [3]*const anyopaque,
    fail: *const fn (Ctx, u32, [*]const u8, usize) callconv(.c) Value,
};
const Call = extern struct {
    api: *const Api,
    ctx: Ctx,
    set: Ctx,
    self: Value,
    args: [*c]const Value,
    argc: usize,

    fn fail(c: *const Call, msg: Str) Value {
        return c.api.fail(c.ctx, 1, msg.ptr, msg.len);
    }
};
const Invoke = *const fn (*const Call) callconv(.c) Value;
const Member = extern struct { name: Z, kind: u32 = 1, arity: u32, mode: u32 = 0, data: Invoke };
const Export = extern struct { name: Z, kind: u32 = 2, count: usize, members: [*]const Member };
const Plugin = extern struct {
    abi: u32 = 1,
    specifier: Z,
    declarations: Z,
    count: usize = 1,
    exports: *const Export,
    invoke: *const fn (*const Call, Invoke, *?Ctx) callconv(.c) Value = invoke,
    drop_instance: *const fn (?Ctx) callconv(.c) void = drop,
    poll: ?*const anyopaque = null,
    drop_task: ?*const anyopaque = null,
};

fn invoke(c: *const Call, f: Invoke, _: *?Ctx) callconv(.c) Value {
    return f(c);
}
fn drop(_: ?Ctx) callconv(.c) void {}

fn ts(comptime T: type) Str {
    return switch (T) {
        f64 => "number",
        bool => "boolean",
        Str => "string",
        void => "void",
        else => @compileError("unsupported nsh type " ++ @typeName(T) ++ ", use f64, bool, []const u8 or void"),
    };
}

fn wrap(comptime name: Str, comptime f: anytype) Invoke {
    return struct {
        fn call(c: *const Call) callconv(.c) Value {
            const api = c.api;
            const ctx = c.ctx;
            var args: std.meta.ArgsTuple(@TypeOf(f)) = undefined;
            if (c.argc < args.len) return c.fail(name ++ ": missing argument");
            // Strings stay borrowed through the call and return conversion,
            // including when a function returns a slice of its input.
            var strings: [args.len]?[*]const u8 = @splat(null);
            defer for (strings) |s| {
                if (s) |p| api.free_string(ctx, p);
            };
            inline for (&args, 0..) |*arg, i| {
                const t = @TypeOf(arg.*);
                const v = c.args[i];
                const kind = api.kind(ctx, v);
                const expected = comptime std.fmt.comptimePrint("{s}: expected {s} at argument {d}", .{ name, ts(t), i + 1 });
                switch (t) {
                    f64 => arg.* = if (kind == 3) api.number(ctx, v) else return c.fail(expected),
                    bool => arg.* = if (kind == 2) api.number(ctx, v) != 0 else return c.fail(expected),
                    Str => {
                        if (kind != 4) return c.fail(expected);
                        var len: usize = 0;
                        const p = api.string(ctx, &len, v) orelse return c.fail(expected);
                        strings[i] = p;
                        arg.* = p[0..len];
                    },
                    else => @compileError(expected),
                }
            }
            const result = @call(.auto, f, args);
            return switch (@TypeOf(result)) {
                void => api.make(ctx, 0, 0, null, 0),
                bool => api.make(ctx, 2, if (result) 1 else 0, null, 0),
                f64 => api.make(ctx, 3, result, null, 0),
                Str => api.make(ctx, 4, 0, result.ptr, result.len),
                else => unreachable,
            };
        }
    }.call;
}

/// Export the public functions of a namespace and their TypeScript signatures.
pub fn module(comptime specifier: [:0]const u8, comptime Functions: type) void {
    @setEvalBranchQuota(100_000);
    if (specifier.len == 0) @compileError("empty module specifier");
    for (specifier) |ch| if (!std.ascii.isAlphanumeric(ch) and std.mem.indexOfScalar(u8, "@/_-.", ch) == null) @compileError("invalid module specifier");
    const declarations = std.meta.declarations(Functions);
    if (declarations.len == 0) @compileError("a module must declare public functions");
    var members: [declarations.len]Member = undefined;
    var types: Str = "declare module \"" ++ specifier ++ "\" {\n";
    for (declarations, 0..) |decl, i| {
        const f = @field(Functions, decl);
        const info = @typeInfo(@TypeOf(f)).@"fn";
        members[i] = .{ .name = decl, .arity = info.param_types.len, .data = wrap(decl, f) };
        types = types ++ "  export function " ++ decl ++ "(";
        for (info.param_types, 0..) |p, j| {
            if (j != 0) types = types ++ ", ";
            types = types ++ std.fmt.comptimePrint("arg{d}: {s}", .{ j, ts(p.?) });
        }
        types = types ++ "): " ++ ts(info.return_type.?) ++ ";\n";
    }
    const fields = members;
    const dts = types ++ "}\n";
    const Adapter = struct {
        const table = fields;
        const flat = Export{ .name = specifier, .count = table.len, .members = &table };
        const descriptor = Plugin{ .specifier = specifier, .declarations = dts, .exports = &flat };
        fn load() callconv(.c) *const Plugin {
            return &descriptor;
        }
    };
    @export(&Adapter.load, .{ .name = "mini_nsh_plugin_v1" });
}
