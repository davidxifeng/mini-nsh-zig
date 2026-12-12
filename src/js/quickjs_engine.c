// QuickJS exposes module discovery, but its public evaluation API runs the
// application after linking. Compile its unmodified source here so the
// optional import checker can use the same resolver without evaluating code.
#include "../../vendor/quickjs/quickjs.c"
#include "qjs_shim.h"

static int check_binding(JSContext *ctx, NshModules *hooks, JSModuleDef *from,
                         int request, JSAtom name) {
    if (name == JS_ATOM__star_) return 0;
    JSModuleDef *target = from->req_module_entries[request].module;
    JSModuleDef *resolved;
    JSExportEntry *entry;
    JSResolveResultEnum status = js_resolve_export(ctx, &resolved, &entry, target, name);
    if (status == JS_RESOLVE_RES_FOUND) return 0;
    if (status == JS_RESOLVE_RES_EXCEPTION) return -1;
    const char *source = JS_AtomToCString(ctx, from->module_name);
    const char *module = JS_AtomToCString(ctx, target->module_name);
    const char *binding = JS_AtomToCString(ctx, name);
    int ok = source && module && binding;
    if (ok) hooks->issue(hooks->userdata, source, module, binding,
                         status == JS_RESOLVE_RES_CIRCULAR ? "circular" :
                         status == JS_RESOLVE_RES_AMBIGUOUS ? "ambiguous" : "missing");
    JS_FreeCString(ctx, source);
    JS_FreeCString(ctx, module);
    JS_FreeCString(ctx, binding);
    return ok ? 0 : -1;
}

int mini_check_bindings(JSContext *ctx, NshModules *hooks) {
    struct list_head *el;
    list_for_each(el, &ctx->loaded_modules) {
        JSModuleDef *m = list_entry(el, JSModuleDef, link);
        for (int i = 0; i < m->import_entries_count; i++) {
            const JSImportEntry *entry = &m->import_entries[i];
            if (check_binding(ctx, hooks, m, entry->req_module_idx, entry->import_name)) return -1;
        }
        for (int i = 0; i < m->export_entries_count; i++) {
            const JSExportEntry *entry = &m->export_entries[i];
            if (entry->export_type == JS_EXPORT_TYPE_INDIRECT &&
                check_binding(ctx, hooks, m, entry->u.req_module_idx, entry->local_name)) return -1;
        }
    }
    return 0;
}
