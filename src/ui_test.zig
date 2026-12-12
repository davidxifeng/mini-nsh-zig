//! Synchronous UI tests. Only app-level events enter the engine. No OS input,
//! application event loop, focus change or display timer is needed.
const std = @import("std");
const mini = @import("mini_nsh");
const core = mini.core;
const ops = core.ops;
const macos = @import("platform/apple/macos.zig");

pub const Step = union(enum) {
    press: []const u8,
    expect_text: []const u8,
};

pub const Plan = struct {
    headless: bool = false,
    smoke: bool = false,
    screenshot: ?[:0]const u8 = null,
    steps: std.ArrayList(Step) = .empty,

    pub fn enabled(self: Plan) bool {
        return self.headless or self.smoke or self.screenshot != null or self.steps.items.len > 0;
    }

    pub fn backend(self: Plan, alloc: std.mem.Allocator, title: [*:0]const u8, width: f32, height: f32) !?*macos.MacosBackend {
        if (self.enabled() and self.screenshot == null and !self.smoke) return null;
        return try macos.MacosBackend.init(alloc, title, width, height, self.enabled());
    }

    pub fn run(self: Plan, eng: *core.engine.Engine, native: ?*macos.MacosBackend, runtime: ?*mini.js.quickjs.QuickJsRuntime) !void {
        const initial = self.execute(eng, runtime) catch |err| {
            if (native) |b| if (err == error.JsCallbackFailed) try b.finishTest(self.screenshot);
            return err;
        };
        if (native) |b| try b.finishTest(self.screenshot);
        if (runtime) |rt| {
            eng.graph.disposeOwner(0);
            try rt.checkCallbacks();
        }
        std.debug.print("[{s}] initial_items={d} steps={d} passed\n", .{
            if (native != null) "offscreen" else "headless", initial.items_emitted, self.steps.items.len,
        });
    }

    fn execute(self: Plan, eng: *core.engine.Engine, runtime: ?*mini.js.quickjs.QuickJsRuntime) !core.mount.CommitStats {
        const initial = try eng.commitAndSubmit();
        if (runtime) |rt| try rt.checkCallbacks();
        if (eng.core.getNode(ops.ROOT_ID).?.children.items.len == 0) return error.EmptyMount;
        for (self.steps.items) |step| {
            switch (step) {
                .press => |label| {
                    const target = try find(&eng.core, label, true);
                    _ = try eng.stepEvent(.{ .press = target });
                    if (runtime) |rt| try rt.checkCallbacks();
                },
                .expect_text => |label| _ = try find(&eng.core, label, false),
            }
        }
        return initial;
    }
};

fn find(tree: *const core.Core, label: []const u8, press: bool) !ops.NodeId {
    var match: ?ops.NodeId = null;
    outer: for (tree.slots.items) |slot| {
        const text = slot orelse continue;
        if (text.tag != .text or !std.mem.eql(u8, label, text.text_content)) continue;
        var node = tree.getNode(text.id).?;
        var target: ?ops.NodeId = if (press) null else text.id;
        while (true) {
            if (node.style.display == .none) continue :outer;
            if (press and node.interaction.disabled) continue :outer;
            if (target == null and node.event_mask.press) target = node.id;
            if (node.id == ops.ROOT_ID) break;
            const parent = tree.getNode(node.parent orelse continue :outer) orelse continue :outer;
            if (parent.list_state) |list| {
                for (list.cells.items) |cell| {
                    if (cell.node_id == node.id and cell.hidden) continue :outer;
                }
            }
            node = parent;
        }
        if (target) |id| {
            if (!press) return id;
            if (match != null and match.? != id) {
                std.debug.print("[test] ambiguous press target '{s}'\n", .{label});
                return error.AmbiguousPress;
            }
            match = id;
        }
    }
    if (match) |id| return id;
    std.debug.print("[test] missing {s} '{s}'\n", .{ if (press) "enabled press target" else "mounted text", label });
    return error.TestTargetMissing;
}

pub fn discardSink(te: *macos.AppleTextEngine) core.mount.MountSink {
    return .{ .ptr = te, .vtable = &.{ .submit = discard } };
}

fn discard(ctx: *anyopaque, batch: core.mount.MountBatch) void {
    const te: *macos.AppleTextEngine = @ptrCast(@alignCast(ctx));
    var owned = batch;
    owned.deinit(te.engine());
}

pub fn attach(eng: *core.engine.Engine, runtime: *mini.js.quickjs.QuickJsRuntime) void {
    const Adapter = struct {
        fn js(ptr: ?*anyopaque) *mini.js.quickjs.QuickJsRuntime {
            return @ptrCast(@alignCast(ptr.?));
        }
        fn onPress(ptr: ?*anyopaque, id: ops.NodeId) void {
            js(ptr).dispatchPress(id);
        }
        fn onInput(ptr: ?*anyopaque, id: ops.NodeId, txt: []const u8) void {
            js(ptr).dispatchInputChange(id, txt);
        }
        fn onScroll(ptr: ?*anyopaque, id: ops.NodeId, oy: f32, vh: f32) void {
            js(ptr).dispatchScroll(id, oy, vh);
        }
        fn onBind(ptr: ?*anyopaque, binds: []const core.list.CellBind) void {
            js(ptr).bindListCells(binds);
        }
    };
    eng.attachScript(runtime, Adapter.onPress, Adapter.onInput);
    eng.script_scroll_fn = Adapter.onScroll;
    eng.script_bind_list_fn = Adapter.onBind;
}
