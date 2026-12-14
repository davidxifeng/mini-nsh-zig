#include "../core/canvas.h"

#ifdef __APPLE__
#include "../platform/apple/canvas_text.h"
#endif
extern bool nsh_canvas_font(const char *,size_t,NshCanvasFont *);

static JSValue js_canvas_color(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    float rgba[4];
    if (!argc || !parse_color(ctx, argv[0], rgba)) return JS_UNDEFINED;
    JSValue result = JS_NewArray(ctx);
    if (JS_IsException(result)) return result;
    for (int i = 0; i < 4; ++i) {
        if (JS_SetPropertyUint32(ctx, result, i, JS_NewFloat64(ctx, rgba[i])) < 0) {
            JS_FreeValue(ctx, result);
            return JS_EXCEPTION;
        }
    }
    return result;
}

typedef struct CanvasRecorder {
    JSValue source, inputs;
    NshCanvasOp *ops;
    size_t len, cap;
    uint32_t slots;
} CanvasRecorder;

#define NSH_ARITY(name, arity) arity,
static const uint8_t canvas_arity[] = { NSH_CANVAS_METHODS(NSH_ARITY) };
#undef NSH_ARITY

// The headless inspector reads the same packed records as Quartz.
#define NSH_CANVAS_NAME(name, arity) #name,
const char *nsh_canvas_op_name(uint32_t code, uint8_t *arity) {
    static const char *const names[] = { NSH_CANVAS_METHODS(NSH_CANVAS_NAME) };
    if (code >= sizeof(canvas_arity)) return NULL;
    *arity = canvas_arity[code];
    return names[code];
}
#undef NSH_CANVAS_NAME

static void canvas_mark(JSRuntime *vm, JSValue value, JS_MarkFunc *mark) {
    CanvasRecorder *r = JS_GetOpaque(value, JS_GetClassID(value));
    if (!r) return;
    JS_MarkValue(vm,r->inputs,mark);
    JS_MarkValue(vm,r->source,mark);
}

static void canvas_finalize(JSRuntime *vm, JSValue value) {
    CanvasRecorder *r = JS_GetOpaque(value, JS_GetClassID(value));
    if (!r) return;
    JS_FreeValueRT(vm,r->inputs);
    JS_FreeValueRT(vm,r->source);
    js_free_rt(vm,r->ops);
    js_free_rt(vm,r);
}

static bool canvas_reserve(JSContext *ctx,CanvasRecorder *r,size_t extra) {
    if (r->cap-r->len >= extra) return true;
    size_t cap = r->cap ? r->cap*2 : 8;
    if (cap < r->len+extra) cap = r->len+extra;
    if (cap > UINT32_MAX / sizeof(NshCanvasOp)) {
        JS_ThrowOutOfMemory(ctx);
        return false;
    }
    NshCanvasOp *ops = js_realloc(ctx,r->ops,cap*sizeof(*ops));
    if (!ops) return false;
    r->ops = ops;
    r->cap = cap;
    return true;
}

typedef struct { JSContext *ctx; CanvasRecorder *r; } PathSink;
extern bool nsh_svg_path(const char *,size_t,void *,bool (*)(void *,uint8_t,const float *));
static bool path_emit(void *context, uint8_t kind, const float *args) {
    static const NshCanvasCode code[] = {Canvas_moveTo,Canvas_lineTo,Canvas_quadraticCurveTo,
                                         Canvas_bezierCurveTo,Canvas_closePath};
    PathSink *sink = context;
    CanvasRecorder *r = sink->r;
    if (!canvas_reserve(sink->ctx,r,1)) return false;
    NshCanvasOp *op = &r->ops[r->len++];
    *op = (NshCanvasOp){.code=code[kind]};
    memcpy(op->args,args,sizeof(op->args));
    return true;
}

// Delay parsing until a path is inspected, extended or painted. The
// recording belongs to the context, so a retained context can be queried
// after layout without holding the view or its animation packet alive.
static CanvasRecorder *canvas_get(JSContext *ctx,JSValue obj) {
    CanvasRecorder *r = JS_GetOpaque2(ctx,obj,get_rt(ctx)->canvas_class_id);
    if (!r || JS_IsUndefined(r->source)) return r;
    size_t len;
    const char *src = JS_ToCStringLen(ctx,&len,r->source);
    if (!src) return NULL;
    bool ok = nsh_svg_path(src,len,&(PathSink){ctx,r},path_emit);
    JS_FreeCString(ctx,src);
    if (!ok) { r->len = 0; return NULL; }
    JS_FreeValue(ctx,r->source);
    r->source = JS_UNDEFINED;
    return r;
}

