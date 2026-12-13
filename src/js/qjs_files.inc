// Engine-side promise endpoints for src/js/files.zig. No JSContext or
// backing ArrayBuffer is touched on the file worker.
typedef struct {
    JSContext *ctx;
    JSValue settle[2], path, dest;
    uint32_t op, flags;
    // A private native consumer can use granted bytes before the file
    // worker releases them, without allocating a JS copy of the whole file.
    JSValue (*consume)(JSContext *, uint32_t, const uint8_t *, size_t);
    uint32_t handle;
} FilePromise;
typedef struct { const char *name; bool directory; } FileEntry;
typedef struct {
    const char *code;
    const uint8_t *data;
    size_t len;
    const FileEntry *entries;
    double size, mtime, atime, birthtime;
    uint32_t mode;
    bool found;
} FileResult;

static const char *file_ops[] = {"readFile","writeFile","mkdir","exists","unlink","rmdir","rename","stat","lstat","readlink","readdir","openPath","revealPath","moveToTrash"};

static JSValue file_error(FilePromise *task, const char *code) {
    JSContext *ctx = task->ctx;
    JSValue error;
    if (!strcmp(code, "ERR_OUT_OF_RANGE") || !strcmp(code, "ERR_INVALID_ARG_VALUE")) {
        if (!strcmp(code, "ERR_OUT_OF_RANGE")) JS_ThrowRangeError(ctx, "file size limit exceeded");
        else JS_ThrowTypeError(ctx, "invalid file argument");
        error = JS_GetException(ctx);
    } else {
        error = JS_NewError(ctx);
        if (JS_IsException(error)) return error;
        JS_DefinePropertyValueStr(ctx, error, "message", JS_NewString(ctx, code), JS_PROP_C_W_E);
    }
    JS_DefinePropertyValueStr(ctx, error, "code", JS_NewString(ctx, code), JS_PROP_C_W_E);
    JS_DefinePropertyValueStr(ctx, error, "syscall", JS_NewString(ctx, file_ops[task->op]), JS_PROP_C_W_E);
    JS_DefinePropertyValueStr(ctx, error, "path", JS_DupValue(ctx, task->path), JS_PROP_C_W_E);
    if (task->op == 6) JS_DefinePropertyValueStr(ctx, error, "dest", JS_DupValue(ctx, task->dest), JS_PROP_C_W_E);
    if (!strcmp(code, "ERR_ACCESS_DENIED")) {
        JS_DefinePropertyValueStr(ctx, error, "permission", JS_NewString(ctx, "fs"), JS_PROP_C_W_E);
        JS_DefinePropertyValueStr(ctx, error, "resource", JS_DupValue(ctx, task->path), JS_PROP_C_W_E);
    }
    return error;
}

static JSValue file_value(FilePromise *task, const FileResult *result) {
    JSContext *ctx = task->ctx;
    if (result->code) return file_error(task, result->code);
    switch (task->op) {
        case 0:
            if (task->consume) return task->consume(ctx, task->handle, result->data, result->len);
            if (!task->flags) return JS_NewUint8ArrayCopy(ctx, result->data, result->len);
            return JS_NewStringLen(ctx, (const char *)result->data, result->len);
        case 3: return JS_NewBool(ctx, result->found);
        case 7: case 8: {
            JSValue array = JS_NewArray(ctx);
            if (JS_IsException(array)) return array;
            double numbers[] = {result->size, result->mode, result->mtime, result->atime, result->birthtime};
            for (int i = 0; i < 5; ++i) {
                if (JS_DefinePropertyValueUint32(ctx, array, i, JS_NewFloat64(ctx, numbers[i]), JS_PROP_C_W_E) < 0) {
                    JS_FreeValue(ctx, array);
                    return JS_EXCEPTION;
                }
            }
            return array;
        }
        case 13: if (!result->len) return JS_NULL; /* fall through */
        case 9: return JS_NewStringLen(ctx, (const char *)result->data, result->len);
        case 10: {
            JSValue array = JS_NewArray(ctx);
            if (JS_IsException(array)) return array;
            uint32_t at = 0;
            for (size_t i = 0; i < result->len; ++i) {
                const FileEntry *e = result->entries + i;
                JSValue name = JS_NewString(ctx, e->name);
                if (JS_IsException(name) ||
                    JS_DefinePropertyValueUint32(ctx, array, at++, name, JS_PROP_C_W_E) < 0 ||
                    (task->flags && JS_DefinePropertyValueUint32(ctx, array, at++, JS_NewBool(ctx, e->directory), JS_PROP_C_W_E) < 0)) {
                    JS_FreeValue(ctx, array);
                    return JS_EXCEPTION;
                }
            }
            return array;
        }
        default: return JS_UNDEFINED;
    }
}

