//! Library root for `mini_nsh_core` (platform-independent core, base components, and JS hook).

pub const core = @import("core/root.zig");
pub const base = struct {
    pub const components = @import("base/components.zig");
    pub const Button = components.Button;
    pub const Switch = components.Switch;
};
pub const js = struct {
    pub const api = @import("js/api.zig");
    pub const project = @import("js/project.zig");
    pub const runtime = @import("js/runtime.zig");
    pub const quickjs = @import("js/quickjs.zig");
    pub const WindowChannel = @import("js/window_channel.zig");
};
pub const tsx = @import("tsx/compiler.zig");

const std = @import("std");

test {
    _ = core.svg_path;
    _ = core.emoji;
}
const testing = std.testing;

comptime {
    if (@import("builtin").os.tag == .macos) {
        _ = @import("core/syntax.zig");
        _ = @import("core/diff.zig");
        _ = @import("core/terminal.zig");
        _ = @import("core/editor_lines.zig");
        _ = @import("core/editor_scroll.zig");
        _ = core.scroll;
        _ = core.wheel;
        _ = @import("core/editor_pairs.zig");
    }
}

const RecordingSink = struct {
    batches: std.ArrayList(core.mount.MountBatch) = .empty,
    alloc: std.mem.Allocator,

    fn init(alloc: std.mem.Allocator) RecordingSink {
        return .{ .alloc = alloc };
    }

    fn deinit(self: *RecordingSink, te: ?core.mount.TextEngine) void {
        for (self.batches.items) |*b| {
            b.deinit(te);
        }
        self.batches.deinit(self.alloc);
    }

    fn sink(self: *RecordingSink) core.mount.MountSink {
        return .{
            .ptr = self,
            .vtable = &.{ .submit = submitImpl },
        };
    }

    fn submitImpl(ptr: *anyopaque, batch: core.mount.MountBatch) void {
        const self: *RecordingSink = @ptrCast(@alignCast(ptr));
        self.batches.append(self.alloc, batch) catch {};
    }

    fn lastBatch(self: *const RecordingSink) *const core.mount.MountBatch {
        return &self.batches.items[self.batches.items.len - 1];
    }
};

test "reactive: signal equality skip, fine-grained effect, and owner disposal" {
    const alloc = testing.allocator;
    var g = try core.reactive.Graph.init(alloc);
    defer g.deinit();

    const sig = try g.createSignal(i32, 10);
    const State = struct {
        sig: core.reactive.Signal(i32),
        runs: usize = 0,
        last: i32 = 0,
        cleaned: usize = 0,

        fn run(ptr: *anyopaque, graph: *core.reactive.Graph) void {
            const st: *@This() = @ptrCast(@alignCast(ptr));
            st.runs += 1;
            st.last = st.sig.get();
            graph.onCleanup(ptr, cleanup) catch {};
        }

        fn cleanup(ptr: *anyopaque, _: std.mem.Allocator) void {
            const st: *@This() = @ptrCast(@alignCast(ptr));
            st.cleaned += 1;
        }
    };

    var st = State{ .sig = sig };
    const child_owner = try g.createOwner(null);
    const prev = g.enterOwner(child_owner);
    _ = try g.createEffect(&st, State.run, null);
    g.leaveOwner(prev);

    try testing.expectEqual(@as(usize, 1), st.runs);
    try testing.expectEqual(@as(i32, 10), st.last);

    // Equal write must NOT re-run effect.
    sig.set(10);
    try testing.expectEqual(@as(usize, 1), st.runs);

    // Different write re-runs effect and triggers previous run's cleanup.
    sig.set(42);
    try testing.expectEqual(@as(usize, 2), st.runs);
    try testing.expectEqual(@as(i32, 42), st.last);
    try testing.expectEqual(@as(usize, 1), st.cleaned);

    // Disposing owner stops future updates and runs cleanup.
    g.disposeOwner(child_owner);
    try testing.expectEqual(@as(usize, 2), st.cleaned);
    sig.set(99);
    try testing.expectEqual(@as(usize, 2), st.runs);
}

test "core + taffy: layout, incremental commit diff, and hover skips relayout" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    const btn = try eng.ui.view(core.ops.ROOT_ID, .{
        .width = .{ .px = 120 },
        .height = .{ .px = 40 },
        .margin = core.ops.Edges.all(16),
        .bg = core.ops.Color.fromHex(0x2563EB, 1.0),
        .hover_bg = core.ops.Color.fromHex(0x1D4ED8, 1.0),
        .active_bg = core.ops.Color.fromHex(0x1E40AF, 1.0),
    });
    const label = try eng.ui.text(btn, "Tap me", .{
        .font_size = 14,
    });
    _ = label;

    const initial_stats = try eng.commitAndSubmit();
    try testing.expect(initial_stats.layout_ran);
    try testing.expect(initial_stats.items_emitted > 0);

    const btn_node = eng.core.getNode(btn).?;
    const frame = btn_node.last_frame.?;
    try testing.expectEqual(@as(f32, 16), frame.x);
    try testing.expectEqual(@as(f32, 16), frame.y);
    try testing.expectEqual(@as(f32, 120), frame.w);
    try testing.expectEqual(@as(f32, 40), frame.h);

    // Hover state change: must emit visual_style ONLY, and must NOT run Taffy layout!
    const hover_stats = try eng.stepEvent(.{ .hover = .{ .id = btn, .entered = true } });
    try testing.expect(!hover_stats.layout_ran);
    try testing.expectEqual(@as(usize, 1), hover_stats.items_emitted);
    try testing.expect(rec.lastBatch().items[0] == .visual_style);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0x1D4ED8, 1.0)));

    // Active state overrides hover; still no relayout.
    const active_stats = try eng.stepEvent(.{ .press = .{ .id = btn, .kind = .down } });
    try testing.expect(!active_stats.layout_ran);
    try testing.expectEqual(@as(usize, 1), active_stats.items_emitted);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0x1E40AF, 1.0)));
}

test "ui.when: conditional branch mounts and cleanly disposes nodes & effects" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    const show = try eng.graph.createSignal(bool, false);
    const Ctx = struct { show: core.reactive.Signal(bool) };
    try eng.ui.when(
        core.ops.ROOT_ID,
        Ctx,
        .{ .show = show },
        struct {
            fn cond(c: *Ctx, _: *core.reactive.Graph) bool {
                return c.show.get();
            }
        }.cond,
        struct {
            fn thenBranch(_: *Ctx, ui: *core.ui.UiContext, parent: core.ops.NodeId, before: core.ops.NodeId) !void {
                const nid = try ui.createNode(.text, parent, before);
                try ui.setText(nid, "Visible!");
            }
        }.thenBranch,
        null,
    );

    _ = try eng.commitAndSubmit();
    // Root has 1 child (the invisible anchor).
    try testing.expectEqual(@as(usize, 1), eng.core.getNode(core.ops.ROOT_ID).?.children.items.len);

    // Flip to true -> mounts the text node before anchor.
    show.set(true);
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(@as(usize, 2), eng.core.getNode(core.ops.ROOT_ID).?.children.items.len);

    // Flip to false -> disposes branch owner and emits Delete!
    show.set(false);
    const del_stats = try eng.commitAndSubmit();
    try testing.expectEqual(@as(usize, 1), eng.core.getNode(core.ops.ROOT_ID).?.children.items.len);
    var saw_delete = false;
    for (rec.lastBatch().items) |item| {
        if (item == .delete) saw_delete = true;
    }
    try testing.expect(saw_delete);
    try testing.expect(del_stats.ops_applied >= 1);
}

test "base: headless Button and controlled Switch" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    const checked = try eng.graph.createSignal(bool, false);
    const AppState = struct {
        checked: core.reactive.Signal(bool),
        clicks: usize = 0,

        fn onBtn(ptr: *anyopaque, _: *core.ui.UiContext) void {
            const s: *@This() = @ptrCast(@alignCast(ptr));
            s.clicks += 1;
        }
        fn onSwitch(ptr: *anyopaque, next: bool) void {
            const s: *@This() = @ptrCast(@alignCast(ptr));
            s.checked.set(next);
        }
    };
    var app = AppState{ .checked = checked };

    const btn_id = try base.Button.mount(&eng.ui, core.ops.ROOT_ID, .{
        .label = "Inc",
        .container_style = struct {
            fn f(_: bool) core.ops.Style {
                return .{ .width = .{ .px = 80 }, .height = .{ .px = 36 } };
            }
        }.f,
        .label_style = struct {
            fn f(_: bool) core.ops.Style {
                return .{ .font_size = 14 };
            }
        }.f,
        .on_press_ptr = &app,
        .on_press_fn = AppState.onBtn,
    });

    const sw_id = try base.Switch.mount(&eng.ui, core.ops.ROOT_ID, .{
        .checked = checked,
        .track_style = struct {
            fn f(on: bool) core.ops.Style {
                return .{
                    .width = .{ .px = 44 },
                    .height = .{ .px = 24 },
                    .bg = if (on) core.ops.Color.fromHex(0x16A34A, 1.0) else core.ops.Color.fromHex(0xCBD5E1, 1.0),
                };
            }
        }.f,
        .thumb_style = struct {
            fn f(on: bool) core.ops.Style {
                return .{
                    .width = .{ .px = 18 },
                    .height = .{ .px = 18 },
                    .margin = .{ .left = if (on) 22 else 2, .top = 3 },
                };
            }
        }.f,
        .on_change_ptr = &app,
        .on_change_fn = AppState.onSwitch,
    });

    _ = try eng.commitAndSubmit();
    _ = try eng.stepEvent(.{ .press = .{ .id = btn_id } });
    try testing.expectEqual(@as(usize, 1), app.clicks);

    _ = try eng.stepEvent(.{ .press = .{ .id = sw_id } });
    try testing.expect(checked.getUntracked());
}

test "js: MockScriptRuntime drives Core via ops.Op" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var c = try core.Core.init(alloc, .{ .w = 300, .h = 200 });
    defer c.deinit();

    var mock_js = js.runtime.MockScriptRuntime{};
    const rt = mock_js.runtime();
    defer rt.deinit();

    try rt.evalModule(&c, "export default () => <Text>from-script</Text>");
    var b1 = try c.commit(mock_te.engine());
    defer b1.deinit(mock_te.engine());
    try testing.expectEqualStrings("from-script", c.getNode(mock_js.created_node).?.text_content);

    rt.dispatchEvent(&c, mock_js.created_node, .press, "");
    var b2 = try c.commit(mock_te.engine());
    defer b2.deinit(mock_te.engine());
    try testing.expectEqual(@as(usize, 1), mock_js.dispatched_count);
    try testing.expectEqualStrings("pressed-in-script", c.getNode(mock_js.created_node).?.text_content);
}

test "quickjs: ES module signal + effect + zero-JSON style + onPress" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();

    eng.attachScript(
        qjs,
        struct {
            fn onPress(ptr: ?*anyopaque, event: core.ops.Press) void {
                const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchPress(event);
            }
        }.onPress,
        struct {
            fn onInput(ptr: ?*anyopaque, id: core.ops.NodeId, txt: []const u8) void {
                const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchInputChange(id, txt);
            }
        }.onInput,
    );

    const code =
        \\import { ROOT_ID, signal, effect, createView, createText, insert, setStyle, setText, onPress } from "nsh";
        \\const count = signal(0);
        \\const box = createView();
        \\insert(ROOT_ID, box);
        \\setStyle(box, { width: 140, height: 44, margin: 12, backgroundColor: "#2563EB", hoverBg: "#1D4ED8" });
        \\const lbl = createText("");
        \\insert(box, lbl);
        \\effect(() => {
        \\  setText(lbl, "Count: " + count());
        \\});
        \\onPress(box, () => count.update((c) => c + 1));
    ;
    try qjs.evalModule("test_counter.js", code);

    const s1 = try eng.commitAndSubmit();
    try testing.expect(s1.layout_ran);
    // Node 2 is box, Node 3 is lbl.
    const box_node = eng.core.getNode(2).?;
    try testing.expectEqual(@as(f32, 12), box_node.last_frame.?.x);
    try testing.expectEqual(@as(f32, 140), box_node.last_frame.?.w);
    try testing.expectEqualStrings("Count: 0", eng.core.getNode(3).?.text_content);

    // Press box -> JS handler increments signal -> effect updates text -> minimal commit!
    _ = try eng.stepEvent(.{ .press = .{ .id = 2 } });
    try testing.expectEqualStrings("Count: 1", eng.core.getNode(3).?.text_content);

    // Hover box -> native hoverBg applies with ZERO layout and ZERO JS execution!
    const hover_stats = try eng.stepEvent(.{ .hover = .{ .id = 2, .entered = true } });
    try testing.expect(!hover_stats.layout_ran);
    try testing.expectEqual(@as(usize, 1), hover_stats.items_emitted);
    try testing.expect(rec.lastBatch().items[0] == .visual_style);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0x1D4ED8, 1.0)));
}

test "quickjs: batch coalesces multiple signal writes into single effect run" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 300, .h = 200 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();

    eng.attachScript(
        qjs,
        struct {
            fn onPress(ptr: ?*anyopaque, event: core.ops.Press) void {
                const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchPress(event);
            }
        }.onPress,
        struct {
            fn onInput(_: ?*anyopaque, _: core.ops.NodeId, _: []const u8) void {}
        }.onInput,
    );

    const code =
        \\import { ROOT_ID, signal, effect, batch, createView, createText, insert, setText, onPress } from "nsh";
        \\const a = signal(1);
        \\const b = signal(2);
        \\let runs = 0;
        \\const btn = createView();
        \\insert(ROOT_ID, btn);
        \\const out = createText("");
        \\insert(ROOT_ID, out);
        \\effect(() => {
        \\  runs += 1;
        \\  setText(out, `${a()}+${b()}@${runs}`);
        \\});
        \\onPress(btn, () => batch(() => { a.set(10); b.set(20); }));
    ;
    try qjs.evalModule("test_batch.js", code);
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("1+2@1", eng.core.getNode(3).?.text_content);

    _ = try eng.stepEvent(.{ .press = .{ .id = 2 } });
    try testing.expectEqualStrings("10+20@2", eng.core.getNode(3).?.text_content);
}

test "engine: dedicated engine thread isolates core/quickjs and coalesces events" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};

    const ThreadedSink = struct {
        alloc: std.mem.Allocator,
        mu: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
        cv: std.c.pthread_cond_t = std.c.PTHREAD_COND_INITIALIZER,
        batches: std.ArrayList(core.mount.MountBatch) = .empty,
        saw_count_3: bool = false,

        fn deinit(self: *@This(), te: core.mount.TextEngine) void {
            for (self.batches.items) |*b| b.deinit(te);
            self.batches.deinit(self.alloc);
        }

        fn sink(self: *@This()) core.mount.MountSink {
            return .{ .ptr = self, .vtable = &.{ .submit = submitImpl } };
        }

        fn submitImpl(ptr: *anyopaque, batch: core.mount.MountBatch) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            _ = std.c.pthread_mutex_lock(&self.mu);
            defer _ = std.c.pthread_mutex_unlock(&self.mu);
            for (batch.items) |item| {
                if (item == .text and std.mem.eql(u8, item.text.content, "Count: 3")) {
                    self.saw_count_3 = true;
                }
            }
            self.batches.append(self.alloc, batch) catch {};
            _ = std.c.pthread_cond_broadcast(&self.cv);
        }

        fn waitInitialAndCount3(self: *@This()) void {
            _ = std.c.pthread_mutex_lock(&self.mu);
            defer _ = std.c.pthread_mutex_unlock(&self.mu);
            while (!self.saw_count_3) {
                _ = std.c.pthread_cond_wait(&self.cv, &self.mu);
            }
        }
    };

    var tsink = ThreadedSink{ .alloc = alloc };
    defer tsink.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), tsink.sink());
    defer eng.deinit();

    const ThreadCtx = struct {
        alloc: std.mem.Allocator,
        main_tid: std.Thread.Id,
        ran_on_other_thread: bool = false,

        fn onStart(ptr: *anyopaque, e: *core.engine.Engine) anyerror!?*anyopaque {
            const c: *@This() = @ptrCast(@alignCast(ptr));
            e.assertEngineThread();
            c.ran_on_other_thread = (std.Thread.getCurrentId() != c.main_tid);
            const qjs = try js.quickjs.QuickJsRuntime.init(c.alloc, &e.ui);
            errdefer qjs.deinit();
            try qjs.evalModule("mt.js",
                \\import { ROOT_ID, signal, effect, createView, createText, insert, setText, onPress } from "nsh";
                \\const count = signal(0);
                \\const btn = createView();
                \\insert(ROOT_ID, btn);
                \\const txt = createText("");
                \\insert(btn, txt);
                \\effect(() => setText(txt, "Count: " + count()));
                \\onPress(btn, () => count.update((n) => n + 1));
            );
            return qjs;
        }

        fn onPress(sp: *anyopaque, event: core.ops.Press) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.dispatchPress(event);
        }

        fn onInput(_: *anyopaque, _: core.ops.NodeId, _: []const u8) void {}

        fn onExit(sp: *anyopaque) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.deinit();
        }
    };

    var tctx = ThreadCtx{
        .alloc = alloc,
        .main_tid = std.Thread.getCurrentId(),
    };

    try eng.startThreadWithScript(.{
        .init_ctx = &tctx,
        .on_thread_start = ThreadCtx.onStart,
        .on_press = ThreadCtx.onPress,
        .on_input = ThreadCtx.onInput,
        .on_thread_exit = ThreadCtx.onExit,
    });

    // Post burst of resizes + 3 presses asynchronously from main thread.
    eng.postEvent(.{ .resize = .{ .w = 410, .h = 300 } });
    eng.postEvent(.{ .resize = .{ .w = 420, .h = 300 } });
    eng.postEvent(.{ .resize = .{ .w = 430, .h = 300 } });
    eng.postEvent(.{ .press = .{ .id = 2 } });
    eng.postEvent(.{ .press = .{ .id = 2 } });
    eng.postEvent(.{ .press = .{ .id = 2 } });

    tsink.waitInitialAndCount3();
    eng.stopThread();

    try testing.expect(tctx.ran_on_other_thread);
    try testing.expect(tsink.saw_count_3);
    try testing.expectEqual(@as(f32, 430), eng.core.viewport.w);
}

test "only changes to border widths affect layout, colors keep the text layout" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    var eng = try core.engine.Engine.init(alloc, .{ .w = 320, .h = 200 }, te.engine(), rec.sink());
    defer eng.deinit();
    const id = try eng.ui.text(core.ops.ROOT_ID, "Quote", .{ .width = .{ .px = 120 }, .height = .{ .px = 24 } });
    try eng.core.pushOp(.{ .set_class = .{ .id = id, .class_name = "border-l-2 border-l-[#0000ff]" } });
    _ = try eng.commitAndSubmit();
    try eng.core.pushOp(.{ .set_class = .{ .id = id, .class_name = "border-l-2 border-l-[#ff0000]" } });
    const stats = try eng.commitAndSubmit();
    try testing.expect(!stats.layout_ran);
    try testing.expectEqual(0, stats.text_measures);
    try testing.expectEqual(1, stats.items_emitted);
    try testing.expectEqual(255, rec.lastBatch().items[0].visual_style.style.sides.colors[3][0]);
    try eng.core.pushOp(.{ .set_class = .{ .id = id, .class_name = "border-x-4 border-l-0" } });
    try testing.expect((try eng.commitAndSubmit()).layout_ran);
    const edges = eng.core.getNode(id).?.style.borders();
    try testing.expectEqual(0, edges.left);
    try testing.expectEqual(4, edges.right);
    for (rec.lastBatch().items) |item| if (item == .text) {
        try testing.expectEqual(116, item.text.content_rect.w);
        return;
    };
    return error.MissingTextLayout;
}