extern const uint8_t *nsh_canvas_image_bytes(void *, const char *, size_t, size_t *);

// Record directly into a flat native list. Only animated expressions pass
// through the animation descriptor decoder, never paths or ordinary numbers.
static JSValue canvas_record(JSContext *ctx, JSValue self, int argc, JSValue *argv, int code) {
    CanvasRecorder *r = canvas_get(ctx,self);
    if (!r) return JS_EXCEPTION;
    NshCanvasOp op = {.code = code};
    for (int i = 0; i < argc && i < canvas_arity[code]; ++i) {
        if (JS_IsObject(argv[i])) {
            JSValue expr = JS_GetPropertyStr(ctx, argv[i], "_expr");
            if (JS_IsException(expr)) return expr;
            if (!JS_IsUndefined(expr)) {
                if (JS_SetPropertyUint32(ctx, r->inputs, r->slots, expr) < 0) return JS_EXCEPTION;
                op.slots[i] = ++r->slots;
                continue;
            }
        }
        double x;
        if (JS_ToFloat64(ctx, &x, argv[i])) return JS_EXCEPTION;
        op.args[i] = (float)x;
        if (!isfinite(op.args[i])) return JS_UNDEFINED;
    }
    if (code==Canvas_bitmap || code==Canvas_font || code==Canvas_fillText || code==Canvas_strokeText) {
        const int index = canvas_arity[code];
        if (argc<=index) return JS_FALSE;
        size_t len;
        const char *text = JS_ToCStringLen(ctx,&len,argv[index]);
        if (!text) return JS_EXCEPTION;
        const char *bytes = text;
        if (code==Canvas_bitmap) {
            if (!op.args[1]) bytes = (const char *)nsh_canvas_image_bytes(get_rt(ctx)->userdata,text,len,&len);
            if (!bytes || !len || len > (op.args[1] ? 64 : 48)*1024*1024) {
                JS_FreeCString(ctx,text);
                return JS_FALSE;
            }
        } else if (code==Canvas_font) {
            NshCanvasFont f;
            if (!nsh_canvas_font(bytes,len,&f)) { JS_FreeCString(ctx,text); return JS_FALSE; }
            op.args[0] = f.size;
            op.args[1] = f.weight;
            op.args[2] = f.italic;
            op.slots[4] = f.family_at;
        }
        if (!canvas_reserve(ctx,r,1+(len+NSH_CANVAS_BYTES-1)/NSH_CANVAS_BYTES)) {
            JS_FreeCString(ctx,text);
            return JS_EXCEPTION;
        }
        op.slots[5] = len;
        r->ops[r->len++] = op;
        for (size_t offset=0;offset<len;offset+=NSH_CANVAS_BYTES) {
            NshCanvasOp *chunk = &r->ops[r->len++];
            *chunk = (NshCanvasOp){.code=Canvas_utf8};
            size_t n = len-offset < NSH_CANVAS_BYTES ? len-offset : NSH_CANVAS_BYTES;
            memcpy((unsigned char *)chunk+sizeof(chunk->code),bytes+offset,n);
        }
        JS_FreeCString(ctx,text);
        return JS_TRUE;
    }
    if (!canvas_reserve(ctx,r,1)) return JS_EXCEPTION;
    r->ops[r->len++] = op;
    return JS_UNDEFINED;
}

// A path overload saves the current path independently of save/restore.
// Paths without animated arguments take one contiguous copy.
static JSValue canvas_append(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    CanvasRecorder *dst = canvas_get(ctx,self), *src = argc ? canvas_get(ctx,argv[0]) : NULL;
    if (!src || !dst) return JS_EXCEPTION;
    int32_t paint = 0;
    if (argc > 1 && JS_ToInt32(ctx,&paint,argv[1])) return JS_EXCEPTION;
    const size_t len = src->len;
    if (!canvas_reserve(ctx,dst,len+(paint ? 3 : 0))) return JS_EXCEPTION;
    const uint32_t base = dst->slots, count = src->slots;
    for (uint32_t i=0; i<count; ++i) {
        JSValue expr = JS_GetPropertyUint32(ctx,src->inputs,i);
        if (JS_IsException(expr) || JS_SetPropertyUint32(ctx,dst->inputs,dst->slots++,expr)<0) return JS_EXCEPTION;
    }
    if (paint) dst->ops[dst->len++] = (NshCanvasOp){.code=Canvas_pathStart};
    NshCanvasOp *to = len ? dst->ops+dst->len : NULL;
    if (len) memcpy(to,src->ops,len*sizeof(*to));
    if (count && base) for (size_t i=0;i<len;i++) for (int j=0;j<6;j++)
        if (to[i].slots[j]) to[i].slots[j] += base;
    dst->len += len;
    if (paint) {
        dst->ops[dst->len++] = (NshCanvasOp){.code=paint==1 ? Canvas_fill : paint==2 ? Canvas_stroke : Canvas_clip,
            .args={argc>2 && JS_ToBool(ctx,argv[2])>0}};
        dst->ops[dst->len++] = (NshCanvasOp){.code=Canvas_pathEnd};
    }
    return JS_UNDEFINED;
}