void qjs_file_finish(void *ptr, const FileResult *result) {
    FilePromise *task = ptr;
    JSContext *ctx = task->ctx;
    if (result) {
        JSValue value = file_value(task, result);
        bool reject = result->code || JS_IsException(value);
        if (JS_IsException(value)) value = JS_GetException(ctx);
        JSValue ret = JS_Call(ctx, task->settle[reject], JS_UNDEFINED, 1, &value);
        JS_FreeValue(ctx, value);
        if (JS_IsException(ret)) report_callback_error(ctx, "file");
        JS_FreeValue(ctx, ret);
    }
    JS_FreeValue(ctx, task->settle[0]);
    JS_FreeValue(ctx, task->settle[1]);
    JS_FreeValue(ctx, task->path);
    JS_FreeValue(ctx, task->dest);
    js_free(ctx, task);
}

static JSValue start_file_op(JSContext *ctx, int argc, JSValue *argv,
                             JSValue (*consume)(JSContext *, uint32_t, const uint8_t *, size_t),
                             uint32_t handle) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t op, flags;
    if (argc < 4 || JS_ToUint32(ctx, &op, argv[0]) || op >= sizeof(file_ops)/sizeof(*file_ops) ||
        JS_ToUint32(ctx, &flags, argv[3]) || !JS_IsString(argv[1]))
        return JS_ThrowTypeError(ctx, "invalid file operation or path");
    FilePromise *task = js_mallocz(ctx, sizeof(*task));
    if (!task) return JS_EXCEPTION;
    task->ctx = ctx;
    task->consume = consume;
    task->handle = handle;
    task->op = op;
    task->flags = flags;
    JSValue promise = JS_NewPromiseCapability(ctx, task->settle);
    if (JS_IsException(promise)) { js_free(ctx, task); return promise; }
    task->path = JS_DupValue(ctx, argv[1]);
    task->dest = op == 6 ? JS_DupValue(ctx, argv[2]) : JS_UNDEFINED;
    NshFileRequest req = {.task = task, .op = op, .flags = flags, .data = (const uint8_t *)""};
    req.path = JS_ToCStringLen(ctx, &req.path_len, argv[1]);
    const char *str = NULL;
    if (op == 1 || op == 6) {
        if (JS_IsString(argv[2])) {
            str = JS_ToCStringLen(ctx, &req.len, argv[2]);
            req.data = (const uint8_t *)str;
        } else if (op == 1 && JS_GetTypedArrayType(argv[2]) == JS_TYPED_ARRAY_UINT8) {
            req.data = JS_GetUint8Array(ctx, &req.len, argv[2]);
            if (!req.data && !req.len && !JS_HasException(ctx)) req.data = (const uint8_t *)"";
        } else req.data = NULL;
    }
    const char *code = req.path && req.data ? rt->cbs.file_start(rt->userdata, &req) : "ERR_INVALID_ARG_VALUE";
    if (str) JS_FreeCString(ctx, str);
    if (req.path) JS_FreeCString(ctx, req.path);
    if (code) {
        if (JS_HasException(ctx)) {
            qjs_file_finish(task, NULL);
            JS_FreeValue(ctx, promise);
            return JS_EXCEPTION;
        }
        qjs_file_finish(task, &(FileResult){.code = code});
    }
    return promise;
}

static JSValue js_file_op(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return start_file_op(ctx, argc, argv, NULL, 0);
}
