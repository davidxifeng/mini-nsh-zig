//! Lower resource imports to small ES modules. Binary bytes are stored once
//! outside QuickJS bytecode, including arbitrary files imported with ?url.
const std = @import("std");
const path = std.fs.path;
const eql = std.mem.eql;
const Allocator = std.mem.Allocator;
const jsonString = std.json.Stringify.valueAlloc;
const Size = struct { width: f64, height: f64 };
extern fn nsh_image_dimensions(data: [*]const u8, len: usize, width: *f64, height: *f64) bool;

extern fn nsh_decode_font([*]const u8, usize, ?*const fn ([*]const u8, usize) callconv(.c) bool, *[1024]u8) usize;

pub const Kind = enum { json, image, url, font };
pub fn classify(name: []const u8) ?Kind {
    if (std.mem.endsWith(u8, name, "?url")) return .url;
    const ext = path.extension(name);
    if (std.ascii.eqlIgnoreCase(ext, ".json")) return .json;
    for ([_][]const u8{ ".ttf", ".otf", ".woff", ".woff2" }) |font| {
        if (std.ascii.eqlIgnoreCase(ext, font)) return .font;
    }
    for ([_][]const u8{ ".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".svg" }) |image| {
        if (std.ascii.eqlIgnoreCase(ext, image)) return .image;
    }
    for ([_][]const u8{ ".wav", ".caf", ".aif", ".aiff", ".m4a", ".aac", ".mp3", ".mp4", ".mov", ".m4v", ".webm" }) |media| {
        if (std.ascii.eqlIgnoreCase(ext, media)) return .url;
    }
    return null;
}

fn attr(tag: []const u8, name: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, tag, i, name)) |start| {
        i = start + name.len;
        if (start == 0 or !std.ascii.isWhitespace(tag[start - 1])) continue;
        var tail = std.mem.trimStart(u8, tag[i..], " \r\n\t");
        if (tail.len == 0 or tail[0] != '=') continue;
        tail = std.mem.trimStart(u8, tail[1..], " \r\n\t");
        if (tail.len < 2 or (tail[0] != '"' and tail[0] != '\'')) continue;
        const end = std.mem.indexOfScalar(u8, tail[1..], tail[0]) orelse continue;
        return tail[1..][0..end];
    }
    return null;
}

fn length(raw: ?[]const u8) ?f64 {
    var s = raw orelse return null;
    if (std.mem.endsWith(u8, s, "px")) s = s[0 .. s.len - 2];
    const x = std.fmt.parseFloat(f64, s) catch return null;
    return if (x > 0 and std.math.isFinite(x)) x else null;
}

pub fn size(name: []const u8, bytes: []const u8) !Size {
    if (std.ascii.eqlIgnoreCase(path.extension(name), ".svg")) {
        const start = std.mem.indexOf(u8, bytes, "<svg") orelse return error.InvalidImage;
        const end = std.mem.indexOfScalarPos(u8, bytes, start, '>') orelse return error.InvalidImage;
        const tag = bytes[start..end];
        const w = length(attr(tag, "width"));
        const h = length(attr(tag, "height"));
        if (w != null and h != null) return .{ .width = w.?, .height = h.? };
        var parts = std.mem.tokenizeAny(u8, attr(tag, "viewBox") orelse return error.InvalidImage, " ,\r\n\t");
        _ = parts.next();
        _ = parts.next();
        const vw = length(parts.next()) orelse return error.InvalidImage;
        const vh = length(parts.next()) orelse return error.InvalidImage;
        return .{ .width = w orelse if (h) |v| v * vw / vh else vw, .height = h orelse if (w) |v| v * vh / vw else vh };
    }
    var result: Size = undefined;
    if (@import("builtin").os.tag != .macos) return error.UnsupportedImage;
    if (!nsh_image_dimensions(bytes.ptr, bytes.len, &result.width, &result.height)) return error.InvalidImage;
    return result;
}

