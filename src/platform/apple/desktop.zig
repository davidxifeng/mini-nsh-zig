const core = @import("mini_nsh").core;

export fn nsh_menu_catalog(len: *usize) [*]const u8 {
    const data = @embedFile("menu/menu.json");
    len.* = data.len;
    return data.ptr;
}

// Used only synchronously while decoding menus in the current mount.
export fn nsh_desktop_image(batch: *const core.mount.MountBatch, url: [*]const u8, len: usize, size: *usize) ?[*]const u8 {
    const store = batch.assets orelse return null;
    const icon = store.image(url[0..len], 2) orelse return null;
    size.* = icon.bytes.len;
    return icon.bytes.ptr;
}

extern fn macos_shell_command(session: *?*anyopaque, surface: *anyopaque, data: [*]const u8, len: usize, ctx: *const Context, answer: Answer, batch: *const core.mount.MountBatch, application: bool) void;
extern fn macos_notifications_install(session: *?*anyopaque, surface: *anyopaque, ctx: *const Context, answer: Answer) void;
extern fn macos_notification(session: ?*anyopaque, data: [*]const u8, len: usize, ctx: *const Context, answer: Answer) void;
extern fn macos_shell_links(session: *?*anyopaque, surface: *anyopaque, ctx: *const Context, answer: Answer, documents: bool) void;
extern fn macos_shell_flush(session: *anyopaque) void;
extern fn macos_shell_close(session: *anyopaque) void;
extern fn macos_shell_test(session: *?*anyopaque, surface: ?*anyopaque, ctx: *const Context, answer: Answer, data: [*]const u8, len: usize, emit: bool) u8;
extern fn macos_set_menu(session: *?*anyopaque, surface: *anyopaque, kind: u8, data: [*]const u8, len: usize, ctx: *const Context, batch: *const core.mount.MountBatch) void;
extern fn macos_menus_close(session: *anyopaque) void;
extern fn macos_menu_key(session: *anyopaque, key: u8, mods: u8, editing: bool) bool;
extern fn macos_test_menu(session: ?*anyopaque, root: u32, data: [*]const u8, len: usize, choose: bool) bool;

export fn nsh_menu_chosen(ctx: *const Context, tag: u32) void {
    ctx.engine.postSurfaceEvent(ctx.generation, .{ .desktop_reply = .{ .id = ctx.id, .menu = tag, .status = 1, .value = "" } });
}

extern fn macos_alert(session: *?*anyopaque, surface: *anyopaque, data: [*]const u8, len: usize, ctx: *const Context, callback: Answer) void;
extern fn macos_alert_dismiss(session: *anyopaque, id: u64) void;
extern fn macos_alert_close(session: *anyopaque) void;
extern fn macos_alert_pending(session: *anyopaque, root: u32, title: [*]const u8, len: usize) bool;
extern fn macos_alert_test(session: *anyopaque, root: u32, data: [*]const u8, len: usize) u8;
extern fn macos_file_action(session: *?*anyopaque, surface: ?*anyopaque, private: bool, trash: bool, reveal: bool, path: [*]const u8, len: usize, ctx: *const Context, answer: Answer) void;
extern fn macos_sample_color(session: *?*anyopaque, surface: ?*anyopaque, private: bool, ctx: *const Context, answer: Answer) void;
extern fn macos_pick_save(session: *?*anyopaque, surface: ?*anyopaque, private: bool, options: [*]const u8, len: usize, sample: ?[*:0]const u8, ctx: *const Context, answer: Answer) void;
extern fn macos_pick(session: *?*anyopaque, surface: ?*anyopaque, private: bool, images: bool, options: [*]const u8, len: usize, paths: [*]const [*:0]const u8, count: usize, ctx: *const Context) void;
extern fn macos_picker_cancel(session: *anyopaque) void;
extern fn macos_picker_close(session: *anyopaque) void;
extern fn macos_picker_release(data: *anyopaque) void;

export fn nsh_picked(ctx: *const Context, rows: *anyopaque) void {
    ctx.engine.postSurfaceEvent(ctx.generation, .{ .desktop_reply = .{
        .id = ctx.id,
        .status = 1,
        .value = "",
        .pick = .{ .data = rows, .release = macos_picker_release },
    } });
}

