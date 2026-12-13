// Operation numbers match core/desktop.zig. All JS references stay on the
// engine thread, including while waiting for AppKit to answer.
enum { CLIP_TEXT, CLIP_ITEM, CLIP_READ, CLIP_HAS, CLIP_FILES, OPEN_URL, CLIP_WRITE_IMAGE, CLIP_HAS_IMAGE, CLIP_IMAGE, PICK_FILES, PICK_IMAGES, SHOW_ALERT, REGISTER_SHORTCUT = 16, PICK_SAVE_PATH = 22, LOGIN_STATUS = 26, LOGIN_SET, NOTIFICATION = 29, SCREEN_COLOR };
extern bool nsh_can_sample_color(void *);
static JSValue js_can_sample_color(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewBool(ctx,nsh_can_sample_color(get_rt(ctx)->userdata));
}
static JSValue picker_result(JSContext *ctx, void *pick);
typedef struct {
    JSContext *ctx;
    JSValue settle[2];
    int op;
} DesktopPromise;
extern const char *nsh_desktop_start(void *, void *, int, const char *, size_t, const char *, size_t);

static void desktop_settle(DesktopPromise *p, JSValue value, bool reject) {
    JSContext *ctx = p->ctx;
    if (JS_IsException(value)) {
        value = JS_GetException(ctx);
        reject = true;
    }
    JSValue result = JS_Call(ctx, p->settle[reject], JS_UNDEFINED, 1, &value);
    if (JS_IsException(result)) report_callback_error(ctx, "desktop");
    JS_FreeValue(ctx, result);
    JS_FreeValue(ctx, value);
}

static JSValue desktop_error(JSContext *ctx, int op, const char *code, JSValue resource) {
    if (!strcmp(code, "ERR_INVALID_ARG_VALUE"))
        return JS_ThrowTypeError(ctx, op == OPEN_URL ? "openUrl requires an absolute external URL" : "invalid clipboard argument");
    JSValue err = JS_NewError(ctx);
    if (JS_IsException(err)) return err;
    const char *permission = op == NOTIFICATION ? "notifications" : (op == LOGIN_SET || op == REGISTER_SHORTCUT) ? "application" : op == OPEN_URL ? "openUrl" : op >= PICK_FILES ? "picker" : "clipboard";
    JS_DefinePropertyValueStr(ctx, err, "message", JS_NewString(ctx, code), JS_PROP_C_W_E);
    JS_DefinePropertyValueStr(ctx, err, "code", JS_NewString(ctx, code), JS_PROP_C_W_E);
    if (!strcmp(code, "ERR_ACCESS_DENIED")) {
        JS_DefinePropertyValueStr(ctx, err, "permission", JS_NewString(ctx, permission), JS_PROP_C_W_E);
        JS_DefinePropertyValueStr(ctx, err, "resource", op == OPEN_URL ? JS_DupValue(ctx, resource) : JS_NewString(ctx, ""), JS_PROP_C_W_E);
    }
    return err;
}

static void desktop_drop(DesktopPromise *p) {
    JS_FreeValue(p->ctx, p->settle[0]);
    JS_FreeValue(p->ctx, p->settle[1]);
    js_free(p->ctx, p);
}

