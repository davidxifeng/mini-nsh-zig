//! Single source for the public QuickJS module, host tag lowering and .d.ts.
//! The build expands this table. No runtime reflection or source parsing.
const std = @import("std");
pub const root_id = @import("../core/ops.zig").ROOT_ID;

const Function = struct {
    name: []const u8,
    arity: u8,
    callback: []const u8,
    signature: []const u8,
    host: ?[]const u8 = null,
};

fn entry(name: []const u8, arity: u8, callback: []const u8, signature: []const u8) Function {
    return .{ .name = name, .arity = arity, .callback = callback, .signature = signature };
}

fn tag(comptime name: []const u8, host: ?[]const u8, comptime generic: bool) Function {
    const param = if (generic) "<T>" else "";
    var f = entry(name, 1, "js_nsh_placeholder_tag", param ++ "(props: " ++ name ++ "Props" ++ param ++ "): JSX.Element");
    f.host = host;
    return f;
}

pub const functions = [_]Function{
    entry("split", 2, "js_nsh_split", "<T extends object, K extends readonly (keyof T)[]>(props: T, keys: K): [Pick<T, K[number]>, Omit<T, K[number]>]"),
    entry("registerFont", 1, "js_register_font", "(source: string | Uint8Array): Promise<RegisteredFont>"),
    entry("appInfo", 0, "js_app_info", "(): AppInfo"),
    entry("inputModality", 0, "js_input_modality", "(): InputModality | null"),
    entry("fpsEnabled", 0, "js_fps_enabled", "(): boolean"),
    entry("perfStats", 0, "js_perf_stats", "(): PerfStats | null"),
    entry("setFpsEnabled", 1, "js_set_fps", "(enabled: boolean): void"),
    entry("setFpsMode", 1, "js_fps_mode", "(mode: FpsMode): void"),
    entry("announce", 1, "js_announce", "(message: string): void"),
    entry("setAccessibilityFocus", 1, "js_accessibility_focus", "(node: NodeRef): void"),
    entry("reduceMotion", 0, "js_reduce_motion", "(): boolean"),
    entry("screenReaderEnabled", 0, "js_screen_reader", "(): boolean"),
    entry("openUrl", 1, "js_open_url", "(url: string): Promise<OpenUrlResult>"),
    entry("nativeModule", 1, "js_nsh_native_module", "<T extends object = Record<string, unknown>>(specifier: string): T"),
    entry("setSnapToWindowMargin", 1, "js_snap_margin", "(points: number): void"),
    entry("horizontalSizeClass", 0, "js_horizontal_class", "(): SizeClass"),
    entry("verticalSizeClass", 0, "js_vertical_class", "(): SizeClass"),
    entry("lifecycle", 0, "js_lifecycle", "(): \"active\" | \"inactive\" | \"background\""),
    entry("accentColor", 0, "js_accent_color", "(): string | null"),
    entry("wakeCount", 0, "js_wake_count", "(): number"),
    entry("network", 0, "js_network_state", "(): NetworkState"),
    entry("fontScale", 0, "js_font_scale", "(): number"),
    entry("setFontScale", 1, "js_set_font_scale", "(scale: number | \"system\"): void"),
    entry("pixelRatio", 0, "js_pixel_ratio", "(): number"),
    entry("safeArea", 0, "js_safe_area", "(): Edges"),
    entry("safeAreaInsets", 0, "js_safe_area_insets", "(): Accessor<Edges>"),
    entry("keyboardFrame", 0, "js_keyboard_frame", "(): { height: number; duration: number }"),
    entry("reservedRegions", 0, "js_reserved_regions", "(): readonly ReservedRegion[]"),
    entry("windowSize", 0, "js_window_size", "(): Size"),
    entry("colorScheme", 0, "js_nsh_scheme", "(): ColorScheme"),
    entry("setColorScheme", 1, "js_nsh_set_scheme", "(scheme: ColorScheme | \"system\"): void"),
    entry("token", 1, "js_nsh_token", "<K extends keyof Tokens>(name: K): Tokens[K]"),
    entry("setTheme", 1, "js_nsh_set_theme", "(theme: Theme | null): void"),
    entry("localeSettings", 0, "js_locale_settings", "(): LocaleSettings"),
    entry("locale", 0, "js_nsh_locale", "(): string"),
    entry("signal", 1, "js_nsh_signal", "<T>(initial: T): Signal<T>"),
    entry("effect", 1, "js_nsh_effect", "(fn: () => void): void"),
    entry("resource", 3, "js_nsh_resource", "<S, T>(source: ResourceSource<S>, fetcher: (source: S, info: ResourceInfo) => T | Promise<T>, options?: ResourceOptions<T>): Resource<T>"),
    entry("computed", 1, "js_nsh_computed", "<T>(fn: (previous: T | undefined) => T): Accessor<T>"),
    entry("ErrorBoundary", 1, "js_error_boundary", "(props: { fallback: JSX.Element | ((error: unknown, reset: () => void) => JSX.Element); children?: JSX.Element }): JSX.Element"),
    entry("context", 1, "js_nsh_context", "<T>(defaultValue: T): Context<T>"),
    entry("cleanup", 1, "js_nsh_cleanup", "(fn: () => void): void"),
    entry("onCleanup", 1, "js_nsh_cleanup", "(fn: () => void): void"),
    entry("untracked", 1, "js_nsh_untracked", "<T>(fn: () => T): T"),
    entry("batch", 1, "js_nsh_batch", "<T>(fn: () => T): T"),
    entry("mount", 1, "js_nsh_mount", "(root: () => JSX.Element): void"),
    entry("Canvas", 1, "js_canvas", "(props: CanvasProps): JSX.Element"),
    entry("Shader", 1, "js_shader", "(props: ShaderProps): JSX.Element"),
    entry("ShaderEffect", 1, "js_shader_effect", "(props: ShaderEffectProps): JSX.Element"),
    entry("ShaderTransition", 1, "js_shader_transition", "(props: ShaderTransitionProps): JSX.Element"),
    entry("ScreenEffect", 1, "js_screen_effect", "(props: ScreenEffectProps): JSX.Element"),
    entry("ScreenTransition", 1, "js_screen_transition", "(props: ScreenTransitionProps): JSX.Element"),
    entry("nativeComponent", 2, "js_native_component", "<P extends object = {}, E extends object = {}>(name: string, spec: NativeComponentSpec<P, E>): Component<NativeComponentProps<P, E>>"),
    entry("gpuView", 2, "js_gpu_view", "<P extends object = {}, E extends object = {}>(name: string, spec: NativeComponentSpec<P, E>): Component<GpuViewProps<P, E>>"),
    entry("shadersAvailable", 0, "js_shaders_available", "(): boolean"),
    tag("View", "view", false),
    tag("Text", "text", false),
    tag("Input", "input", false),
    tag("Scroll", "scroll", false),
    entry("Video", 1, "js_video", "(props: VideoProps): JSX.Element"),
    entry("WebView", 1, "js_webview", "(props: WebViewProps): JSX.Element"),
    tag("Image", "image", false),
    tag("Overlay", "overlay", false),
    tag("If", null, true),
    tag("Each", null, true),
    tag("List", null, true),
    entry("createView", 0, "js_create_view", "(): NodeId"),
    entry("createText", 1, "js_create_text", "(text?: string): NodeId"),
    entry("createInput", 1, "js_create_input", "(placeholder?: string): NodeId"),
    entry("insert", 3, "js_insert", "(parent: NodeId, child: NodeId, before?: NodeId | null): void"),
    entry("remove", 1, "js_remove", "(id: NodeId): void"),
    entry("deleteNode", 1, "js_delete_node", "(id: NodeId): void"),
    entry("setText", 2, "js_set_text", "(id: NodeId, text: string): void"),
    entry("setInputValue", 2, "js_set_input_value", "(id: NodeId, value: string): void"),
    entry("setInputPlaceholder", 2, "js_set_input_placeholder", "(id: NodeId, placeholder: string): void"),
    entry("setInputMaxLength", 2, "js_set_input_max_length", "(id: NodeId, length: number): void"),
    entry("setDisabled", 2, "js_set_disabled", "(id: NodeId, disabled: boolean): void"),
    entry("setStyle", 2, "js_set_style", "(id: NodeId, style: StyleProp): void"),
    entry("setClass", 2, "js_set_class", "(id: NodeId, classes: string): void"),
    entry("onPress", 2, "js_on_press", "(id: NodeId, handler: () => void): void"),
    entry("onInputChange", 2, "js_on_input_change", "(id: NodeId, handler: (value: string) => void): void"),
};