test "gradient and shadow declarations are copied at enqueue and only republished when changed" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    var eng = try core.engine.Engine.init(alloc, .{ .w = 320, .h = 200 }, te.engine(), rec.sink());
    defer eng.deinit();
    var layers = [_]core.shadow.Layer{.{ .y = 8, .blur = 12 }};
    var stops: [2]core.gradient.Stop = undefined;
    try testing.expect(core.gradient.parse("linear-gradient(currentColor,transparent)", &stops) == 2);
    var style = core.ops.Style{ .gradients = &stops, .shadows = &layers, .text_color = .white };
    const id = try eng.ui.view(core.ops.ROOT_ID, style);
    stops[0].degrees = 90;
    layers[0].blur = 0;
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(12, eng.core.getNode(id).?.style.shadows[0].blur);
    try testing.expectEqual(180, eng.core.getNode(id).?.style.gradients[0].degrees);
    stops[0].degrees = 180;
    layers[0].blur = 12;
    style.opacity = 0.5;
    try eng.core.pushOp(.{ .set_style = .{ .id = id, .style = style } });
    const stats = try eng.commitAndSubmit();
    try testing.expect(!stats.layout_ran);
    try testing.expectEqual(1, stats.items_emitted);
    try testing.expect(rec.lastBatch().items[0].visual_style.shadows == null);
    try testing.expect(rec.lastBatch().items[0].visual_style.gradients == null);
    style.text_color = .black;
    try eng.core.pushOp(.{ .set_style = .{ .id = id, .style = style } });
    _ = try eng.commitAndSubmit();
    const updated = rec.lastBatch().items[0].visual_style.shadows.?;
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 255 }, &updated[0].rgba);
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 255 }, &rec.lastBatch().items[0].visual_style.gradients.?[0].rgba);
    style.gradients = &.{};
    style.shadows = &.{};
    try eng.core.pushOp(.{ .set_style = .{ .id = id, .style = style } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(0, rec.lastBatch().items[0].visual_style.shadows.?.len);
    try testing.expectEqual(0, rec.lastBatch().items[0].visual_style.gradients.?.len);
}

test "zIndex changes one native insertion without moving flex siblings or remeasuring text" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    var eng = try core.engine.Engine.init(alloc, .{ .w = 320, .h = 200 }, te.engine(), rec.sink());
    defer eng.deinit();

    for (2..5) |i| {
        const id: u32 = @intCast(i);
        try eng.core.pushOp(.{ .create = .{ .id = id, .tag = if (id == 3) .text else .view } });
        if (id == 3) try eng.core.pushOp(.{ .set_text = .{ .id = id, .text = "floating caption" } });
        if (id == 2) try eng.core.pushOp(.{ .set_style = .{ .id = id, .style = .{ .z_index = 5 } } });
        try eng.core.pushOp(.{ .insert = .{ .parent = 1, .child = id, .before = null } });
    }
    _ = try eng.commitAndSubmit();
    var inserts: u32 = 0;
    for (rec.lastBatch().items) |item| {
        if (item != .insert) continue;
        inserts += 1;
        try testing.expectEqual(inserts + 1, item.insert.child);
        try testing.expectEqual(@as(?u32, if (inserts == 1) null else 2), item.insert.before);
    }
    try testing.expectEqual(3, inserts);
    const Change = struct { id: u32, z: i32, before: ?u32 };
    for ([_]Change{
        .{ .id = 3, .z = 9, .before = null },
        .{ .id = 3, .z = 5, .before = null },
        .{ .id = 2, .z = -1, .before = 4 },
        .{ .id = 2, .z = 0, .before = 4 },
        .{ .id = 3, .z = 0, .before = 4 },
    }) |change| {
        try eng.core.pushOp(.{ .set_style = .{ .id = change.id, .style = .{ .z_index = change.z } } });
        const stats = try eng.commitAndSubmit();
        try testing.expect(!stats.layout_ran);
        try testing.expectEqual(0, stats.text_measures);
        try testing.expectEqual(1, stats.items_emitted);
        const item = rec.lastBatch().items[0].insert;
        try testing.expectEqual(change.id, item.child);
        try testing.expectEqual(change.before, item.before);
        try testing.expectEqualSlices(u32, &.{ 2, 3, 4 }, eng.core.getNode(1).?.children.items);
    }
    try testing.expectEqual(0, eng.core.getNode(1).?.ranked_children);

    try eng.core.pushOp(.{ .set_class = .{ .id = 2, .class_name = "z-20 z-auto" } });
    try eng.core.pushOp(.{ .set_class = .{ .id = 4, .class_name = "-z-10" } });
    try eng.core.pushOp(.{ .insert = .{ .parent = 2, .child = 4, .before = null } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(0, eng.core.getNode(1).?.ranked_children);
    try testing.expectEqual(1, eng.core.getNode(2).?.ranked_children);
    try eng.core.pushOp(.{ .delete = .{ .id = 4 } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(0, eng.core.getNode(2).?.ranked_children);
}

test "nested Text moves playback boundaries without child views, measuring or flex layout" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    var eng = try core.engine.Engine.init(alloc, .{ .w = 320, .h = 200 }, te.engine(), rec.sink());
    defer eng.deinit();
    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();
    const code = try tsx.compile(alloc,
        \\import { mount, Text, View, signal } from "nsh";
        \\const i = signal(2);
        \\const message = "🌸かき";
        \\mount(() => <View onPress={() => i.set(i() + 1)}>
        \\  <Text><Text>{message.slice(0,i())}</Text><Text class="opacity-50">{message.slice(i())}</Text></Text>
        \\</View>);
    );
    defer alloc.free(code);
    try qjs.evalModule("lyrics.js", code);
    _ = try eng.commitAndSubmit();
    const line = eng.core.getNode(3).?;
    try testing.expectEqualStrings("🌸かき", line.text_content);
    try testing.expectEqual(2, line.text_runs.len);
    try testing.expectEqual(2, line.text_runs[0].end);
    try testing.expectEqual(4, line.text_runs[1].end);
    try testing.expectEqual(@as(f32, 0.5), line.text_runs[1].color[3]);
    for (rec.lastBatch().items) |item| switch (item) {
        .create => |c| try testing.expect(c.tag != .span),
        .insert => |i| try testing.expect(i.parent != 3),
        else => {},
    };
    for (3..5) |end| {
        qjs.dispatchPress(.{ .id = 2 });
        const stats = try eng.commitAndSubmit();
        try testing.expectEqual(0, stats.text_measures);
        try testing.expect(!stats.layout_ran);
        try testing.expectEqual(1, stats.items_emitted);
        try testing.expectEqual(3, rec.lastBatch().items[0].text.id);
        try testing.expectEqual(end, eng.core.getNode(3).?.text_runs[0].end);
    }
}

test "described-by publishes only changed help and ignores detached regions" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    var eng = try core.engine.Engine.init(alloc, .{ .w = 320, .h = 200 }, te.engine(), rec.sink());
    defer eng.deinit();
    const root = core.ops.ROOT_ID;
    const field = try eng.ui.view(root, .{});
    const hint = try eng.ui.text(root, "Required", .{});
    try eng.core.pushOp(.{ .describe_by = .{ .id = field, .target = hint } });
    _ = try eng.commitAndSubmit();
    const expectHelp = struct {
        fn check(batch: *const core.mount.MountBatch, id: u32, expected: ?[]const u8) !void {
            var found = false;
            for (batch.items) |item| {
                if (item != .events or item.events.id != id) continue;
                try testing.expect(!found and expected != null);
                try testing.expectEqualStrings(expected.?, item.events.description.?);
                found = true;
            }
            try testing.expectEqual(expected != null, found);
        }
    }.check;
    try expectHelp(rec.lastBatch(), field, "Required");
    try eng.core.setDisplays("[]");
    try eng.core.pushOp(.{ .set_label = .{ .id = field, .kind = .description, .text = "Fallback" } });
    try eng.core.pushOp(.{ .set_label = .{ .id = hint, .text = "Required" } });
    _ = try eng.commitAndSubmit();
    try expectHelp(rec.lastBatch(), field, null);
    try eng.core.pushOp(.{ .remove = .{ .id = hint } });
    _ = try eng.commitAndSubmit();
    try expectHelp(rec.lastBatch(), field, "Fallback");
    try eng.core.pushOp(.{ .set_label = .{ .id = field, .kind = .hint, .text = "Continue" } });
    _ = try eng.commitAndSubmit();
    try expectHelp(rec.lastBatch(), field, "Fallback. Continue");
    try eng.core.pushOp(.{ .insert = .{ .parent = root, .child = hint } });
    _ = try eng.commitAndSubmit();
    try expectHelp(rec.lastBatch(), field, "Required. Continue");
    try eng.core.pushOp(.{ .set_label = .{ .id = field, .kind = .hint, .text = "Continue" } });
    _ = try eng.commitAndSubmit();
    try expectHelp(rec.lastBatch(), field, null);
    try eng.core.pushOp(.{ .set_label = .{ .id = field, .kind = .hint, .text = "" } });
    _ = try eng.commitAndSubmit();
    try expectHelp(rec.lastBatch(), field, "Required");
    try eng.core.pushOp(.{ .delete = .{ .id = field } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(0, eng.core.descriptions.count());
}

test "state styles: hover/focus/active/disabled precedence with zero relayout" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    const box = try eng.ui.view(core.ops.ROOT_ID, .{
        .width = .{ .px = 160 },
        .height = .{ .px = 40 },
        .bg = core.ops.Color.fromHex(0xFFFFFF, 1.0),
        .border_width = 1,
        .border_color = core.ops.Color.fromHex(0xCBD5E1, 1.0),
        .hover_style = .{
            .bg = core.ops.Color.fromHex(0xF1F5F9, 1.0),
            .border_color = core.ops.Color.fromHex(0x94A3B8, 1.0),
        },
        .focus_style = .{
            .border_color = core.ops.Color.fromHex(0x2563EB, 1.0),
            .opacity = 0.95,
        },
        .active_style = .{
            .bg = core.ops.Color.fromHex(0xDBEAFE, 1.0),
        },
        .disabled_style = .{
            .bg = core.ops.Color.fromHex(0xE2E8F0, 1.0),
            .opacity = 0.45,
        },
    });
    _ = try eng.commitAndSubmit();

    // Hover: no relayout, 1 visual_style item.
    const s_hover = try eng.stepEvent(.{ .hover = .{ .id = box, .entered = true } });
    try testing.expect(!s_hover.layout_ran);
    try testing.expectEqual(@as(usize, 1), s_hover.items_emitted);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0xF1F5F9, 1.0)));
    try testing.expect(rec.lastBatch().items[0].visual_style.style.border_color.?.eql(core.ops.Color.fromHex(0x94A3B8, 1.0)));

    // Focus overrides borderColor & opacity while keeping hover bg; still no relayout.
    const s_focus = try eng.stepEvent(.{ .focus = .{ .id = box, .focused = true } });
    try testing.expect(!s_focus.layout_ran);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.border_color.?.eql(core.ops.Color.fromHex(0x2563EB, 1.0)));
    try testing.expectEqual(@as(f32, 0.95), rec.lastBatch().items[0].visual_style.style.opacity);

    // Active overrides hover & focus bg; still no relayout.
    const s_active = try eng.stepEvent(.{ .press = .{ .id = box, .kind = .down } });
    try testing.expect(!s_active.layout_ran);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0xDBEAFE, 1.0)));

    // Disabled overrides all interaction states and updates MountItem.events.disabled; still no relayout.
    try eng.core.pushOp(.{ .set_disabled = .{ .id = box, .disabled = true } });
    const s_dis = try eng.commitAndSubmit();
    try testing.expect(!s_dis.layout_ran);
    var saw_dis_visual = false;
    var saw_dis_events = false;
    for (rec.lastBatch().items) |item| {
        if (item == .visual_style and item.visual_style.id == box) {
            try testing.expect(item.visual_style.style.bg.?.eql(core.ops.Color.fromHex(0xE2E8F0, 1.0)));
            try testing.expectEqual(@as(f32, 0.45), item.visual_style.style.opacity);
            saw_dis_visual = true;
        }
        if (item == .events and item.events.id == box) {
            try testing.expect(item.events.disabled);
            saw_dis_events = true;
        }
    }
    try testing.expect(saw_dis_visual and saw_dis_events);
}

test "tsx: strips interfaces/types and compiles JSX to nsh:rt" {
    const alloc = testing.allocator;
    const src =
        \\import { signal, View, Text } from "nsh";
        \\interface Props { title: string; }
        \\type Count = number;
        \\function Banner(props: Props) {
        \\  const count = signal<Count>(0);
        \\  return (
        \\    <View style={{ padding: 12 }}>
        \\      <Text>{props.title}: {count()}</Text>
        \\    </View>
        \\  );
        \\}
    ;
    const js_out = try tsx.compile(alloc, src);
    defer alloc.free(js_out);

    try testing.expect(std.mem.indexOf(u8, js_out, "import * as __rt from \"nsh:rt\";") != null);
    try testing.expect(std.mem.indexOf(u8, js_out, "interface Props") == null);
    try testing.expect(std.mem.indexOf(u8, js_out, "type Count") == null);
    try testing.expect(std.mem.indexOf(u8, js_out, "__rt.element(\"view\")") != null);
    try testing.expect(std.mem.indexOf(u8, js_out, "__rt.bindText(") != null);
}

test "tsx: full end-to-end TSX Counter + If + Input + state styles in QuickJS + Taffy" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 480, .h = 400 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();

    eng.attachScript(
        qjs,
        struct {
            fn onPress(ptr: ?*anyopaque, event: core.ops.Press) void {
                const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchPress(event);
            }
        }.onPress,
        struct {
            fn onInput(ptr: ?*anyopaque, id: core.ops.NodeId, txt: []const u8) void {
                const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchInputChange(id, txt);
            }
        }.onInput,
    );

    const tsx_src =
        \\import { mount, signal, View, Text, Input, If } from "nsh";
        \\function App() {
        \\  const count = signal<number>(0);
        \\  const name = signal<string>("Ada");
        \\  return (
        \\    <View style={{ flexDirection: "column", padding: 16, gap: 8 }}>
        \\      {/* Multi-line text must preserve the space before {count()} */}
        \\      <Text>
        \\        Count: {count()}
        \\      </Text>
        \\      <View
        \\        style={{ width: 80, height: 32, paddingHorizontal: 14, borderRadius: 8, backgroundColor: "#2563EB" }}
        \\        hoverStyle={{ backgroundColor: "#1D4ED8" }}
        \\        activeStyle={{ backgroundColor: "#1E40AF" }}
        \\        onPress={() => count.update((c: number) => c + 1)}
        \\      >
        \\        <Text>Inc</Text>
        \\      </View>
        \\      <View
        \\        style={{ width: 80, height: 32 }}
        \\        onPress={() => count.update((c: number) => c - 1)}
        \\      >
        \\        <Text>Dec</Text>
        \\      </View>
        \\      <If when={count() >= 3}>
        \\        <View style={{ padding: 8 }}>
        \\          <Text>Milestone!</Text>
        \\        </View>
        \\      </If>
        \\      <Input
        \\        style={{ height: 36 }}
        \\        focusStyle={{ borderColor: "#2563EB", borderWidth: 2 }}
        \\        maxLength={10}
        \\        value={name()}
        \\        onChange={(v: string) => name.set(v)}
        \\      />
        \\    </View>
        \\  );
        \\}
        \\mount(() => <App />);
    ;

    const js_code = try tsx.compile(alloc, tsx_src);
    defer alloc.free(js_code);
    try qjs.evalModule("App.tsx.js", js_code);

    _ = try eng.commitAndSubmit();
    // Node 2=root View, 3=Count Text, 4=Inc View, 5=Inc Text, 6=Dec View, 7=Dec Text, 8=If anchor, 9=Input
    try testing.expectEqualStrings("Count: 0", eng.core.getNode(3).?.text_content);
    // Base style of Inc View must NOT be clobbered by hoverStyle / activeStyle!
    const inc_node = eng.core.getNode(4).?;
    try testing.expect(inc_node.last_visual.?.bg.?.eql(core.ops.Color.fromHex(0x2563EB, 1.0)));
    try testing.expectEqual(@as(f32, 8), inc_node.last_visual.?.corner_radius);
    try testing.expectEqual(@as(f32, 14), inc_node.style.padding.left);
    try testing.expectEqual(@as(u32, 10), eng.core.getNode(9).?.input_max_length);
    const initial_children = eng.core.getNode(2).?.children.items.len;

    // Press Inc 3 times -> Count: 3 and <If> branch mounts!
    _ = try eng.stepEvent(.{ .press = .{ .id = 4 } });
    _ = try eng.stepEvent(.{ .press = .{ .id = 4 } });
    _ = try eng.stepEvent(.{ .press = .{ .id = 4 } });
    try testing.expectEqualStrings("Count: 3", eng.core.getNode(3).?.text_content);
    try testing.expectEqual(initial_children + 1, eng.core.getNode(2).?.children.items.len);

    // Press Dec -> Count: 2 and <If> branch unmounts cleanly (Delete emitted, owner disposed).
    _ = try eng.stepEvent(.{ .press = .{ .id = 6 } });
    try testing.expectEqualStrings("Count: 2", eng.core.getNode(3).?.text_content);
    try testing.expectEqual(initial_children, eng.core.getNode(2).?.children.items.len);
    var saw_delete = false;
    for (rec.lastBatch().items) |item| {
        if (item == .delete) saw_delete = true;
    }
    try testing.expect(saw_delete);

    // Hover Inc View & Focus Input -> native state styles with ZERO relayout, base corner_radius preserved!
    const h_stats = try eng.stepEvent(.{ .hover = .{ .id = 4, .entered = true } });
    try testing.expect(!h_stats.layout_ran);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0x1D4ED8, 1.0)));
    try testing.expectEqual(@as(f32, 8), rec.lastBatch().items[0].visual_style.style.corner_radius);

    // Unhover -> restores base #2563EB.
    const uh_stats = try eng.stepEvent(.{ .hover = .{ .id = 4, .entered = false } });
    try testing.expect(!uh_stats.layout_ran);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0x2563EB, 1.0)));

    const f_stats = try eng.stepEvent(.{ .focus = .{ .id = 9, .focused = true } });
    try testing.expect(!f_stats.layout_ran);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.border_color.?.eql(core.ops.Color.fromHex(0x2563EB, 1.0)));
}

test "quickjs: bytecode compile + eval roundtrip" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    const src =
        \\import { ROOT_ID, signal, effect, createView, createText, insert, setText, onPress } from "nsh";
        \\const n = signal(7);
        \\const v = createView();
        \\insert(ROOT_ID, v);
        \\const t = createText("");
        \\insert(v, t);
        \\effect(() => setText(t, "Val=" + n()));
        \\onPress(v, () => n.update((x) => x + 1));
    ;

    // 1. Compile to NSHB bytecode in a temporary VM.
    var bc: []u8 = undefined;
    {
        var eng_c = try core.engine.Engine.init(alloc, .{ .w = 200, .h = 100 }, mock_te.engine(), rec.sink());
        defer eng_c.deinit();
        var qjs_c = try js.quickjs.QuickJsRuntime.init(alloc, &eng_c.ui);
        defer qjs_c.deinit();
        bc = try qjs_c.compileModuleBytecode("bc_test.js", src);
    }
    defer alloc.free(bc);
    try testing.expect(bc.len > 8);
    try testing.expectEqualStrings("NSHB", bc[0..4]);

    // 2. Evaluate bytecode in a brand new VM & Engine.
    var eng = try core.engine.Engine.init(alloc, .{ .w = 200, .h = 100 }, mock_te.engine(), rec.sink());
    defer eng.deinit();
    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();
    eng.attachScript(
        qjs,
        struct {
            fn onPress(ptr: ?*anyopaque, event: core.ops.Press) void {
                const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
                r.dispatchPress(event);
            }
        }.onPress,
        struct {
            fn onInput(_: ?*anyopaque, _: core.ops.NodeId, _: []const u8) void {}
        }.onInput,
    );

    try qjs.evalBytecode(bc);
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("Val=7", eng.core.getNode(3).?.text_content);

    _ = try eng.stepEvent(.{ .press = .{ .id = 2 } });
    try testing.expectEqualStrings("Val=8", eng.core.getNode(3).?.text_content);
}