void qjs_desktop_finish(DesktopPromise *p, int status, const char *data, size_t len, uint32_t width, uint32_t height, void *pick) {
    JSContext *ctx = p->ctx;
    if (data || pick) {
        JSValue value = JS_UNDEFINED;
        if (status < 0) value = desktop_error(ctx, p->op, status == -2 ? "ERR_NSH_QUOTA_EXCEEDED" :
            status == -3 ? "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM" : status == -4 ? "EACCES" : "EIO", JS_UNDEFINED);
        else switch (p->op) {
            case SCREEN_COLOR: case PICK_SAVE_PATH: value = status ? JS_NewStringLen(ctx, data, len) : JS_NULL; break;
            case PICK_FILES: case PICK_IMAGES: value = picker_result(ctx, pick); break;
            case CLIP_TEXT: case CLIP_ITEM: value = JS_NewString(ctx, status ? "written" : "failed"); break;
            case CLIP_READ: value = JS_NewStringLen(ctx, data, len); break;
            case NOTIFICATION: value = JS_NewStringLen(ctx,data,len); break;
            case LOGIN_SET: break;
            case LOGIN_STATUS: case REGISTER_SHORTCUT: case CLIP_HAS: case CLIP_HAS_IMAGE: value = JS_NewBool(ctx, status); break;
            case SHOW_ALERT: case CLIP_FILES: {
                char *json = js_strndup(ctx, data, len);
                value = json ? JS_ParseJSON(ctx, json, len, p->op == SHOW_ALERT ? "<alert>" : "<clipboard>") : JS_EXCEPTION;
                js_free(ctx, json);
                break;
            }
            case CLIP_WRITE_IMAGE: break;
            case CLIP_IMAGE: {
                if (!status) { value = JS_NULL; break; }
                JSValue url = JS_NewStringLen(ctx, data, len);
                if (JS_IsException(url)) { value = JS_EXCEPTION; break; }
                JSValue size = JS_NewObject(ctx);
                if (JS_IsException(size)) { JS_FreeValue(ctx, url); value = JS_EXCEPTION; break; }
                JS_DefinePropertyValueStr(ctx, size, "width", JS_NewUint32(ctx, width), JS_PROP_C_W_E);
                JS_DefinePropertyValueStr(ctx, size, "height", JS_NewUint32(ctx, height), JS_PROP_C_W_E);
                value = JS_NewObject(ctx);
                if (JS_IsException(value)) { JS_FreeValue(ctx, size); JS_FreeValue(ctx, url); break; }
                JS_DefinePropertyValueStr(ctx, value, "size", size, JS_PROP_C_W_E);
                JS_DefinePropertyValueStr(ctx, value, "url", url, JS_PROP_C_W_E);
                break;
            }
            case OPEN_URL:
                value = JS_NewObject(ctx);
                if (!JS_IsException(value)) JS_DefinePropertyValueStr(ctx, value, "opened", JS_NewBool(ctx, status), JS_PROP_C_W_E);
                break;
        }
        desktop_settle(p, value, status < 0);
    }
    desktop_drop(p);
}

static JSValue desktop_call(JSContext *ctx, JSValue self, int argc, JSValue *argv, int op) {
    if (op == REGISTER_SHORTCUT && argc > 1 && JS_IsFunction(ctx, argv[1])) {
        NshQjsRuntime *rt = get_rt(ctx);
        JS_FreeValue(ctx,rt->shell_handler);
        rt->shell_handler = JS_DupValue(ctx,argv[1]);
    }
    DesktopPromise *p = js_mallocz(ctx, sizeof(*p));
    if (!p) return JS_EXCEPTION;
    p->ctx = ctx;
    p->op = op;
    JSValue promise = JS_NewPromiseCapability(ctx, p->settle);
    if (JS_IsException(promise)) { js_free(ctx, p); return promise; }
    JSValue value = JS_UNDEFINED, html = JS_UNDEFINED;
    if (op == CLIP_ITEM && argc && JS_IsObject(argv[0])) {
        value = JS_GetPropertyStr(ctx, argv[0], "text");
        if (!JS_IsException(value)) html = JS_GetPropertyStr(ctx, argv[0], "html");
    } else if ((op == CLIP_TEXT || op == CLIP_WRITE_IMAGE || op == OPEN_URL || op >= PICK_FILES) && argc) value = JS_DupValue(ctx, argv[0]);
    size_t len = 0, hlen = 0;
    const char *str = NULL, *fragment = NULL;
    const char *code = "ERR_INVALID_ARG_VALUE";
    if ((op == CLIP_TEXT || op == CLIP_ITEM || op == CLIP_WRITE_IMAGE || op == OPEN_URL) && !JS_IsString(value)) goto done;
    if (!JS_IsNull(html) && !JS_IsUndefined(html) && !JS_IsString(html)) goto done;
    if (JS_IsString(value) && !(str = JS_ToCStringLen(ctx, &len, value))) goto done;
    if (JS_IsString(html) && !(fragment = JS_ToCStringLen(ctx, &hlen, html))) goto done;
    code = nsh_desktop_start(get_rt(ctx)->userdata, p, op, str ? str : "", len, fragment ? fragment : "", hlen);
done:
    if (str) JS_FreeCString(ctx, str);
    if (fragment) JS_FreeCString(ctx, fragment);
    if (code) {
        if (op == LOGIN_STATUS && (!strcmp(code, "ERR_ACCESS_DENIED") || !strcmp(code, "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM"))) {
            desktop_settle(p, JS_FALSE, false);
        } else {
            JSValue error = JS_HasException(ctx) ? JS_EXCEPTION : desktop_error(ctx, op, code, value);
            desktop_settle(p, error, true);
        }
        desktop_drop(p);
    }
    JS_FreeValue(ctx, value);
    JS_FreeValue(ctx, html);
    return promise;
}

static JSValue js_open_url(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return desktop_call(ctx, self, argc, argv, OPEN_URL);
}