pub fn hostTag(name: []const u8) ?[]const u8 {
    inline for (functions) |f| {
        if (f.host) |host| {
            if (std.mem.eql(u8, name, f.name)) return host;
        }
    }
    return null;
}

pub const registration = blk: {
    @setEvalBranchQuota(100_000);
    var out: []const u8 = "";
    for (functions) |f| {
        // These callable components carry static methods.
        if (std.mem.eql(u8, f.name, "Image") or std.mem.eql(u8, f.name, "WebView")) continue;
        out = out ++ std.fmt.comptimePrint("JS_CFUNC_DEF(\"{s}\", {d}, {s}),\n", .{ f.name, f.arity, f.callback });
    }
    out = out ++ "JS_OBJECT_DEF(\"PanResponder\", pan_funcs, sizeof(pan_funcs) / sizeof(pan_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"platform\", platform_funcs, sizeof(platform_funcs) / sizeof(platform_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"Keyboard\", keyboard_funcs, sizeof(keyboard_funcs) / sizeof(keyboard_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"Picker\", picker_funcs, sizeof(picker_funcs) / sizeof(picker_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"Notifications\", notification_funcs, sizeof(notification_funcs) / sizeof(notification_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"UrlScheme\", url_scheme_funcs, sizeof(url_scheme_funcs) / sizeof(url_scheme_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"Clipboard\", clipboard_funcs, sizeof(clipboard_funcs) / sizeof(clipboard_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"keymap\", keymap_funcs, sizeof(keymap_funcs) / sizeof(keymap_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"host\", host_funcs, sizeof(host_funcs) / sizeof(host_funcs[0]), JS_PROP_ENUMERABLE),\n";
    out = out ++ "JS_OBJECT_DEF(\"Storage\", storage_funcs, sizeof(storage_funcs) / sizeof(storage_funcs[0]), JS_PROP_ENUMERABLE),\n";
    break :blk out ++ std.fmt.comptimePrint("JS_PROP_INT32_DEF(\"ROOT_ID\", {d}, JS_PROP_CONFIGURABLE),\n", .{root_id});
};

pub const declarations = blk: {
    @setEvalBranchQuota(100_000);
    const template = @embedFile("types.d.ts.in");
    const marker = "  // @exports";
    const index = std.mem.indexOf(u8, template, marker) orelse @compileError("missing export marker");
    var out: []const u8 = "// Generated with zig build types from src/js/api.zig and src/js/types.d.ts.in.\n" ++ template[0..index];
    for (functions) |f| {
        out = out ++ "  export function " ++ f.name ++ f.signature ++ ";\n";
    }
    break :blk out ++ std.fmt.comptimePrint("  export const ROOT_ID: {d};", .{root_id}) ++ template[index + marker.len ..];
};