#ifdef __APPLE__
#include "../platform/apple/canvas_path.h"
#endif

static JSValue canvas_hit(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    CanvasRecorder *r = canvas_get(ctx,self);
    if (!r || argc < 5) return JS_EXCEPTION;
    CanvasRecorder *other = !JS_IsUndefined(argv[0]) ? canvas_get(ctx,argv[0]) : NULL;
    if (!other && !JS_IsUndefined(argv[0])) return JS_EXCEPTION;
    double x,y;
    if (JS_ToFloat64(ctx,&x,argv[1]) || JS_ToFloat64(ctx,&y,argv[2])) return JS_EXCEPTION;
    if (!isfinite(x) || !isfinite(y)) return JS_FALSE;
#ifdef __APPLE__
    typedef struct { CGAffineTransform m; CGFloat width; CGLineCap cap; } HitState;
    HitState s = {.m=CGAffineTransformIdentity,.width=1};
    HitState *stack = NULL;
    size_t depth = 0,cap = 0;
    CGMutablePathRef path = CGPathCreateMutable();
    for (size_t pass=0;pass<(other ? 2 : 1);pass++) {
        const CanvasRecorder *source = pass ? other : r;
        bool skip = false;
        for (size_t i=0; i<source->len; ++i) {
            const NshCanvasOp *op = source->ops+i;
            const float *a = op->args;
            if (op->code==Canvas_pathStart) skip = true;
            if (op->code==Canvas_pathEnd) skip = false;
            if (skip) continue;
            switch(op->code) {
            case Canvas_save:
                if (depth==cap) {
                    cap = cap ? 2*cap : 8;
                    HitState *next = js_realloc(ctx,stack,cap*sizeof(*stack));
                    if (!next) { js_free(ctx,stack); CGPathRelease(path); return JS_EXCEPTION; }
                    stack = next;
                }
                stack[depth++] = s;
                break;
            case Canvas_restore: if (depth) s = stack[--depth]; break;
            case Canvas_lineWidth: if (a[0]>0) s.width = a[0]; break;
            case Canvas_lineCap: s.cap = (CGLineCap)a[0]; break;
            case Canvas_translate: case Canvas_rotate: case Canvas_scale: case Canvas_transform:
            case Canvas_setTransform: case Canvas_resetTransform:
                s.m = canvas_transform(s.m,op->code,a);
                break;
            case Canvas_beginPath:
                if (!other) { CGPathRelease(path); path = CGPathCreateMutable(); }
                break;
            default:
                if (!other || pass) canvas_path_add(path,s.m,op->code,a,
                    i+1<source->len && op[1].code==(op->code==Canvas_ellipse ? Canvas_angles : Canvas_radii) ? op[1].args : NULL);
                break;
            }
        }
    }
    js_free(ctx,stack);
    bool stroke = JS_ToBool(ctx,argv[3]) > 0;
    CGPathRef shape = stroke ? CGPathCreateCopyByStrokingPath(path,NULL,s.width,s.cap,kCGLineJoinRound,10) : path;
    bool hit = shape && CGPathContainsPoint(shape,NULL,CGPointMake(x,y),!stroke && JS_ToBool(ctx,argv[4])>0);
    if (stroke && shape) CGPathRelease(shape);
    CGPathRelease(path);
    return JS_NewBool(ctx,hit);
#else
    return JS_FALSE;
#endif
}

