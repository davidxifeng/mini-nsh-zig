const core = @import("mini_nsh").core;

const Answer = *const fn (*const Context, i32, ?[*]const u8, usize) callconv(.c) void;
extern fn macos_desktop_command(test_item: ?*?*anyopaque, queue: *?*anyopaque, op: u8, data: [*]const u8, len: usize, html: [*]const u8, hlen: usize, ctx: *Context, callback: Answer) void;
extern fn macos_private_clipboard_release(item: ?*anyopaque) void;

extern fn macos_finish_image_reads(queue: ?*anyopaque) void;

const Context = extern struct {
    engine: *core.engine.Engine,
    generation: u64,
    id: u64,
    width: u32 = 0,
    height: u32 = 0,

    fn reply(ctx: *const Context, status: i32, ptr: ?[*]const u8, len: usize) callconv(.c) void {
        const data = if (ptr) |bytes| bytes[0..len] else "";
        const value = ctx.engine.alloc.dupe(u8, data) catch {
            ctx.engine.postSurfaceEvent(ctx.generation, .{ .desktop_reply = .{ .id = ctx.id, .status = -1, .value = "" } });
            return;
        };
        ctx.engine.postSurfaceEvent(ctx.generation, .{ .desktop_reply = .{ .id = ctx.id, .status = status, .value = value, .width = ctx.width, .height = ctx.height } });
    }
};

pub const Service = struct {
    private: bool,
    item: ?*anyopaque = null,
    queue: ?*anyopaque = null,

    pub fn drain(self: *Service) void {
        macos_finish_image_reads(self.queue);
        self.queue = null;
    }

    pub fn deinit(self: *Service) void {
        self.drain();
        macos_private_clipboard_release(self.item);
        self.item = null;
    }

    pub fn apply(self: *Service, engine: *core.engine.Engine, batch: *const core.mount.MountBatch) void {
        for (batch.commands) |cmd| {
            var ctx = Context{ .engine = engine, .generation = batch.generation, .id = cmd.id };
            macos_desktop_command(if (self.private) &self.item else null, &self.queue, @backingInt(cmd.op), cmd.value.ptr, cmd.value.len, cmd.extra.ptr, cmd.extra.len, &ctx, Context.reply);
        }
    }
};
