//! Declarative UI Builder + Reactive Binding + Control Flow (`when`) for Zig apps/components.
//!
//! Mirrors `nsh-core/src/element/` & `nsh-js/src/dom.rs`:
//! - Components run once and construct `view`, `text`, `input` nodes.
//! - Reactive closures bind to individual node properties (`bindText`, `bindStyle`).
//! - `when()` creates a child `OwnerId` for each branch; switching branches disposes the old
//!   owner (cancelling its effects) and emits `Op.delete` for every node created in that branch.

const std = @import("std");
const reactive = @import("reactive.zig");
const ops = @import("ops.zig");
const Core = @import("core.zig").Core;

pub const PressHandler = struct {
    ptr: *anyopaque,
    call: *const fn (ptr: *anyopaque, ui: *UiContext) void,
};

pub const InputHandler = struct {
    ptr: *anyopaque,
    call: *const fn (ptr: *anyopaque, ui: *UiContext, text: []const u8) void,
};

pub const UiContext = struct {
    alloc: std.mem.Allocator,
    graph: *reactive.Graph,
    core: *Core,
    next_id: ops.NodeId = ops.ROOT_ID + 1,

    press_handlers: std.AutoHashMapUnmanaged(ops.NodeId, PressHandler) = .empty,
    input_handlers: std.AutoHashMapUnmanaged(ops.NodeId, InputHandler) = .empty,

    // Tracks nodes created inside each OwnerId so `disposeOwner` deletes them cleanly.
    owner_nodes: std.AutoHashMapUnmanaged(reactive.OwnerId, std.ArrayList(ops.NodeId)) = .empty,
    user_allocs: std.ArrayList(OwnedAllocation) = .empty,

    const OwnedAllocation = struct {
        ptr: *anyopaque,
        free_fn: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator) void,
    };

    pub fn init(alloc: std.mem.Allocator, graph: *reactive.Graph, core: *Core) UiContext {
        return .{
            .alloc = alloc,
            .graph = graph,
            .core = core,
        };
    }

    pub fn deinit(self: *UiContext) void {
        self.press_handlers.deinit(self.alloc);
        self.input_handlers.deinit(self.alloc);
        var it = self.owner_nodes.valueIterator();
        while (it.next()) |list| {
            list.deinit(self.alloc);
        }
        self.owner_nodes.deinit(self.alloc);
        for (self.user_allocs.items) |ua| {
            ua.free_fn(ua.ptr, self.alloc);
        }
        self.user_allocs.deinit(self.alloc);
    }

    pub fn allocState(self: *UiContext, comptime T: type, value: T) !*T {
        const ptr = try self.alloc.create(T);
        ptr.* = value;
        try self.user_allocs.append(self.alloc, .{
            .ptr = ptr,
            .free_fn = struct {
                fn free(p: *anyopaque, a: std.mem.Allocator) void {
                    const typed: *T = @ptrCast(@alignCast(p));
                    a.destroy(typed);
                }
            }.free,
        });
        return ptr;
    }

    pub fn createNode(self: *UiContext, tag: ops.Tag, parent: ops.NodeId, before: ?ops.NodeId) !ops.NodeId {
        const id = self.next_id;
        self.next_id += 1;
        try self.core.pushOp(.{ .create = .{ .id = id, .tag = tag } });
        try self.core.pushOp(.{ .insert = .{ .parent = parent, .child = id, .before = before } });

        // Register node under current owner if non-root so `when()` disposal cleans it up.
        const owner = self.graph.current_owner;
        if (owner != 0) {
            const gop = try self.owner_nodes.getOrPut(self.alloc, owner);
            if (!gop.found_existing) {
                gop.value_ptr.* = .empty;
            }
            try gop.value_ptr.append(self.alloc, id);
        }
        return id;
    }

    pub fn view(self: *UiContext, parent: ops.NodeId, style: ops.Style) !ops.NodeId {
        const id = try self.createNode(.view, parent, null);
        try self.core.pushOp(.{ .set_style = .{ .id = id, .style = style } });
        return id;
    }

    pub fn text(self: *UiContext, parent: ops.NodeId, content: []const u8, style: ops.Style) !ops.NodeId {
        const id = try self.createNode(.text, parent, null);
        try self.core.pushOp(.{ .set_style = .{ .id = id, .style = style } });
        try self.core.pushOp(.{ .set_text = .{ .id = id, .text = content } });
        return id;
    }

    pub fn input(self: *UiContext, parent: ops.NodeId, placeholder: []const u8, style: ops.Style) !ops.NodeId {
        const id = try self.createNode(.input, parent, null);
        try self.core.pushOp(.{ .set_style = .{ .id = id, .style = style } });
        try self.core.pushOp(.{ .set_input_placeholder = .{ .id = id, .text = placeholder } });
        return id;
    }

    pub fn setStyle(self: *UiContext, id: ops.NodeId, style: ops.Style) !void {
        try self.core.pushOp(.{ .set_style = .{ .id = id, .style = style } });
    }

    pub fn setText(self: *UiContext, id: ops.NodeId, content: []const u8) !void {
        try self.core.pushOp(.{ .set_text = .{ .id = id, .text = content } });
    }

    pub fn onPress(self: *UiContext, id: ops.NodeId, ptr: *anyopaque, call: *const fn (*anyopaque, *UiContext) void) !void {
        try self.press_handlers.put(self.alloc, id, .{ .ptr = ptr, .call = call });
        try self.core.pushOp(.{ .listen = .{ .id = id, .event = .press, .enabled = true } });
    }

    pub fn onInputChange(self: *UiContext, id: ops.NodeId, ptr: *anyopaque, call: *const fn (*anyopaque, *UiContext, []const u8) void) !void {
        try self.input_handlers.put(self.alloc, id, .{ .ptr = ptr, .call = call });
        try self.core.pushOp(.{ .listen = .{ .id = id, .event = .input_change, .enabled = true } });
    }

    pub fn dispatchPress(self: *UiContext, id: ops.NodeId) void {
        if (self.press_handlers.get(id)) |h| {
            h.call(h.ptr, self);
        }
    }

    pub fn dispatchInputChange(self: *UiContext, id: ops.NodeId, content: []const u8) void {
        if (self.input_handlers.get(id)) |h| {
            h.call(h.ptr, self, content);
        }
    }

    /// Registers a reactive effect with typed state.
    pub fn effect(
        self: *UiContext,
        comptime State: type,
        state: State,
        comptime run_fn: fn (state: *State, graph: *reactive.Graph) void,
    ) !reactive.EffectId {
        const Box = struct {
            state: State,
            fn run(p: *anyopaque, g: *reactive.Graph) void {
                const typed: *@This() = @ptrCast(@alignCast(p));
                run_fn(&typed.state, g);
            }
            fn deinit(p: *anyopaque, a: std.mem.Allocator) void {
                const typed: *@This() = @ptrCast(@alignCast(p));
                if (@hasDecl(State, "deinit")) {
                    typed.state.deinit();
                }
                a.destroy(typed);
            }
        };
        const box = try self.alloc.create(Box);
        errdefer self.alloc.destroy(box);
        box.* = .{ .state = state };
        return self.graph.createEffect(box, Box.run, Box.deinit);
    }

    /// Conditional control flow (`<If when={cond}>`).
    /// Creates an invisible anchor `view` (`display: none`) as a stable insertion point,
    /// and mounts/disposes the active branch under a dedicated child `OwnerId`.
    pub fn when(
        self: *UiContext,
        parent: ops.NodeId,
        comptime Ctx: type,
        ctx_val: Ctx,
        comptime cond_fn: fn (ctx: *Ctx, g: *reactive.Graph) bool,
        comptime then_fn: fn (ctx: *Ctx, ui: *UiContext, parent: ops.NodeId, before: ops.NodeId) anyerror!void,
        comptime else_fn: ?fn (ctx: *Ctx, ui: *UiContext, parent: ops.NodeId, before: ops.NodeId) anyerror!void,
    ) !void {
        const anchor = try self.createNode(.view, parent, null);
        try self.core.pushOp(.{ .set_style = .{ .id = anchor, .style = .{ .display = .none } } });

        const WhenState = struct {
            ui: *UiContext,
            parent: ops.NodeId,
            anchor: ops.NodeId,
            user_ctx: Ctx,
            last_branch: ?bool = null,
            branch_owner: ?reactive.OwnerId = null,

            fn cleanupBranch(ws: *@This()) void {
                if (ws.branch_owner) |oid| {
                    ws.ui.disposeBranchOwner(oid);
                    ws.branch_owner = null;
                }
            }

            fn run(ws: *@This(), g: *reactive.Graph) void {
                const show = cond_fn(&ws.user_ctx, g);
                if (ws.last_branch) |prev| {
                    if (prev == show) return;
                }
                ws.last_branch = show;
                ws.cleanupBranch();

                const new_owner = g.createOwner(null) catch return;
                ws.branch_owner = new_owner;
                const prev_owner = g.enterOwner(new_owner);
                defer g.leaveOwner(prev_owner);

                if (show) {
                    then_fn(&ws.user_ctx, ws.ui, ws.parent, ws.anchor) catch {};
                } else if (else_fn) |ef| {
                    ef(&ws.user_ctx, ws.ui, ws.parent, ws.anchor) catch {};
                }
            }
        };

        _ = try self.effect(WhenState, .{
            .ui = self,
            .parent = parent,
            .anchor = anchor,
            .user_ctx = ctx_val,
        }, WhenState.run);
    }

    pub fn disposeBranchOwner(self: *UiContext, oid: reactive.OwnerId) void {
        self.releaseBranchNodes(oid);
        self.graph.disposeOwner(oid);
    }

    fn releaseBranchNodes(self: *UiContext, oid: reactive.OwnerId) void {
        if (self.owner_nodes.fetchRemove(oid)) |kv| {
            var list = kv.value;
            for (list.items) |nid| {
                _ = self.press_handlers.remove(nid);
                _ = self.input_handlers.remove(nid);
                self.core.pushOp(.{ .delete = .{ .id = nid } }) catch {};
            }
            list.deinit(self.alloc);
        }
        var child = self.graph.lastChild(oid);
        while (child) |id| {
            self.releaseBranchNodes(id);
            child = self.graph.previousSibling(id);
        }
    }
};