test "engine: a failed reload preserves state and a successful one replaces the tree atomically" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};

    const ReloadSink = struct {
        alloc: std.mem.Allocator,
        batches: std.ArrayList(core.mount.MountBatch) = .empty,

        fn deinit(self: *@This(), te: core.mount.TextEngine) void {
            for (self.batches.items) |*b| b.deinit(te);
            self.batches.deinit(self.alloc);
        }
        fn sink(self: *@This()) core.mount.MountSink {
            return .{ .ptr = self, .vtable = &.{ .desktop = true, .submit = submitImpl } };
        }
        fn submitImpl(ptr: *anyopaque, batch: core.mount.MountBatch) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.batches.append(self.alloc, batch) catch unreachable;
        }
    };

    var rsink = ReloadSink{ .alloc = alloc };
    defer rsink.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 300, .h = 200 }, mock_te.engine(), rsink.sink());
    defer eng.deinit();

    const Ctx = struct {
        alloc: std.mem.Allocator,
        fn onStart(ptr: *anyopaque, e: *core.engine.Engine) anyerror!?*anyopaque {
            const c: *@This() = @ptrCast(@alignCast(ptr));
            const qjs = try js.quickjs.QuickJsRuntime.init(c.alloc, &e.ui);
            errdefer qjs.deinit();
            qjs.sink = e.sink;
            try qjs.evalModule("v1.js",
                \\import { ROOT_ID, createText, insert, onPress, setText } from "nsh";
                \\import { showAlert } from "nsh:rt";
                \\showAlert(JSON.stringify({title:"old",actions:[{id:"ok",label:"OK",role:"default"}],sheet:false,cancelable:false}));
                \\const t = createText("v1");
                \\insert(ROOT_ID, t);
                \\let n = 0;
                \\onPress(t, () => setText(t, "n=" + ++n));
            );
            return qjs;
        }
        fn onReload(ptr: *anyopaque, e: *core.engine.Engine, code: []const u8) anyerror!?*anyopaque {
            const c: *@This() = @ptrCast(@alignCast(ptr));
            const qjs = try js.quickjs.QuickJsRuntime.init(c.alloc, &e.ui);
            errdefer qjs.deinit();
            qjs.sink = e.sink;
            try qjs.evalModule("v2.js", code);
            return qjs;
        }
        fn onPress(sp: *anyopaque, event: core.ops.Press) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.dispatchPress(event);
        }
        fn onInput(_: *anyopaque, _: core.ops.NodeId, _: []const u8) void {}
        fn onExit(sp: *anyopaque) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(sp));
            r.deinit();
        }
    };

    var ctx = Ctx{ .alloc = alloc };
    const hooks = core.engine.ScriptHooks{
        .init_ctx = &ctx,
        .on_thread_start = Ctx.onStart,
        .on_press = Ctx.onPress,
        .on_input = Ctx.onInput,
        .on_thread_exit = Ctx.onExit,
        .on_reload = Ctx.onReload,
    };
    try testing.expectError(error.EngineNotRunning, eng.reloadAndWait("", hooks, null));
    try eng.startThreadWithScript(hooks);
    defer eng.stopThread();

    eng.postSurfaceEvent(0, .{ .press = .{ .id = 2 } });
    eng.postReloadScriptCopy(
        \\import { ROOT_ID, createText, insert } from "nsh";
        \\import { showAlert } from "nsh:rt";
        \\showAlert(JSON.stringify({title:"failed",actions:[{id:"ok",label:"OK",role:"default"}],sheet:false,cancelable:false}));
        \\insert(ROOT_ID, createText("partial"));
        \\throw new Error("do not publish");
    );
    eng.postSurfaceEvent(0, .{ .press = .{ .id = 2 } });
    const Gate = struct {
        checked: usize = 0,
        fn verify(ptr: *anyopaque) !void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.checked += 1;
            if (self.checked == 1) return error.ChildFailed;
        }
    };
    var gate = Gate{};
    const ready = core.engine.BeforePublish{ .ptr = &gate, .run = Gate.verify };
    try testing.expectError(error.ChildFailed, eng.reloadAndWait(
        \\import { ROOT_ID, createText, insert } from "nsh";
        \\insert(ROOT_ID, createText("rejected by peer"));
    , hooks, ready));
    eng.postSurfaceEvent(0, .{ .press = .{ .id = 2 } });
    try eng.reloadAndWait(
        \\import { ROOT_ID, createText, insert, onPress, setText } from "nsh";
        \\import { showAlert } from "nsh:rt";
        \\showAlert(JSON.stringify({title:"new",actions:[{id:"ok",label:"OK",role:"default"}],sheet:false,cancelable:false}));
        \\const t = createText("v2");
        \\insert(ROOT_ID, t);
        \\let n = 0;
        \\onPress(t, () => setText(t, "new=" + ++n));
    , hooks, ready);
    try testing.expectEqual(2, gate.checked);
    eng.postSurfaceEvent(0, .{ .press = .{ .id = 2 } });
    eng.postSurfaceEvent(1, .{ .press = .{ .id = 2 } }); // failed candidate
    eng.postSurfaceEvent(2, .{ .press = .{ .id = 2 } });
    eng.postSurfaceEvent(3, .{ .press = .{ .id = 2 } });
    eng.stopThread();
    try testing.expectError(error.EngineNotRunning, eng.reloadAndWait("", hooks, null));

    var seen: usize = 0;
    var alerts: u64 = 0;
    const expected = [_][]const u8{ "v1", "n=1", "n=2", "n=3", "v2", "new=1" };
    for (rsink.batches.items) |batch| {
        // Outstanding promises belong to their VM. The failed candidate
        // must not publish its alert or steal the live generation's reply.
        for (batch.commands) |command| {
            try testing.expect(command.op == .alert);
            try testing.expectEqual(alerts * 3, batch.generation);
            try testing.expect(std.mem.indexOf(u8, command.value, if (alerts == 0) "\"old\"" else "\"new\"") != null);
            alerts += 1;
        }
        for (batch.items) |item| if (item == .text) {
            try testing.expect(seen < expected.len);
            try testing.expectEqualStrings(expected[seen], item.text.content);
            if (seen == 4) try testing.expect(batch.items[0] == .delete);
            seen += 1;
        };
    }
    try testing.expectEqual(expected.len, seen);
    try testing.expectEqual(2, alerts);
}

test "desktop: coalesce menu rebuilds and reject stale, duplicate or wrong-generation events" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 200, .h = 100 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalModule("menu.js",
        \\import { ROOT_ID, createText, insert, setText } from "nsh";
        \\import { publishMenu } from "nsh:rt";
        \\const t=createText("start");
        \\insert(ROOT_ID,t);
        \\let log="";
        \\globalThis.install=(name,kind=0) => publishMenu(name, tag => setText(t,log+=name+tag),kind);
        \\install("old");
    );
    _ = try eng.commitAndSubmit();
    const old = rec.lastBatch().commands[0].id;
    try rt.evalModule("replace.js",
        \\install("intermediate"); install("bar"); install("popup",1);
    );
    _ = try eng.commitAndSubmit();
    const commands = rec.lastBatch().commands;
    try testing.expectEqual(2, commands.len);
    try testing.expectEqualStrings("bar", commands[0].value);
    const bar = commands[0].id;
    const popup = commands[1].id;
    const choose = struct {
        fn post(engine: *core.engine.Engine, generation: u64, id: u64, tag: u32) void {
            engine.postSurfaceEvent(generation, .{ .desktop_reply = .{ .id = id, .menu = tag, .status = 1, .value = "" } });
        }
    }.post;
    choose(eng, eng.generation, old, 1);
    choose(eng, eng.generation + 1, bar, 2);
    choose(eng, eng.generation, bar, 3);
    choose(eng, eng.generation, popup, 4);
    choose(eng, eng.generation, popup, 5);
    choose(eng, eng.generation, bar, 6);
    try testing.expect(try eng.stepReady());
    try rt.checkCallbacks();
    try testing.expectEqualStrings("bar3popup4bar6", eng.core.getNode(2).?.text_content);
    try testing.expect(!rt.hasPendingNative());
    try testing.expect(!try eng.stepReady());
}

test "QuickJS: exceptions are consumed at the turn boundary and later presses still work" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 200, .h = 100 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalModule("recover.js",
        \\import { ROOT_ID, createText, insert, onPress, setText } from "nsh";
        \\const t=createText("Ready");
        \\insert(ROOT_ID,t);
        \\let n=0;
        \\onPress(t, () => {
        \\  if (++n===1) throw new Error("sync");
        \\  if (n===2) return Promise.resolve().then(() => { throw new Error("async"); });
        \\  Promise.reject(new Error("caught")).catch(() => setText(t, "Recovered"));
        \\});
    );
    _ = try eng.commitAndSubmit();
    for (0..2) |_| {
        rt.dispatchPress(.{ .id = 2 });
        try testing.expectError(error.JsCallbackFailed, rt.checkCallbacks());
    }
    rt.dispatchPress(.{ .id = 2 });
    try rt.checkCallbacks();
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("Recovered", eng.core.getNode(2).?.text_content);
}

test "tailwind: parses layout, spacing, colors, arbitrary hex, and state prefixes" {
    const p = core.tailwind.parse("flex-row items-center justify-between px-4 py-2 gap-3 rounded-lg bg-blue-600 hover:bg-blue-700 disabled:opacity-40 text-white text-sm font-bold border border-[#1E40AF]");
    try testing.expectEqual(core.ops.FlexDirection.row, p.style.flex_direction);
    try testing.expectEqual(core.ops.AlignItems.center, p.style.align_items);
    try testing.expectEqual(core.ops.JustifyContent.space_between, p.style.justify_content);
    try testing.expectEqual(@as(f32, 16), p.style.padding.left);
    try testing.expectEqual(@as(f32, 8), p.style.padding.top);
    try testing.expectEqual(@as(f32, 12), p.style.gap_w);
    try testing.expectEqual(@as(f32, 8), p.style.corner_radius);
    try testing.expect(p.style.bg.?.eql(core.ops.Color.fromHex(0x155DFC, 1.0)));
    try testing.expect(p.style.text_color.eql(core.ops.Color.white));
    try testing.expectEqual(@as(f32, 14), p.style.font_size);
    try testing.expectEqual(@as(f32, 20), p.style.paragraph.line_height);
    try testing.expect(p.style.font_bold);
    try testing.expectEqual(@as(f32, 1), p.style.border_width);
    try testing.expect(p.style.border_color.?.eql(core.ops.Color.fromHex(0x1E40AF, 1.0)));

    try testing.expect(p.states[0].?.bg.?.eql(core.ops.Color.fromHex(0x1447E6, 1.0)));
    try testing.expectEqual(@as(f32, 0.4), p.states[3].?.opacity.?);
}

test "tailwind: grouped ARIA outranks disabled regardless of class order" {
    const bit = core.tailwind.Variant.bit;
    const flags = (bit(.pressed) | bit(.disabled)) << 32;
    const classes = "group-aria-pressed:p-3 group-disabled:p-1 p-2";
    try testing.expectEqual(@as(f32, 12), core.tailwind.parseVariants(classes, &.{}, flags).style.padding.top);
    try testing.expectEqual(@as(f32, 4), core.tailwind.parseVariants(classes, &.{}, bit(.disabled) << 32).style.padding.top);
    try testing.expectEqual(@as(f32, 8), core.tailwind.parse(classes).style.padding.top);
}

test "tailwind: dark variants outrank later base tokens and combine with motion and hover" {
    const classes = "dark:bg-black bg-white dark:motion-reduce:p-4 hover:dark:bg-white hover:bg-black motion-safe:dark:focus:opacity-40";
    const light = core.tailwind.parse(classes);
    try testing.expect(light.uses_theme);
    try testing.expect(light.style.bg.?.eql(core.ops.Color.white));
    try testing.expect(light.states[2] == null);
    const dark = core.tailwind.parseWithTheme(classes, &.{ .dark = true });
    try testing.expect(dark.style.bg.?.eql(core.ops.Color.fromHex(0, 1.0)));
    try testing.expect(dark.states[0].?.bg.?.eql(core.ops.Color.white));
    try testing.expectEqual(@as(f32, 0.4), dark.states[2].?.opacity.?);
    const still = core.tailwind.parseWithTheme(classes, &.{ .dark = true, .reduce_motion = true });
    try testing.expectEqual(@as(f32, 16), still.style.padding.top);
    try testing.expect(still.states[2] == null);
    try testing.expect(!core.tailwind.parse("hover:bg-black bg-white").uses_theme);
}

test "tsx: class prop lowers natively with hover/disabled state prefixes" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();

    const tsx_src =
        \\import { mount, View, Text } from "nsh";
        \\function App() {
        \\  return (
        \\    <View class="px-4 py-2 rounded-lg bg-blue-600 hover:bg-blue-700" style={{ opacity: 0.9 }}>
        \\      <Text class="text-white font-bold">TW</Text>
        \\    </View>
        \\  );
        \\}
        \\mount(() => <App />);
    ;
    const js_code = try tsx.compile(alloc, tsx_src);
    defer alloc.free(js_code);
    try qjs.evalModule("tw.tsx.js", js_code);

    _ = try eng.commitAndSubmit();
    const box = eng.core.getNode(2).?;
    try testing.expectEqual(@as(f32, 16), box.style.padding.left);
    try testing.expectEqual(@as(f32, 8), box.last_visual.?.corner_radius);
    try testing.expectEqual(@as(f32, 0.9), box.last_visual.?.opacity);
    try testing.expect(box.last_visual.?.bg.?.eql(core.ops.Color.fromHex(0x155DFC, 1.0)));

    // Hover state from Tailwind `hover:bg-blue-700` applies with ZERO relayout.
    const hs = try eng.stepEvent(.{ .hover = .{ .id = 2, .entered = true } });
    try testing.expect(!hs.layout_ran);
    try testing.expect(rec.lastBatch().items[0].visual_style.style.bg.?.eql(core.ops.Color.fromHex(0x1447E6, 1.0)));
}

test "scroll: Taffy content_taffy_id computes unbounded content size" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 300, .h = 150 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    // Create a scroll container with fixed viewport height 100 and tall children (total 310px)
    try eng.core.pushOp(.{ .create = .{ .id = 2, .tag = .scroll } });
    try eng.core.pushOp(.{ .set_style = .{ .id = 2, .style = .{ .height = .{ .px = 100 }, .gap_h = 10 } } });
    try eng.core.pushOp(.{ .insert = .{ .parent = 1, .child = 2 } });

    var id: u32 = 3;
    while (id <= 6) : (id += 1) {
        try eng.core.pushOp(.{ .create = .{ .id = id, .tag = .view } });
        try eng.core.pushOp(.{ .set_style = .{ .id = id, .style = .{ .height = .{ .px = 70 } } } });
        try eng.core.pushOp(.{ .insert = .{ .parent = 2, .child = id } });
    }

    _ = try eng.commitAndSubmit();

    const scroll_node = eng.core.getNode(2).?;
    try testing.expect(scroll_node.scroll_content_taffy_id != null);
    try testing.expectEqual(@as(f32, 100), scroll_node.last_frame.?.h);
    // 4 * 70 + 3 * 10 = 310px content height
    try testing.expect(scroll_node.last_scroll_content_size != null);
    try testing.expectEqual(@as(f32, 310), scroll_node.last_scroll_content_size.?.h);
    try eng.core.pushOp(.{ .zoom = .{ .id = 2, .field = .maximum, .target = .{ .scale = 4 } } });
    try eng.core.pushOp(.{ .zoom = .{ .id = 2, .field = .to, .target = .{ .scale = 2, .x = 150, .y = 100 } } });
    const zoomed = try eng.commitAndSubmit();
    try testing.expect(!zoomed.layout_ran and zoomed.text_measures == 0);
    try testing.expectEqual(1, zoomed.items_emitted);
    const shown = rec.lastBatch().items[0].scroll_content_size.zoom.?;
    try testing.expectEqual(150, shown.y);
    var position: [6]f32 = undefined;
    try testing.expect(eng.core.measureFrame(4, &position));
    try testing.expectEqual(10, position[5]);
    try testing.expectEqual(70, position[3]);
}

test "tsx: Each keyed reconciliation reuses kept rows and disposes removed rows" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();

    const tsx_src =
        \\import { signal, mount, Scroll, View, Text, Each } from "nsh";
        \\const items = signal([
        \\  { id: "a", label: "Alpha" },
        \\  { id: "b", label: "Beta" },
        \\  { id: "c", label: "Gamma" },
        \\]);
        \\globalThis.__setItems = (next) => items.set(next);
        \\function App() {
        \\  return (
        \\    <Scroll>
        \\      <Each of={items()} key={(it) => it.id}>
        \\        {(it) => <View><Text>{it.label}</Text></View>}
        \\      </Each>
        \\    </Scroll>
        \\  );
        \\}
        \\mount(() => <App />);
    ;
    const js_code = try tsx.compile(alloc, tsx_src);
    defer alloc.free(js_code);
    try qjs.evalModule("each.tsx.js", js_code);

    _ = try eng.commitAndSubmit();
    // Scroll(2), anchor(3), rowA(4)+text(5), rowB(6)+text(7), rowC(8)+text(9)
    const scroll_node = eng.core.getNode(2).?;
    try testing.expectEqual(@as(usize, 4), scroll_node.children.items.len);
    const row_a_id = scroll_node.children.items[0];
    const row_b_id = scroll_node.children.items[1];
    const row_c_id = scroll_node.children.items[2];

    // Remove "b", reorder "c" before "a", and add "d" -> should reuse row_c_id and row_a_id, dispose row_b_id
    try qjs.evalModule("update.js", "__setItems([{ id: 'c', label: 'Gamma' }, { id: 'a', label: 'Alpha' }, { id: 'd', label: 'Delta' }]);");
    _ = try eng.commitAndSubmit();

    try testing.expect(eng.core.getNode(row_b_id) == null);
    const scroll_node_after = eng.core.getNode(2).?;
    try testing.expectEqual(@as(usize, 4), scroll_node_after.children.items.len);
    try testing.expectEqual(row_c_id, scroll_node_after.children.items[0]);
    try testing.expectEqual(row_a_id, scroll_node_after.children.items[1]);
    try testing.expect(scroll_node_after.children.items[2] > row_c_id);
}

test "tsx: virtualized List mounts O(viewport) nodes for 10000 items and recycles on scroll" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 250 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();
    eng.attachScript(qjs, struct {
        fn onPress(ptr: ?*anyopaque, event: core.ops.Press) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
            r.dispatchPress(event);
        }
        fn onInput(ptr: ?*anyopaque, id: core.ops.NodeId, txt: []const u8) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
            r.dispatchInputChange(id, txt);
        }
    }.onPress, struct {
        fn onInput(ptr: ?*anyopaque, id: core.ops.NodeId, txt: []const u8) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
            r.dispatchInputChange(id, txt);
        }
    }.onInput);
    eng.script_scroll_fn = struct {
        fn onScroll(ptr: ?*anyopaque, id: core.ops.NodeId, oy: f32, vh: f32) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
            r.dispatchScroll(id, oy, vh);
        }
    }.onScroll;
    eng.script_bind_list_fn = struct {
        fn onBind(ptr: ?*anyopaque, binds: []const core.list.CellBind) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
            r.bindListCells(binds);
        }
    }.onBind;

    const tsx_src =
        \\import { mount, List, View, Text } from "nsh";
        \\const rows = Array.from({ length: 10000 }, (_, i) => ({ id: i, title: `Row ${i}` }));
        \\function App() {
        \\  return (
        \\    <List class="flex-1" of={rows} itemHeight={50} overscan={2}>
        \\      {(r) => <View class="h-12"><Text>{r().title}</Text></View>}
        \\    </List>
        \\  );
        \\}
        \\mount(() => <App />);
    ;
    const js_code = try tsx.compile(alloc, tsx_src);
    defer alloc.free(js_code);
    try qjs.evalModule("list.tsx.js", js_code);

    const init_stats = try eng.commitAndSubmit();
    try testing.expect(init_stats.layout_ran);
    const list_node = eng.core.getNode(2).?;
    try testing.expectEqual(core.ops.Tag.list, list_node.tag);
    // Viewport 250 / 50 = 5 rows + 2 overscan = 7 cells (far less than 10000, and NO spacers).
    const ls = list_node.list_state.?;
    try testing.expectEqual(@as(usize, 7), ls.cells.items.len);
    const first_cell_id = ls.cells.items[0].node_id;
    try testing.expect(first_cell_id > 0);
    const nodes_after_init = eng.ui.next_id;

    // Scroll down to offsetY=5000 (row 100) with viewportH=200 -> window [98, 106) = 8 cells.
    // All 7 initial cells are recycled (only 1 new cell = 3 nodes added for top overscan).
    const scroll_stats = try eng.stepEvent(.{ .scroll = .{ .id = 2, .offset_y = 5000, .viewport_h = 200 } });
    try testing.expect(!scroll_stats.layout_ran);
    try testing.expect(scroll_stats.list_cell_layouts > 0);
    try testing.expect(eng.core.getNode(first_cell_id) != null);
    try testing.expectEqual(nodes_after_init + 3, eng.ui.next_id);

    // Subsequent scroll at steady-state pool size creates strictly ZERO new nodes.
    const nodes_steady = eng.ui.next_id;
    const scroll_stats_2 = try eng.stepEvent(.{ .scroll = .{ .id = 2, .offset_y = 6000, .viewport_h = 200 } });
    try testing.expect(!scroll_stats_2.layout_ran);
    try testing.expectEqual(nodes_steady, eng.ui.next_id);

    // Recycled cell frame must have transition_ms == 0 and y >= 5900
    var saw_recycled_frame = false;
    for (rec.lastBatch().items) |item| {
        if (item == .frame and item.frame.id == first_cell_id) {
            saw_recycled_frame = true;
            try testing.expectEqual(@as(u16, 0), item.frame.transition_ms);
            try testing.expect(item.frame.rect.y >= 5900);
        }
    }
    try testing.expect(saw_recycled_frame);
}

test "core: TextMeasureCache eliminates redundant text_engine.measure calls" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    // Create 10 identical text nodes; only the first should miss TextMeasureCache.
    var i: usize = 0;
    while (i < 10) : (i += 1) {
        _ = try eng.ui.text(core.ops.ROOT_ID, "Repeated label", .{ .font_size = 14 });
    }
    const stats = try eng.commitAndSubmit();
    try testing.expect(stats.text_measure_cache_hits >= 9);
    try testing.expect(stats.text_measures < 10);
}

