//! TimeField segment editing. Values are seconds since midnight, independent of
//! locale and daylight saving time. The owning control keeps one record.
const std = @import("std");

pub const Editor = extern struct {
    time: u32 = 0,
    segment: u32 = 0, // hour, minute, second, period
    pending: u32 = 0, // first digit plus one
    twelve: u32 = 0,
    seconds: u32 = 0,
    min: u32 = 0,
    max: u32 = 86400,

    pub const up = 10;
    pub const down = 11;
    pub const left = 12;
    pub const right = 13;
    pub const clear = 14;
    pub const hold = 15;
    pub const am = 16;
    pub const pm = 17;
    pub const select = 18;

    fn move(self: *Editor, forward: bool) void {
        const last: u32 = if (self.seconds != 0) 2 else 1;
        if (forward) {
            if (self.segment < last) self.segment += 1 else if (self.twelve != 0) {
                self.segment = 3;
            }
        } else if (self.segment == 3) self.segment = last else self.segment -|= 1;
    }

    fn clamp(self: *Editor) void {
        self.pending = 0;
        if (self.min <= self.max) self.time = std.math.clamp(self.time, self.min, self.max);
        if (self.seconds == 0) self.time -= self.time % 60;
    }

    pub fn edit(self: *Editor, action: u32) void {
        if (self.time >= 86400 or self.segment > 3 or self.pending > 10 or self.min >= 86400 or self.max > 86400) return;
        if (action == left or action == right or action == hold or action >= select) {
            self.clamp();
            if (action == right or action == left) self.move(action == right);
            if (action >= select and action < select + 4) self.segment = action - select;
            return;
        }
        const hour = self.time / 3600;
        const half = self.segment == 0 and self.twelve != 0;
        const first: u32 = @intFromBool(half);
        const last: u32 = switch (self.segment) {
            0 => if (half) 12 else 23,
            3 => 1,
            else => 59,
        };
        const unit: u32 = switch (self.segment) {
            0 => 3600,
            1 => 60,
            2 => 1,
            else => 43200,
        };
        const old = if (half) (hour + 11) % 12 + 1 else self.time / unit % (last + 1);
        var next: u32 = 0;
        var complete = true;
        switch (action) {
            0...9 => {
                if (self.segment == 3) return;
                const both = (self.pending -| 1) * 10 + action;
                if (self.pending != 0 and both >= first and both <= last) {
                    next = both;
                } else {
                    next = action;
                    complete = action * 10 > last;
                    self.pending = action + 1;
                }
            },
            up, down => {
                self.pending = 0;
                if (self.min <= self.max and ((action == up and self.time >= self.max) or (action == down and self.time <= self.min))) return;
                next = if (action == up) (if (old == last) first else old + 1) else (if (old == first) last else old - 1);
            },
            clear => {},
            am, pm => if (self.segment == 3) {
                next = action - am;
            } else return,
            else => return,
        }
        const before = if (half) hour % 12 else old;
        self.time = self.time - before * unit + (if (half) next % 12 else next) * unit;
        // A pending digit is not yet a complete hour. Clamping it would
        // change the second digit the user is about to enter.
        if (complete) {
            self.clamp();
            if (action < 10) self.move(true);
        }
    }
};

test "an incomplete hour holds its digit and only a completed segment clamps" {
    var editor = Editor{ .time = 9 * 3600 + 1800, .min = 9 * 3600, .max = 17 * 3600 + 1800 };
    editor.edit(0);
    try std.testing.expect(editor.pending == 1 and editor.time == 1800);
    editor.edit(8);
    try std.testing.expect(editor.time == 9 * 3600 and editor.segment == 1);
    editor.edit(Editor.down);
    try std.testing.expectEqual(9 * 3600, editor.time);
    editor.edit(Editor.left);
    editor.edit(1);
    editor.edit(8);
    try std.testing.expectEqual(17 * 3600 + 1800, editor.time);
}

test "twelve hour clock advances to period without crossing noon" {
    var editor = Editor{ .time = 21 * 3600 + 1800, .twelve = 1, .min = 18 * 3600, .max = 9 * 3600 };
    editor.edit(2);
    editor.edit(4);
    editor.edit(5);
    try std.testing.expect(editor.segment == 3 and editor.time == 14 * 3600 + 45 * 60);
    editor.edit(Editor.am);
    try std.testing.expectEqual(2 * 3600 + 45 * 60, editor.time);
}
