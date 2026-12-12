//! Opt-in per-surface timings. Only a commit ID and a monotonic timestamp
//! travel to the platform. The recorder itself stays on the engine thread.
const std = @import("std");

pub fn now() u64 {
    var ts: std.c.timespec = undefined;
    if (std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts) != 0) return 0;
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

pub fn build(start: u64, kind: []const u8, size: usize) void {
    std.debug.print("[trace] build={s} duration_us={d} bytes={d}\n", .{ kind, (now() -| start) / 1000, size });
}

pub const Stamp = struct {
    id: u64 = 0,
    submitted: u64 = 0,

    pub fn mounted(self: Stamp, start: u64, offscreen: bool) void {
        const end = now();
        std.debug.print("[trace] mount={d} backend={s} queue_us={d} mount_us={d}\n", .{
            self.id, if (offscreen) "offscreen" else "appkit", (start -| self.submitted) / 1000, (end -| start) / 1000,
        });
    }
};

pub const Phases = struct {
    last: u64,
    apply: u64 = 0,
    layout: u64 = 0,
    lists: u64 = 0,
    cells: u64 = 0,
    diff: u64 = 0,
    measure: u64 = 0,
    text: u64 = 0,
    bind: u64 = 0,
    binds: usize = 0,

    pub fn lap(self: *Phases) u64 {
        const start = self.last;
        self.last = now();
        return self.last -| start;
    }
};

pub const Recorder = struct {
    id: u64 = 0,
    trigger: []const u8 = "initial",
    events: usize = 0,
    start: u64 = 0,
    commit_start: u64 = 0,
    phases: Phases = .{ .last = 0 },

    pub fn begin(self: *Recorder, trigger: []const u8, events: usize) void {
        self.trigger = trigger;
        self.events = events;
        self.start = now();
    }

    pub fn commit(self: *Recorder) *Phases {
        self.commit_start = now();
        self.phases = .{ .last = self.commit_start };
        return &self.phases;
    }

    pub fn finish(self: *Recorder, batch: anytype) Stamp {
        const end = now();
        self.id += 1;
        const p = self.phases;
        const s = batch.stats;
        var creates: usize = 0;
        var deletes: usize = 0;
        var frames: usize = 0;
        var texts: usize = 0;
        for (batch.items) |*item| switch (item.*) {
            .create => creates += 1,
            .delete => deletes += 1,
            .frame => frames += 1,
            .text => texts += 1,
            else => {},
        };
        const dispatch = if (self.start == 0) 0 else self.commit_start -| self.start;
        std.debug.print(
            "[trace] commit={d} generation={d} trigger={s} events={d} dispatch_us={d} commit_us={d}" ++
                " apply_us={d} layout_us={d} lists_us={d} cells_us={d} diff_us={d} bind_us={d} measure_us={d} text_us={d}" ++
                " ops={d} items={d} creates={d} deletes={d} frames={d} texts={d}" ++
                " outer_layout={} binds={d} cell_layouts={d} measures={d} cache_hits={d} deferred_rows={d} markdown_bytes={d}\n",
            .{
                self.id,                   batch.generation, self.trigger,     self.events,     dispatch / 1000,     (end -| self.commit_start) / 1000,
                p.apply / 1000,            p.layout / 1000,  p.lists / 1000,   p.cells / 1000,  p.diff / 1000,       p.bind / 1000,
                p.measure / 1000,          p.text / 1000,    s.ops_applied,    s.items_emitted, creates,             deletes,
                frames,                    texts,            s.layout_ran,     p.binds,         s.list_cell_layouts, s.text_measures,
                s.text_measure_cache_hits, s.deferred_rows,  s.markdown_bytes,
            },
        );
        self.start = 0;
        return .{ .id = self.id, .submitted = now() };
    }
};
