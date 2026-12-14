#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFData.h>

extern const char *nsh_picker_source(size_t *);

static void *picked_release(JSRuntime *rt, void *opaque, void *ptr, size_t size) {
    if (!size) CFRelease(opaque);
    return NULL;
}
// The CFData-backed buffer is private to this closure. The app gets
// an independent, mutable buffer for the requested portion only.
static JSValue picked_read(JSContext *ctx, JSValue self, int argc, JSValue *argv, int magic, JSValue *data) {
    uint32_t offset, len;
    size_t available;
    if (argc != 2 || JS_ToUint32(ctx, &offset, argv[0]) || JS_ToUint32(ctx, &len, argv[1]))
        return JS_ThrowTypeError(ctx, "invalid file slice");
    uint8_t *src = JS_GetArrayBuffer(ctx, &available, data[0]);
    if (!src) return JS_EXCEPTION;
    if (offset > available || len > available - offset) return JS_ThrowRangeError(ctx, "file slice exceeds size");
    return copy_binary_slice(ctx, src + offset, len);
}

static JSValue picked_reader(JSContext *ctx, CFDataRef bytes) {
    size_t len = CFDataGetLength(bytes);
    JSValue storage = len ? JS_NewArrayBuffer(ctx, (uint8_t *)CFDataGetBytePtr(bytes), len, 0, picked_release,
                                               (void *)bytes, false) : JS_NewArrayBufferCopy(ctx, NULL, 0);
    if (JS_IsException(storage)) return storage;
    if (len) CFRetain(bytes);
    JSValue reader = JS_NewCFunctionData(ctx, picked_read, 2, 0, 1, &storage);
    JS_FreeValue(ctx, storage);
    return reader;
}

static JSValue picker_result(JSContext *ctx, void *pick) {
    JSValue result = JS_NewArray(ctx);
    if (!pick || JS_IsException(result)) return result;
    CFArrayRef rows = pick;
    for (CFIndex i = 0; i < CFArrayGetCount(rows); ++i) {
        CFArrayRef row = CFArrayGetValueAtIndex(rows, i);
        CFDataRef meta = CFArrayGetValueAtIndex(row, 0);
        JSValue pair = JS_NewArray(ctx);
        if (JS_IsException(pair)) goto fail;
        JSValue json = JS_NewStringLen(ctx, (const char *)CFDataGetBytePtr(meta), CFDataGetLength(meta));
        if (JS_IsException(json) || JS_DefinePropertyValueUint32(ctx, pair, 0, json, JS_PROP_C_W_E) < 0) {
            JS_FreeValue(ctx, pair);
            goto fail;
        }
        if (CFArrayGetCount(row) > 1) {
            JSValue read = picked_reader(ctx, CFArrayGetValueAtIndex(row, 1));
            if (JS_IsException(read) || JS_DefinePropertyValueUint32(ctx, pair, 1, read, JS_PROP_C_W_E) < 0) {
                JS_FreeValue(ctx, pair);
                goto fail;
            }
        }
        if (JS_DefinePropertyValueUint32(ctx, result, (uint32_t)i, pair, JS_PROP_C_W_E) < 0) goto fail;
    }
    return result;
fail:
    JS_FreeValue(ctx, result);
    return JS_EXCEPTION;
}