test "core: List shrinks cleanly, hides spare cells, and leaks zero memory" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 250 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    var qjs = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer qjs.deinit();
    eng.attachScript(qjs, struct {
        fn onPress(_: ?*anyopaque, _: core.ops.Press) void {}
        fn onInput(_: ?*anyopaque, _: core.ops.NodeId, _: []const u8) void {}
    }.onPress, struct {
        fn onInput(_: ?*anyopaque, _: core.ops.NodeId, _: []const u8) void {}
    }.onInput);
    eng.script_bind_list_fn = struct {
        fn onBind(ptr: ?*anyopaque, binds: []const core.list.CellBind) void {
            const r: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr.?));
            r.bindListCells(binds);
        }
    }.onBind;

    const tsx_src =
        \\import { signal, mount, List, View, Text } from "nsh";
        \\const items = signal(Array.from({ length: 100 }, (_, i) => ({ title: `Item ${i}` })));
        \\globalThis.__shrink = () => items.set([{ title: "Only 0" }, { title: "Only 1" }]);
        \\function App() {
        \\  return (
        \\    <List class="flex-1" of={items()} itemHeight={50} overscan={2}>
        \\      {(r) => <View class="h-12"><Text>{r().title}</Text></View>}
        \\    </List>
        \\  );
        \\}
        \\mount(() => <App />);
    ;
    const js_code = try tsx.compile(alloc, tsx_src);
    defer alloc.free(js_code);
    try qjs.evalModule("shrink.tsx.js", js_code);
    _ = try eng.commitAndSubmit();

    try qjs.evalModule("do_shrink.js", "globalThis.__shrink();");
    _ = try eng.commitAndSubmit();

    var hidden_count: usize = 0;
    for (rec.lastBatch().items) |item| {
        if (item == .hidden and item.hidden.hidden) hidden_count += 1;
    }
    try testing.expect(hidden_count >= 5);
}

test "core: Overlay lays out to full viewport without affecting parent flow" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 500, .h = 400 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    try eng.core.pushOp(.{ .create = .{ .id = 2, .tag = .view } });
    try eng.core.pushOp(.{ .set_style = .{ .id = 2, .style = .{ .height = .{ .px = 60 } } } });
    try eng.core.pushOp(.{ .insert = .{ .parent = 1, .child = 2 } });

    try eng.core.pushOp(.{ .create = .{ .id = 3, .tag = .overlay } });
    try eng.core.pushOp(.{ .set_style = .{ .id = 3, .style = .{ .width = .{ .percent = 1.0 }, .height = .{ .percent = 1.0 } } } });
    try eng.core.pushOp(.{ .insert = .{ .parent = 1, .child = 3 } });

    try eng.core.pushOp(.{ .create = .{ .id = 4, .tag = .view } });
    try eng.core.pushOp(.{ .set_style = .{ .id = 4, .style = .{ .height = .{ .px = 40 } } } });
    try eng.core.pushOp(.{ .insert = .{ .parent = 1, .child = 4 } });

    _ = try eng.commitAndSubmit();

    // Sibling 4 should start right at y=60 (overlay 3 takes zero flow space), while overlay 3 is 500x400.
    try testing.expectEqual(@as(f32, 60), eng.core.getNode(4).?.last_frame.?.y);
    try testing.expectEqual(@as(f32, 500), eng.core.getNode(3).?.last_frame.?.w);
    try testing.expectEqual(@as(f32, 400), eng.core.getNode(3).?.last_frame.?.h);
}

test "core: Image op and Tailwind transition duration emit mount items" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), rec.sink());
    defer eng.deinit();

    try eng.core.pushOp(.{ .create = .{ .id = 2, .tag = .image } });
    try eng.core.pushOp(.{ .set_class = .{ .id = 2, .class_name = "w-8 h-8 transition duration-200" } });
    try eng.core.pushOp(.{ .set_image = .{ .id = 2, .src = "sf:sparkles", .fit = .cover } });
    try eng.core.pushOp(.{ .insert = .{ .parent = 1, .child = 2 } });

    _ = try eng.commitAndSubmit();

    const style = eng.core.getNode(2).?.style;
    try testing.expectEqual(@as(f32, 200), style.transition.duration);
    try testing.expectEqual(0x8f, style.transition.mask);
    // Tailwind transitions paint, not layout frames.
    try testing.expectEqual(0, style.transition_ms);
    var saw_image = false;
    var saw_transition = false;
    for (rec.lastBatch().items) |item| {
        if (item == .visual_style and item.visual_style.id == 2) {
            try testing.expectEqual(style.transition, item.visual_style.style.transition);
            saw_transition = true;
        }
        if (item == .image) {
            saw_image = true;
            try testing.expectEqualStrings("sf:sparkles", item.image.src);
            try testing.expectEqual(core.ops.ImageFit.cover, item.image.fit);
        }
    }
    try testing.expect(saw_image);
    try testing.expect(saw_transition);
}

test "engine: unconsumed MountBatches freed cleanly on shutdown without leaking" {
    const alloc = testing.allocator;
    var mock_te = core.mount.MockTextEngine{};

    const QueuedSink = struct {
        alloc: std.mem.Allocator,
        batches: std.ArrayList(core.mount.MountBatch) = .empty,

        fn sink(self: *@This()) core.mount.MountSink {
            return .{
                .ptr = self,
                .vtable = &.{ .submit = submit },
            };
        }

        fn submit(ptr: *anyopaque, batch: core.mount.MountBatch) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.batches.append(self.alloc, batch) catch {
                var m = batch;
                var te = core.mount.MockTextEngine{};
                m.deinit(te.engine());
            };
        }

        fn deinit(self: *@This(), te: core.mount.TextEngine) void {
            for (self.batches.items) |*b| {
                b.deinit(te);
            }
            self.batches.deinit(self.alloc);
        }
    };

    var qsink = QueuedSink{ .alloc = alloc };
    defer qsink.deinit(mock_te.engine());

    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, mock_te.engine(), qsink.sink());
    defer eng.deinit();

    const txt = try eng.ui.text(core.ops.ROOT_ID, "Leak regression check", .{});
    _ = try eng.commitAndSubmit();
    try eng.ui.setText(txt, "Updated text payload");
    _ = try eng.commitAndSubmit();

    try testing.expectEqual(@as(usize, 2), qsink.batches.items.len);
}

test "project: nested imports, re-exports and shared signals survive removing all source files" {
    const alloc = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "ui");
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data =
        \\import { mount } from "nsh";
        \\import { Counter } from "./ui";
        \\import { count } from "./state";
        \\mount(() => <Counter value={count()} />);
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "ui/index.ts", .data =
        \\export { Counter } from "./Counter";
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "ui/Counter.tsx", .data =
        \\import { View, Text } from "nsh";
        \\import { count } from "../state.ts";
        \\import { label } from "../format.js";
        \\export interface Props { value: number }
        \\export function Counter(props: Props) {
        \\  function increment(by: number) { count.set(count() + by); }
        \\  return <View onPress={() => increment(1)}><Text style={{ fontSize: props.value }}>{label(props.value)}</Text></View>;
        \\}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "state.ts", .data =
        \\import { signal } from "nsh";
        \\export const count = signal<number>(2);
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "format.js", .data =
        \\import { normalize } from "path";
        \\export const label = n => "Count " + n;
        \\if (!label.toString().includes("Count ")) throw Error("lost user source");
        \\if (!normalize.toString().includes("[native code]")) throw Error("embedded function source");
        \\let stack;
        \\try { normalize(null); } catch (e) { stack = e.stack; }
        \\if (!/path:\d+/.test(stack)) throw Error("lost embedded stack locations");
    });
    const entry = try tmp.dir.realPathFileAlloc(io, "App.tsx", alloc);
    defer alloc.free(entry);
    var watch = js.project.Watch{ .alloc = alloc };
    defer watch.deinit();
    const bytes = try js.project.compile(alloc, io, entry, true, &watch);
    defer alloc.free(bytes);
    try testing.expect(js.project.isProject(bytes));
    try testing.expect(!watch.changed(io));
    try tmp.dir.deleteFile(io, "format.js");
    try testing.expect(watch.changed(io));
    try tmp.dir.deleteTree(io, "ui");
    try tmp.dir.deleteFile(io, "state.ts");
    try tmp.dir.deleteFile(io, "App.tsx");

    var mock_te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock_te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 120 }, mock_te.engine(), rec.sink());
    defer eng.deinit();
    const runtime = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer runtime.deinit();
    try testing.expectError(error.InvalidArchive, runtime.evalBytecode(bytes[0 .. bytes.len - 1]));
    try runtime.evalBytecode(bytes);
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("Count 2", eng.core.getNode(3).?.text_content);
    const next_id = eng.ui.next_id;
    runtime.dispatchPress(.{ .id = 2 });
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("Count 3", eng.core.getNode(3).?.text_content);
    try testing.expectEqual(@as(f32, 3), eng.core.getNode(3).?.style.font_size);
    try testing.expectEqual(next_id, eng.ui.next_id);
}

test "project: watch finds new dependencies after an unresolved import and drops old ones" {
    const alloc = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "App.js", .data = "import './more';" });
    const entry = try tmp.dir.realPathFileAlloc(io, "App.js", alloc);
    defer alloc.free(entry);
    var watch = js.project.Watch{ .alloc = alloc };
    defer watch.deinit();
    var report = core.diagnostic.Report{};
    try testing.expectError(error.FileNotFound, js.project.build(alloc, io, entry, false, &watch, null, &report));
    try testing.expect(std.mem.indexOf(u8, report.text(), "App.js:1:9") != null);
    try testing.expect(!watch.changed(io));
    try tmp.dir.writeFile(io, .{ .sub_path = "more.js", .data = "export const ok = true;" });
    try testing.expect(watch.changed(io));
    const bytes = try js.project.compile(alloc, io, entry, false, &watch);
    defer alloc.free(bytes);
    try testing.expect(js.project.isProject(bytes));
    try tmp.dir.writeFile(io, .{ .sub_path = "App.js", .data = "// import './more';" });
    const single = try js.project.compile(alloc, io, entry, false, &watch);
    defer alloc.free(single);
    try testing.expectEqualStrings("NSHB\x01\x00\x00\x00", single[0..8]);
    try tmp.dir.deleteFile(io, "more.js");
    try testing.expect(!watch.changed(io));
}

test "project: reject imports outside the entry tree and unsupported packages" {
    const alloc = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "App.js", .data = "import '../outside';" });
    const entry = try tmp.dir.realPathFileAlloc(io, "App.js", alloc);
    defer alloc.free(entry);
    try testing.expectError(error.OutsideProject, js.project.compile(alloc, io, entry, false, null));
    try tmp.dir.writeFile(io, .{ .sub_path = "App.js", .data = "import 'unknown';" });
    try testing.expectError(error.UnsupportedModule, js.project.compile(alloc, io, entry, false, null));
}

test "reactive: computed stabilizes before consumers and reads pending values in a batch" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 200, .h = 80 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalModule("computed.js",
        \\import { signal, computed, effect, batch, untracked, insert, createText, setText, ROOT_ID } from 'nsh';
        \\const n = signal(1), unrelated = signal(0);
        \\const prevs = [], seen = [], parityLog = [];
        \\const double = computed(prev => { prevs.push(String(prev)); return n() * 2; });
        \\const sum = computed(() => double() + n());
        \\const parity = computed(() => n() % 2);
        \\effect(() => parityLog.push(parity()));
        \\effect(() => {
        \\  untracked(() => unrelated());
        \\  seen.push(n() + "/" + sum());
        \\});
        \\unrelated.set(55);
        \\batch(() => { n.set(2); n.set(3); });
        \\const inside = batch(() => { n.set(4); return sum(); });
        \\n.set(4);
        \\const t = createText("");
        \\insert(ROOT_ID, t);
        \\setText(t, [prevs, seen, parityLog, inside, typeof double.set].join("|"));
    );
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("undefined,2,6|1/3,3/9,4/12|1,0|12|undefined", eng.core.getNode(2).?.text_content);
}

test "reactive: cleanup follows effects and conditional owners and ignores incidental reads" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 200, .h = 80 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(alloc,
        \\import { signal, effect, cleanup, onCleanup, Text, View, If, mount } from "nsh";
        \\const n = signal(0), show = signal(true), other = signal(0), log = [];
        \\function Child() {
        \\  cleanup(() => log.push("unmount"));
        \\  effect(() => {
        \\    const value = n();
        \\    log.push("run" + value);
        \\    onCleanup(() => { other(); log.push("first" + value); });
        \\    cleanup(() => log.push("last" + value));
        \\  });
        \\  return <Text>child</Text>;
        \\}
        \\mount(() => <View><If when={show()}><Child /></If><Text>{log.join(",")}</Text></View>);
        \\n.set(1);
        \\other.set(1);
        \\show.set(false);
        \\n.set(2);
        \\other.set(2);
        \\import { createText, insert, ROOT_ID } from "nsh";
        \\insert(ROOT_ID, createText(log.join(",")));
    );
    defer alloc.free(code);
    try rt.evalModule("cleanup.js", code);
    _ = try eng.commitAndSubmit();
    const last = eng.ui.next_id - 1;
    try testing.expectEqualStrings("run0,last0,first0,run1,last1,first1,unmount", eng.core.getNode(last).?.text_content);
}

test "tsx: context providers shadow, restore and retain scopes for events and effects" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 320 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(alloc,
        \\import { context, signal, mount, Text, View } from "nsh";
        \\const Theme = context("default"), Size = context(12), name = signal("light"), hit = signal("");
        \\function Label() { return <Text>{Theme()}-{Size()}</Text>; }
        \\mount(() => (
        \\  <View>
        \\    <Theme.Provider value={name()}>
        \\      <Size.Provider value={18}>
        \\        <Theme.Provider value={Theme() + "-inner"}>
        \\          <View onPress={() => { hit.set(Theme()); name.set("dark"); }}><Label /></View>
        \\        </Theme.Provider>
        \\        <Label />
        \\      </Size.Provider>
        \\    </Theme.Provider>
        \\    <Label />
        \\    <Text>{hit()}</Text>
        \\  </View>
        \\));
    );
    defer alloc.free(code);
    try rt.evalModule("contexts.js", code);
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("light-inner-18", eng.core.getNode(4).?.text_content);
    try testing.expectEqualStrings("light-18", eng.core.getNode(5).?.text_content);
    try testing.expectEqualStrings("default-12", eng.core.getNode(6).?.text_content);
    rt.dispatchPress(.{ .id = 3 });
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("dark-inner-18", eng.core.getNode(4).?.text_content);
    try testing.expectEqualStrings("dark-18", eng.core.getNode(5).?.text_content);
    try testing.expectEqualStrings("default-12", eng.core.getNode(6).?.text_content);
    try testing.expectEqualStrings("light-inner", eng.core.getNode(7).?.text_content);
}

test "tsx: callback refs receive only mounted nodes and signals clear only their own mount" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 320 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(alloc,
        \\import { signal, mount, Text, Input, View, If, insert, createText, ROOT_ID } from "nsh";
        \\const showA = signal(true), showB = signal(false);
        \\const field = signal(null), refs = { field }, log = [];
        \\mount(() => (
        \\  <View>
        \\    <If when={showA()}>
        \\      <View ref={node => log.push(node ? "mounted" : "removed")}>
        \\        <Input ref={refs.field} />
        \\      </View>
        \\    </If>
        \\    <If when={showB()}><Text ref={field}>B</Text></If>
        \\  </View>
        \\));
        \\const first = field().id;
        \\showB.set(true);
        \\const second = field().id;
        \\showA.set(false);
        \\log.push(first !== second && field().id === second);
        \\showB.set(false);
        \\log.push(field() === null);
        \\insert(ROOT_ID, createText(log.join(",")));
    );
    defer alloc.free(code);
    try rt.evalModule("refs.js", code);
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("mounted,true,true", eng.core.getNode(eng.ui.next_id - 1).?.text_content);
}

test "source anchors preserve reactive JSX output and point into the original file" {
    const src =
        \\interface Data { name: string }
        \\const page = <View style={data.style}>
        \\  <Text>{data.name}</Text>
        \\</View>;
    ;
    const alloc = testing.allocator;
    const plain = try tsx.compile(alloc, src);
    defer alloc.free(plain);
    var offset: usize = 0;
    var anchors: std.ArrayList(core.diagnostic.Anchor) = .empty;
    defer anchors.deinit(alloc);
    const mapped = try tsx.compileLocated(alloc, src, &offset, &anchors);
    defer alloc.free(mapped);
    try testing.expectEqualStrings(plain, mapped);
    try testing.expect(anchors.items.len > 0);
    var sources = core.diagnostic.Sources{};
    defer sources.deinit(alloc);
    try sources.put(alloc, "App.tsx", src, true, anchors.items);
    var report = core.diagnostic.Report{};
    report.exception("Error: failed\n    at test (App.tsx:3:7)\n    at other (unknown.js:1:2)", &sources);
    try testing.expect(std.mem.indexOf(u8, report.text(), "App.tsx:2:7") != null);
    try testing.expect(std.mem.indexOf(u8, report.text(), "unknown.js:1:2") != null);
}

test "module diagnostics skip commented, type-only and unrelated specifiers" {
    const src =
        \\// import './missing';
        \\import type { T } from './missing';
        \\const example = "from './missing'";
        \\export { name } from /* foo */
        \\  './missing';
    ;
    try testing.expectEqual(std.mem.lastIndexOf(u8, src, "./missing"), tsx.importOffset(src, "./missing"));
    try testing.expect(tsx.importOffset(src, "./other") == null);
}

test "diagnostics bound large code excerpts on a UTF-8 boundary" {
    var report = core.diagnostic.Report{};
    var line: [9000]u8 = undefined;
    for (0..3000) |i| @memcpy(line[i * 3 ..][0..3], "文");
    report.append("X{s}", .{&line});
    report.append("more", .{});
    try testing.expect(report.truncated);
    try testing.expect(std.unicode.utf8ValidateSlice(report.text()));
    try testing.expect(std.mem.endsWith(u8, report.text(), "..."));
}

test "archive compiler reconstructs TSX locations on QuickJS syntax errors" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const alloc = testing.allocator;
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data = "interface Data { value: number }\nconst value = ;" });
    const entry = try tmp.dir.realPathFileAlloc(io, "App.tsx", alloc);
    defer alloc.free(entry);
    var report = core.diagnostic.Report{};
    try testing.expectError(error.JsCompileFailed, js.project.build(alloc, io, entry, true, null, null, &report));
    try testing.expect(std.mem.indexOf(u8, report.text(), "App.tsx:2:15") != null);
}

test "tsx: local components shadow host tags and structural helpers" {
    const src =
        \\import { Text as NativeText } from "nsh";
        \\function List() { return <NativeText>Index</NativeText> }
        \\const Text = () => <List/>;
        \\export default function App() { return <View><Text/><List/></View> }
    ;
    const code = try tsx.compile(testing.allocator, src);
    defer testing.allocator.free(code);
    try testing.expectEqual(2, std.mem.count(u8, code, "__rt.component(List,"));
    try testing.expectEqual(1, std.mem.count(u8, code, "__rt.component(Text,"));
    try testing.expect(std.mem.indexOf(u8, code, "__rt.list(") == null);
}

test "tsx: type erasure respects ternaries, object fields, aliases and nested typed callbacks" {
    const src =
        \\import { type Model } from "./no-runtime";
        \\import { type Style, View as Box } from "nsh";
        \\import * as UI from "nsh";
        \\export { Box as Panel, type Model };
        \\const f = <T,>(x: T): T => x;
        \\const chosen = f({ x: 1, y: 2 } as const);
        \\function App() {
        \\  const format: (n: number) => string = (n: number) => n ? "yes" : "no";
        \\  const style = { width: 40 } satisfies Style;
        \\  return <Box style={style}><UI.Text>{format(chosen.y)}</UI.Text></Box>;
        \\}
    ;
    const code = try tsx.compile(testing.allocator, src);
    defer testing.allocator.free(code);
    for ([_][]const u8{ "Model", "./no-runtime", "type Style", "as const", "satisfies", ": number", "<T," }) |removed|
        try testing.expect(std.mem.indexOf(u8, code, removed) == null);
    for ([_][]const u8{ "View as Box", "* as UI from", "Box as Panel", "x: 1, y: 2", "n ? \"yes\" : \"no\"", "__rt.element(\"view\")", "__rt.element(\"text\")" }) |kept|
        try testing.expect(std.mem.indexOf(u8, code, kept) != null);
}

test "tsx: fragments keep sibling order, skip wrappers and defer unused children" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 360, .h = 200 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(alloc,
        \\import { mount, View, Text, If as Show, signal } from "nsh";
        \\const show = signal(true);
        \\function Discard(props: {children: JSX.Element}) { return <></>; }
        \\function Unused() { throw new Error("eager child"); }
        \\mount(() => <>
        \\  <Discard><Unused /></Discard>
        \\  <View onPress={() => show.set(false)}>
        \\    <><Text>A</Text><>{/* nothing */}</></>
        \\    <Show when={show()} else={<><Text>E</Text><Text>F</Text></>}>
        \\      <><Text>B</Text><Text>C</Text></>
        \\    </Show>
        \\    <Text>D</Text>
        \\  </View>
        \\  <Text>Tail</Text>
        \\</>);
    );
    defer alloc.free(code);
    try rt.evalModule("fragments.js", code);
    _ = try eng.commitAndSubmit();
    const roots = eng.core.getNode(core.ops.ROOT_ID).?.children.items;
    try testing.expectEqual(2, roots.len);
    try testing.expectEqualStrings("Tail", eng.core.getNode(roots[1]).?.text_content);
    for ([_][]const u8{ "ABCD", "AEFD" }, 0..) |expected, i| {
        if (i > 0) {
            rt.dispatchPress(.{ .id = roots[0] });
            _ = try eng.commitAndSubmit();
        }
        try rt.checkCallbacks();
        var seen: usize = 0;
        const children = eng.core.getNode(roots[0]).?.children.items;
        try testing.expectEqual(5, children.len); // four texts and the conditional anchor
        for (children) |id| {
            const node = eng.core.getNode(id).?;
            if (node.style.display == .none) continue;
            try testing.expectEqualStrings(expected[seen..][0..1], node.text_content);
            seen += 1;
        }
        try testing.expectEqual(expected.len, seen);
    }
    try testing.expectError(error.MismatchedClosingTag, tsx.compile(alloc, "const x = <><Text /></View>;"));
    try testing.expectError(error.InvalidSyntax, tsx.compile(alloc, "const x = <View><If ? /></View>;"));
}

