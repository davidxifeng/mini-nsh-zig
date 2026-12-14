const std = @import("std");

extern fn compile_base(source: [*:0]const u8, len: usize, out: [*:0]const u8) c_int;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (compile_base(source, source.len, args[1]) != 0) return error.BaseCompilationFailed;
}

const source =
    @embedFile("menu.js") ++
    @embedFile("classes.js") ++
    @embedFile("component_host.js") ++
    @embedFile("base.js") ++ "\n" ++
    @embedFile("avatar.js") ++ "\n" ++
    @embedFile("sheet.js") ++ "\n" ++
    @embedFile("emoji_picker.js") ++ "\n" ++
    @embedFile("color_picker.js") ++ "\n" ++
    @embedFile("carousel.js") ++ "\n" ++
    @embedFile("toast.js") ++ "\n" ++
    @embedFile("fields.js") ++ "\n" ++
    @embedFile("dock.js") ++ "\n" ++
    @embedFile("data_table.js") ++ "\n" ++
    @embedFile("calendar.js") ++ "\n" ++
    @embedFile("disclosure.js") ++ "\n" ++
    @embedFile("text_view.js") ++ "\n" ++
    @embedFile("text_selection.js") ++ "\n" ++
    @embedFile("editor_completion.js") ++ "\n" ++
    @embedFile("editor_folds.js") ++ "\n" ++
    @embedFile("editor_indent.js") ++ "\n" ++
    @embedFile("terminal.js") ++ "\n" ++
    @embedFile("diff_patch.js") ++ "\n" ++
    @embedFile("diff.js") ++ "\n" ++
    @embedFile("editor.js") ++ "\n" ++
    @embedFile("rich_html.js") ++ "\n" ++
    @embedFile("rich_schema.js") ++ "\n" ++
    @embedFile("rich_search.js") ++ "\n" ++
    @embedFile("rich_format.js") ++ "\n" ++
    @embedFile("rich_history.js") ++ "\n" ++
    @embedFile("rich_replace.js") ++ "\n" ++
    @embedFile("rich_commands.js") ++ "\n" ++
    @embedFile("rich_extensions.js") ++ "\n" ++
    @embedFile("rich_plugins.js") ++ "\n" ++
    @embedFile("rich_tables.js") ++ "\n" ++
    @embedFile("rich_editor.js") ++ "\n" ++
    @embedFile("options.js") ++ "\n" ++
    @embedFile("tree.js");