static JSValue canvas_measure(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    if (argc<2) return JS_ThrowTypeError(ctx,"expected text and font");
    size_t len,n;
    const char *src = JS_ToCStringLen(ctx,&n,argv[1]);
    if (!src) return JS_EXCEPTION;
    const char *bytes = JS_ToCStringLen(ctx,&len,argv[0]);
    if (!bytes) { JS_FreeCString(ctx,src); return JS_EXCEPTION; }
    NshCanvasFont spec;
    if (!nsh_canvas_font(src,n,&spec)) spec = (NshCanvasFont){.size=10,.family_at=n};
    double width = 0, above = 0, below = 0;
#ifdef __APPLE__
    CTFontRef font = canvas_font(spec,src,n);
    CTLineRef line = canvas_line(font,bytes,len);
    if (font) {
        above = CTFontGetAscent(font);
        below = CTFontGetDescent(font);
        CFRelease(font);
    }
    if (line) {
        width = CTLineGetTypographicBounds(line,NULL,NULL,NULL);
        CFRelease(line);
    }
#else
    width = nsh_table_width(get_rt(ctx)->userdata,bytes,len,spec.size,false);
    above = spec.size;
#endif
    JS_FreeCString(ctx,src);
    JS_FreeCString(ctx,bytes);
    JSValue result = JS_NewObject(ctx);
    if (JS_IsException(result)) return result;
    if (JS_SetPropertyStr(ctx,result,"width",JS_NewFloat64(ctx,width))<0 ||
        JS_SetPropertyStr(ctx,result,"fontBoundingBoxAscent",JS_NewFloat64(ctx,above))<0 ||
        JS_SetPropertyStr(ctx,result,"fontBoundingBoxDescent",JS_NewFloat64(ctx,below))<0) {
        JS_FreeValue(ctx,result);
        return JS_EXCEPTION;
    }
    return result;
}

typedef struct { JSContext *ctx; JSValue callback; bool font; } RenderRequest;
extern const char *nsh_canvas_render(void *,void *,const void *,size_t,float,float,bool,float);

void qjs_render_finish(void *task,const char *code,const uint8_t *data,size_t len) {
    RenderRequest *req = task;
    JSContext *ctx = req->ctx;
    if (data || code) {
        JSValue arg = code ? JS_NewString(ctx,code) :
            req->font ? JS_NewStringLen(ctx,(const char *)data,len) : JS_NewUint8ArrayCopy(ctx,data,len);
        JSValue args[] = {arg, JS_NewBool(ctx,code!=NULL)};
        JSValue result = JS_IsException(arg) ? JS_EXCEPTION : JS_Call(ctx,req->callback,JS_UNDEFINED,req->font ? 2 : 1,args);
        if (JS_IsException(result)) report_callback_error(ctx,req->font ? "registerFont" : "OffscreenCanvas");
        JS_FreeValue(ctx,result);
        JS_FreeValue(ctx,arg);
    }
    JS_FreeValue(ctx,req->callback);
    js_free(ctx,req);
}

static JSValue canvas_render(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    CanvasRecorder *r = canvas_get(ctx,self);
    if (!r || argc<4) return JS_EXCEPTION;
    double w,h,scale=0;
    bool scaled = !JS_IsUndefined(argv[2]);
    if (JS_ToFloat64(ctx,&w,argv[0]) || JS_ToFloat64(ctx,&h,argv[1]) ||
        (scaled && JS_ToFloat64(ctx,&scale,argv[2]))) return JS_EXCEPTION;
    RenderRequest *req = js_malloc(ctx,sizeof(*req));
    if (!req) return JS_EXCEPTION;
    *req = (RenderRequest){ctx,JS_DupValue(ctx,argv[3]),false};
    const char *error = nsh_canvas_render(get_rt(ctx)->userdata,req,r->ops,r->len*sizeof(*r->ops),w,h,scaled,scale);
    if (error) qjs_render_finish(req,error,NULL,0);
    return JS_UNDEFINED;
}

// A series crosses the VM in one interleaved typed array. The native
// sink writes to this recorder and cannot execute script during the borrow.
extern bool nsh_plot_trace(const float *,size_t,uint32_t,bool,float,void *,bool (*)(void *,uint8_t,const float *));
extern bool nsh_plot_flows(const double *,double *,size_t,double *,size_t);
static JSValue js_plot_flows(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    double *v[3];
    size_t bytes[3], stride=6*sizeof(double);
    for (int i=0;i<3;i++) {
        v[i]=(double *)JS_GetArrayBuffer(ctx,&bytes[i],argv[i]);
        if (!v[i]) return JS_EXCEPTION;
        if ((uintptr_t)v[i]%_Alignof(double) || (i ? bytes[i]%stride : bytes[i]!=8*sizeof(double)))
            return JS_ThrowRangeError(ctx,"invalid flow layout");
    }
    if (v[0]==v[1] || v[0]==v[2] || v[1]==v[2]) return JS_ThrowRangeError(ctx,"aliased flow buffers");
    return JS_NewBool(ctx,nsh_plot_flows(v[0],v[1],bytes[1]/stride,v[2],bytes[2]/stride));
}