static const JSCFunctionListEntry clipboard_funcs[] = {
    JS_CFUNC_MAGIC_DEF("writeText", 1, desktop_call, CLIP_TEXT),
    JS_CFUNC_MAGIC_DEF("write", 1, desktop_call, CLIP_ITEM),
    JS_CFUNC_MAGIC_DEF("readText", 0, desktop_call, CLIP_READ),
    JS_CFUNC_MAGIC_DEF("hasText", 0, desktop_call, CLIP_HAS),
    JS_CFUNC_MAGIC_DEF("writeImage", 1, desktop_call, CLIP_WRITE_IMAGE),
    JS_CFUNC_MAGIC_DEF("hasImage", 0, desktop_call, CLIP_HAS_IMAGE),
    JS_CFUNC_MAGIC_DEF("readImage", 0, desktop_call, CLIP_IMAGE),
    JS_CFUNC_MAGIC_DEF("readFiles", 0, desktop_call, CLIP_FILES),
};

extern uint32_t nsh_menu_stroke(const char *, size_t);
extern bool nsh_menu_publish(void *, uint8_t, const char *, size_t);

static JSValue js_menu_stroke(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    if (!argc || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx, "expected a menu shortcut");
    size_t len;
    const char *s = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!s) return JS_EXCEPTION;
    uint32_t bits = nsh_menu_stroke(s, len);
    JS_FreeCString(ctx, s);
    if (!bits) return JS_ThrowTypeError(ctx, "invalid menu shortcut");
    return JS_NewUint32(ctx, bits);
}

static JSValue js_publish_menu(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (argc < 2) return JS_ThrowTypeError(ctx, "expected menu and callback");
    uint32_t kind = 0;
    if (argc > 2 && (JS_ToUint32(ctx, &kind, argv[2]) || kind > 5 || kind == 4)) return JS_ThrowTypeError(ctx, "invalid menu operation");
    // 4 is the native locale command. Tray (5) shares the shell dispatcher.
    bool shell = kind == 3 || kind == 5;
    JSValue fn = shell ? JS_DupValue(ctx,argv[1]) :
        JS_IsFunction(ctx, argv[1]) ? capture_scope(ctx, argv[1]) : JS_UNDEFINED;
    if (JS_IsException(fn)) return fn;
    if (!JS_IsUndefined(argv[0])) {
        size_t len;
        const char *s = JS_ToCStringLen(ctx, &len, argv[0]);
        if (!s) { JS_FreeValue(ctx, fn); return JS_EXCEPTION; }
        bool ok = nsh_menu_publish(rt->userdata, kind, s, len);
        JS_FreeCString(ctx, s);
        if (!ok) { JS_FreeValue(ctx, fn); return JS_ThrowRangeError(ctx, "menu too large"); }
    }
    if (kind == 2) JS_FreeValue(ctx, fn);
    else {
        JSValue *slot = shell ? &rt->shell_handler : kind ? &rt->popup_handler : &rt->menu_handler;
        JSValue previous = *slot;
        *slot = fn;
        // All popup producers share this slot. A replacement dismisses the
        // old request, including a pending Menu.popup() in another module.
        if (kind == 1 && JS_IsFunction(ctx,previous)) {
            JSValue tag = JS_NewUint32(ctx,0);
            JSValue result = invoke_callback(ctx,previous,1,&tag);
            if (JS_IsException(result)) report_callback_error(ctx,"dismiss popup");
            JS_FreeValue(ctx,result);
        }
        JS_FreeValue(ctx, previous);
    }
    return JS_UNDEFINED;
}

extern const char *nsh_notifications_source(size_t *);
extern uint8_t nsh_notifications_mode(void *);

static JSValue notification_method(JSContext *ctx, JSValue self, int argc, JSValue *argv, int op) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (JS_IsUndefined(rt->notifications)) {
        size_t len;
        const char *source = nsh_notifications_source(&len);
        JSValue init = JS_Eval(ctx,source,len,"nsh:notifications",JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(init)) return init;
        JSValue args[] = {JS_NewCFunctionMagic(ctx,desktop_call,"notify",1,JS_CFUNC_generic_magic,NOTIFICATION),
                          JS_NewInt32(ctx,nsh_notifications_mode(rt->userdata))};
        JSValue methods = JS_Call(ctx,init,JS_UNDEFINED,2,args);
        JS_FreeValue(ctx,args[0]);
        JS_FreeValue(ctx,init);
        if (JS_IsException(methods)) return methods;
        rt->notifications = methods;
    }
    JSValue fn = JS_GetPropertyUint32(ctx,rt->notifications,op);
    if (JS_IsException(fn)) return fn;
    JSValue result = JS_Call(ctx,fn,JS_UNDEFINED,argc,argv);
    JS_FreeValue(ctx,fn);
    return result;
}

