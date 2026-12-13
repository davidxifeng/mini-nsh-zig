// Decode static transforms directly, including those inside templates.
// Only animated operands need a timeline binding.
extern void nsh_transform_arg(NshTransform *,uint8_t,const char *,const char *,size_t,bool);
static void transform_arg(JSContext *ctx,NshTransform *t,uint8_t group,const char *name,JSValue v) {
    if (JS_IsString(v) || JS_IsNumber(v) || (group==4 && JS_IsArray(v))) {
        size_t len;
        const char *value=JS_ToCStringLen(ctx,&len,v);
        if (value) {
            nsh_transform_arg(t,group,name,value,len,false);
            JS_FreeCString(ctx,value);
        }
    } else if (group<4 && JS_IsObject(v)) {
        JSValue expr=JS_GetPropertyStr(ctx,v,"_expr");
        if (JS_IsObject(expr)) nsh_transform_arg(t,group,name,"",0,true);
        JS_FreeValue(ctx,expr);
    }
}

static void transform_style(JSContext *ctx,JSValue obj,NshTransform *t) {
    static const char *const keys[]={"translate","rotate","scale","transform","transformOrigin","backfaceVisibility"};
    static const char *const axes[][2]={{"translateX","translateY"},{"",""},{"scaleX","scaleY"}};
    for (int i=0;i<6 && !JS_HasException(ctx);++i) {
        JSValue v=JS_GetPropertyStr(ctx,obj,keys[i]);
        if (i==5 && JS_IsString(v)) {
            const char *s=JS_ToCString(ctx,v);
            if (s) {
                t->back=!strcmp(s,"hidden") ? 2 : !strcmp(s,"visible");
                JS_FreeCString(ctx,s);
            }
        } else if ((i==0 || i==2) && JS_IsArray(v)) {
            for (uint32_t j=0;j<2;++j) {
                JSValue axis=JS_GetPropertyUint32(ctx,v,j);
                transform_arg(ctx,t,i,axes[i][j],axis);
                JS_FreeValue(ctx,axis);
            }
        } else if (i==3 && JS_IsArray(v)) {
            uint32_t len=0;
            JSValue length=JS_GetPropertyStr(ctx,v,"length");
            JS_ToUint32(ctx,&len,length);
            JS_FreeValue(ctx,length);
            t->mask |= 8;
            for (uint32_t j=0;j<len && j<16 && t->len<16 && !JS_HasException(ctx);++j) {
                JSValue part=JS_GetPropertyUint32(ctx,v,j);
                JSPropertyEnum *names;
                uint32_t count;
                if (JS_IsObject(part) && JS_GetOwnPropertyNames(ctx,&names,&count,part,JS_GPN_STRING_MASK|JS_GPN_ENUM_ONLY)>=0) {
                    for (uint32_t k=0;k<count && t->len<16 && !JS_HasException(ctx);++k) {
                        const char *key=JS_AtomToCString(ctx,names[k].atom);
                        if (!key) break;
                        JSValue n=JS_GetProperty(ctx,part,names[k].atom);
                        transform_arg(ctx,t,i,key,n);
                        JS_FreeValue(ctx,n);
                        JS_FreeCString(ctx,key);
                    }
                    JS_FreePropertyEnum(ctx,names,count);
                }
                JS_FreeValue(ctx,part);
            }
        } else if(i<5) transform_arg(ctx,t,i,keys[i],v);
        JS_FreeValue(ctx,v);
    }
}