test "tsx: split and spread keep live getters, override lazily and update one binding" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 320, .h = 160 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(alloc,
        \\import { signal, mount, split, View, Text } from "nsh";
        \\const n = signal(1);
        \\const width = signal(40);
        \\const ref = signal(null);
        \\const sym = Symbol("id");
        \\const base = Object.freeze({
        \\  [sym]: 7,
        \\  get label() { throw new Error("overwritten getter read"); },
        \\  get style() { return { width: width() }; },
        \\  onPress: () => n.update(v => v + 1)
        \\});
        \\let mounts = 0;
        \\function Row(props) {
        \\  const [own, rest] = split(props, ["label", sym]);
        \\  if (own[sym] !== 7 || sym in rest || "label" in rest) throw Error("partition");
        \\  mounts++;
        \\  return <View {...rest} ref={ref}><Text>{own.label}:{mounts}</Text></View>;
        \\}
        \\mount(() => <Row {...base} label={n()} />);
        \\if (ref()?.id !== 2) throw Error("ref");
        \\for (const fail of [
        \\  () => split(new Proxy({}, {ownKeys(){ throw Error("proxy"); }}), []),
        \\  () => split({}, [{toString(){ throw Error("key"); }}]),
        \\]) {
        \\  let caught = false;
        \\  try { fail(); } catch { caught = true; }
        \\  if (!caught) throw Error("lost exception");
        \\}
        \\width.set(90);
    );
    defer alloc.free(code);
    try rt.evalModule("props.js", code);
    _ = try eng.commitAndSubmit();
    try rt.checkCallbacks();
    try testing.expectEqual(@as(f32, 90), eng.core.getNode(2).?.style.width.px);
    try testing.expectEqualStrings("1:1", eng.core.getNode(3).?.text_content);
    rt.dispatchPress(.{ .id = 2 });
    const stats = try eng.commitAndSubmit();
    try rt.checkCallbacks();
    try testing.expectEqual(1, stats.ops_applied);
    try testing.expectEqualStrings("2:1", eng.core.getNode(3).?.text_content);
    try testing.expectEqual(4, eng.ui.next_id);
}

test "tsx: direct host attributes bypass spread helpers" {
    const code = try tsx.compile(testing.allocator, "const x = <View class=\"p-1\" disabled={flag()} />;");
    defer testing.allocator.free(code);
    try testing.expect(std.mem.indexOf(u8, code, "__rt.spread") == null);
    try testing.expect(std.mem.indexOf(u8, code, "__rt.merge") == null);
    try testing.expect(std.mem.indexOf(u8, code, "__rt.bindProp") != null);
    try testing.expectError(error.InvalidSyntax, tsx.compile(testing.allocator, "const x = <View {...} />;"));
}

test "tsx: later variable declarations erase annotations at the right nesting depth" {
    const code = try tsx.compile(testing.allocator,
        \\let first!: A, second!: Map<string, B>, third: C;
        \\const handler = () => { let x: T, y!: T; return { let: 1, other: x }; }, last: boolean = false;
        \\for (let i: number = 0, j: number = 2; i < j; i++) use(i, j);
        \\const obj = { a: 1, b: flag ? c : d }, [n,m]: [number,number] = get();
    );
    defer testing.allocator.free(code);
    for ([_][]const u8{ "first, second, third;", "let x, y;", "{ let: 1, other: x }", "last", "i < j", "b: flag ? c : d", "[n,m]" }) |part|
        try testing.expect(std.mem.indexOf(u8, code, part) != null);
    try testing.expect(std.mem.indexOfScalar(u8, code, '!') == null);
    try testing.expect(std.mem.count(u8, code, ":") == 6); // nsh:rt, four properties and the ternary
}

test "tsx: assertions erase only in value and declaration positions" {
    const code = try tsx.compile(testing.allocator,
        \\let a!: { value: string };
        \\class Holder { field!: string; }
        \\const f = (flag: boolean) => flag ? a!.value! : get()![0]!;
        \\const x = f!(!!a) !== "!" && a != null;
        \\const literal = /wow![!]/;
        \\if (flag) !run();
        \\function negate() { return !true; }
        \\x /* comment */
        \\!next();
    );
    defer testing.allocator.free(code);
    for ([_][]const u8{ "let a;", "field;", "flag ? a.value : get()[0];", "f(!!a) !== \"!\" && a != null", "/wow![!]/", "if (flag) !run()", "return !true", "\n!next()" }) |part|
        try testing.expect(std.mem.indexOf(u8, code, part) != null);
}

test "tsx: block type declarations keep closing braces and runtime type keys" {
    const code = try tsx.compile(testing.allocator,
        \\function test() {
        \\  type Pair<T> = { left: T; right: T };
        \\  interface Fields extends Pair<number> { type: string }
        \\  const obj = { type : "note", interface : 4 };
        \\  if (obj.type) { type Hidden = string }
        \\  return () => { type Options = { id: number }; return obj.type; };
        \\}
    );
    defer testing.allocator.free(code);
    for ([_][]const u8{ "Pair", "Fields", "Hidden", "Options" }) |name|
        try testing.expect(std.mem.indexOf(u8, code, name) == null);
    for ([_][]const u8{ "type : \"note\"", "interface : 4", "if (obj.type) { }", "return obj.type;" }) |part|
        try testing.expect(std.mem.indexOf(u8, code, part) != null);
}

test "tsx: erase the TypeScript receiver without erasing runtime this" {
    const code = try tsx.compile(testing.allocator,
        \\function f(this: Map<string, number>,...xs: number[]) { return call(this, xs); }
        \\const g = function(this: unknown) { return this; };
        \\class A { run(this /* self */: A,{id}: Item) { return this.next(id); } }
    );
    defer testing.allocator.free(code);
    for ([_][]const u8{ "f(...xs)", "call(this, xs)", "function() { return this;", "run({id})", "this.next(id)" }) |part|
        try testing.expect(std.mem.indexOf(u8, code, part) != null);
}

test "tsx: nested type arguments and rest annotations preserve spreads and comparisons" {
    const code = try tsx.compile(testing.allocator,
        \\const f = <T extends { a: string; b: number },>(...args: T[]) => args;
        \\const a = f<{ a: ">"; b: number /* } > */ }>(...items);
        \\const b = g?.<Map<string, (x: T) => Array<T>>>(arg);
        \\const c = pick<"a>b" | "c/d", /* > */ Record<string, T>>(obj);
        \\const d = (n: number, ...rest: [string, ...number[]]) => ({...obj, n, rest});
        \\const e = x < y && z > 0 ? [...items] : [];
    );
    defer testing.allocator.free(code);
    for ([_][]const u8{ "f = (...args) => args", "f(...items)", "g?.(arg)", "pick(obj)", "(n, ...rest) => ({...obj, n, rest})", "x < y && z > 0 ? [...items] : []" }) |part|
        try testing.expect(std.mem.indexOf(u8, code, part) != null);
}

test "QuickJS: templates validate before creating nodes and clone decoded props with fresh identity" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 320 }, te.engine(), rec.sink());
    defer eng.deinit();
    eng.core.test_ids = .empty;
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalModule("template.js",
        \\import { template, clone } from "nsh:rt";
        \\import { ROOT_ID, insert, setText } from "nsh";
        \\const tooDeep = Array(65).fill([1,null]).flat().concat(["leaf",null]);
        \\for (const input of [[], [1,null], [0,null,0,null], ["x",[2,"a",2,"b"]],
        \\                     [0,[1,{}],0,null], ["x",[0,1]], tooDeep]) {
        \\  try { template(input); throw Error("bad template accepted"); }
        \\  catch (err) { if (!(err instanceof TypeError)) throw err; }
        \\}
        \\try { clone({}); throw Error("bad handle accepted"); }
        \\catch (err) { if (!(err instanceof TypeError)) throw err; }
        \\const style = {padding: 9};
        \\const source = [1,[1,style,2,"rounded-lg",3,"box",4,true],"Hello 🌎",null];
        \\const tpl = template(source);
        \\style.padding = 11;
        \\source[2] = "changed";
        \\const a = clone(tpl), b = clone(tpl);
        \\insert(ROOT_ID, a);
        \\insert(ROOT_ID, b);
        \\setText(a + 1, "first");
    );
    try testing.expectEqual(@as(usize, 5), eng.core.pending_ops.items.len);
    const first = eng.core.pending_ops.items[0].create_template;
    const second = eng.core.pending_ops.items[1].create_template;
    try testing.expect(first.template == second.template);
    try testing.expectEqual(first.id + 2, second.id);
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(@as(u32, 6), eng.ui.next_id);
    for ([_]u32{ 2, 4 }) |id| {
        const node = eng.core.getNode(id).?;
        try testing.expectEqual(@as(f32, 9), node.style.padding.left);
        try testing.expect(node.last_disabled);
        try testing.expectEqualStrings("box", eng.core.test_ids.?.get(id).?);
    }
    try testing.expectEqualStrings("first", eng.core.getNode(3).?.text_content);
    try testing.expectEqualStrings("Hello 🌎", eng.core.getNode(5).?.text_content);
}

test "tsx: static template deduplication, dynamic boundaries and source positions" {
    const src =
        \\import { View as Box, Text } from "nsh";
        \\const one = <Box><Box/><Text style={{
        \\  fontSize: 12, hoverStyle: { opacity: 0.5 }
        \\}}>hello &amp; goodbye</Text></Box>;
        \\const two = <Box><Box/><Text style={{
        \\  fontSize: 12, hoverStyle: { opacity: 0.5 }
        \\}}>hello &amp; goodbye</Text></Box>;
        \\const page = <Box onPress={click}><Text>{count()}</Text></Box>;
        \\const events = <Box onPress={ready() ? click : undefined} onBlur={() => click()} />;
    ;
    const alloc = testing.allocator;
    const plain = try tsx.compile(alloc, src);
    defer alloc.free(plain);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, plain, "__rt.template("));
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, plain, "__rt.clone(__nsh_t0)"));
    try testing.expect(std.mem.indexOf(u8, plain, "hello & goodbye") != null);
    try testing.expect(std.mem.indexOf(u8, plain, "__rt.bindText") != null);
    var offset: usize = 0;
    var anchors: std.ArrayList(core.diagnostic.Anchor) = .empty;
    defer anchors.deinit(alloc);
    const mapped = try tsx.compileLocated(alloc, src, &offset, &anchors);
    defer alloc.free(mapped);
    try testing.expectEqualStrings(plain, mapped);
    try testing.expectEqual(1, std.mem.count(u8, mapped, "__rt.bindProp("));
    try testing.expect(std.mem.indexOf(u8, mapped, "\"onPress\", () => (ready() ? click : undefined)") != null);
    const at = std.mem.indexOf(u8, mapped, "count()").?;
    const line = std.mem.countScalar(u8, mapped[0..at], '\n') + 1;
    for (anchors.items) |anchor| {
        if (anchor.original != std.mem.indexOf(u8, src, "count()").?) continue;
        try testing.expectEqual(line, anchor.line);
        return;
    }
    return error.MissingAnchor;
}

test "tsx: never move expressions, refs, spreads or handlers to module scope" {
    for ([_][]const u8{
        "<View style={{ width: size() }} />",
        "<Text style={{ color: props.color }}>Title</Text>",
        "<View style={{ ...style }} />",
        "<View style={{ get width() { return 12; } }} />",
        "<View style={{ [key]: 1 }} />",
        "<View {...props} />",
        "<View ref={node} />",
        "<View onPress={press} />",
        "<View class='a' className='b' />",
        "<Text>{read()}</Text>",
        "<View testID={'x' + n} />",
        "const __nsh_t0 = 1; const view = <Text>Static</Text>;",
    }) |src| {
        const code = try tsx.compile(testing.allocator, src);
        defer testing.allocator.free(code);
        try testing.expect(std.mem.indexOf(u8, code, "__rt.template(") == null);
    }
}

test "CreateTemplate survives VM teardown and preserves nested sibling and mount order" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 320 }, te.engine(), rec.sink());
    defer eng.deinit();
    {
        const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
        defer rt.deinit();
        try rt.evalModule("nested.js",
            \\import { template, clone } from "nsh:rt";
            \\import { ROOT_ID, insert } from "nsh";
            \\const t = template([2,null,2,null,"a",null,"b",null,"c",null]);
            \\insert(ROOT_ID, clone(t));
        );
    }
    const stats = try eng.commitAndSubmit();
    try testing.expectEqual(@as(usize, 2), stats.ops_applied);
    try testing.expectEqualSlices(u32, &.{ 3, 6 }, eng.core.getNode(2).?.children.items);
    try testing.expectEqualSlices(u32, &.{ 4, 5 }, eng.core.getNode(3).?.children.items);
    try testing.expectEqualStrings("c", eng.core.getNode(6).?.text_content);
    var inserts: std.ArrayList(u32) = .empty;
    defer inserts.deinit(alloc);
    for (rec.lastBatch().items) |item| if (item == .insert) {
        try inserts.append(alloc, item.insert.child);
    };
    try testing.expectEqualSlices(u32, &.{ 4, 5, 3, 6, 2 }, inserts.items);
}

test "list window preserves exact spares, handles jumps and parks a zero viewport" {
    const alloc = testing.allocator;
    var ls = core.list.ListState{ .item_count = 1_000_000, .item_height = 10, .viewport_h = 100, .overscan = 0 };
    defer ls.deinit(alloc);
    var binds: std.ArrayList(core.list.CellBind) = .empty;
    defer binds.deinit(alloc);
    try testing.expect(try ls.updateWindow(alloc, 2, &binds));
    try testing.expectEqual(10, binds.items.len);
    binds.clearRetainingCapacity();
    ls.viewport_h = 20;
    ls.scroll_offset_y = 50;
    try testing.expect(try ls.updateWindow(alloc, 2, &binds));
    try testing.expectEqual(0, binds.items.len);
    ls.scroll_offset_y = 30;
    ls.viewport_h = 100;
    try testing.expect(try ls.updateWindow(alloc, 2, &binds));
    try testing.expectEqual(10, ls.cells.items.len);
    for (3..10) |i| try testing.expectEqual(i, ls.cells.items[i].bound_index.?);
    ls.scroll_offset_y = 4_000_001;
    try testing.expect(try ls.updateWindow(alloc, 2, &binds));
    try testing.expectEqual(11, ls.cells.items.len);
    binds.clearRetainingCapacity();
    ls.scroll_offset_y += 1;
    try testing.expect(!try ls.updateWindow(alloc, 2, &binds));
    try testing.expectEqual(0, binds.items.len);
    ls.viewport_h = 0;
    try testing.expect(try ls.updateWindow(alloc, 2, &binds));
    for (ls.cells.items) |cell| try testing.expect(cell.hidden and cell.bound_index == null);
}

test "list content padding and changing gaps preserve sparse height measurements" {
    const alloc = testing.allocator;
    var ls = core.list.ListState{ .variable = true, .item_count = 1_000_000, .item_height = 50, .viewport_h = 10, .overscan = 0 };
    defer ls.deinit(alloc);
    try testing.expect(ls.setContent(true, .{ .padding = .all(20), .gap = 10 }));
    try testing.expectEqual(0, ls.computeWindow().end);
    try ls.setMeasured(alloc, 0, 40);
    try ls.setMeasured(alloc, 1, 60);
    ls.scroll_offset_y = 60;
    const gap = ls.computeWindow();
    try testing.expectEqual(1, gap.start);
    try testing.expectEqual(gap.start, gap.end);
    ls.scroll_offset_y = 70;
    try testing.expectEqual(1, ls.position().?.index);
    try testing.expectEqual(0, ls.position().?.offset);
    try testing.expectEqual(2, ls.computeWindow().end);
    try testing.expectEqual(60_000_010, ls.footerTop());
    try testing.expect(ls.setContent(false, .{ .mask = 17 }));
    try testing.expectEqual(20, ls.content.padding.bottom);
    try testing.expectEqual(40, ls.itemTop(1));
    try testing.expectEqual(50_000_000, ls.footerTop());
    try testing.expect(ls.deltas.count() < 64);
}

test "variable list indexes measured heights sparsely with half-open boundaries" {
    const alloc = testing.allocator;
    var ls = core.list.ListState{ .variable = true, .item_count = 1_000_000, .item_height = 50, .viewport_h = 100, .overscan = 0 };
    defer ls.deinit(alloc);
    try testing.expectEqual(0, ls.deltas.count());
    try testing.expectEqual(2, ls.computeWindow().end);
    try ls.setMeasured(alloc, 0, 40);
    try ls.setMeasured(alloc, 1, 60);
    try ls.setMeasured(alloc, 2, 80);
    try testing.expectEqual(2, ls.computeWindow().end);
    ls.scroll_offset_y = 130;
    try testing.expectEqual(2, ls.position().?.index);
    try testing.expectEqual(30, ls.position().?.offset);
    try testing.expectEqual(4, ls.computeWindow().end);
    try ls.setMeasured(alloc, 1, 90);
    try testing.expectEqual(0, ls.position().?.offset);
    try testing.expectEqual(50_000_060, ls.rowTop(ls.item_count));
    try testing.expect(ls.deltas.count() < 64);
}

test "reactive: swapped dependencies survive fan-out, nested ownership and dynamic reads" {
    const reactive = core.reactive;
    var g = try reactive.Graph.init(testing.allocator);
    defer g.deinit();
    const shared = try g.createSignal(u32, 0);
    const toggle = try g.createSignal(bool, true);
    const owner = try g.createOwner(null);
    const prev = g.enterOwner(owner);
    const transient = try g.createSignal(u32, 1);
    g.leaveOwner(prev);
    const State = struct {
        shared: reactive.Signal(u32),
        toggle: reactive.Signal(bool),
        transient: reactive.Signal(u32),
        calls: usize = 0,

        fn run(ptr: *anyopaque, _: *reactive.Graph) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            if (self.toggle.get()) {
                if (self.transient.alive()) _ = self.transient.get();
                _ = self.shared.get();
                _ = self.toggle.get();
            }
            self.calls += 1;
        }
    };
    var state = State{ .shared = shared, .toggle = toggle, .transient = transient };
    var owners: [512]reactive.OwnerId = undefined;
    for (&owners) |*id| {
        id.* = try g.createOwner(null);
        const saved = g.enterOwner(id.*);
        _ = try g.createEffect(&state, State.run, null);
        g.leaveOwner(saved);
    }
    for (owners, 0..) |id, i| if (i % 2 == 0) {
        g.disposeOwner(id);
    };
    g.disposeOwner(owner);
    try testing.expectEqual(256, g.signals.items[@as(u32, @truncate(toggle.id))].subscribers.items.len);
    shared.set(1);
    toggle.set(false);
    try testing.expectEqual(0, g.signals.items[@as(u32, @truncate(shared.id))].subscribers.items.len);
    shared.set(2);
    toggle.set(true);
    shared.set(3);
    try testing.expectEqual(512 + 4 * 256, state.calls);
}

test "engine: native wakes reach the driver, stale generations and timeouts cannot advance JS time" {
    const Probe = struct {
        received: u64 = 0,
        fn poll(ptr: *anyopaque, id: u64) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.received += id;
        }
    };
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(testing.allocator);
    defer sink.deinit(mock.engine());
    const driver = try core.engine.Engine.init(testing.allocator, .{ .w = 10, .h = 10 }, mock.engine(), sink.sink());
    defer driver.deinit();
    var probe = Probe{};
    driver.core.tasks.virtual_ns = 123;
    driver.generation = 2;
    driver.core.native_poll = .{ .ptr = &probe, .run = Probe.poll };
    const old = try core.engine.Engine.init(testing.allocator, driver.core.viewport, mock.engine(), sink.sink());
    old.driver = driver;
    old.generation = 1;
    const previous = old.core.native_wake.?;
    previous.send(previous.ptr, 60);
    old.deinit();
    const current = driver.core.native_wake.?;
    current.send(current.ptr, 7);
    try driver.stepPending(core.trace.now() + std.time.ns_per_s);
    try testing.expectEqual(7, probe.received);
    try testing.expectError(error.NativeTaskTimeout, driver.stepPending(core.trace.now() + std.time.ns_per_ms));
    try testing.expectEqual(123, driver.core.tasks.virtual_ns.?);
}

