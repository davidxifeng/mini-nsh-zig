#include "quickjs.h"
#include <stdio.h>
#include <string.h>

// Compile only. Binding checks and initialization need the real host modules.
static JSModuleDef *dependency(JSContext *ctx, const char *name, void *opaque) {
    if (!strcmp(name, "nsh") || !strcmp(name, "nsh:rt"))
        return JS_NewCModule(ctx, name, NULL);
    JS_ThrowReferenceError(ctx, "Unexpected nsh/base dependency '%s'", name);
    return NULL;
}

int compile_base(const char *source, size_t len, const char *path) {
    JSRuntime *rt = JS_NewRuntime();
    if (!rt) return -1;
    JS_SetModuleLoaderFunc(rt, NULL, dependency, NULL);
    JSContext *ctx = JS_NewContext(rt);
    if (!ctx) {
        JS_FreeRuntime(rt);
        return -1;
    }
    int status = -1;
    JSValue obj = JS_Eval(ctx, source, len, "nsh/base", JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
    size_t size;
    uint8_t *data = JS_IsException(obj) ? NULL :
        JS_WriteObject(ctx, &size, obj, JS_WRITE_OBJ_BYTECODE | JS_WRITE_OBJ_STRIP_SOURCE);
    if (data) {
        FILE *file = fopen(path, "wb");
        if (file) {
            size_t written = fwrite(data, 1, size, file);
            if (!fclose(file) && written == size) status = 0;
        }
        if (status) perror(path);
        js_free(ctx, data);
    } else {
        JSValue err = JS_GetException(ctx);
        const char *message = JS_ToCString(ctx, err);
        fprintf(stderr, "nsh/base: %s\n", message ? message : "QuickJS compilation failed");
        JS_FreeCString(ctx, message);
        JS_FreeValue(ctx, err);
    }
    JS_FreeValue(ctx, obj);
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    return status;
}
