extern bool nsh_compact(void *, bool);
extern float nsh_pixel_ratio(void *);

static JSValue size_class(JSContext *ctx, bool vertical) {
    NshQjsRuntime *rt = get_rt(ctx);
    bool compact;
    if (JS_IsNull(rt->scope)) {
        compact = nsh_compact(rt->userdata, vertical);
    } else {
        // Window scopes own their own reactive size, independent of the primary.
        JSValue size = js_window_size(ctx, JS_UNDEFINED, 0, NULL);
        if (JS_IsException(size)) return size;
        JSValue axis = JS_GetPropertyStr(ctx, size, vertical ? "height" : "width");
        JS_FreeValue(ctx, size);
        double n;
        int failed = JS_IsException(axis) || JS_ToFloat64(ctx, &n, axis);
        JS_FreeValue(ctx, axis);
        if (failed) return JS_EXCEPTION;
        compact = n < 600;
    }
    return JS_NewString(ctx, compact ? "compact" : "regular");
}

static JSValue js_horizontal_class(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return size_class(ctx, false);
}

static JSValue js_vertical_class(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return size_class(ctx, true);
}

static JSValue js_pixel_ratio(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewFloat64(ctx, nsh_pixel_ratio(get_rt(ctx)->userdata));
}

static JSValue js_reserved_regions(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    // macOS supplies a rectangular content surface, with no embedded occlusions.
    return JS_NewArray(ctx);
}

extern double nsh_font_scale(void *);
extern bool nsh_set_font_scale(void *, double);

static JSValue js_font_scale(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewFloat64(ctx, nsh_font_scale(get_rt(ctx)->userdata));
}

static JSValue js_set_font_scale(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    double scale = 0;
    if (argc && JS_IsString(argv[0])) {
        size_t n;
        const char *value = JS_ToCStringLen(ctx, &n, argv[0]);
        if (!value) return JS_EXCEPTION;
        if (n == 6 && !memcmp(value, "system", 6)) scale = 1;
        JS_FreeCString(ctx, value);
    } else if (argc && JS_IsNumber(argv[0]) && JS_ToFloat64(ctx, &scale, argv[0]) < 0) {
        return JS_EXCEPTION;
    }
    if (!(scale > 0) || scale > FLT_MAX || (float)scale == 0)
        return JS_ThrowTypeError(ctx, "setFontScale: expected a finite number above 0 or \"system\"");
    if (!nsh_set_font_scale(get_rt(ctx)->userdata, scale)) return JS_ThrowOutOfMemory(ctx);
    return JS_UNDEFINED;
}

typedef struct { uint8_t hour, weekday, units; bool fahrenheit; } NshRegion;
extern void nsh_region(const char *, NshRegion *);

#ifdef __APPLE__
#include <CoreFoundation/CFCalendar.h>

static void region_preferences(NshRegion *region) {
    if (CFPreferencesGetAppBooleanValue(CFSTR("AppleICUForce24HourTime"), kCFPreferencesCurrentApplication, NULL))
        region->hour = 23;
    else if (CFPreferencesGetAppBooleanValue(CFSTR("AppleICUForce12HourTime"), kCFPreferencesCurrentApplication, NULL))
        region->hour = 12;
    CFCalendarRef calendar = CFCalendarCopyCurrent();
    if (calendar) {
        CFIndex first = CFCalendarGetFirstWeekday(calendar);
        if (first > 0 && first <= 7) region->weekday = first == 1 ? 7 : first - 1;
        CFRelease(calendar);
    }
    CFLocaleRef locale = CFLocaleCopyCurrent();
    if (locale) {
        CFTypeRef units = CFLocaleGetValue(locale, kCFLocaleMeasurementSystem);
        if (units && CFEqual(units, CFSTR("Metric"))) region->units = 0;
        if (units && CFEqual(units, CFSTR("U.S."))) region->units = 1;
        if (units && CFEqual(units, CFSTR("U.K."))) region->units = 2;
        CFRelease(locale);
    }
    CFTypeRef temp = CFPreferencesCopyAppValue(CFSTR("AppleTemperatureUnit"), kCFPreferencesCurrentApplication);
    if (temp) {
        if (CFEqual(temp, CFSTR("Celsius"))) region->fahrenheit = false;
        if (CFEqual(temp, CFSTR("Fahrenheit"))) region->fahrenheit = true;
        CFRelease(temp);
    }
}
#endif