test "engine: timeout wakes idle thread and releases outstanding tasks on shutdown" {
    const Harness = struct {
        fired: std.atomic.Value(bool) = .init(false),
        te: core.mount.TextEngine,

        fn submit(ptr: *anyopaque, batch: core.mount.MountBatch) void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            var owned = batch;
            defer owned.deinit(self.te);
            for (batch.items) |item| {
                if (item == .text and std.mem.eql(u8, item.text.content, "awake")) self.fired.store(true, .release);
            }
        }

        fn start(_: *anyopaque, eng: *core.engine.Engine) anyerror!?*anyopaque {
            const rt = try js.quickjs.QuickJsRuntime.init(eng.alloc, &eng.ui);
            errdefer rt.deinit();
            try rt.evalModule("timed.js",
                \\import { ROOT_ID, createText, insert, setText } from "nsh";
                \\const text = createText("waiting");
                \\insert(ROOT_ID, text);
                \\setTimeout(() => setText(text, "awake"), 8);
                \\setInterval(() => setText(text, "later"), 60000);
                \\requestAnimationFrame(() => setText(text, "frame"));
            );
            return rt;
        }
        fn stop(ptr: *anyopaque) void {
            const rt: *js.quickjs.QuickJsRuntime = @ptrCast(@alignCast(ptr));
            rt.deinit();
        }
        fn press(_: *anyopaque, _: core.ops.Press) void {}
        fn input(_: *anyopaque, _: u32, _: []const u8) void {}
    };
    var mock = core.mount.MockTextEngine{};
    var h = Harness{ .te = mock.engine() };
    const eng = try core.engine.Engine.init(testing.allocator, .{ .w = 100, .h = 100 }, h.te, .{ .ptr = &h, .vtable = &.{ .submit = Harness.submit } });
    defer eng.deinit();
    try eng.startThreadWithScript(.{
        .init_ctx = &h,
        .on_thread_start = Harness.start,
        .on_thread_exit = Harness.stop,
        .on_press = Harness.press,
        .on_input = Harness.input,
    });
    const end = core.trace.now() + 3 * std.time.ns_per_s;
    while (!h.fired.load(.acquire) and core.trace.now() < end) {
        var ts = std.c.timespec{ .sec = 0, .nsec = std.time.ns_per_ms };
        _ = std.c.nanosleep(&ts, null);
    }
    try testing.expect(h.fired.load(.acquire));
}

test "animated list frames stop after landing or user input and skip outer layout" {
    const alloc = testing.allocator;
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(alloc);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 100, .h = 100 }, mock.engine(), sink.sink());
    defer eng.deinit();
    eng.core.tasks.virtual_ns = 0;
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(alloc,
        \\import { mount, List, Text } from "nsh";
        \\mount(() => <List itemHeight={20} each={Array.from({length:100}, (_,i)=>i)} style={{height:100}}>
        \\  {row => <Text>{row()}</Text>}
        \\</List>);
    );
    defer alloc.free(code);
    try rt.evalModule("scroll.js", code);
    _ = try eng.commitAndSubmit();
    try eng.core.pushOp(.{ .scroll_to = .{ .id = 2, .target = .{ .pixel = 800 }, .animated = true } });
    _ = try eng.commitAndSubmit();
    try testing.expect(sink.lastBatch().wants_frame);
    eng.core.tasks.virtual_ns = 150 * std.time.ns_per_ms;
    const mid = try eng.stepEvent(.frame);
    try testing.expect(!mid.layout_ran);
    try testing.expectEqual(700, eng.core.getNode(2).?.scroll_y);
    try testing.expect(sink.lastBatch().wants_frame);
    eng.core.tasks.virtual_ns = 300 * std.time.ns_per_ms;
    _ = try eng.stepEvent(.frame);
    try testing.expectEqual(800, eng.core.getNode(2).?.scroll_y);
    try testing.expect(!sink.lastBatch().wants_frame);
    try eng.core.pushOp(.{ .scroll_to = .{ .id = 2, .target = .{ .pixel = 0 }, .animated = true } });
    _ = try eng.commitAndSubmit();
    _ = try eng.stepEvent(.{ .scroll = .{ .id = 2, .offset_y = 675, .viewport_h = 100 } });
    try testing.expect(!sink.lastBatch().wants_frame);
    try rt.checkCallbacks();
}

test "timer heap releases cancelled tasks and skips missed interval bursts" {
    const alloc = testing.allocator;
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(alloc);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 100, .h = 100 }, mock.engine(), sink.sink());
    defer eng.deinit();
    eng.core.tasks.virtual_ns = 0;
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalModule("timers.js",
        \\const handles = Array.from({length:1024}, (_, i) => setTimeout(() => {throw Error("cancelled")}, (i * 71) % 127));
        \\while(handles.length) clearInterval(String(handles.splice(handles.length >> 1, 1)[0]));
        \\const job = setInterval(() => {}, 10);
        \\clearTimeout({valueOf() { throw new Error("do not coerce") }});
        \\requestAnimationFrame(() => requestAnimationFrame(() => {}));
    );
    try testing.expectEqual(10 * std.time.ns_per_ms, eng.core.tasks.deadline().?);
    eng.core.tasks.virtual_ns = 35 * std.time.ns_per_ms;
    _ = try eng.stepEvent(.timer);
    try testing.expectEqual(45 * std.time.ns_per_ms, eng.core.tasks.deadline().?);
    try testing.expect(sink.lastBatch().wants_frame);
    _ = try eng.stepEvent(.frame);
    try testing.expect(sink.lastBatch().wants_frame);
    _ = try eng.stepEvent(.frame);
    try testing.expect(!sink.lastBatch().wants_frame);
    try rt.checkCallbacks();
}

test "NSHB asset records survive source removal, preserve binary bytes and JSON own properties" {
    const alloc = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data =
        \\import { mount, Text } from "nsh";
        \\import strings from "./strings.json";
        \\import link from "./strings.json?url";
        \\import data from "./data.bin?url";
        \\import icon from "./star.svg";
        \\import other from "./star.svg?url";
        \\if (icon.url !== other || icon.size.width !== 24 || icon.size.height !== 18) throw Error("bad icon");
        \\if (!Object.hasOwn(strings, "__proto__") || strings.polluted) throw Error("bad JSON");
        \\mount(() => <Text>{strings.title} {link} {data}</Text>);
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "strings.json", .data =
        \\{"__proto__":{"polluted":true},"title":"图标"}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "star.svg", .data =
        \\<svg viewBox="0 0 24 18"></svg>
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "data.bin", .data = "\x00\xff\x02" });
    const entry = try tmp.dir.realPathFileAlloc(io, "App.tsx", alloc);
    defer alloc.free(entry);
    var watch = js.project.Watch{ .alloc = alloc };
    defer watch.deinit();
    const bytes = try js.project.compile(alloc, io, entry, true, &watch);
    defer alloc.free(bytes);
    try testing.expectEqualStrings("NSHB\x03\x00\x00\x00", bytes[0..8]);
    try testing.expect(!watch.changed(io));
    try tmp.dir.deleteFile(io, "data.bin");
    try testing.expect(watch.changed(io));
    try tmp.dir.deleteFile(io, "star.svg");
    try tmp.dir.deleteFile(io, "strings.json");

    var mock = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock.engine());
    {
        const eng = try core.engine.Engine.init(alloc, .{ .w = 300, .h = 100 }, mock.engine(), rec.sink());
        defer eng.deinit();
        const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
        defer rt.deinit();
        try testing.expectError(error.InvalidArchive, rt.evalBytecode(bytes[0 .. bytes.len - 1]));
        try rt.evalBytecode(bytes);
        _ = try eng.commitAndSubmit();
        try testing.expectEqualStrings("图标 asset:/strings.json asset:/data.bin", eng.core.getNode(2).?.text_content);
    }
    const store = rec.lastBatch().assets.?;
    try testing.expectEqual(3, store.files.count());
    try testing.expectEqualStrings("\x00\xff\x02", store.files.get("asset:/data.bin").?.bytes);
}

test "prefetched images stay valid across eviction and generation teardown" {
    const alloc = testing.allocator;
    var cache: @import("core/assets.zig").ImageCache = .{};
    defer cache.deinit(alloc);
    var key: [20]u8 = undefined;
    for (0..128) |i| {
        try cache.put(alloc, try std.fmt.bufPrint(&key, "image-{d}", .{i}), "pixels", .{ 10, 20 });
    }
    const held = cache.get("image-1").?.retain();
    defer held.release(alloc);
    _ = cache.get("image-0");
    for (2..128) |i| _ = cache.get(try std.fmt.bufPrint(&key, "image-{d}", .{i}));
    try cache.put(alloc, "replacement", "next", .{ 30, 40 });
    try testing.expect(cache.get("image-1") == null);
    try testing.expect(cache.get("image-0") != null);
    cache.deinit(alloc);
    try testing.expectEqualStrings("pixels", held.asset.bytes);
}

test "shared archives keep one asset allocation alive through the last queued mount" {
    const alloc = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data =
        \\import { mount, Text } from "nsh";
        \\import link from "./shared.bin?url";
        \\if (globalThis.seen) throw Error("shared VM globals");
        \\globalThis.seen = true;
        \\mount(() => <Text>{link}</Text>);
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "shared.bin", .data = "共享\x00" });
    const entry = try tmp.dir.realPathFileAlloc(io, "App.tsx", alloc);
    defer alloc.free(entry);
    var mock = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(mock.engine());
    {
        const bytes = try js.project.compile(alloc, io, entry, true, null);
        const archive = try js.project.Archive.createOwned(alloc, bytes);
        defer archive.destroy();
        const broken = try js.project.Archive.createOwned(alloc, try alloc.dupe(u8, bytes[0 .. bytes.len - 1]));
        defer broken.destroy();
        for (0..2) |_| {
            const eng = try core.engine.Engine.init(alloc, .{ .w = 200, .h = 80 }, mock.engine(), rec.sink());
            defer eng.deinit();
            const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
            defer rt.deinit();
            try testing.expectError(error.InvalidArchive, rt.evalArchive(broken));
            try rt.evalArchive(archive);
            try testing.expect(eng.core.assets.?.backing.ptr == bytes.ptr);
            _ = try eng.commitAndSubmit();
            try testing.expectEqualStrings("asset:/shared.bin", eng.core.getNode(2).?.text_content);
        }
        try testing.expect(rec.batches.items[0].assets == rec.batches.items[1].assets);
    }
    // Both VMs and the archive index have gone away. Each queued batch
    // still owns the asset bytes, independent of its sibling's lifetime.
    var first = rec.batches.orderedRemove(0);
    first.deinit(mock.engine());
    const store = rec.lastBatch().assets.?;
    try testing.expectEqual(1, store.refs.load(.acquire));
    try testing.expectEqualStrings("共享\x00", store.files.get("asset:/shared.bin").?.bytes);
}

test "resource imports reject malformed JSON and directory escapes" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data = "import data from './bad.json';" });
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.json", .data = "{bad}" });
    const file = try tmp.dir.realPathFileAlloc(io, "App.tsx", testing.allocator);
    defer testing.allocator.free(file);
    try testing.expectError(error.InvalidJson, js.project.compile(testing.allocator, io, file, true, null));
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data = "import data from '../outside.bin?url';" });
    try testing.expectError(error.OutsideProject, js.project.compile(testing.allocator, io, file, true, null));
}

test "themed classes refresh mounted and future clones without relayout" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 320 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalModule("theme.js",
        \\import { template, clone } from "nsh:rt";
        \\import { ROOT_ID, insert, setColorScheme, setTheme, setClass, deleteNode, onPress } from "nsh";
        \\setColorScheme("light");
        \\const tpl = template([1,[2,"bg-panel/50 rounded-(--radius) hover:bg-panel"], "item",[2,"text-panel"]]);
        \\const a = clone(tpl);
        \\insert(ROOT_ID,a);
        \\let step = 0;
        \\onPress(a, () => {
        \\  switch (++step) {
        \\    case 1: setTheme({cssVars:{theme:{radius:"17px"},light:{panel:"#ff0000"},dark:{panel:"#0000ff"}}}); break;
        \\    case 2: setColorScheme("dark"); break;
        \\    case 3: insert(ROOT_ID,clone(tpl)); break;
        \\    case 4: setClass(a,"bg-white"); deleteNode(a+1); break;
        \\    case 5: setTheme(null); break;
        \\  }
        \\});
    );
    _ = try eng.commitAndSubmit();
    try testing.expect(eng.core.getNode(2).?.style.bg == null);
    rt.dispatchPress(.{ .id = 2 });
    const first = try eng.commitAndSubmit();
    try testing.expect(!first.layout_ran and first.text_measures == 0);
    const panel = eng.core.getNode(2).?;
    try testing.expectEqual(@as(f32, 17), panel.style.corner_radius);
    try testing.expectEqual(@as(f32, 1), panel.style.bg.?.r);
    try testing.expectEqual(@as(f32, 0.5), panel.style.bg.?.a);
    try testing.expectEqual(@as(f32, 1), panel.class_parsed.?.states[0].?.bg.?.r);
    rt.dispatchPress(.{ .id = 2 });
    const dark = try eng.commitAndSubmit();
    try testing.expect(!dark.layout_ran and dark.text_measures == 0);
    rt.dispatchPress(.{ .id = 2 });
    _ = try eng.commitAndSubmit();
    for ([_]u32{ 2, 4 }) |id| {
        try testing.expectEqual(@as(f32, 1), eng.core.getNode(id).?.style.bg.?.b);
        try testing.expectEqual(@as(f32, 1), eng.core.getNode(id + 1).?.style.text_color.b);
    }
    rt.dispatchPress(.{ .id = 2 });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(@as(usize, 2), eng.core.themed.count());
    rt.dispatchPress(.{ .id = 2 });
    _ = try eng.commitAndSubmit();
    try testing.expect(eng.core.getNode(2).?.style.bg.?.eql(core.ops.Color.white));
    try testing.expect(eng.core.getNode(4).?.style.bg == null);
}

test "local NSH package exports are explicit, watched and link from bytecode without source" {
    const alloc = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "ext/kit/ui");
    try tmp.dir.writeFile(io, .{ .sub_path = "nsh.json", .data =
        \\{"dependencies":{"kit":{"path":"ext/kit","features":["example"]}}}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "ext/kit/nsh.json", .data =
        \\{"exports":{"kit/views":"ui/index.tsx","kit/labels":"ui/labels.ts","kit/out":"../escape.ts"}}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "ext/kit/ui/index.tsx", .data =
        \\import { Text } from "nsh";
        \\import { title } from "./labels";
        \\export default function Row() { return <Text>{title()}</Text>; }
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "ext/kit/ui/labels.ts", .data =
        \\import {signal} from "nsh";
        \\export const title = signal("before");
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data =
        \\import Row from "kit/views";
        \\import {title} from "kit/labels";
        \\import {mount} from "nsh";
        \\title.set("shared");
        \\mount(() => <Row/>);
    });
    const entry = try tmp.dir.realPathFileAlloc(io, "App.tsx", alloc);
    defer alloc.free(entry);
    var watch = js.project.Watch{ .alloc = alloc };
    defer watch.deinit();
    const bytes = try js.project.compile(alloc, io, entry, true, &watch);
    defer alloc.free(bytes);
    try testing.expect(!watch.changed(io));
    try tmp.dir.rename("ext/kit/nsh.json", tmp.dir, "ext/kit/manifest.saved", io);
    try testing.expect(watch.changed(io));
    try tmp.dir.rename("ext/kit/manifest.saved", tmp.dir, "ext/kit/nsh.json", io);
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data = "import 'kit/out';" });
    try testing.expectError(error.OutsideProject, js.project.compile(alloc, io, entry, true, null));
    try tmp.dir.writeFile(io, .{ .sub_path = "App.tsx", .data = "import 'kit/ui/labels';" });
    try testing.expectError(error.UnsupportedModule, js.project.compile(alloc, io, entry, true, null));
    try tmp.dir.deleteTree(io, "ext");
    try tmp.dir.deleteFile(io, "nsh.json");
    try testing.expect(watch.changed(io));

    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 160 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalBytecode(bytes);
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("shared", eng.core.getNode(2).?.text_content);
    try testing.expectEqual(@as(usize, 2), eng.core.assets.?.aliases.count());
}

test "mobile haptics preserve feedback order through a single mount batch" {
    const alloc = testing.allocator;
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(alloc);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 100, .h = 100 }, mock.engine(), sink.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalModule("nsh/mobile", @embedFile("js/standard/mobile.js") ++
        \\
        \\Haptics.selection();
        \\Haptics.impact();
        \\Haptics.impact("rigid");
        \\Haptics.notification();
        \\Haptics.notification("error");
        \\try { Haptics.notification("loud"); throw Error("accepted loud"); }
        \\catch(e){ if(!(e instanceof TypeError)) throw e; }
    );
    _ = try eng.commitAndSubmit();
    const expected = [_]core.ops.Haptic{ .selection, .medium, .rigid, .success, .@"error" };
    var seen: usize = 0;
    for (sink.lastBatch().items) |item| if (item == .haptic) {
        try testing.expect(seen < expected.len);
        try testing.expectEqual(expected[seen], item.haptic);
        seen += 1;
    };
    try testing.expectEqual(expected.len, seen);
}

test "host: only granted calls and posts reach the embedding application" {
    const Handler = struct {
        events: u8 = 0,
        fn send(ptr: *anyopaque, _: std.mem.Allocator, post: bool, name: []const u8, json: []const u8) ![]const u8 {
            const h: *@This() = @ptrCast(@alignCast(ptr));
            try testing.expectEqualStrings(if (post) "ui.ready" else "settings", name);
            try testing.expectEqualStrings(if (post) "null" else "{\"key\":\"theme\"}", json);
            h.events += 1;
            return "{\"ok\":true}";
        }
    };
    const alloc = testing.allocator;
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(alloc);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 10, .h = 10 }, mock.engine(), sink.sink());
    defer eng.deinit();
    eng.core.assets = try @import("core/assets.zig").Store.init(alloc, "\x08\x00\x00\x00\x0d\x00\x00\x00nsh:hostsettings\nui.*");
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    var handler = Handler{};
    rt.channel.handler = .{ .ptr = &handler, .send = Handler.send };
    try rt.evalModule("channel.js",
        \\import { host } from "nsh";
        \\if (!host.available()) throw Error("unavailable");
        \\host.call("settings", {key:"theme"}).then(reply => {
        \\  if (reply.ok) host.post("ui.ready");
        \\});
        \\host.call("other").catch(e => {
        \\  if (e.code !== "ERR_ACCESS_DENIED") throw e;
        \\});
    );
    try rt.checkCallbacks();
    try testing.expectEqual(2, handler.events);
}

test "external TSX exports require an exact grant and stay isolated in source and archives" {
    const alloc = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "app");
    try tmp.dir.createDirPath(io, "kit/ui");
    try tmp.dir.writeFile(io, .{ .sub_path = "app/nsh.json", .data =
        \\{"dependencies":{"kit":{"path":"../kit"}}}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "kit/nsh.json", .data =
        \\{"exports":{"kit/view":"ui/view.tsx"}}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "app/App.tsx", .data =
        \\import KitRow from "kit/view";
        \\import {mount} from "nsh";
        \\mount(() => <KitRow/>);
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "kit/ui/view.tsx", .data =
        \\import {Text} from "nsh";
        \\import title from "../title";
        \\import file from "./clip.bin?url";
        \\export default function KitRow() { return <Text>{title + file}</Text>; }
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "kit/ui/clip.bin", .data = "binary" });
    try tmp.dir.writeFile(io, .{ .sub_path = "kit/title.ts", .data = "export default 'sibling ';" });
    const entry = try tmp.dir.realPathFileAlloc(io, "app/App.tsx", alloc);
    defer alloc.free(entry);
    const kit = try tmp.dir.realPathFileAlloc(io, "kit", alloc);
    defer alloc.free(kit);
    const wrong = js.project.Options{ .dependency_roots = &.{std.fs.path.dirname(kit).?} };
    const opts = js.project.Options{ .dependency_roots = &.{kit} };
    try testing.expectError(error.OutsideProject, js.project.compile(alloc, io, entry, true, null));
    try testing.expectError(error.OutsideProject, wrong.compile(alloc, io, entry, true, null));
    var watch = js.project.Watch{ .alloc = alloc };
    defer watch.deinit();
    const bytes = try opts.compile(alloc, io, entry, true, &watch);
    defer alloc.free(bytes);
    try testing.expect(std.mem.indexOf(u8, bytes, kit) == null);
    try testing.expect(!watch.changed(io));
    try tmp.dir.deleteFile(io, "kit/ui/clip.bin");
    try testing.expect(watch.changed(io));
    try tmp.dir.symLink(io, "../../app/nsh.json", "kit/ui/clip.bin", .{});
    try testing.expectError(error.OutsideProject, opts.compile(alloc, io, entry, true, null));
    try tmp.dir.writeFile(io, .{ .sub_path = "kit/ui/view.tsx", .data = "import '../../app/App';" });
    try testing.expectError(error.OutsideProject, opts.compile(alloc, io, entry, true, null));
    try tmp.dir.writeFile(io, .{ .sub_path = "app/App.tsx", .data = "import 'kit/title';" });
    var report = core.diagnostic.Report{};
    try testing.expectError(error.UnsupportedModule, opts.build(alloc, io, entry, true, null, null, &report));
    try testing.expect(std.mem.indexOf(u8, report.text(), "--native") == null);
    try tmp.dir.writeFile(io, .{ .sub_path = "app/App.tsx", .data = "import 'kit';" });
    report = .{};
    try testing.expectError(error.UnsupportedModule, opts.build(alloc, io, entry, true, null, null, &report));
    try testing.expect(std.mem.indexOf(u8, report.text(), "--native") != null);
    try testing.expect(std.mem.indexOf(u8, report.text(), "App.tsx:1:9") != null);
    try tmp.dir.writeFile(io, .{ .sub_path = "app/App.tsx", .data = "import './nsh-dep:0/title';" });
    try testing.expectError(error.OutsideProject, opts.compile(alloc, io, entry, true, null));
    try tmp.dir.deleteTree(io, "kit");
    try tmp.dir.deleteTree(io, "app");

    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 240, .h = 160 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    try rt.evalBytecode(bytes);
    _ = try eng.commitAndSubmit();
    try testing.expectEqualStrings("sibling asset:/nsh-dep:0/ui/clip.bin", eng.core.getNode(2).?.text_content);
}