extern void nsh_plot_tiles(void *,size_t);
static JSValue js_plot_tiles(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    size_t n;
    uint8_t *bytes=JS_GetArrayBuffer(ctx,&n,argv[0]);
    if (!bytes) return JS_EXCEPTION;
    const size_t stride=5*sizeof(double);
    if ((uintptr_t)bytes%_Alignof(double) || n<stride || n%stride)
        return JS_ThrowRangeError(ctx,"invalid plot tiles");
    nsh_plot_tiles(bytes,n/stride);
    return JS_UNDEFINED;
}

extern void nsh_plot_shades(double *,size_t,const uint32_t *,size_t);
static JSValue js_plot_shades(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    size_t n,m=0;
    uint8_t *values=JS_GetArrayBuffer(ctx,&n,argv[0]);
    if (!values) return JS_EXCEPTION;
    uint8_t *stops=NULL;
    if (!JS_IsNull(argv[1]) && !(stops=JS_GetArrayBuffer(ctx,&m,argv[1]))) return JS_EXCEPTION;
    if (stops==values || (uintptr_t)values%_Alignof(double) || (uintptr_t)stops%_Alignof(uint32_t)
        || n%sizeof(double) || m%sizeof(uint32_t))
        return JS_ThrowRangeError(ctx,"invalid plot colors");
    nsh_plot_shades((double *)values,n/sizeof(double),(const uint32_t *)stops,m/sizeof(uint32_t));
    return JS_UNDEFINED;
}

extern uint8_t nsh_plot_sector(const double *,float *,size_t);
static JSValue js_plot_sector(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    size_t src,dst;
    const uint8_t *p=JS_GetArrayBuffer(ctx,&src,argv[0]);
    if (!p) return JS_EXCEPTION;
    uint8_t *q=JS_GetArrayBuffer(ctx,&dst,argv[1]);
    if (!q) return JS_EXCEPTION;
    const size_t frame=30*sizeof(float);
    if ((uintptr_t)p%_Alignof(double) || (uintptr_t)q%_Alignof(float) ||
        src!=10*sizeof(double) || !(dst==frame || dst==frame*65))
        return JS_ThrowRangeError(ctx,"invalid plot sector");
    return JS_NewUint32(ctx,nsh_plot_sector((const double *)p,(float *)q,dst/frame));
}

static JSValue canvas_plot_trace(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    CanvasRecorder *r=canvas_get(ctx,self);
    uint32_t curve;
    double scale;
    if (!r || JS_ToUint32(ctx,&curve,argv[1]) || JS_ToFloat64(ctx,&scale,argv[3])) return JS_EXCEPTION;
    bool area=JS_ToBool(ctx,argv[2])>0;
    size_t bytes;
    const uint8_t *rows=JS_GetArrayBuffer(ctx,&bytes,argv[0]);
    if (!rows) return JS_EXCEPTION;
    if ((uintptr_t)rows%_Alignof(float) || bytes%(sizeof(float)*3))
        return JS_ThrowRangeError(ctx,"invalid plot samples");
    const size_t before=r->len;
    if (!nsh_plot_trace((const float *)rows,bytes/(3*sizeof(float)),curve,area,scale,&(PathSink){ctx,r},path_emit)) {
        r->len=before;
        return JS_EXCEPTION;
    }
    return JS_UNDEFINED;
}

#define NSH_METHOD(name, arity) JS_CFUNC_MAGIC_DEF(#name, arity, canvas_record, Canvas_##name),
static const JSCFunctionListEntry canvas_methods[] = {
    NSH_CANVAS_METHODS(NSH_METHOD)
    JS_CFUNC_DEF("plotTrace",4,canvas_plot_trace),
    JS_CFUNC_DEF("append",3,canvas_append),
    JS_CFUNC_DEF("hit",5,canvas_hit),
    JS_CFUNC_DEF("measure",2,canvas_measure),
    JS_CFUNC_DEF("render",4,canvas_render),
};
#undef NSH_METHOD

