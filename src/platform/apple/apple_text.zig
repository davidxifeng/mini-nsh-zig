//! Shared Apple CoreText `TextEngine` implementation for macOS (AppKit) and iOS (UIKit).
//!
//! Calls `apple_text_measure` and `apple_text_layout` from `text_coretext.m` on the Engine thread,
//! producing immutable frame or positioned-line handles transferred to the main thread via `MountBatch`.

const mini_nsh = @import("mini_nsh");
const core = mini_nsh.core;
const ops = core.ops;
const mount = core.mount;

const apple_text = struct {
    const AppleTextSize = extern struct {
        width: f32,
        height: f32,
    };
    extern fn apple_text_measure(
        text_ptr: ?[*]const u8,
        text_len: usize,
        font_size: f32,
        bold: u8,
        max_width: f32,
        has_max_width: u8,
    ) AppleTextSize;
    extern fn apple_text_layout(
        text_ptr: ?[*]const u8,
        text_len: usize,
        font_size: f32,
        bold: u8,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
        width: f32,
        height: f32,
    ) ?*anyopaque;
    extern fn macos_rich_measure([*]const u8, usize, [*]const ops.TextRun, usize, f32, bool, f32, *const ops.Paragraph) AppleTextSize;
    extern fn macos_rich_layout([*]const u8, usize, [*]const ops.TextRun, usize, f32, bool, f32, f32, f32, f32, f32, f32, *const ops.Paragraph) ?*anyopaque;
    extern fn apple_lines_measure([*]const u8, usize, f32, u8, f32, *const ops.Paragraph) AppleTextSize;
    extern fn apple_lines_layout([*]const u8, usize, f32, u8, *const [4]f32, f32, f32, *const ops.Paragraph) ?*anyopaque;
    extern fn macos_text_lines(mount.TextHandle, bool, f32, f32, *anyopaque, mount.LineVisitor) bool;
    extern fn apple_text_release(frame_ref: ?*anyopaque) void;
};

export fn nsh_inline_ascent(box: *const core.inline_box.Box, up: f32, down: f32, x_height: f32) f32 {
    return box.ascent(up, down, x_height);
}

pub const AppleTextEngine = struct {
    pub fn engine(self: *AppleTextEngine) mount.TextEngine {
        return .{
            .ptr = self,
            .vtable = &vtable,
        };
    }

    const vtable = mount.TextEngine.VTable{
        .measure = measureImpl,
        .layout = layoutImpl,
        .release = releaseImpl,
        .lines = if (@import("builtin").os.tag == .macos) apple_text.macos_text_lines else null,
    };

    fn measureImpl(_: *anyopaque, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, max_width: ?f32) mount.Size {
        const ptr: ?[*]const u8 = if (text.len > 0) text.ptr else null;
        if (@import("builtin").os.tag == .macos and runs.len != 0) {
            const rich = apple_text.macos_rich_measure(text.ptr, text.len, runs.ptr, runs.len, font_size, bold, max_width orelse 0, &paragraph);
            return .{ .w = rich.width, .h = rich.height };
        }
        if (@import("builtin").os.tag == .macos and paragraph.hasLayout()) {
            const size = apple_text.apple_lines_measure(text.ptr, text.len, font_size, @intFromBool(bold), max_width orelse 0, &paragraph);
            return .{ .w = size.width, .h = size.height };
        }
        const sz = apple_text.apple_text_measure(
            ptr,
            text.len,
            font_size,
            @intFromBool(bold),
            max_width orelse 0,
            @intFromBool(max_width != null),
        );
        return .{ .w = sz.width, .h = sz.height };
    }

    fn layoutImpl(_: *anyopaque, text: []const u8, runs: []const ops.TextRun, font_size: f32, bold: bool, paragraph: ops.Paragraph, color: ops.Color, width: f32, height: f32) mount.TextHandle {
        const ptr: ?[*]const u8 = if (text.len > 0) text.ptr else null;
        if (@import("builtin").os.tag == .macos and runs.len != 0)
            return apple_text.macos_rich_layout(text.ptr, text.len, runs.ptr, runs.len, font_size, bold, color.r, color.g, color.b, color.a, width, height, &paragraph);
        if (@import("builtin").os.tag == .macos and paragraph.hasLayout())
            return apple_text.apple_lines_layout(text.ptr, text.len, font_size, @intFromBool(bold), &.{ color.r, color.g, color.b, color.a }, width, height, &paragraph);
        return apple_text.apple_text_layout(
            ptr,
            text.len,
            font_size,
            @intFromBool(bold),
            color.r,
            color.g,
            color.b,
            color.a,
            width,
            height,
        );
    }

    fn releaseImpl(_: *anyopaque, handle: mount.TextHandle) void {
        apple_text.apple_text_release(handle);
    }
};