test "engine: adjacent moves cross into JS once and retain all samples before release" {
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(testing.allocator);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(testing.allocator, .{ .w = 400, .h = 300 }, mock.engine(), sink.sink());
    defer eng.deinit();
    const qjs = try js.quickjs.QuickJsRuntime.init(testing.allocator, &eng.ui);
    defer qjs.deinit();
    try qjs.evalModule("moves.js",
        \\import { ROOT_ID, createView, createText, insert, setText } from "nsh";
        \\import { prop } from "nsh:rt";
        \\const box = createView(), label = createText("");
        \\insert(ROOT_ID, box); insert(box, label);
        \\let log = "";
        \\prop(box, "onTouchMove", e => {
        \\  log += e.timestamp + "/" + e.coalesced.length + " ";
        \\  if (e.changedTouches[0].coalesced !== e.coalesced) throw Error("sample mismatch");
        \\  for (let i = 0; i < e.coalesced.length; i++) {
        \\    const p = e.coalesced[i], t = e.timestamp - e.coalesced.length + i;
        \\    if (p.timestamp !== t || p.pageX !== t + 20 || p.locationY !== t + 1 ||
        \\        p.pressure !== 0.5 || p.tiltX !== 0) throw Error("sample order or data");
        \\  }
        \\});
        \\prop(box, "onTouchEnd", e => setText(label, log + "up/" + e.coalesced.length));
    );
    _ = try eng.commitAndSubmit();
    var event = std.mem.zeroes(core.touch.Event);
    event.target = 2;
    eng.postSurfaceEvent(0, .{ .touch = event });
    event.phase = .move;
    for (1..244) |i| {
        if (i == 241) eng.postSurfaceEvent(0, .{ .frame = {} });
        if (i == 243) eng.postSurfaceEvent(9, .{ .touch = event });
        event.timestamp = @floatFromInt(i);
        event.page_x = @floatFromInt(i + 20);
        event.local_y = @floatFromInt(i + 1);
        eng.postSurfaceEvent(0, .{ .touch = event });
    }
    event.phase = .end;
    eng.postSurfaceEvent(0, .{ .touch = event });
    try eng.stepPending(core.trace.now() + std.time.ns_per_s);
    try qjs.checkCallbacks();
    try testing.expectEqualStrings("240/239 242/1 243/0 up/0", eng.core.getNode(3).?.text_content);
}

test "quickjs: an error boundary releases nested owners and their event handlers on retry" {
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(testing.allocator);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(testing.allocator, .{ .w = 400, .h = 300 }, mock.engine(), sink.sink());
    defer eng.deinit();
    const qjs = try js.quickjs.QuickJsRuntime.init(testing.allocator, &eng.ui);
    defer qjs.deinit();
    try qjs.evalModule("boundary.js",
        \\import { ErrorBoundary, mount } from "nsh";
        \\import { element, component, prop, cond } from "nsh:rt";
        \\globalThis.ids = [];
        \\globalThis.calls = 0;
        \\mount(() => component(ErrorBoundary, {
        \\  get children() {
        \\    const root = element("region");
        \\    cond(root, () => true, () => {
        \\      const button = element("view");
        \\      ids.push(button);
        \\      prop(button, "onPress", () => { calls++; throw Error("failed"); });
        \\      return button;
        \\    });
        \\    return root;
        \\  },
        \\  fallback(error, reset) { globalThis.retry = reset; return null; }
        \\}));
    );
    _ = try eng.commitAndSubmit();
    for (0..5) |_| {
        var live_nodes = eng.core.slots.iterator();
        const id = while (live_nodes.next()) |node| {
            if (node.event_mask.press) break node.id;
        } else return error.MissingButton;
        try testing.expectEqual(2, eng.ui.owner_nodes.count());
        qjs.dispatchPress(.{ .id = id });
        _ = try eng.commitAndSubmit();
        try testing.expectEqual(0, eng.ui.owner_nodes.count());
        try testing.expect(eng.core.getNode(id) == null);
        qjs.dispatchPress(.{ .id = id });
        try qjs.evalModule("retry.js", "if (calls !== ids.length) throw Error('stale listener'); retry();");
        _ = try eng.commitAndSubmit();
        try qjs.checkCallbacks();
    }
}

test "quickjs: native components preserve mount order and size only unspecified dimensions" {
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(testing.allocator);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(testing.allocator, .{ .w = 400, .h = 300 }, mock.engine(), sink.sink());
    defer eng.deinit();
    const qjs = try js.quickjs.QuickJsRuntime.init(testing.allocator, &eng.ui);
    defer qjs.deinit();
    try qjs.evalModule("badge.js",
        \\import { nativeComponent, signal, mount } from "nsh";
        \\const Badge = nativeComponent("app.badge", {props:["title"], events:["change"]});
        \\const title = signal("桜"), ref = signal(null);
        \\mount(() => Badge({ref, get title() {return title()}, style:{width:72}, onChange: v => title.set(v)}));
        \\ref().command("check", {key:1});
    );
    _ = try eng.commitAndSubmit();
    const expected = [_][]const u8{ "app.badge", "{\"title\":\"桜\"}", "[\"check\",{\"key\":1}]" };
    const kinds = [_]core.ops.ComponentUpdate.Kind{ .native, .props, .command };
    var i: usize = 0;
    for (sink.lastBatch().items) |item| {
        if (item != .component) continue;
        try testing.expect(i < expected.len);
        try testing.expectEqual(kinds[i], item.component.kind);
        try testing.expectEqualStrings(expected[i], item.component.data);
        i += 1;
    }
    try testing.expectEqual(expected.len, i);
    eng.postSurfaceEvent(0, .{ .component_size = .{ .id = 2, .width = 100, .height = 23 } });
    eng.postSurfaceEvent(0, .{ .component_event = .{ .id = 2, .json = try eng.alloc.dupeSentinel(u8, "[\"change\",null]", 0) } });
    _ = try eng.stepReady();
    try qjs.checkCallbacks();
    const frame = eng.core.getNode(2).?.last_frame.?;
    try testing.expectEqual(72, frame.w);
    try testing.expectEqual(23, frame.h);
    var found = false;
    for (sink.lastBatch().items) |item| {
        if (item != .component) continue;
        try testing.expectEqualStrings("{\"title\":null}", item.component.data);
        found = true;
    }
    try testing.expect(found);
}

test "quickjs: gpuView events respect the active VM, declared names and node lifetime" {
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(testing.allocator);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(testing.allocator, .{ .w = 400, .h = 300 }, mock.engine(), sink.sink());
    defer eng.deinit();
    const qjs = try js.quickjs.QuickJsRuntime.init(testing.allocator, &eng.ui);
    defer qjs.deinit();
    try qjs.evalModule("meter.js",
        \\import { gpuView, insert, remove, deleteNode } from "nsh";
        \\const Meter = gpuView("meter", { props: [], events: ["sampleReady"] });
        \\globalThis.samples = [];
        \\const id = Meter({ onSampleReady({value}) { samples.push(value); } });
        \\insert(1, id);
        \\globalThis.unmount = () => remove(id);
        \\globalThis.restore = () => insert(1, id);
        \\globalThis.destroy = () => deleteNode(id);
    );
    _ = try eng.commitAndSubmit();
    const sample = "[\"sampleReady\",{\"value\":1}]";
    eng.postSurfaceEvent(1, .{ .component_event = .{ .id = 2, .json = try eng.alloc.dupeSentinel(u8, sample, 0) } });
    eng.postSurfaceEvent(0, .{ .component_event = .{ .id = 2, .json = try eng.alloc.dupeSentinel(u8, "[\"constructor\",null]", 0) } });
    eng.postSurfaceEvent(0, .{ .component_event = .{ .id = 2, .json = try eng.alloc.dupeSentinel(u8, sample, 0) } });
    try eng.stepPending(core.trace.now() + std.time.ns_per_s);
    try qjs.evalModule("unmount.js", "unmount();");
    _ = try eng.commitAndSubmit();
    eng.postSurfaceEvent(0, .{ .component_event = .{ .id = 2, .json = try eng.alloc.dupeSentinel(u8, sample, 0) } });
    try eng.stepPending(core.trace.now() + std.time.ns_per_s);
    for ([_][]const u8{ "restore();", "destroy();" }, 0..) |action, i| {
        try qjs.evalModule(if (i == 0) "restore.js" else "destroy.js", action);
        _ = try eng.commitAndSubmit();
        eng.postSurfaceEvent(0, .{ .component_event = .{ .id = 2, .json = try eng.alloc.dupeSentinel(u8, sample, 0) } });
        try eng.stepPending(core.trace.now() + std.time.ns_per_s);
    }
    try qjs.checkCallbacks();
    try qjs.evalModule("meter-check.js", "if (samples.join(',') !== '1,1') throw Error('unexpected samples ' + samples);");
}

test "quickjs: a late shader frame cannot signal readiness for replacement source" {
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(testing.allocator);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(testing.allocator, .{ .w = 400, .h = 300 }, mock.engine(), sink.sink());
    defer eng.deinit();
    const qjs = try js.quickjs.QuickJsRuntime.init(testing.allocator, &eng.ui);
    defer qjs.deinit();
    try qjs.evalModule("ready.js",
        \\import { mount, Shader, signal } from "nsh";
        \\const source = signal("old");
        \\globalThis.ready = [];
        \\mount(() => Shader({ get source() { return source(); }, onReady() { ready.push(source()); }, onError() { ready.push("refused"); } }));
        \\source.set("new");
    );
    _ = try eng.commitAndSubmit();
    eng.postSurfaceEvent(0, .{ .shader_result = .{ .id = 2, .token = 1 } });
    eng.postSurfaceEvent(0, .{ .shader_result = .{ .id = 2, .token = 1, .refused = true } });
    eng.postSurfaceEvent(1, .{ .shader_result = .{ .id = 2, .token = 2 } });
    eng.postSurfaceEvent(0, .{ .shader_result = .{ .id = 2, .token = 2 } });
    eng.postSurfaceEvent(0, .{ .shader_result = .{ .id = 2, .token = 2, .refused = true } });
    try eng.stepPending(core.trace.now() + std.time.ns_per_s);
    try qjs.checkCallbacks();
    try qjs.evalModule("ready-check.js", "if (ready.join(',') !== 'new') throw Error('stale frame');");
}

