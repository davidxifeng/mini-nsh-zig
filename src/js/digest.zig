//! Incremental crypto state owned and charged to the calling QuickJS VM.
//! Keep only the selected algorithm's state, never the input chunks.
const std = @import("std");
const hash = std.crypto.hash;
const hmac = std.crypto.auth.hmac;

// Numeric identifiers are private to crypto_runtime.js and qjs_crypto.inc.
const algorithms = .{
    hash.sha2.Sha256,     hash.Md5,                     hash.Sha1,     hash.sha2.Sha384,     hash.sha2.Sha512,
    hmac.sha2.HmacSha256, hmac.HmacMd5,                 hmac.HmacSha1, hmac.sha2.HmacSha384, hmac.sha2.HmacSha512,
    std.hash.Crc32,       std.hash.crc.@"CRC-32/ISCSI",
};

fn context(comptime T: type, storage: [*]u8) *T {
    return @ptrFromInt(std.mem.alignForward(usize, @intFromPtr(storage) + 1, @alignOf(T)));
}

export fn nsh_digest_size(kind: u32) usize {
    inline for (algorithms, 0..) |T, i| {
        if (kind == i) return @sizeOf(T) + @alignOf(T);
    }
    return 0;
}

export fn nsh_digest_init(storage: [*]u8, kind: u32, key: [*]const u8, len: usize) void {
    storage[0] = @intCast(kind);
    inline for (algorithms, 0..) |T, i| {
        if (kind == i) {
            context(T, storage).* = if (i < 5) T.init(.{}) else if (i < 10) T.init(key[0..len]) else T.init();
            return;
        }
    }
    unreachable;
}

export fn nsh_digest_update(storage: [*]u8, bytes: [*]const u8, len: usize) void {
    inline for (algorithms, 0..) |T, i| {
        if (storage[0] == i) return context(T, storage).update(bytes[0..len]);
    }
    unreachable;
}

// A zero length denotes a non-consuming CRC snapshot.
export fn nsh_digest_final(storage: [*]u8, result: *[64]u8, crc: *u32) usize {
    inline for (algorithms, 0..) |T, i| {
        if (storage[0] == i) {
            const state = context(T, storage);
            if (i >= 10) {
                crc.* = state.final();
                return 0;
            }
            const n = if (i < 5) T.digest_length else T.mac_length;
            state.final(result[0..n]);
            return n;
        }
    }
    unreachable;
}

export fn nsh_digest_clear(storage: [*]u8) void {
    std.crypto.secureZero(u8, storage[0..nsh_digest_size(storage[0])]);
}

export fn nsh_digest_equal(result: [*]const u8, signature: [*]const u8, len: usize) bool {
    switch (len) {
        inline 20, 32, 48, 64 => |n| return std.crypto.timing_safe.eql([n]u8, result[0..n].*, signature[0..n].*),
        else => return false,
    }
}
