extern const char *nsh_http_source(size_t *);
#if TARGET_OS_OSX
#include "../platform/apple/http.h"

static void http_receive(void *context, uint32_t token, int event, const void *data, size_t size) {
    NshQjsRuntime *rt = context;
    JSContext *ctx = rt->ctx;
    JSValue args[] = {JS_NewUint32(ctx, token), JS_NewInt32(ctx, event),
                      event == HttpData ? JS_NewUint8ArrayCopy(ctx, data, size) :
                      size ? JS_NewStringLen(ctx, data, size) : JS_UNDEFINED};
    JSValue ret = JS_IsException(args[2]) ? JS_EXCEPTION :
                  JS_Call(ctx, rt->http_handler, JS_UNDEFINED, 3, args);
    if (JS_IsException(ret)) {
        nsh_http_cancel(rt->http, token);
        report_callback_error(ctx, "fetch");
    }
    JS_FreeValue(ctx, ret);
    JS_FreeValue(ctx, args[2]);
}
#endif

bool qjs_http_pending(NshQjsRuntime *rt) {
#if TARGET_OS_OSX
    return rt->http && nsh_http_pending(rt->http);
#else
    return false;
#endif
}

bool qjs_http_poll(NshQjsRuntime *rt, uint64_t wake) {
#if TARGET_OS_OSX
    if (rt->http && rt->http_wake == wake) {
        nsh_http_drain(rt->http, http_receive, rt);
        return true;
    }
#endif
    return false;
}

// Private transport. One argument cancels, two acknowledge consumed
// bytes, four start a request. The same JS dispatcher serves all requests.
static JSValue js_http(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t token, count;
    if (!argc || JS_ToUint32(ctx, &token, argv[0])) return JS_EXCEPTION;
    if (argc == 1) {
        if (rt->http) nsh_http_cancel(rt->http, token);
        return JS_UNDEFINED;
    }
    if (argc == 2) {
        if (JS_ToUint32(ctx, &count, argv[1])) return JS_EXCEPTION;
        if (rt->http) nsh_http_consumed(rt->http, token, count);
        return JS_UNDEFINED;
    }
    if (argc != 4 || !JS_IsString(argv[1]) || !JS_IsFunction(ctx, argv[3]))
        return JS_ThrowTypeError(ctx, "invalid HTTP request");
    size_t len, size = 0;
    const uint8_t *body = NULL;
    if (!JS_IsNull(argv[2])) {
        body = JS_GetUint8Array(ctx, &size, argv[2]);
        if (!body && JS_HasException(ctx)) return JS_EXCEPTION;
    }
    const char *json = JS_ToCStringLen(ctx, &len, argv[1]);
    if (!json) return JS_EXCEPTION;
    if (!rt->http) {
        rt->http_handler = JS_DupValue(ctx, argv[3]);
        rt->http = nsh_http_create(rt->userdata, rt->cbs.native_wake, &rt->http_wake);
    }
    int result = nsh_http_start(rt->http, token, json, len, body, size);
    JS_FreeCString(ctx, json);
    return JS_NewInt32(ctx, result);
#else
    return JS_ThrowTypeError(ctx, "HTTP unavailable");
#endif
}

static JSValue js_parse_url(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    size_t size;
    const char *url = JS_ToCStringLen(ctx, &size, argv[0]);
    if (!url) return JS_EXCEPTION;
    const char *base = argc > 1 && !JS_IsUndefined(argv[1]) ? JS_ToCString(ctx, argv[1]) : NULL;
    char *json = strlen(url) == size ? nsh_parse_url(url, base) : NULL;
    JS_FreeCString(ctx, url);
    if (base) JS_FreeCString(ctx, base);
    if (!json) return JS_ThrowTypeError(ctx, "Invalid URL");
    JSValue parts = JS_ParseJSON(ctx, json, strlen(json), "nsh:url");
    free(json);
    return parts;
#else
    return JS_ThrowTypeError(ctx, "URL unavailable");
#endif
}

static JSValue js_http_global(JSContext *ctx, JSValue self, int index) {
    static const char *const names[] = {"fetch", "AbortController", "AbortSignal", "Headers", "Request", "Response", "DOMException", "URL", "URLSearchParams", "FormData", "ReadableStream"};
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->http_api)) {
        size_t len;
        const char *source = nsh_http_source(&len);
        JSValue factory = JS_Eval(ctx, source, len, "nsh:http", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return JS_EXCEPTION;
        JSValue args[] = { JS_NewCFunction(ctx, js_http, "transport", 4), js_codec(ctx, self, 6),
                           JS_NewCFunction(ctx, js_parse_url, "parseURL", 2),
                           JS_NewCFunction(ctx, js_random_uuid, "uuid", 0) };
        bool ok = true;
        for (int i = 0; i < 4; ++i) ok &= !JS_IsException(args[i]);
        JSValue api = ok ? JS_Call(ctx, factory, JS_UNDEFINED, 4, args) : JS_EXCEPTION;
        JS_FreeValue(ctx, factory);
        for (int i = 0; i < 4; ++i) JS_FreeValue(ctx, args[i]);
        if (JS_IsException(api)) return JS_EXCEPTION;
        rt->http_api = api;
    }
    return JS_GetPropertyStr(ctx, rt->http_api, names[index]);
}

static const JSCFunctionListEntry http_globals[] = {
    JS_CGETSET_MAGIC_DEF("fetch", js_http_global, NULL, 0),
    JS_CGETSET_MAGIC_DEF("AbortController", js_http_global, NULL, 1),
    JS_CGETSET_MAGIC_DEF("AbortSignal", js_http_global, NULL, 2),
    JS_CGETSET_MAGIC_DEF("Headers", js_http_global, NULL, 3),
    JS_CGETSET_MAGIC_DEF("Request", js_http_global, NULL, 4),
    JS_CGETSET_MAGIC_DEF("Response", js_http_global, NULL, 5),
    JS_CGETSET_MAGIC_DEF("DOMException", js_http_global, NULL, 6),
    JS_CGETSET_MAGIC_DEF("URL", js_http_global, NULL, 7),
    JS_CGETSET_MAGIC_DEF("URLSearchParams", js_http_global, NULL, 8),
    JS_CGETSET_MAGIC_DEF("FormData", js_http_global, NULL, 9),
    JS_CGETSET_MAGIC_DEF("ReadableStream", js_http_global, NULL, 10),
};