test "title bars avoid only overlapping controls before publication" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 500, .h = 400 }, te.engine(), rec.sink());
    defer eng.deinit();
    const tree = &eng.core;
    const parent = try eng.ui.view(core.ops.ROOT_ID, .{ .width = .{ .px = 450 }, .margin = .{ .left = 50 } });
    const bar = try eng.ui.view(parent, .{ .height = .{ .px = 40 }, .padding = .{ .left = 2 } });
    const child = try eng.ui.view(bar, .{ .height = .{ .px = 10 } });
    try tree.pushOp(.{ .title_bar = .{ .id = bar, .area = .{ .top = 28, .left = 78, .right = 80 } } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqualDeep(core.mount.Rect{ .x = 30, .y = 0, .w = 340, .h = 10 }, tree.getNode(child).?.last_frame.?);
    // Same bar dimensions. Only its ancestor moved.
    try tree.pushOp(.{ .set_style = .{ .id = parent, .style = .{ .width = .{ .px = 450 }, .margin = .{ .top = 28 } } } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqualDeep(core.mount.Rect{ .x = 2, .y = 0, .w = 448, .h = 10 }, tree.getNode(child).?.last_frame.?);
    try tree.pushOp(.{ .delete = .{ .id = parent } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(0, tree.title_bars.count());
}

test "popup anchors resolve after flex layout and track scrolling without another layout pass" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 500, .h = 400 }, te.engine(), rec.sink());
    defer eng.deinit();
    const tree = &eng.core;
    try tree.pushOp(.{ .create = .{ .id = 2, .tag = .popup } });
    try tree.pushOp(.{ .popup = .{ .id = 2, .anchor = 5, .trigger = 5, .gap = 6 } });
    try tree.pushOp(.{ .insert = .{ .parent = 1, .child = 2 } });
    try tree.pushOp(.{ .create = .{ .id = 3, .tag = .view } });
    try tree.pushOp(.{ .set_style = .{ .id = 3, .style = .{ .width = .{ .px = 100 }, .height = .{ .px = 60 } } } });
    try tree.pushOp(.{ .insert = .{ .parent = 2, .child = 3 } });
    try tree.pushOp(.{ .create = .{ .id = 4, .tag = .scroll } });
    try tree.pushOp(.{ .set_style = .{ .id = 4, .style = .{ .height = .{ .px = 200 } } } });
    try tree.pushOp(.{ .insert = .{ .parent = 1, .child = 4 } });
    try tree.pushOp(.{ .create = .{ .id = 5, .tag = .view } });
    try tree.pushOp(.{ .set_style = .{ .id = 5, .style = .{ .height = .{ .px = 30 }, .margin = .{ .top = 120, .bottom = 300 } } } });
    try tree.pushOp(.{ .insert = .{ .parent = 4, .child = 5 } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqualDeep(core.mount.Rect{ .x = 200, .y = 156, .w = 100, .h = 60 }, tree.getNode(2).?.last_frame.?);
    tree.onScroll(4, 50, 200);
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(106, tree.getNode(2).?.last_frame.?.y);
    try testing.expect(!rec.lastBatch().stats.layout_ran);
    try testing.expectEqual(1, rec.lastBatch().items.len);
    try testing.expectEqual(2, rec.lastBatch().items[0].frame.id);

    // The anchor has more room after scrolling. A menu that already
    // fits should keep the same one-frame-update path as a popover.
    try tree.pushOp(.{ .set_choice = .{ .id = 2, .role = .menu } });
    _ = try eng.commitAndSubmit();
    tree.onScroll(4, 80, 200);
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(76, tree.getNode(2).?.last_frame.?.y);
    try testing.expect(!rec.lastBatch().stats.layout_ran);
    try testing.expectEqual(1, rec.lastBatch().items.len);
    try tree.pushOp(.{ .delete = .{ .id = 2 } });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(0, tree.popups.count());
}

test "TextView measurement keys track font runs but ignore selection, ink and link tokens" {
    const alloc = testing.allocator;
    var text = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(text.engine());
    var eng = try core.engine.Engine.init(alloc, .{ .w = 320, .h = 200 }, text.engine(), rec.sink());
    defer eng.deinit();
    const id = try eng.ui.text(core.ops.ROOT_ID, "A🍎", .{});
    _ = try eng.commitAndSubmit();
    var run = std.mem.zeroes(core.ops.TextRun);
    run.end = 3;
    run.size = 18;
    const op = core.ops.Op{ .set_text = .{ .id = id, .text = "A🍎", .runs = (&run)[0..1] } };
    try eng.core.pushOp(op);
    run.size = 32;
    try testing.expect((try eng.commitAndSubmit()).text_measures > 0);
    try testing.expectEqual(@as(f32, 18), eng.core.getNode(id).?.text_runs[0].size);
    try eng.core.pushOp(op);
    try testing.expect((try eng.commitAndSubmit()).text_measures > 0);
    run.flags = 32 | 64;
    run.link = 1000;
    run.color = .{ 1, 0, 0, 1 };
    try eng.core.pushOp(op);
    const painted = try eng.commitAndSubmit();
    try testing.expectEqual(@as(usize, 0), painted.text_measures);
    try testing.expect(painted.text_measure_cache_hits > 0);
    try eng.core.pushOp(.{ .set_text = .{ .id = id, .text = "A🍎" } });
    try testing.expectEqual(@as(usize, 0), (try eng.commitAndSubmit()).text_measures);
    try testing.expectEqual(@as(usize, 0), eng.core.getNode(id).?.text_runs.len);
}

test "desktop roots isolate flex layout, overlay bounds, visibility and disposal" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(alloc);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 500, .h = 400 }, te.engine(), rec.sink());
    defer eng.deinit();
    const tree = &eng.core;
    for (2..6) |id| try tree.pushOp(.{ .create = .{ .id = @intCast(id), .tag = if (id == 5) .overlay else .view } });
    try tree.pushOp(.{ .insert = .{ .parent = 1, .child = 2 } });
    try tree.setSurfaceSize(3, .{ .w = 220, .h = 145 });
    try tree.pushOp(.{ .insert = .{ .parent = 3, .child = 4 } });
    try tree.pushOp(.{ .insert = .{ .parent = 4, .child = 5 } });
    for ([_]u32{ 2, 4 }) |id| try tree.pushOp(.{ .set_style = .{ .id = id, .style = .{ .flex_grow = 1 } } });
    _ = try eng.commitAndSubmit();
    const main_frame = tree.getNode(2).?.last_frame.?;
    try testing.expectEqual(500, main_frame.w);
    var rect: [6]f32 = undefined;
    try testing.expect(tree.measureFrame(4, &rect));
    try testing.expectEqual(145, rect[3]);
    try testing.expectEqual(220, tree.getNode(5).?.last_frame.?.w);
    try tree.setSurfaceSize(3, .{ .w = 300, .h = 210 });
    _ = try eng.commitAndSubmit();
    try testing.expectEqual(300, tree.getNode(4).?.last_frame.?.w);
    try testing.expectEqual(210, tree.getNode(5).?.last_frame.?.h);
    try testing.expectEqualDeep(main_frame, tree.getNode(2).?.last_frame.?);
    _ = try eng.commitAndSubmit();
    try testing.expect(!rec.lastBatch().stats.layout_ran);
    tree.surfaces.getPtr(3).?.visible = false;
    try testing.expect(!tree.measureFrame(4, &rect));
    try tree.pushOp(.{ .delete = .{ .id = 3 } });
    _ = try eng.commitAndSubmit();
    try testing.expect(tree.surfaces.count() == 0 and tree.getNode(5) == null and tree.getNode(2) != null);
}

test "deferred host calls settle once on the engine, bound the queue and release timers" {
    const Handler = struct {
        ids: [core.host.max_pending + 10]u64 = undefined,
        n: usize = 0,
        cancelled: usize = 0,
        posted: usize = 0,

        fn send(ptr: *anyopaque, request: core.host.Request) !?[]const u8 {
            const h: *@This() = @ptrCast(@alignCast(ptr));
            if (request.id) |id| {
                if (std.mem.eql(u8, request.data, "\"missing\"")) return "unknown request";
                h.ids[h.n] = id;
                h.n += 1;
            } else {
                h.posted += 1;
                try testing.expectEqualStrings("\"ready\"", request.data);
            }
            return null;
        }
        fn cancel(ptr: *anyopaque, _: u64) void {
            const h: *@This() = @ptrCast(@alignCast(ptr));
            h.cancelled += 1;
        }
        fn answer(port: core.engine.Engine.HostPort, ids: []const u64) void {
            var response = "[42]".*;
            port.send(.{ .id = ids[1], .kind = .resolve, .data = &response }) catch unreachable;
            response[1] = '5';
            port.send(.{ .id = ids[0], .kind = .reject, .data = "disk full" }) catch unreachable;
            port.send(.{ .id = ids[0], .kind = .resolve, .data = "9" }) catch unreachable;
            port.send(.{ .kind = .event, .name = "state", .data = "\"開く\"" }) catch unreachable;
        }
    };
    const alloc = testing.allocator;
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(alloc);
    defer sink.deinit(mock.engine());
    const eng = try core.engine.Engine.init(alloc, .{ .w = 40, .h = 40 }, mock.engine(), sink.sink());
    defer eng.deinit();
    eng.core.tasks.virtual_ns = 0;
    eng.core.assets = try @import("core/assets.zig").Store.init(alloc, "\x08\x00\x00\x00\x08\x00\x00\x00nsh:hostsettings");
    var handler = Handler{};
    {
        const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
        defer rt.deinit();
        rt.channel.async_handler = .{ .ptr = &handler, .send = Handler.send, .cancel = Handler.cancel };
        try rt.evalModule("deferred.js",
            \\import {host} from "nsh";
            \\const events = globalThis.log = [];
            \\if (!host.available()) throw Error("unavailable");
            \\host.on("state", v => events.push(v));
            \\host.post("settings", "ready");
            \\host.call("denied").catch(e => events.push(e.code));
            \\host.call("settings", "missing").catch(e => events.push(e.message));
            \\host.call("settings", 1).catch(e => events.push(e.code+" "+e.message));
            \\host.call("settings", 2).then(x => events.push(x[0]));
            \\host.call("settings", 3, {timeout:20}).catch(e => events.push(e.code));
            \\host.call("settings", 4, {timeout:0}).then(v => events.push(v));
            \\clearTimeout(3);
        );
        try testing.expectEqual(4, handler.n);
        try testing.expectEqual(1, handler.posted);
        try testing.expect(rt.hasPendingNative());
        const port = eng.hostPort();
        const worker = try std.Thread.spawn(.{}, Handler.answer, .{ port, handler.ids[0..2] });
        worker.join();
        try testing.expect(try eng.stepReady());
        try testing.expectEqual(2, rt.host_calls.count());
        try testing.expectEqual(20 * std.time.ns_per_ms, eng.core.tasks.deadline().?);
        eng.core.tasks.virtual_ns = 20 * std.time.ns_per_ms;
        _ = try eng.stepEvent(.timer);
        try testing.expectEqual(1, handler.cancelled);
        try testing.expect(eng.core.tasks.deadline() == null);
        try port.send(.{ .id = handler.ids[2], .kind = .resolve, .data = "false" });
        var stale = port;
        stale.generation += 1;
        try stale.send(.{ .id = handler.ids[3], .kind = .resolve, .data = "false" });
        try port.send(.{ .id = handler.ids[3], .kind = .resolve, .data = "true" });
        try testing.expect(try eng.stepReady());
        try testing.expect(!rt.hasPendingNative());
        try rt.evalModule("pending.js",
            \\import {host} from "nsh";
            \\if (log.join("|") !== "ERR_ACCESS_DENIED|unknown request|42|ERR_NSH_HOST_ERROR disk full|開く|ETIMEDOUT|true")
            \\  throw Error(log.join("|"));
            \\for(let i=0;i<1024;i++) host.call("settings");
            \\host.call("settings").catch(e => globalThis.quota = e.code);
        );
        try rt.evalModule("quota.js",
            \\if (globalThis.quota !== "ERR_NSH_QUOTA_EXCEEDED") throw Error("quota");
        );
        try rt.checkCallbacks();
        try testing.expectEqual(1024, rt.host_calls.count());
        try testing.expectEqual(30020 * std.time.ns_per_ms, eng.core.tasks.deadline().?);
    }
    try testing.expectEqual(1025, handler.cancelled);
    try testing.expect(eng.core.tasks.deadline() == null);
}

test {
    _ = js.WindowChannel;
}

test "Storage.on delivers only other engines' changes to listeners active at write and delivery" {
    const alloc = testing.allocator;
    var mock = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(alloc);
    defer sink.deinit(mock.engine());
    var shared = js.quickjs.Storage{ .alloc = alloc };
    defer shared.deinit();
    const a = try core.engine.Engine.init(alloc, .{ .w = 50, .h = 50 }, mock.engine(), sink.sink());
    defer a.deinit();
    const b = try core.engine.Engine.init(alloc, .{ .w = 50, .h = 50 }, mock.engine(), sink.sink());
    defer b.deinit();
    const writer = try js.quickjs.QuickJsRuntime.init(alloc, &a.ui);
    defer writer.deinit();
    writer.storage = &shared;
    try writer.evalModule("writer.js",
        \\import { Storage } from "nsh";
        \\globalThis.S = Storage;
        \\globalThis.received = [];
        \\S.on("change", e => received.push(e));
        \\S.setItem("before", "listener");
    );
    {
        const reader = try js.quickjs.QuickJsRuntime.init(alloc, &b.ui);
        defer reader.deinit();
        reader.storage = &shared;
        try reader.evalModule("reader.js",
            \\import { Storage } from "nsh";
            \\globalThis.S = Storage;
            \\globalThis.events = [];
            \\globalThis.stop = S.on("change", async e => {
            \\  events.push([e.key, e.value]);
            \\  if (e.key === "桜") globalThis.read = await S.getItem(e.key);
            \\});
        );
        try writer.evalModule("set.js",
            \\S.setItem("桜", "保存");
            \\S.setItem("桜", "保存");
            \\S.removeItem("missing");
        );
        try reader.evalModule("late.js",
            \\globalThis.late = [];
            \\globalThis.unlisten = S.on("change", e => late.push(e.key));
        );
        try testing.expect(try b.stepReady());
        try testing.expect(!try a.stepReady());
        try reader.evalModule("read.js",
            \\if (read !== "保存" || late.length || events.length !== 1) throw Error("wrong subscription");
            \\S.setItem("reply", "ok");
        );
        try testing.expect(try a.stepReady());
        try writer.evalModule("clear.js",
            \\if (JSON.stringify(received) !== '[{"key":"reply","value":"ok"}]') throw Error("unexpected echo");
            \\S.setItem("", "");
            \\S.removeItem("");
            \\S.clear();
            \\S.clear();
        );
        try reader.evalModule("stop.js", "unlisten(); unlisten();");
        try testing.expect(try b.stepReady());
        try reader.evalModule("verify.js",
            \\if (late.length || JSON.stringify(events) !== '[["桜","保存"],["",""],["",null],[null,null]]')
            \\  throw Error(JSON.stringify(events));
            \\stop();
        );
        try writer.evalModule("silent.js", "S.setItem('silent', '1')");
        try testing.expect(!try b.stepReady());
        try reader.evalModule("again.js", "S.on('change', () => { throw Error('disposed'); });");
        try writer.evalModule("pending.js", "S.setItem('pending', '1')");
        try reader.checkCallbacks();
    }
    try testing.expect(try b.stepReady());
    try writer.evalModule("after.js", "S.removeItem('pending')");
    try testing.expect(!try b.stepReady());
    try writer.checkCallbacks();
}

test "verified extensions activate once in order and isolate a failed trial" {
    const alloc = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var sink = RecordingSink.init(alloc);
    defer sink.deinit(te.engine());
    var eng = try core.engine.Engine.init(alloc, .{ .w = 400, .h = 300 }, te.engine(), sink.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(alloc, &eng.ui);
    defer rt.deinit();
    const first = @import("js/extensions.zig").Package{
        .info = .{ .id = "test.a", .version = "1", .build = 3, .api = "1.0" },
        .source =
        \\import { signal } from "nsh";
        \\export default async api => {
        \\  await Promise.resolve();
        \\  if (api.signal !== signal) throw Error("module identity");
        \\  api.calls.push("a");
        \\}
        ,
    };
    var invalid = first;
    invalid.info.id = "../test";
    try testing.expectError(error.InvalidExtension, rt.setExtensions(&.{invalid}));
    try testing.expectError(error.DuplicateExtension, rt.setExtensions(&.{ first, first }));
    try rt.setExtensions(&.{
        .{ .info = .{ .id = "test.z", .version = "1", .build = 1, .api = "1.0" }, .source = "export default api => api.calls.push('z')" },
        .{ .info = .{ .id = "test.c", .version = "1", .build = 2, .api = "2.0", .state = .incompatible } },
        .{ .info = .{ .id = "test.b", .version = "2", .build = 8, .api = "1.0", .state = .trial }, .source = "export default async api => {api.calls.push('b'); throw api.failure}" },
        first,
    });
    try testing.expectError(error.ExtensionsAlreadySet, rt.setExtensions(&.{}));
    try rt.evalModule("extensions.js", @embedFile("js/standard/extensions.js") ++
        \\import {signal} from "nsh";
        \\const api = { signal, calls: [], failure: { toString() { throw 0 } } };
        \\Extensions.list()[0].id = "changed";
        \\const p = Extensions.activate(api);
        \\if (p !== Extensions.activate({})) throw Error("promise changed");
        \\const results = await p;
        \\if (api.calls.join("") !== "abz" || results.length !== 3 || !results[0].ok ||
        \\    results[1].ok || results[1].error !== api.failure || !results[2].ok ||
        \\    Extensions.list()[1].state !== "failed" || Extensions.list()[0].build !== 3)
        \\  throw Error("extension results");
        \\globalThis.finished = true;
    );
    try rt.evalModule("done.js", "if (!globalThis.finished) throw Error('activation pending')");
}

test "tsx: computed keys keep their values inside arguments and destructuring" {
    const a = testing.allocator;
    const code = try tsx.compile(a,
        \\keymap.bind({ "mod+b": () => result.set("partial"), [bad]: () => {} });
        \\const parse = ({[key]: {item}}: Props) => item;
    );
    defer a.free(code);
    try testing.expect(std.mem.indexOf(u8, code, "[bad]: () => {}") != null);
    try testing.expect(std.mem.indexOf(u8, code, "({[key]: {item}}) => item") != null);
}

test "tsx: ref shadowing ends at the correct arrow, conditional or argument boundary" {
    const a = testing.allocator;
    for ([_]struct { []const u8, usize }{
        .{ "f(r, <Input ref={r}/>)", 1 },
        .{ "({field, [r]: local}) => <Input ref={r}/>", 1 },
        .{ "([field, [r]]) => <Input ref={r}/>", 0 },
        .{ "ok ? r => <Input ref={r}/> : <Input ref={r}/>", 1 },
        .{ "r => ok ? <Input ref={r}/> : <Input ref={r}/>", 0 },
        .{ "f((r) => <Input ref={r}/>, <Input ref={r}/>)", 1 },
        .{ "f(() => {const {r} = props; return <Input ref={r}/>})", 0 },
        .{ "init\n(1), other = <Input ref={r}/>", 1 },
    }) |case| {
        const src = try std.mem.concat(a, u8, &.{ "let r; const x = ", case[0] });
        defer a.free(src);
        const code = try tsx.compile(a, src);
        defer a.free(code);
        try testing.expectEqual(case[1], std.mem.count(u8, code, "__nsh_ref(()=>r,"));
    }
}

test "tsx: ref targets follow lexical scope, ASI and erased wrappers" {
    const a = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(a);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(a, .{ .w = 320, .h = 120 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(a, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(a,
        \\import {mount, Input, View, Text} from "nsh"
        \\let r: InputRef
        \\const holder = {}, init = () => {}
        \\const x = 1 as number // keep this line break
        \\init(), r = undefined
        \\function nested(r: InputRef) {
        \\  const node = <Input ref={r}/>
        \\  if (r !== undefined) throw Error("parameter")
        \\  return node
        \\}
        \\const single = r => <Input ref={r}/>
        \\const renamed = ({field: r}: Props) => <Input ref={r}/>
        \\const mapped = (list) => <Each of={list}>{(r) => <Input ref={r}/>}</Each>
        \\const props = Object.freeze({})
        \\mount(() => <View>
        \\  <Input ref={/* comment */ ((r!) as InputRef)}/>
        \\  <Input ref={holder!.input}/><Input ref={((holder).other)}/>
        \\  <Input ref={props!.ref}/><Text>{() => x?.5:0}</Text>
        \\  {nested(undefined)}
        \\</View>)
        \\if (!r?.id || !holder.input?.id || !holder.other?.id) throw Error("ref lost")
    );
    defer a.free(code);
    try testing.expectEqual(1, std.mem.count(u8, code, "__nsh_ref(()=>r,"));
    try testing.expectEqual(4, std.mem.count(u8, code, "\"ref\", r,"));
    try testing.expect(std.mem.indexOf(u8, code, "() => (() => x?.5:0)") == null);
    try rt.evalModule("ref-scopes.js", code);
    _ = try eng.commitAndSubmit();
}

test "tsx: keep assertions transparent to comparisons and nested assignments in handlers" {
    const a = testing.allocator;
    const code = try tsx.compile(a,
        \\const f = fn as <T>(x: T) => T, g = fn satisfies (x: T) => T;
        \\const a = value as
        \\  | Foo
        \\  | Bar;
        \\const b = value satisfies /* shape */ & A & B;
        \\const cmp = {valueOf: () => 1} as any <MAX;
        \\const el = <View onPress={() => total += next = read()}
        \\  onChange={() => ok &&= a ||= b ??= read()}
        \\  custom={(() => count() >= 2) satisfies () => boolean}/>;
    );
    defer a.free(code);
    for ([_][]const u8{ " as <", " satisfies ", "Foo", "Bar", "<T>" }) |part|
        try testing.expect(std.mem.indexOf(u8, code, part) == null);
    try testing.expect(std.mem.indexOf(u8, code, "<MAX;") != null);
    try testing.expectEqual(1, std.mem.count(u8, code, "__rt.bindProp("));
    try testing.expect(std.mem.indexOf(u8, code, "total += next = read()") != null);
    try testing.expect(std.mem.indexOf(u8, code, "ok &&= a ||= b ??= read()") != null);
}

test "tsx: shifts stay inside concise arrows and do not consume type arguments" {
    const a = testing.allocator;
    const code = try tsx.compile(a,
        \\const mask = 1<<MAX, other = 1<<Tag.ok, pair = a<<b>>(c);
        \\const nested = cast<Box<Box<X>>>(x), generic = cast<<T>(x:T)=>T>(id);
        \\const el = <View onPress={() => x >> 1} onChange={() => x >>> 2}>
        \\  <Text>{1<<BIT}</Text><Text>{() => count() >> 1}</Text>
        \\  <Text>{() => count() >>> 1}</Text><Text>{() => 1<<Tag.ok}</Text>
        \\  <Text>{() => x <<= 2}</Text><Text>{() => x >>= 1}</Text><Text>{() => x >>>= 3}</Text>
        \\</View>;
    );
    defer a.free(code);
    try testing.expect(std.mem.indexOf(u8, code, "pair = a<<b>>(c)") != null);
    try testing.expect(std.mem.indexOf(u8, code, "nested = cast(x), generic = cast(id)") != null);
    try testing.expectEqual(0, std.mem.count(u8, code, "__rt.bindProp("));
    try testing.expectEqual(7, std.mem.count(u8, code, "__rt.bindText("));
    try testing.expectEqual(0, std.mem.count(u8, code, "() => (() =>"));
}

test "tsx: async arrows stay dormant at mount, synchronous getters still run" {
    const a = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(a);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(a, .{ .w = 320, .h = 120 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(a, &eng.ui);
    defer rt.deinit();
    const code = try tsx.compile(a,
        \\import {mount, Text, View} from "nsh";
        \\globalThis.calls = 0; let reads = 0;
        \\function save() { ++calls; return "bad" }
        \\mount(() => <View custom={async () => await save()} onPress={async () => save()}>
        \\  <Text>A{(async () => save()) as any}B</Text><Text>{async () => save()}</Text>
        \\  {async () => save()}
        \\  <Text>{() => ++reads}</Text>
        \\</View>);
        \\if (calls || reads !== 1) throw Error("unexpected eager evaluation");
    );
    defer a.free(code);
    try testing.expect(std.mem.indexOf(u8, code, "__rt.bindProp(") == null);
    try rt.evalModule("async-arrows.js", code);
    _ = try eng.commitAndSubmit();
    const view = eng.core.getNode(core.ops.ROOT_ID).?.children.items[0];
    const text = eng.core.getNode(view).?.children.items[0];
    try testing.expectEqualStrings("AB", eng.core.getNode(text).?.text_content);
    rt.dispatchPress(.{ .id = view });
    try rt.checkCallbacks();
    try rt.evalModule("check.js", "if (calls !== 1) throw Error('expected press')");
}

test "tsx: side offsets survive NUL and reordering, fold only unsealed reads" {
    const src = "const nul = '\x00';\n" ++
        \\const el = <View onPress={ (/*x*/ run) } ref={() => read()} renderItem={() => read()}
        \\ keyExtractor={() => read()} fallback={() => read()} filter={(x: Item) => x.ok}
        \\ sealed={{ fmt: x => x.ok && read(), get prop() { return read() }, method() { return read() } }}
        \\ mixed={{fmt:x=>x.ok, val: count()}} call={a()} opt={a?.()} obj={new E()} tagged={tag`x`}
        \\ prop={a.p} p={a?.p} k={a[k]} key={a?.[k]} record={{...a}} array={[...a]}
        \\ disabled={((/*getter*/ () => active()) as any)!}>
        \\ <If when={ok()}><Text>{( ( ) => title() ) satisfies Getter}</Text></If></View>;
    ;
    const a = testing.allocator;
    const plain = try tsx.compile(a, src);
    defer a.free(plain);
    var anchors: std.ArrayList(core.diagnostic.Anchor) = .empty;
    defer anchors.deinit(a);
    var offset: usize = 0;
    const mapped = try tsx.compileLocated(a, src, &offset, &anchors);
    defer a.free(mapped);
    try testing.expectEqualStrings(plain, mapped);
    try testing.expectEqual(12, std.mem.count(u8, plain, "__rt.bindProp("));
    try testing.expect(std.mem.indexOf(u8, plain, "__rt.bindText(_el1, ( ( ) =>") != null);
    var found: usize = 0;
    for (anchors.items) |m| {
        for ([_][]const u8{ "count()", "ok()", "title()" }) |key| {
            if (!std.mem.startsWith(u8, src[m.original..], key)) continue;
            const pos = std.mem.indexOf(u8, mapped, key).?;
            try testing.expectEqual(std.mem.countScalar(u8, mapped[0..pos], '\n') + 1, m.line);
            try testing.expectEqual(pos - std.mem.lastIndexOfScalar(u8, mapped[0..pos], '\n').?, m.column);
            found += 1;
        }
    }
    try testing.expectEqual(3, found);
}

test "QuickJS: first binding publishes before flush, drops static callbacks and retains cleanup" {
    const a = testing.allocator;
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(a);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(a, .{ .w = 120, .h = 120 }, te.engine(), rec.sink());
    defer eng.deinit();
    const rt = try js.quickjs.QuickJsRuntime.init(a, &eng.ui);
    defer rt.deinit();
    const initial = eng.graph.owners.items[0].effects.items.len;
    try rt.evalModule("probe.js",
        \\import {bindText,bindProp,element} from "nsh:rt";
        \\import {signal,cleanup} from "nsh";
        \\const el=element("text"), value=signal(0);
        \\let reads=0;
        \\for(let i=0;i<100;i++){
        \\  bindProp(el,"disabled",()=>{reads++;return false});
        \\  bindText(el,()=>{reads++;return "test"});
        \\}
        \\if(reads!==200)throw Error("one shot");
        \\bindText(el,()=>{cleanup(()=>{});return "cleanup"});
        \\let seen=[];
        \\bindText(el,()=>{const v=value(); seen.push(v); if(!v)value.set(1); return v});
        \\value.set(2);
        \\if(seen.join()!=="0,1,2")throw Error(seen);
    );
    try rt.evalModule("throw.js",
        \\import {bindText,element} from "nsh:rt";
        \\bindText(element("text"),()=>{throw Error("first run")});
    );
    try testing.expectError(error.JsCallbackFailed, rt.checkCallbacks());
    try testing.expectEqual(initial + 2, eng.graph.owners.items[0].effects.items.len);
    try testing.expect(eng.graph.current_effect == null);
    try testing.expectEqual(0, eng.graph.batch_depth);
}

test "failed input updates retain previous owned bytes and discard pending operations" {
    var failing = testing.FailingAllocator.init(testing.allocator, .{});
    const a = failing.allocator();
    var te = core.mount.MockTextEngine{};
    var rec = RecordingSink.init(a);
    defer rec.deinit(te.engine());
    const eng = try core.engine.Engine.init(a, .{ .w = 120, .h = 120 }, te.engine(), rec.sink());
    defer eng.deinit();
    const id = try eng.ui.createNode(.input, core.ops.ROOT_ID, null);
    try eng.core.pushOp(.{ .set_input_value = .{ .id = id, .value = "before" } });
    try eng.core.pushOp(.{ .set_input_placeholder = .{ .id = id, .text = "hint" } });
    _ = try eng.commitAndSubmit();
    for ([_]core.ops.Op{
        .{ .set_input_value = .{ .id = id, .value = "after" } },
        .{ .set_input_placeholder = .{ .id = id, .text = "replacement" } },
    }) |op| {
        try eng.core.pushOp(op);
        failing.fail_index = failing.alloc_index;
        try testing.expectError(error.OutOfMemory, eng.core.commit(te.engine()));
        failing.fail_index = std.math.maxInt(usize);
        try testing.expectEqual(0, eng.core.pending_ops.items.len);
        try testing.expectEqualStrings("before", eng.core.getNode(id).?.input_value);
        try testing.expectEqualStrings("hint", eng.core.getNode(id).?.input_placeholder);
    }
}
