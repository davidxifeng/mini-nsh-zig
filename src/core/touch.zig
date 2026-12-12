// AppKit posts value copies. Only the engine resolves node IDs and JS listeners.
pub const Phase = enum(u8) { start, move, end, cancel, context };

// Shared with touch.h.
pub const Event = extern struct {
    timestamp: f64,
    target: u32,
    identifier: u32,
    page_x: f32,
    page_y: f32,
    local_x: f32,
    local_y: f32,
    phase: Phase,
    mods: u8,
};
