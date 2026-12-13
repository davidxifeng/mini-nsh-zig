//! Shared platform request. A covered page is still attached. Reattaching
//! after a commit gives a layer new priority, editing it does not.
const std = @import("std");
const ops = @import("ops.zig");

pub const Foreground = enum(u8) { auto, light, dark };
pub const Config = struct { foreground: Foreground = .auto, hidden: bool = false, animated: bool = false };
pub const Setting = struct {
    foreground: ?Foreground = null,
    hidden: ?bool = null,
    animated: ?bool = null,

    pub fn manifest(value: std.json.Value) ?Setting {
        if (value != .object) return null;
        var out: Setting = .{};
        if (value.object.get("foreground")) |v| {
            if (v == .string) out.foreground = std.meta.stringToEnum(Foreground, v.string);
        }
        if (value.object.get("hidden")) |v| {
            if (v == .bool) out.hidden = v.bool;
        }
        return if (out.foreground == null and out.hidden == null) null else out;
    }
};

const Layer = struct { value: Setting, order: u64 = 0 };

pub const Layers = struct {
    base: Setting = .{},
    nodes: std.array_hash_map.Auto(ops.NodeId, Layer) = .empty,
    next: u64 = 0,
    dirty: bool = false,
    shown: ?Config = null,

    pub fn set(self: *Layers, alloc: std.mem.Allocator, id: ops.NodeId, value: ?Setting) !void {
        if (value) |setting| {
            const entry = try self.nodes.getOrPut(alloc, id);
            if (entry.found_existing) {
                if (std.meta.eql(entry.value_ptr.value, setting)) return;
                entry.value_ptr.value = setting;
            } else entry.value_ptr.* = .{ .value = setting };
        } else if (!self.nodes.orderedRemove(id)) return;
        self.dirty = true;
    }

    fn attached(tree: anytype, id: ops.NodeId) bool {
        var current = id;
        while (current != ops.ROOT_ID) {
            const node = tree.getNode(current) orelse return false;
            current = node.parent orelse return false;
        }
        return true;
    }

    pub fn changed(self: *Layers, tree: anytype) ?Config {
        if (!self.dirty) return null;
        self.dirty = false;
        var result: Config = .{};
        const fields = @typeInfo(Config).@"struct".field_names;
        var top: [fields.len]u64 = @splat(0);
        inline for (fields) |f| {
            if (@field(self.base, f)) |v| @field(result, f) = v;
        }
        for (self.nodes.keys(), self.nodes.values()) |id, *layer| {
            if (!attached(tree, id)) {
                layer.order = 0;
                continue;
            }
            if (layer.order == 0) {
                self.next += 1;
                layer.order = self.next;
            }
            inline for (fields, 0..) |f, i| {
                if (layer.order > top[i]) {
                    if (@field(layer.value, f)) |v| {
                        top[i] = layer.order;
                        @field(result, f) = v;
                    }
                }
            }
        }
        if (self.shown) |old| {
            if (std.meta.eql(old, result)) return null;
        }
        self.shown = result;
        return result;
    }
};

test "layer order follows attachment across commits and only emits a changed config" {
    const Tree = struct {
        parent: ?u32 = ops.ROOT_ID,
        pub fn getNode(self: *@This(), id: u32) ?@This() {
            return if (id == 2) self.* else .{};
        }
    };
    var tree: Tree = .{};
    const a = std.testing.allocator;
    var bars: Layers = .{ .base = .{ .hidden = true } };
    defer bars.nodes.deinit(a);
    try bars.set(a, 2, .{ .foreground = .light });
    try bars.set(a, 3, .{ .foreground = .dark });
    try std.testing.expectEqual(Config{ .foreground = .dark, .hidden = true }, bars.changed(&tree).?);
    try bars.set(a, 2, .{ .foreground = .auto });
    try std.testing.expect(bars.changed(&tree) == null);
    tree.parent = null;
    bars.dirty = true;
    try std.testing.expect(bars.changed(&tree) == null);
    tree.parent = ops.ROOT_ID;
    bars.dirty = true;
    try std.testing.expectEqual(Foreground.auto, bars.changed(&tree).?.foreground);
    try bars.set(a, 2, null);
    try std.testing.expectEqual(Foreground.dark, bars.changed(&tree).?.foreground);
}