static JSValue js_pick(JSContext *ctx, JSValue self, int argc, JSValue *argv, int image) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->picker)) {
        size_t len;
        const char *source = nsh_picker_source(&len);
        JSValue init = JS_Eval(ctx, source, len, "nsh:picker", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return JS_EXCEPTION;
        JSValue args[] = {JS_NewCFunctionMagic(ctx, desktop_call, "files", 1, JS_CFUNC_generic_magic, PICK_FILES),
                          JS_NewCFunctionMagic(ctx, desktop_call, "images", 1, JS_CFUNC_generic_magic, PICK_IMAGES),
                          js_codec(ctx, JS_UNDEFINED, 5)};
        JSValue fn = JS_IsException(args[0]) || JS_IsException(args[1]) || JS_IsException(args[2]) ?
            JS_EXCEPTION : JS_Call(ctx, init, JS_UNDEFINED, 3, args);
        JS_FreeValue(ctx, init);
        for (int i = 0; i < 3; ++i) JS_FreeValue(ctx, args[i]);
        if (JS_IsException(fn)) return fn;
        rt->picker = fn;
    }
    JSValue input[] = {JS_NewBool(ctx, image), argc ? argv[0] : JS_UNDEFINED};
    return JS_Call(ctx, rt->picker, JS_UNDEFINED, 2, input);
}
static const JSCFunctionListEntry picker_funcs[] = {
    JS_CFUNC_MAGIC_DEF("pickFiles", 1, js_pick, 0),
    JS_CFUNC_MAGIC_DEF("pickImages", 1, js_pick, 1),
};

// JSON and native paths precede the data. A drop has one slot per
// PickedFile (null for oversized files, otherwise [bytes, modified?]).
// Keep the Picker reader's slice semantics and avoid a base64 round trip.
static JSValue transfer_files(JSContext *ctx, JSValue event, CFArrayRef packet, uint8_t kind) {
    bool rich = kind == NshPasteFiles;
    bool drop = kind == NshFileDrop;
    JSValue files = JS_GetPropertyStr(ctx,event,"files");
    if (JS_IsException(files)) { JS_FreeValue(ctx,event); return files; }
    JSValue make = rich ? JS_UNDEFINED : js_codec(ctx, JS_UNDEFINED, 5);
    if (JS_IsException(make)) goto fail;
    for (CFIndex i = 2; i < CFArrayGetCount(packet); i++) {
        CFTypeRef row = CFArrayGetValueAtIndex(packet,i);
        if (drop && row == kCFNull) continue;
        CFDataRef data = drop ? CFArrayGetValueAtIndex(row,0) : row;
        JSValue meta = JS_GetPropertyUint32(ctx,files,i-2);
        if (JS_IsException(meta)) goto fail;
        // Rich editors receive mutable bytes. Copy the native snapshot once
        // into QuickJS, keeping both the file data and the JSON path bounded.
        if (rich) {
            JSValue bytes = JS_NewUint8ArrayCopy(ctx,CFDataGetBytePtr(data),CFDataGetLength(data));
            int rc = JS_IsException(bytes) ? -1 : JS_SetPropertyStr(ctx,meta,"data",bytes);
            JS_FreeValue(ctx,meta);
            if (rc < 0) goto fail;
            continue;
        }
        JSValue modified = JS_UNDEFINED;
        if (drop && CFArrayGetCount(row) > 1) {
            double ms;
            if (CFNumberGetValue(CFArrayGetValueAtIndex(row,1),kCFNumberDoubleType,&ms))
                modified = JS_NewFloat64(ctx,ms);
        }
        JSValue args[] = {JS_GetPropertyStr(ctx,meta,"name"), JS_GetPropertyStr(ctx,meta,"type"),
                          JS_NewInt64(ctx,CFDataGetLength(data)), modified, picked_reader(ctx,data)};
        JSValue file = JS_IsException(args[0]) || JS_IsException(args[1]) || JS_IsException(args[4])
            ? JS_EXCEPTION : JS_Call(ctx,make,JS_UNDEFINED,5,args);
        for (int j=0; j<5; ++j) JS_FreeValue(ctx,args[j]);
        int rc = JS_IsException(file) ? -1 : drop ? JS_SetPropertyStr(ctx,meta,"file",file) :
            JS_SetPropertyUint32(ctx,files,i-2,file);
        JS_FreeValue(ctx,meta);
        if (rc < 0) goto fail;
    }
    JS_FreeValue(ctx,make);
    JS_FreeValue(ctx,files);
    return event;
fail:
    JS_FreeValue(ctx,make);
    JS_FreeValue(ctx,files);
    JS_FreeValue(ctx,event);
    return JS_EXCEPTION;
}