static JSValue canvas_recorder(JSContext *ctx,JSValue self,int argc,JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    if (!rt->canvas_class_id) {
        JSClassID id = 0;
        JS_NewClassID(rt->js_rt,&id);
        JSClassDef def = {.class_name="CanvasRecorder",.finalizer=canvas_finalize,.gc_mark=canvas_mark};
        JSValue proto = JS_NewObject(ctx);
        if (JS_IsException(proto) || JS_SetPropertyFunctionList(ctx,proto,canvas_methods,sizeof(canvas_methods)/sizeof(*canvas_methods))<0
            || JS_NewClass(rt->js_rt,id,&def)<0) {
            JS_FreeValue(ctx,proto);
            return JS_ThrowOutOfMemory(ctx);
        }
        JS_SetClassProto(ctx,id,proto);
        rt->canvas_class_id = id;
    }
    JSValue obj = JS_NewObjectClass(ctx,rt->canvas_class_id);
    if (JS_IsException(obj)) return obj;
    CanvasRecorder *r = js_mallocz(ctx,sizeof(*r));
    if (!r) { JS_FreeValue(ctx,obj); return JS_EXCEPTION; }
    r->inputs = JS_NewArray(ctx);
    r->source = argc && JS_IsString(argv[0]) ? JS_DupValue(ctx,argv[0]) : JS_UNDEFINED;
    JS_SetOpaque(obj,r);
    if (JS_IsException(r->inputs)) { JS_FreeValue(ctx,obj); return JS_EXCEPTION; }
    return obj;
}

static const char *canvas_exports[] = {"CanvasGradient","CanvasRenderingContext2D","Path2D","OffscreenCanvas"};
static JSValue canvas_construct(JSContext *ctx, JSValue target, int argc, JSValue *argv, int magic) {
    if (magic == 2) return gpu_call(ctx,"makePath",argc,argv);
    if (magic == 3) return gpu_call(ctx,"makeOffscreen",argc,argv);
    return JS_ThrowTypeError(ctx,"Illegal constructor");
}

// Stable instanceof identity without loading the graphics factory in
// applications that never construct a path or draw a canvas.
static int init_canvas(JSContext *ctx, JSModuleDef *m) {
    NshQjsRuntime *rt = get_rt(ctx);
    rt->canvas_protos = JS_NewObject(ctx);
    if (JS_IsException(rt->canvas_protos)) return -1;
    for (size_t i=0;i<sizeof(canvas_exports)/sizeof(*canvas_exports);i++) {
        const char *name = canvas_exports[i];
        JSValue fn = JS_NewCFunctionMagic(ctx,canvas_construct,name,i==3 ? 2 : i==2,JS_CFUNC_constructor_magic,(int)i);
        JSValue proto = JS_NewObject(ctx);
        if (JS_IsException(fn) || JS_IsException(proto) || JS_SetConstructor(ctx,fn,proto)<0) {
            JS_FreeValue(ctx,fn); JS_FreeValue(ctx,proto); return -1;
        }
        if (JS_SetPropertyStr(ctx,rt->canvas_protos,name,proto)<0) { JS_FreeValue(ctx,fn); return -1; }
        if (JS_SetModuleExport(ctx,m,name,fn)<0) return -1;
    }
    return 0;
}

extern bool nsh_canvas(void *, const char *, size_t, const NshCanvasOp *, size_t);
static JSValue js_canvas_draw(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    JSValue methods = canvas_recorder(ctx,self,0,NULL);
    if (JS_IsException(methods)) return methods;
    CanvasRecorder *r = canvas_get(ctx,methods);
    JSValue result = JS_EXCEPTION;
    JSValue descriptor = JS_Call(ctx, argv[0], JS_UNDEFINED, 2, (JSValue[]){methods, r->inputs});
    if (JS_IsException(descriptor)) goto done;
    JSValue json = JS_JSONStringify(ctx, descriptor, JS_UNDEFINED, JS_UNDEFINED);
    JS_FreeValue(ctx, descriptor);
    if (JS_IsException(json)) goto done;
    size_t len;
    const char *src = JS_ToCStringLen(ctx, &len, json);
    JS_FreeValue(ctx, json);
    if (src) {
        result = nsh_canvas(rt->userdata, src, len, r->ops, r->len * sizeof(*r->ops))
            ? JS_UNDEFINED : JS_ThrowTypeError(ctx, "invalid Canvas drawing");
        JS_FreeCString(ctx, src);
    }
done:
    JS_FreeValue(ctx,methods);
    return result;
}

static JSValue js_canvas(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return gpu_call(ctx, "Canvas", argc, argv);
}
