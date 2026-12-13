//! Read a complete layout in tree order. Only conditional regions are
//! transparent. A nested carousel owns a separate track.
const std = @import("std");
pub const Slide = extern struct { id: f64, start: f64, length: f64 };
pub const Track = extern struct { first: f64, period: f64, runway: f64 };
const epsilon = 0.5;

fn collect(core: anytype, parent: u32, horizontal: bool, slides: []Slide) ?usize {
    const node = core.getNode(parent) orelse return null;
    var n: usize = 0;
    for (node.children.items) |id| {
        const child = core.getNode(id) orelse return null;
        if (child.tag == .region) {
            n += collect(core, id, horizontal, slides[n..]) orelse return null;
        } else if (child.choice == .carousel_slide) {
            const f = child.last_frame orelse return null;
            if (n == slides.len) return null;
            slides[n] = .{ .id = @floatFromInt(id), .start = if (horizontal) f.x else f.y, .length = if (horizontal) f.w else f.h };
            n += 1;
        }
    }
    return n;
}

pub fn measure(core: anytype, id: u32, looping: bool, table: []Slide) bool {
    if (table.len < 2) return false;
    const node = core.getNode(id) orelse return false;
    if (node.choice != .carousel_content) return false;
    const f = node.last_frame orelse return false;
    const c = node.last_scroll_content_size orelse return false;
    const x = node.scroll_flags.horizontal;
    const slides = table[1..];
    if ((collect(core, id, x, slides) orelse return false) != slides.len) return false;
    const track = layout(slides, if (x) f.w else f.h, if (x) c.w else c.h, looping);
    table[0] = .{ .id = track.first, .start = track.period, .length = track.runway };
    return true;
}

// The two leftmost starts determine the gap, including in RTL. Output
// each snap and translation input in place, without sorting the slides.
fn layout(slides: []Slide, viewport: f64, content: f64, looping: bool) Track {
    var first = slides[0];
    var second = std.math.inf(f64);
    var last = first;
    var widest = first.length;
    for (slides[1..]) |slide| {
        if (slide.start < first.start) {
            second = first.start;
            first = slide;
        } else second = @min(second, slide.start);
        if (slide.start >= last.start) last = slide;
        widest = @max(widest, slide.length);
    }
    const gap = if (slides.len > 1) @max(0, second - first.start - first.length) else 0;
    const span = last.start + last.length - first.start;
    const period = span + gap;
    const seamless = looping and slides.len > 1 and period > 0 and period + epsilon >= viewport + widest;
    for (slides) |*s| {
        const offset = s.start - first.start;
        s.length = if (seamless) (viewport + period - s.length) / 2 - s.start else 1e6;
        s.start = if (seamless) offset else @min(offset, @max(0, content - viewport));
    }
    return .{ .first = first.start, .period = if (seamless) period else 0, .runway = if (seamless) span else 0 };
}

test "carousel physical gap, RTL logical order, seamless threshold and clamped last stops" {
    const frames = [_]Slide{
        .{ .id = 4, .start = 535, .length = 85 },
        .{ .id = 8, .start = 415, .length = 110 },
        .{ .id = 2, .start = 315, .length = 90 },
    };
    var slides = frames;
    try std.testing.expectEqual(Track{ .first = 315, .period = 315, .runway = 305 }, layout(&slides, 205, 935, true));
    try std.testing.expectEqual(Slide{ .id = 4, .start = 220, .length = -317.5 }, slides[0]);
    try std.testing.expectEqual(@as(f64, 0), slides[2].start);
    slides = frames;
    try std.testing.expectEqual(@as(f64, 0), layout(&slides, 206, 305, true).period);
    try std.testing.expectEqual(@as(f64, 99), slides[0].start);
    try std.testing.expectEqual(slides[0].start, slides[1].start);
}