fn density(stem: []const u8) ?f64 {
    if (!std.mem.endsWith(u8, stem, "x")) return null;
    const start = std.mem.lastIndexOfScalar(u8, stem, '@') orelse return null;
    return length(stem[start + 1 .. stem.len - 1]);
}

pub fn module(graph: anytype, key: []const u8, kind: Kind) ![:0]const u8 {
    const a: Allocator = graph.arena;
    const name = if (std.mem.endsWith(u8, key, "?url")) key[0 .. key.len - 4] else key;
    if (kind == .json) {
        const raw = try graph.readResource(name, 16 * 1024 * 1024);
        if (!try std.json.validate(a, raw)) return error.InvalidJson;
        // Object-literal evaluation would treat a "__proto__" key specially.
        return std.fmt.allocPrintSentinel(a, "export default JSON.parse({s});", .{try jsonString(a, raw, .{})}, 0);
    }
    const asset = try graph.ship(name);
    const url = try jsonString(a, asset.url, .{});
    if (kind == .font) {
        if (@import("builtin").os.tag != .macos) return error.UnsupportedModule;
        var family: [1024]u8 = undefined;
        const count = nsh_decode_font(asset.bytes.ptr, asset.bytes.len, null, &family);
        if (count == 0) return error.InvalidFont;
        return std.fmt.allocPrintSentinel(a, "import {{font}} from \"nsh:rt\";export default font({s},{s});", .{ url, try jsonString(a, family[0..count], .{}) }, 0);
    }
    if (kind == .url) return std.fmt.allocPrintSentinel(a, "export default {s};", .{url}, 0);
    const ext = path.extension(name);
    const stem = name[0 .. name.len - ext.len];
    const base = try size(name, asset.bytes);
    const ratio = density(path.stem(name));
    var scales: std.ArrayList(f64) = .empty;
    try scales.append(a, 1);
    if (ratio == null and !std.ascii.eqlIgnoreCase(ext, ".svg")) {
        for ([_]f64{ 1.5, 2, 3, 4 }) |scale| {
            const alt = try std.fmt.allocPrint(a, "{s}@{d}x{s}", .{ stem, scale, ext });
            const variant = graph.ship(alt) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return err,
            };
            const pixels = try size(alt, variant.bytes);
            if (@abs(pixels.width - base.width * scale) > 0.5 or @abs(pixels.height - base.height * scale) > 0.5) return error.ImageVariantSizeMismatch;
            try scales.append(a, scale);
        }
    }
    const extra = if (scales.items.len > 1)
        try std.fmt.allocPrint(a, ", scales: {s}", .{try jsonString(a, scales.items, .{})})
    else
        "";
    const scale = ratio orelse 1;
    return std.fmt.allocPrintSentinel(a, "export default {{url:{s},size:{{width:{d},height:{d}}}{s}}};", .{ url, base.width / scale, base.height / scale, extra }, 0);
}

/// Markdown images may only refer to bytes already provided by the app.
/// Inspect dimensions without constructing an NSImage on the Engine thread.
pub fn documentSize(alloc: Allocator, assets: ?*const @import("../core/assets.zig").Store, url: []const u8) ?Size {
    if (std.mem.startsWith(u8, url, "asset:/")) {
        const asset = (assets orelse return null).image(url, 1) orelse return null;
        return size(url, asset.bytes) catch null;
    }
    if (!std.mem.startsWith(u8, url, "data:image/")) return null;
    const mime, const encoded = std.mem.cut(u8, url[11..], ";base64,") orelse return null;
    if (mime.len == 0 or mime.len > 64) return null;
    const decoder = std.base64.standard.Decoder;
    const len = decoder.calcSizeForSlice(encoded) catch return null;
    if (len == 0 or len > 48 * 1024 * 1024) return null;
    const data = alloc.alloc(u8, len) catch return null;
    defer alloc.free(data);
    decoder.decode(data, encoded) catch return null;
    return size(if (eql(u8, mime, "svg+xml")) "document.svg" else "document", data) catch null;
}
