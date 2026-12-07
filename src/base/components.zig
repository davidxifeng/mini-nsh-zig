//! Headless base components (`nsh-base` layer).
//!
//! Mirrors `crates/nsh-base/` (`button.rs`, `switch.rs`):
//! - Zero hardcoded visual look (no default colors, radii, or fonts).
//! - Components own structure, controlled state, and interaction behavior;
//!   the app provides styles (including reactive style functions) and callbacks.

const std = @import("std");
const core = @import("../core/root.zig");
const ops = core.ops;
const reactive = core.reactive;
const UiContext = core.ui.UiContext;

pub const Button = struct {
    pub const Props = struct {
        label: []const u8,
        disabled: ?reactive.Signal(bool) = null,
        container_style: *const fn (hovered_or_disabled: bool) ops.Style,
        label_style: *const fn (disabled: bool) ops.Style,
        on_press_ptr: *anyopaque,
        on_press_fn: *const fn (ptr: *anyopaque, ui: *UiContext) void,
    };

    /// Mounts an unstyled Button (`view` + `text`) and returns the container `NodeId`.
    pub fn mount(ui: *UiContext, parent: ops.NodeId, props: Props) !ops.NodeId {
        const container_id = try ui.view(parent, props.container_style(false));
        const label_id = try ui.text(container_id, props.label, props.label_style(false));
        _ = label_id;

        const HandlerState = struct {
            disabled: ?reactive.Signal(bool),
            on_press_ptr: *anyopaque,
            on_press_fn: *const fn (ptr: *anyopaque, ui: *UiContext) void,

            fn handle(ptr: *anyopaque, ctx: *UiContext) void {
                const st: *@This() = @ptrCast(@alignCast(ptr));
                if (st.disabled) |d| {
                    if (d.getUntracked()) return;
                }
                st.on_press_fn(st.on_press_ptr, ctx);
            }
        };
        const hstate = try ui.allocState(HandlerState, .{
            .disabled = props.disabled,
            .on_press_ptr = props.on_press_ptr,
            .on_press_fn = props.on_press_fn,
        });
        try ui.onPress(container_id, hstate, HandlerState.handle);

        if (props.disabled) |dis_sig| {
            const StyleBind = struct {
                ui: *UiContext,
                container_id: ops.NodeId,
                disabled: reactive.Signal(bool),
                style_fn: *const fn (bool) ops.Style,

                fn run(s: *@This(), _: *reactive.Graph) void {
                    const is_dis = s.disabled.get();
                    s.ui.setStyle(s.container_id, s.style_fn(is_dis)) catch {};
                }
            };
            _ = try ui.effect(StyleBind, .{
                .ui = ui,
                .container_id = container_id,
                .disabled = dis_sig,
                .style_fn = props.container_style,
            }, StyleBind.run);
        }

        return container_id;
    }
};

pub const Switch = struct {
    pub const Props = struct {
        checked: reactive.Signal(bool),
        track_style: *const fn (checked: bool) ops.Style,
        thumb_style: *const fn (checked: bool) ops.Style,
        on_change_ptr: *anyopaque,
        on_change_fn: *const fn (ptr: *anyopaque, next_checked: bool) void,
    };

    /// Mounts a controlled headless Switch (track `view` + thumb `view`).
    /// Pressing the track does NOT mutate `checked` directly—it calls `on_change(next)`
    /// and lets the app own the state (exact NSH controlled component contract).
    pub fn mount(ui: *UiContext, parent: ops.NodeId, props: Props) !ops.NodeId {
        const init_checked = props.checked.getUntracked();
        const track_id = try ui.view(parent, props.track_style(init_checked));
        const thumb_id = try ui.view(track_id, props.thumb_style(init_checked));

        const PressState = struct {
            checked: reactive.Signal(bool),
            on_change_ptr: *anyopaque,
            on_change_fn: *const fn (ptr: *anyopaque, next_checked: bool) void,

            fn handle(ptr: *anyopaque, _: *UiContext) void {
                const st: *@This() = @ptrCast(@alignCast(ptr));
                const cur = st.checked.getUntracked();
                st.on_change_fn(st.on_change_ptr, !cur);
            }
        };
        const pstate = try ui.allocState(PressState, .{
            .checked = props.checked,
            .on_change_ptr = props.on_change_ptr,
            .on_change_fn = props.on_change_fn,
        });
        try ui.onPress(track_id, pstate, PressState.handle);

        const BindState = struct {
            ui: *UiContext,
            track_id: ops.NodeId,
            thumb_id: ops.NodeId,
            checked: reactive.Signal(bool),
            track_style: *const fn (bool) ops.Style,
            thumb_style: *const fn (bool) ops.Style,

            fn run(s: *@This(), _: *reactive.Graph) void {
                const val = s.checked.get();
                s.ui.setStyle(s.track_id, s.track_style(val)) catch {};
                s.ui.setStyle(s.thumb_id, s.thumb_style(val)) catch {};
            }
        };
        _ = try ui.effect(BindState, .{
            .ui = ui,
            .track_id = track_id,
            .thumb_id = thumb_id,
            .checked = props.checked,
            .track_style = props.track_style,
            .thumb_style = props.thumb_style,
        }, BindState.run);

        return track_id;
    }
};
