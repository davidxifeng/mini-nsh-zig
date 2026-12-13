// AppKit posts value copies. Only the engine resolves node IDs and JS listeners.
pub const Phase = enum(u8) { start, move, end, cancel, context, mouse_enter, mouse_move, mouse_leave, mouse_up };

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
    pressed_button: u8 = 0,
    button: u8 = 0,
    no_pointer: u8 = 0,
};
