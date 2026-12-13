//! Match nsh-core::fitted after Taffy fixes the content box. Keep intrinsic
//! measurements unscaled. Widening the label restores the original styles.
const std = @import("std");
const ops = @import("ops.zig");
const mount = @import("mount.zig");

pub const Fit = struct {
    enabled: bool = false,
    minimum: f32 = 0,
    scale: f32 = 1,
    fixed: bool = false,
    maximum: f32 = 0,

    pub fn multiplier(self: *const Fit, preferred: f32) f32 {
        if (self.fixed) return 1;
        return if (self.maximum >= 1) @min(self.maximum, preferred) else preferred;
    }
};

pub const Text = struct {
    bytes: []const u8,
    runs: []const ops.TextRun,
    size: f32,
    bold: bool,
    paragraph: ops.Paragraph,

    fn scaled(self: Text, scratch: []ops.TextRun, scale: f32) Text {
        var out = self;
        out.size *= scale;
        out.paragraph.tracking *= scale;
        out.paragraph.indent *= scale;
        out.paragraph.line_height *= scale;
        for (self.runs, scratch) |run, *dest| {
            dest.* = run;
            dest.size *= scale;
            dest.line_height *= scale;
            dest.tracking *= scale;
        }
        out.runs = scratch;
        return out;
    }

    fn fits(t: Text, te: mount.TextEngine, w: f32, h: f32) bool {
        var all = t.paragraph;
        all.lines = 0;
        const full = te.measure(t.bytes, t.runs, t.size, t.bold, all, w);
        if (full.h > h + 0.5 or full.w > w + 0.5) return false;
        if (t.paragraph.lines == 0) return true;
        const limited = te.measure(t.bytes, t.runs, t.size, t.bold, t.paragraph, w);
        return full.h <= limited.h + 0.5;
    }

    // At most nine probes. All spans reuse one temporary buffer, allocated
    // only for rich labels that would actually truncate at their given size.
    pub fn fit(self: Text, alloc: std.mem.Allocator, te: mount.TextEngine, w: f32, h: f32, state: *Fit, scratch: *[]ops.TextRun) !Text {
        state.scale = 1;
        if (!state.enabled or state.minimum >= 1 or self.bytes.len == 0 or self.fits(te, w, h)) return self;
        scratch.* = try alloc.alloc(ops.TextRun, self.runs.len);
        var lo = @max(0.1, state.minimum);
        var hi: f32 = 1;
        if (self.scaled(scratch.*, lo).fits(te, w, h)) {
            for (0..7) |_| {
                const mid = (lo + hi) / 2;
                if (self.scaled(scratch.*, mid).fits(te, w, h)) lo = mid else hi = mid;
            }
        }
        state.scale = lo;
        return self.scaled(scratch.*, lo);
    }
};