const Answer = *const fn (*const Context, i32, ?[*]const u8, usize) callconv(.c) void;
extern fn macos_module_action(surface: *anyopaque, announce: bool, text: [*]const u8, len: usize) void;
extern fn macos_desktop_command(test_item: ?*?*anyopaque, queue: *?*anyopaque, op: u8, data: [*]const u8, len: usize, html: [*]const u8, hlen: usize, ctx: *Context, callback: Answer) void;
extern fn macos_private_clipboard_release(item: ?*anyopaque) void;

extern fn macos_login_item(queue: *?*anyopaque, action: i32, ctx: *const Context, callback: Answer) void;
extern fn macos_drain_queue(queue: ?*anyopaque) void;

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
    packaged: bool = false,
    login_queue: ?*anyopaque = null,
    surface: ?*anyopaque = null,
    picker: ?*anyopaque = null,
    alerts: ?*anyopaque = null,
    menus: ?*anyopaque = null,
    shell: ?*anyopaque = null,
    generation: u64 = 0,
    samples: []const [*:0]const u8 = &.{},
    item: ?*anyopaque = null,
    queue: ?*anyopaque = null,

    pub fn testDesktop(self: *Service, engine: *core.engine.Engine, json: []const u8, emit: bool) !bool {
        if (!self.private) return error.OffscreenRequired;
        const ctx = Context{ .engine = engine, .generation = self.generation, .id = 0 };
        return switch (macos_shell_test(&self.shell, self.surface, &ctx, Context.reply, json.ptr, json.len, emit)) {
            1 => false,
            2 => true,
            else => error.DesktopMismatch,
        };
    }

    pub fn menuKey(self: *Service, stroke: core.keymap.Stroke, editing: bool) bool {
        return self.private and macos_menu_key(self.menus orelse return false, stroke.key, stroke.mods, editing);
    }

    pub fn testMenu(self: *Service, root: u32, json: []const u8, choose: bool) !void {
        if (!self.private) return error.OffscreenRequired;
        if (!macos_test_menu(self.menus, root, json.ptr, json.len, choose)) return error.MenuMismatch;
    }

    pub fn hasAlert(self: *Service, root: u32, title: []const u8) bool {
        return self.private and macos_alert_pending(self.alerts orelse return false, root, title.ptr, title.len);
    }

    pub fn answerAlert(self: *Service, root: u32, json: []const u8) !bool {
        if (!self.private) return error.OffscreenRequired;
        const session = self.alerts orelse return error.NoPendingAlert;
        return switch (macos_alert_test(session, root, json.ptr, json.len)) {
            1 => true,
            2 => false, // verified a disabled button
            else => error.InvalidAlertAnswer,
        };
    }

    fn closePresentation(self: *Service) void {
        if (self.menus) |session| macos_menus_close(session);
        self.menus = null;
        if (self.alerts) |session| macos_alert_close(session);
        self.alerts = null;
        if (self.shell) |session| macos_shell_close(session);
        self.shell = null;
    }

    pub fn drain(self: *Service) void {
        self.closePresentation();
        if (self.picker) |picker| macos_picker_close(picker);
        self.picker = null;
        macos_drain_queue(self.login_queue);
        self.login_queue = null;
        macos_drain_queue(self.queue);
        self.queue = null;
    }

    pub fn deinit(self: *Service) void {
        self.drain();
        macos_private_clipboard_release(self.item);
        self.item = null;
    }

    pub fn apply(self: *Service, engine: *core.engine.Engine, batch: *const core.mount.MountBatch) void {
        if (self.generation != batch.generation) {
            self.generation = batch.generation;
            self.closePresentation();
            if (self.picker) |picker| macos_picker_cancel(picker);
        }
        var applied_shell = false;
        // Install the host's mode once per published generation, even if
        // this VM never imports nsh/desktop. Later JS commands take priority.
        if (self.shell == null) {
            if (self.packaged and !self.private) {
                const allowed = if (batch.assets) |assets| (assets.desktop == null or assets.desktop.?.value.notifications) else true;
                if (allowed) if (self.surface) |surface| {
                    const ctx = Context{ .engine = engine, .generation = batch.generation, .id = 0 };
                    macos_notifications_install(&self.shell, surface, &ctx, Context.reply);
                };
            }
            if (self.surface) |surface| if (batch.assets) |assets| if (assets.quit_mode != null or assets.links != null) {
                const ctx = Context{ .engine = engine, .generation = batch.generation, .id = 0 };
                if (assets.links) |links| macos_shell_links(&self.shell, surface, &ctx, Context.reply, links.value.documents);
                if (assets.quit_mode) |mode| {
                    const launch: []const u8 = switch (mode) {
                        inline else => |m| "{\"op\":\"quitMode\",\"mode\":\"" ++ @tagName(m) ++ "\"}",
                    };
                    macos_shell_command(&self.shell, surface, launch.ptr, launch.len, &ctx, Context.reply, batch, true);
                }
                applied_shell = true;
            };
        }
        for (batch.commands) |cmd| {
            var ctx = Context{ .engine = engine, .generation = batch.generation, .id = cmd.id };
            if (cmd.op == .notification) {
                macos_notification(if (self.packaged and !self.private) self.shell else null, cmd.value.ptr, cmd.value.len, &ctx, Context.reply);
                continue;
            }
            if (cmd.op == .dismiss_keyboard or cmd.op == .announce) {
                if (!self.private) {
                    if (self.surface) |surface| macos_module_action(surface, cmd.op == .announce, cmd.value.ptr, cmd.value.len);
                }
                Context.reply(&ctx, 1, null, 0);
                continue;
            }
            if (cmd.op == .shell or cmd.op == .tray or cmd.op == .register_shortcut) {
                if (self.surface) |surface| {
                    const application = if (batch.assets) |assets| assets.allowsApplication() else true;
                    macos_shell_command(&self.shell, surface, cmd.value.ptr, cmd.value.len, &ctx, Context.reply, batch, application);
                    applied_shell = true;
                } else if (cmd.op == .register_shortcut) Context.reply(&ctx, 0, null, 0);
                continue;
            }
            if (cmd.op == .app_menu or cmd.op == .popup_menu or cmd.op == .menu_role or cmd.op == .menu_locale) {
                if (self.surface) |surface| {
                    const kind: u8 = switch (cmd.op) {
                        .app_menu => 0,
                        .popup_menu => 1,
                        .menu_role => 2,
                        .menu_locale => 3,
                        else => unreachable,
                    };
                    macos_set_menu(&self.menus, surface, kind, cmd.value.ptr, cmd.value.len, &ctx, batch);
                } else if (cmd.op == .popup_menu) nsh_menu_chosen(&ctx, 0);
                continue;
            }
            if (cmd.op == .close_alert) {
                if (self.alerts) |session| macos_alert_dismiss(session, cmd.id);
                continue;
            }
            if (cmd.op == .alert) {
                // A windowless engine has no user to answer. Keep the
                // promise pending until runtime teardown as in NSH.
                if (self.surface) |surface| macos_alert(&self.alerts, surface, cmd.value.ptr, cmd.value.len, &ctx, Context.reply);
                continue;
            }
            if (cmd.op == .login_status or cmd.op == .login_set) {
                const read = cmd.op == .login_status;
                if (self.private or !self.packaged or self.surface == null) {
                    Context.reply(&ctx, if (read) 0 else -3, null, 0);
                } else if (!read and (cmd.value.len != 1 or (cmd.value[0] != '0' and cmd.value[0] != '1'))) {
                    Context.reply(&ctx, -1, null, 0);
                } else {
                    macos_login_item(&self.login_queue, if (read) -1 else cmd.value[0] - '0', &ctx, Context.reply);
                }
                continue;
            }
            if (cmd.op == .open_path or cmd.op == .reveal_path or cmd.op == .move_to_trash) {
                macos_file_action(&self.picker, self.surface, self.private, cmd.op == .move_to_trash, cmd.op == .reveal_path, cmd.value.ptr, cmd.value.len, &ctx, Context.reply);
                continue;
            }
            if (cmd.op == .screen_color) {
                macos_sample_color(&self.picker, self.surface, self.private, &ctx, Context.reply);
                continue;
            }
            if (cmd.op == .pick_save_path) {
                const sample = if (self.samples.len > 0) self.samples[0] else null;
                macos_pick_save(&self.picker, self.surface, self.private, cmd.value.ptr, cmd.value.len, sample, &ctx, Context.reply);
                continue;
            }
            if (cmd.op == .pick_files or cmd.op == .pick_images) {
                macos_pick(&self.picker, self.surface, self.private, cmd.op == .pick_images, cmd.value.ptr, cmd.value.len, self.samples.ptr, self.samples.len, &ctx);
                continue;
            }
            macos_desktop_command(if (self.private) &self.item else null, &self.queue, @backingInt(cmd.op), cmd.value.ptr, cmd.value.len, cmd.extra.ptr, cmd.extra.len, &ctx, Context.reply);
        }
        if (applied_shell) {
            if (self.shell) |shell| macos_shell_flush(shell);
        }
    }
};
