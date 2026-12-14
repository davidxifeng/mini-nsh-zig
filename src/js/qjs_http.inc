extern const char *nsh_http_source(size_t *);
#if TARGET_OS_OSX
#include "../platform/apple/http.h"

static void http_receive(void *context, uint32_t token, int event, const void *data, size_t size) {
    NshQjsRuntime *rt = context;
    JSContext *ctx = rt->ctx;
    JSValue args[] = {JS_NewUint32(ctx, token), JS_NewInt32(ctx, event),
                      event == HttpData || event == SocketBinary || event == TcpRead ? JS_NewUint8ArrayCopy(ctx, data ? data : "", size) :
                      size ? JS_NewStringLen(ctx, data, size) : JS_UNDEFINED, JS_NewInt64(ctx, size)};
    JSValue ret = JS_IsException(args[2]) ? JS_EXCEPTION :
                  JS_Call(ctx, event >= TcpReady ? rt->tcp_handler : rt->http_handler, JS_UNDEFINED, 4, args);
    if (JS_IsException(ret)) {
        if (event >= TcpReady) nsh_tcp_io(rt->http, token, 3, NULL, 0);
        else nsh_http_cancel(rt->http, token);
        report_callback_error(ctx, "fetch");
    }
    JS_FreeValue(ctx, ret);
    JS_FreeValue(ctx, args[2]);
    JS_FreeValue(ctx, args[3]);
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
// bytes, three send a request chunk (null tag) or a socket operation,
// four start a request. The same JS dispatcher serves all requests.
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
    if (argc == 3 && JS_IsNull(argv[1])) {
        bool done = JS_IsNull(argv[2]);
        size_t size = 0;
        const uint8_t *data = done ? NULL : JS_GetUint8Array(ctx, &size, argv[2]);
        if (!data && JS_HasException(ctx)) return JS_EXCEPTION;
        if (rt->http) nsh_http_upload(rt->http, token, data, size, done);
        return JS_UNDEFINED;
    }
    if (argc == 3) {
        if (JS_ToUint32(ctx, &count, argv[1])) return JS_EXCEPTION;
        if (!rt->http) return JS_FALSE;
        size_t size = 0;
        if (count == 1) {
            const uint8_t *data = JS_GetUint8Array(ctx, &size, argv[2]);
            if (!data && JS_HasException(ctx)) return JS_EXCEPTION;
            return JS_NewBool(ctx, nsh_socket_send(rt->http, token, false, data, size));
        }
        const char *text = JS_ToCStringLen(ctx, &size, argv[2]);
        if (!text) return JS_EXCEPTION;
        bool ok = true;
        if (count == 0) ok = nsh_socket_send(rt->http, token, true, text, size);
        else nsh_socket_close(rt->http, token, count, text, size);
        JS_FreeCString(ctx, text);
        return JS_NewBool(ctx, ok);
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
    if (JS_IsUndefined(rt->http_handler)) rt->http_handler = JS_DupValue(ctx, argv[3]);
    if (!rt->http) {
        rt->http = nsh_http_create(rt->userdata, rt->cbs.native_wake, &rt->http_wake);
    }
    int result = nsh_http_start(rt->http, token, json, len, body, size);
    JS_FreeCString(ctx, json);
    return JS_NewInt32(ctx, result);
#else
    return JS_ThrowTypeError(ctx, "HTTP unavailable");
#endif
}

static JSValue js_tcp(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    NshQjsRuntime *rt = get_rt(ctx);
    uint32_t token, op, n;
    if (argc < 2 || JS_ToUint32(ctx, &token, argv[0]) || JS_ToUint32(ctx, &op, argv[1]))
        return JS_ThrowTypeError(ctx, "Invalid socket request");
    if (op == 0) {
        if (argc != 5 || !JS_IsFunction(ctx, argv[4]) || JS_ToUint32(ctx, &n, argv[3]) || !n || n > 65535)
            return JS_ThrowTypeError(ctx, "Invalid connect options");
        size_t len;
        const char *host = JS_ToCStringLen(ctx, &len, argv[2]);
        if (!host) return JS_EXCEPTION;
        if (JS_IsUndefined(rt->tcp_handler)) rt->tcp_handler = JS_DupValue(ctx, argv[4]);
        if (!rt->http) rt->http = nsh_http_create(rt->userdata, rt->cbs.native_wake, &rt->http_wake);
        int status = !len || strlen(host) != len ? HttpDenied : nsh_tcp_open(rt->http, token, host, n);
        JS_FreeCString(ctx, host);
        return JS_NewInt32(ctx, status);
    }
    if (!rt->http) return JS_FALSE;
    if (op == 3) return JS_NewBool(ctx, nsh_tcp_io(rt->http, token, op, NULL, 0));
    if (argc != 3) return JS_FALSE;
    if (op == 1) {
        if (JS_ToUint32(ctx, &n, argv[2])) return JS_EXCEPTION;
        return JS_NewBool(ctx, nsh_tcp_io(rt->http, token, op, NULL, n));
    }
    size_t len;
    const char *text = JS_ToCStringLen(ctx, &len, argv[2]);
    if (!text) return JS_EXCEPTION;
    bool ok = nsh_tcp_io(rt->http, token, op, text, len);
    JS_FreeCString(ctx, text);
    return JS_NewBool(ctx, ok);
#else
    return JS_ThrowTypeError(ctx, "TCP unavailable");
#endif
}

#if TARGET_OS_OSX
extern bool nsh_url_convert(uint32_t op, const char *, size_t, void *,
                            void (*)(void *, const char *, size_t));
typedef struct { JSContext *ctx; JSValue result; } UrlOutput;
static void copy_url(void *opaque, const char *text, size_t len) {
    UrlOutput *out = opaque;
    out->result = JS_NewStringLen(out->ctx, text, len);
}
#endif

static JSValue js_url_convert(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
#if TARGET_OS_OSX
    uint32_t op;
    if (argc < 2 || !JS_IsString(argv[1]) || JS_ToUint32(ctx, &op, argv[0]))
        return JS_ThrowTypeError(ctx, "Expected a string");
    size_t size;
    const char *input = JS_ToCStringLen(ctx, &size, argv[1]);
    if (!input) return JS_EXCEPTION;
    UrlOutput out = {ctx, JS_UNDEFINED};
    bool ok = nsh_url_convert(op, input, size, &out, copy_url);
    JSValue result = ok ? out.result : JS_ThrowTypeError(ctx, "Path is not absolute: %s", input);
    JS_FreeCString(ctx, input);
    return result;
#else
    return JS_ThrowTypeError(ctx, "URL unavailable");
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

// Inspect the private factory result before destroying the VM. A successful
// hot replacement can cancel work that was still live at this boundary.
static void trace_http(NshQjsRuntime *rt) {
    if (!rt->trace_native || !rt->http || JS_IsUndefined(rt->http_api)) return;
    JSContext *ctx = rt->ctx;
    JSValue stats = JS_GetPropertyStr(ctx, rt->http_api, "fetchStats");
    if (JS_IsObject(stats)) {
        const char *keys[] = {"started", "finished", "aborted", "listeners"};
        uint32_t totals[4] = {0};
        for (size_t i = 0; i < 4; ++i) {
            JSValue value = JS_GetPropertyStr(ctx, stats, keys[i]);
            JS_ToUint32(ctx, &totals[i], value);
            JS_FreeValue(ctx, value);
        }
        fprintf(stderr, "[trace] fetch_started=%u finished=%u aborted=%u listeners=%u transport_pending=%d\n",
                totals[0], totals[1], totals[2], totals[3], qjs_http_pending(rt));
    }
    JS_FreeValue(ctx, stats);
}

static JSValue js_http_global(JSContext *ctx, JSValue self, int index) {
    static const char *const names[] = {"fetch", "AbortController", "AbortSignal", "Headers", "Request", "Response", "DOMException", "URL", "URLSearchParams", "FormData", "ReadableStream", "WebSocket", "socketModule", "Event", "CustomEvent", "EventTarget",
        "ReadableStreamDefaultReader", "ReadableStreamDefaultController", "ReadableStreamBYOBReader", "ReadableStreamBYOBRequest", "ReadableByteStreamController", "CountQueuingStrategy", "ByteLengthQueuingStrategy",
        "WritableStream", "WritableStreamDefaultController", "WritableStreamDefaultWriter",
        "TransformStream", "TransformStreamDefaultController", "TextEncoderStream", "TextDecoderStream"};
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->http_api)) {
        size_t len;
        const char *source = nsh_http_source(&len);
        JSValue factory = JS_Eval(ctx, source, len, "nsh:http", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(factory)) return JS_EXCEPTION;
        JSValue args[] = { JS_NewCFunction(ctx, js_http, "transport", 4), js_codec(ctx, self, 6),
                           JS_NewCFunction(ctx, js_parse_url, "parseURL", 2),
                           JS_NewCFunction(ctx, js_random_uuid, "uuid", 0), JS_NewBool(ctx, rt->trace_native) };
        bool ok = true;
        const int count = sizeof(args) / sizeof(args[0]);
        for (int i = 0; i < count; ++i) ok &= !JS_IsException(args[i]);
        JSValue api = ok ? JS_Call(ctx, factory, JS_UNDEFINED, count, args) : JS_EXCEPTION;
        JS_FreeValue(ctx, factory);
        for (int i = 0; i < count; ++i) JS_FreeValue(ctx, args[i]);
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
    JS_CGETSET_MAGIC_DEF("WebSocket", js_http_global, NULL, 11),
    JS_CGETSET_MAGIC_DEF("Event", js_http_global, NULL, 13),
    JS_CGETSET_MAGIC_DEF("CustomEvent", js_http_global, NULL, 14),
    JS_CGETSET_MAGIC_DEF("EventTarget", js_http_global, NULL, 15),
    JS_CGETSET_MAGIC_DEF("ReadableStreamDefaultReader", js_http_global, NULL, 16),
    JS_CGETSET_MAGIC_DEF("ReadableStreamDefaultController", js_http_global, NULL, 17),
    JS_CGETSET_MAGIC_DEF("ReadableStreamBYOBReader", js_http_global, NULL, 18),
    JS_CGETSET_MAGIC_DEF("ReadableStreamBYOBRequest", js_http_global, NULL, 19),
    JS_CGETSET_MAGIC_DEF("ReadableByteStreamController", js_http_global, NULL, 20),
    JS_CGETSET_MAGIC_DEF("CountQueuingStrategy", js_http_global, NULL, 21),
    JS_CGETSET_MAGIC_DEF("ByteLengthQueuingStrategy", js_http_global, NULL, 22),
    JS_CGETSET_MAGIC_DEF("WritableStream", js_http_global, NULL, 23),
    JS_CGETSET_MAGIC_DEF("WritableStreamDefaultController", js_http_global, NULL, 24),
    JS_CGETSET_MAGIC_DEF("WritableStreamDefaultWriter", js_http_global, NULL, 25),
    JS_CGETSET_MAGIC_DEF("TransformStream", js_http_global, NULL, 26),
    JS_CGETSET_MAGIC_DEF("TransformStreamDefaultController", js_http_global, NULL, 27),
    JS_CGETSET_MAGIC_DEF("TextEncoderStream", js_http_global, NULL, 28),
    JS_CGETSET_MAGIC_DEF("TextDecoderStream", js_http_global, NULL, 29),
};

static JSValue js_socket_api(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return js_http_global(ctx, self, 12);
}