static const JSCFunctionListEntry notification_funcs[] = {
    JS_CFUNC_MAGIC_DEF("permission",0,notification_method,0),
    JS_CFUNC_MAGIC_DEF("requestPermission",0,notification_method,1),
    JS_CFUNC_MAGIC_DEF("show",1,notification_method,2),
    JS_CFUNC_MAGIC_DEF("close",1,notification_method,3),
    JS_CFUNC_MAGIC_DEF("closeAll",0,notification_method,4),
    JS_CFUNC_MAGIC_DEF("setBadge",1,notification_method,5),
    JS_CFUNC_MAGIC_DEF("on",2,notification_method,6),
};

void qjs_rt_notification(NshQjsRuntime *rt, const char *data, size_t len) {
    JSContext *ctx = rt->ctx;
    JSValue id = JS_NewStringLen(ctx,data,len);
    JSValue result = JS_IsException(id) ? JS_EXCEPTION : notification_method(ctx,JS_UNDEFINED,1,&id,7);
    if (JS_IsException(result)) report_callback_error(ctx,"notification press");
    JS_FreeValue(ctx,result);
    JS_FreeValue(ctx,id);
}

extern const char *nsh_links_source(size_t *);
extern bool nsh_address_valid(const uint8_t *,size_t);

static JSValue url_method(JSContext *ctx, JSValue self, int argc, JSValue *argv, int op) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (op == 2) {
        if (!argc || !JS_IsString(argv[0])) return JS_ThrowTypeError(ctx,"Expected an address string");
        size_t len;
        const char *text = JS_ToCStringLen(ctx,&len,argv[0]);
        if (!text) return JS_EXCEPTION;
        bool valid = nsh_address_valid((const uint8_t *)text,len);
        JS_FreeCString(ctx,text);
        if (!valid) return JS_ThrowTypeError(ctx,"Invalid URL address");
    }
    if (JS_IsUndefined(rt->url_scheme)) {
        size_t len;
        const char *source = nsh_links_source(&len);
        JSValue methods = JS_Eval(ctx,source,len,"nsh:links",JS_EVAL_TYPE_GLOBAL);
        if (JS_IsException(methods)) return methods;
        rt->url_scheme = methods;
    }
    JSValue fn = JS_GetPropertyUint32(ctx,rt->url_scheme,op);
    if (JS_IsException(fn)) return fn;
    JSValue value = JS_Call(ctx,fn,JS_UNDEFINED,argc,argv);
    JS_FreeValue(ctx,fn);
    return value;
}

static const JSCFunctionListEntry url_scheme_funcs[] = {
    JS_CFUNC_MAGIC_DEF("on",2,url_method,0),
    JS_CFUNC_MAGIC_DEF("url",0,url_method,1),
    JS_CFUNC_MAGIC_DEF("setUrl",2,url_method,2),
};

void qjs_rt_link(NshQjsRuntime *rt, const char *data, size_t len) {
    JSContext *ctx = rt->ctx;
    JSValue url = JS_NewStringLen(ctx,data,len);
    JSValue result = JS_IsException(url) ? JS_EXCEPTION : url_method(ctx,JS_UNDEFINED,1,&url,3);
    if (JS_IsException(result)) report_callback_error(ctx,"open URL");
    JS_FreeValue(ctx,result);
    JS_FreeValue(ctx,url);
}

void qjs_rt_shell(NshQjsRuntime *rt, const char *data, size_t len) {
    JSContext *ctx = rt->ctx;
    if (!JS_IsFunction(ctx,rt->shell_handler)) return;
    JSValue arg = JS_NewStringLen(ctx,data,len);
    JSValue result = JS_IsException(arg) ? JS_EXCEPTION : invoke_callback(ctx,rt->shell_handler,1,&arg);
    if (JS_IsException(result)) report_callback_error(ctx,"desktop event");
    JS_FreeValue(ctx,result);
    JS_FreeValue(ctx,arg);
}

void qjs_rt_menu(NshQjsRuntime *rt, bool popup, uint32_t tag) {
    JSContext *ctx = rt->ctx;
    JSValue fn = popup ? rt->popup_handler : rt->menu_handler;
    if (!JS_IsFunction(ctx, fn)) return;
    // Clear before dispatch. The selected action can open the next popup.
    if (popup) rt->popup_handler = JS_UNDEFINED;
    JSValue arg = JS_NewUint32(ctx, tag);
    JSValue result = invoke_callback(ctx, fn, 1, &arg);
    if (popup) JS_FreeValue(ctx, fn);
    if (JS_IsException(result)) report_callback_error(ctx, "menu");
    JS_FreeValue(ctx, result);
    JS_FreeValue(ctx, arg);
}