static JSValue js_locale_settings(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    nsh_region_dependency(rt->userdata, false);
    if (JS_IsUndefined(rt->locale_settings)) {
        current_locale(rt);
        NshRegion region;
        nsh_region(rt->locale_tag, &region);
        bool test = nsh_test_device(rt->userdata);
#ifdef __APPLE__
        if (!test) region_preferences(&region);
#endif
        JSValue value = JS_NewObject(ctx);
        if (JS_IsException(value)) return value;
        JSValue languages = js_languages(ctx, self, argc, argv);
        if (JS_IsException(languages) || JS_FreezeObject(ctx, languages) < 0) {
            JS_FreeValue(ctx, languages);
            JS_FreeValue(ctx, value);
            return JS_EXCEPTION;
        }
        JS_SetPropertyStr(ctx, value, "languages", languages);
        JS_SetPropertyStr(ctx, value, "timeZone", test ? JS_NewString(ctx, "UTC") : intl_zone(ctx,self,0,NULL));
        JS_SetPropertyStr(ctx, value, "hourCycle", JS_NewString(ctx, region.hour == 12 ? "h12" : "h23"));
        JS_SetPropertyStr(ctx, value, "firstDayOfWeek", JS_NewInt32(ctx, region.weekday));
        JS_SetPropertyStr(ctx, value, "measurementSystem", JS_NewString(ctx, region.units == 1 ? "us" : region.units == 2 ? "uk" : "metric"));
        JS_SetPropertyStr(ctx, value, "temperatureUnit", JS_NewString(ctx, region.fahrenheit ? "fahrenheit" : "celsius"));
        if (JS_FreezeObject(ctx, value) < 0) {
            JS_FreeValue(ctx, value);
            return JS_EXCEPTION;
        }
        rt->locale_settings = value;
    }
    return JS_DupValue(ctx, rt->locale_settings);
}

extern uint8_t nsh_lifecycle(void *);
extern uint32_t nsh_wakes(void *);
extern uint32_t nsh_accent(void *);
extern uint8_t nsh_route(void *);

static JSValue js_lifecycle(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    const char *states[] = { "active", "inactive", "background" };
    return JS_NewString(ctx, states[nsh_lifecycle(get_rt(ctx)->userdata)]);
}

static JSValue js_wake_count(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    return JS_NewUint32(ctx, nsh_wakes(get_rt(ctx)->userdata));
}

static JSValue js_accent_color(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    uint32_t rgb = nsh_accent(get_rt(ctx)->userdata);
    if (rgb > 0xffffff) return JS_NULL;
    char hex[8];
    snprintf(hex, sizeof(hex), "#%06X", rgb);
    return JS_NewStringLen(ctx, hex, 7);
}

static JSValue js_network_state(JSContext *ctx, JSValue self, int argc, JSValue *argv) {
    NshQjsRuntime *rt = get_rt(ctx);
    uint8_t bits = nsh_route(rt->userdata);
    if (JS_IsUndefined(rt->network) || bits != rt->network_bits) {
        const char *kinds[] = { "unknown", "none", "wifi", "cellular", "wired", "other" };
        JSValue value = JS_NewObject(ctx);
        if (JS_IsException(value)) return value;
        JS_SetPropertyStr(ctx, value, "kind", JS_NewString(ctx, kinds[bits & 7]));
        JS_SetPropertyStr(ctx, value, "online", JS_NewBool(ctx, (bits & 7) != 1));
        JS_SetPropertyStr(ctx, value, "expensive", JS_NewBool(ctx, (bits & 8) != 0));
        JS_SetPropertyStr(ctx, value, "constrained", JS_NewBool(ctx, (bits & 16) != 0));
        JS_SetPropertyStr(ctx, value, "cellularData", JS_NewString(ctx, "unknown"));
        if (JS_FreezeObject(ctx, value) < 0) {
            JS_FreeValue(ctx, value);
            return JS_EXCEPTION;
        }
        JS_FreeValue(ctx, rt->network);
        rt->network = value;
        rt->network_bits = bits;
    }
    return JS_DupValue(ctx, rt->network);
}
