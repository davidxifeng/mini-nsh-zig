const std = @import("std");
const core = @import("mini_nsh").core;

const Answer = *const fn (*Context, i32, ?[*]const u8, usize) callconv(.c) void;
extern fn macos_desktop_command(test_item: ?*?*anyopaque, op: u8, data: [*]const u8, len: usize, html: [*]const u8, hlen: usize, ctx: *Context, callback: Answer) void;
extern fn macos_private_clipboard_release(item: ?*anyopaque) void;

const Context = struct {
    engine: *core.engine.Engine,
    generation: u64,
    id: u64,

    fn reply(ctx: *Context, status: i32, ptr: ?[*]const u8, len: usize) callconv(.c) void {
        const data = if (ptr) |bytes| bytes[0..len] else "";
        const value = ctx.engine.alloc.dupe(u8, data) catch {
            ctx.engine.postSurfaceEvent(ctx.generation, .{ .desktop_reply = .{ .id = ctx.id, .status = -1, .value = "" } });
            return;
        };
        ctx.engine.postSurfaceEvent(ctx.generation, .{ .desktop_reply = .{ .id = ctx.id, .status = status, .value = value } });
    }
};

pub const Service = struct {
    private: bool,
    item: ?*anyopaque = null,

    pub fn deinit(self: *Service) void {
        macos_private_clipboard_release(self.item);
        self.item = null;
    }

    pub fn apply(self: *Service, engine: *core.engine.Engine, batch: *const core.mount.MountBatch) void {
        for (batch.commands) |cmd| {
            var ctx = Context{ .engine = engine, .generation = batch.generation, .id = cmd.id };
            macos_desktop_command(if (self.private) &self.item else null, @backingInt(cmd.op), cmd.value.ptr, cmd.value.len, cmd.html.ptr, cmd.html.len, &ctx, Context.reply);
        }
    }
};
