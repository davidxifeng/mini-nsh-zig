//! QuickJS-ready integration boundary (`ScriptRuntime`).
//!
//! Mirrors `nsh-js/src/dom.rs` & `nsh-js/src/modules.rs`:
//! When QuickJS is wired in later:
//! 1. Compiled JSX imports `nsh:rt` (`element`, `text`, `insert`, `setStyle`, `setText`, `listen`).
//! 2. Those native JS functions directly decode arguments from `JSValue` and push `ops.Op`
//!    into `Core.pushOp(...)` with ZERO JSON serialization.
//! 3. JS `signal` / `effect` / `owner` call directly into `core.reactive.Graph`.
//! 4. Platform events (`press`, `input_change`) invoke `ScriptRuntime.dispatchEvent(...)`
//!    on the Engine thread, followed by a single `Core.commit()`.

const std = @import("std");
const ops = @import("../core/ops.zig");
const Core = @import("../core/core.zig").Core;

pub const ScriptRuntime = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        eval_module: *const fn (ptr: *anyopaque, core: *Core, source: []const u8) anyerror!void,
        dispatch_event: *const fn (ptr: *anyopaque, core: *Core, node_id: ops.NodeId, event: ops.EventKind, payload: []const u8) void,
        deinit: *const fn (ptr: *anyopaque) void,
    };

    pub fn evalModule(self: ScriptRuntime, core: *Core, source: []const u8) !void {
        return self.vtable.eval_module(self.ptr, core, source);
    }

    pub fn dispatchEvent(self: ScriptRuntime, core: *Core, node_id: ops.NodeId, event: ops.EventKind, payload: []const u8) void {
        self.vtable.dispatch_event(self.ptr, core, node_id, event, payload);
    }

    pub fn deinit(self: ScriptRuntime) void {
        self.vtable.deinit(self.ptr);
    }
};

/// Minimal mock proving a script runtime can drive `Core` purely via `ops.Op`
/// without knowing anything about AppKit, UIKit, or Taffy internals.
pub const MockScriptRuntime = struct {
    created_node: ops.NodeId = 50,
    dispatched_count: usize = 0,

    pub fn runtime(self: *MockScriptRuntime) ScriptRuntime {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable = ScriptRuntime.VTable{
        .eval_module = evalImpl,
        .dispatch_event = dispatchImpl,
        .deinit = deinitImpl,
    };

    fn evalImpl(ptr: *anyopaque, core: *Core, source: []const u8) !void {
        const self: *MockScriptRuntime = @ptrCast(@alignCast(ptr));
        _ = source;
        try core.pushOp(.{ .create = .{ .id = self.created_node, .tag = .text } });
        try core.pushOp(.{ .insert = .{ .parent = ops.ROOT_ID, .child = self.created_node } });
        try core.pushOp(.{ .set_text = .{ .id = self.created_node, .text = "from-script" } });
        try core.pushOp(.{ .listen = .{ .id = self.created_node, .event = .press, .enabled = true } });
    }

    fn dispatchImpl(ptr: *anyopaque, core: *Core, node_id: ops.NodeId, event: ops.EventKind, payload: []const u8) void {
        const self: *MockScriptRuntime = @ptrCast(@alignCast(ptr));
        _ = payload;
        if (node_id == self.created_node and event == .press) {
            self.dispatched_count += 1;
            core.pushOp(.{ .set_text = .{ .id = self.created_node, .text = "pressed-in-script" } }) catch {};
        }
    }

    fn deinitImpl(ptr: *anyopaque) void {
        _ = ptr;
    }
};
