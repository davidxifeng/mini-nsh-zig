#import "apple_text.h"
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <AppKit/NSFont.h>
#endif
#import "font_names.h"
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <dispatch/dispatch.h>
#include <math.h>
#include <pthread.h>
#include <string.h>

#define FONT_CACHE_CAP 64

typedef struct {
    uint32_t size_bits, family, revision;
    uint16_t features;
    uint8_t variant, bold;
    uint8_t used;
    CTFontRef font;
} FontCacheEntry;

static pthread_mutex_t g_font_cache_mu = PTHREAD_MUTEX_INITIALIZER;
static FontCacheEntry g_font_cache[FONT_CACHE_CAP];
static size_t g_font_cache_next = 0;

CTFontRef nsh_copy_feature_font(CTFontRef font, uint16_t key, uint8_t variant) {
    @autoreleasepool {
        NshFontFeature features[107];
        size_t count = nsh_font_settings(key,variant,features);
        if (!count) return NULL;
        CFMutableArrayRef list = CFArrayCreateMutable(NULL,count,&kCFTypeArrayCallBacks);
        const void *keys[] = {kCTFontOpenTypeFeatureTag,kCTFontOpenTypeFeatureValue};
        for (size_t i=0; i<count; ++i) {
            CFStringRef tag = CFStringCreateWithBytes(NULL,features[i].tag,4,kCFStringEncodingASCII,false);
            CFNumberRef number = CFNumberCreate(NULL,kCFNumberSInt32Type,&features[i].value);
            const void *values[] = {tag,number};
            CFDictionaryRef pair = CFDictionaryCreate(NULL,keys,values,2,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
            CFArrayAppendValue(list,pair);
            CFRelease(pair);
            CFRelease(tag);
            CFRelease(number);
        }
        const void *field = kCTFontFeatureSettingsAttribute;
        const void *value = list;
        CFDictionaryRef attrs = CFDictionaryCreate(NULL,&field,&value,1,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
        CTFontDescriptorRef desc = CTFontDescriptorCreateWithAttributes(attrs);
        CTFontRef styled = CTFontCreateCopyWithAttributes(font,0,NULL,desc);
        CFRelease(desc);
        CFRelease(attrs);
        CFRelease(list);
        return styled;
    }
}

static CTFontRef copy_cached_font(float font_size, uint8_t bold, uint32_t family, uint16_t features,uint8_t variant) {
    uint32_t revision = family ? nsh_font_revision() : 0;
    uint32_t size_bits = 0;
    memcpy(&size_bits, &font_size, sizeof(size_bits));
    uint8_t b = bold; // bit 0 is weight, bit 1 selects the monospace face, bit 2 italic, bit 3 semibold

    pthread_mutex_lock(&g_font_cache_mu);
    for (size_t i = 0; i < FONT_CACHE_CAP; i++) {
        if (g_font_cache[i].used && g_font_cache[i].size_bits == size_bits && g_font_cache[i].bold == b &&
            g_font_cache[i].features == features && g_font_cache[i].variant == variant &&
            g_font_cache[i].family == family && g_font_cache[i].revision == revision) {
            // Another rendering thread may evict this slot after unlock.
            CTFontRef hit = CFRetain(g_font_cache[i].font);
            pthread_mutex_unlock(&g_font_cache_mu);
            return hit;
        }
    }
    CTFontRef created = family ? nsh_copy_family_font(family,font_size,b & 1) : NULL;
#if TARGET_OS_OSX
    if (!created && (b & 8)) {
        NSFont *f = b & 2 ? [NSFont monospacedSystemFontOfSize:font_size weight:NSFontWeightSemibold] :
            [NSFont systemFontOfSize:font_size weight:NSFontWeightSemibold];
        created = (__bridge_retained CTFontRef)f;
    }
#endif
    if (!created) created = (b & 2) ? CTFontCreateWithName((b & 1) ? CFSTR("Menlo-Bold") : CFSTR("Menlo"), font_size, NULL)
        : CTFontCreateUIFontForLanguage(
        (b & 1) ? kCTFontUIFontEmphasizedSystem : kCTFontUIFontSystem,
        (CGFloat)font_size,
        NULL
    );
    if (created != NULL) {
        if (b & 4) {
            CTFontRef italic = CTFontCreateCopyWithSymbolicTraits(created,0,NULL,kCTFontItalicTrait,kCTFontItalicTrait);
            if (italic) { CFRelease(created); created = italic; }
        }
        if (features || variant) {
            CTFontRef styled = nsh_copy_feature_font(created,features,variant);
            if (styled) { CFRelease(created); created = styled; }
        }
        size_t slot = g_font_cache_next;
        g_font_cache[slot].features = features;
        g_font_cache[slot].variant = variant;
        g_font_cache_next = (g_font_cache_next + 1) % FONT_CACHE_CAP;
        if (g_font_cache[slot].used && g_font_cache[slot].font != NULL) {
            CFRelease(g_font_cache[slot].font);
        }
        g_font_cache[slot].family = family;
        g_font_cache[slot].revision = revision;
        g_font_cache[slot].size_bits = size_bits;
        g_font_cache[slot].bold = b;
        g_font_cache[slot].used = 1;
        g_font_cache[slot].font = CFRetain(created);
    }
    pthread_mutex_unlock(&g_font_cache_mu);
    return created;
}

static CGColorSpaceRef get_srgb_colorspace(void) {
    static CGColorSpaceRef s_cs = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s_cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    });
    return s_cs;
}

static CFAttributedStringRef create_attr_string(
    const char* text_ptr,
    size_t text_len,
    float font_size,
    uint8_t bold,
    CGColorRef color_ref,
    const NshParagraph *paragraph
) {
    CFStringRef cf_str = NULL;
    BOOL release_str = NO;
    if (text_ptr != NULL && text_len > 0) {
        cf_str = CFStringCreateWithBytes(
            kCFAllocatorDefault,
            (const UInt8*)text_ptr,
            (CFIndex)text_len,
            kCFStringEncodingUTF8,
            false
        );
        if (cf_str != NULL) {
            release_str = YES;
        }
    }
    if (cf_str == NULL) {
        cf_str = CFSTR("");
    }

    CTFontRef font = copy_cached_font(font_size,bold,paragraph ? paragraph->family : 0,
                                      paragraph ? paragraph->features : 0,paragraph ? paragraph->variant : 0);

    CFMutableDictionaryRef attrs = CFDictionaryCreateMutable(
        kCFAllocatorDefault,
        0,
        &kCFTypeDictionaryKeyCallBacks,
        &kCFTypeDictionaryValueCallBacks
    );
    if (font != NULL) {
        CFDictionarySetValue(attrs, kCTFontAttributeName, font);
        CFRelease(font);
    }
    if (color_ref != NULL) {
        CFDictionarySetValue(attrs, kCTForegroundColorAttributeName, color_ref);
    }

    CFAttributedStringRef attr_str = CFAttributedStringCreate(
        kCFAllocatorDefault,
        cf_str,
        attrs
    );

    CFRelease(attrs);
    if (release_str) {
        CFRelease(cf_str);
    }
    return attr_str;
}

static AppleTextSize frame_size(CFAttributedStringRef attr_str, CGFloat constraint_w) {
    CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(attr_str);
    CGSize suggested = CTFramesetterSuggestFrameSizeWithConstraints(
        framesetter, CFRangeMake(0, 0), NULL, CGSizeMake(constraint_w, CGFLOAT_MAX), NULL);
    CFRelease(framesetter);
    return (AppleTextSize){
        .width = ceilf((float)suggested.width),
        .height = ceilf((float)suggested.height)
    };
}

// Keep CoreText's own line-height rounding. Only reuse it for short,
// printable ASCII runs in the system font, without whitespace at the end.
static bool single_line_candidate(const char* text, size_t len) {
    if (!len || len > 256 || text[len - 1] == ' ') return false;
    for (size_t i = 0; i < len; i++) {
        if (text[i] < 32 || text[i] > 126) return false;
    }
    return true;
}

AppleTextSize apple_text_measure(
    const char* text_ptr,
    size_t text_len,
    float font_size,
    uint8_t bold,
    float max_width,
    uint8_t has_max_width
) {
    @autoreleasepool {
        if (text_ptr == NULL || text_len == 0) {
            return (AppleTextSize){ .width = 0.0f, .height = ceilf(font_size * 1.25f) };
        }

        CFAttributedStringRef attr_str = create_attr_string(text_ptr, text_len, font_size, bold, NULL, 0);
        CGFloat constraint_w = (has_max_width && max_width > 0) ? max_width : CGFLOAT_MAX;
        static _Thread_local struct {
            float size, height;
            uint8_t bold;
        } last;
        bool fits = false;
        if (single_line_candidate(text_ptr, text_len)) {
            CTLineRef line = CTLineCreateWithAttributedString(attr_str);
            if (line) {
                CGFloat width = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
                CFRelease(line);
                fits = width <= constraint_w;
                if (fits && last.height > 0 && last.size == font_size && last.bold == bold) {
                    CFRelease(attr_str);
                    return (AppleTextSize){ ceilf((float)width), last.height };
                }
            }
        }
        AppleTextSize result = frame_size(attr_str, constraint_w);
        if (fits) {
            last.size = font_size;
            last.bold = bold;
            last.height = result.height;
        }
        CFRelease(attr_str);
        return result;
    }
}

void* apple_text_layout(
    const char* text_ptr,
    size_t text_len,
    float font_size,
    uint8_t bold,
    float r,
    float g,
    float b,
    float a,
    float width,
    float height
) {
    @autoreleasepool {
        if (width <= 0.0f || height <= 0.0f) {
            return NULL;
        }

        CGColorSpaceRef cs = get_srgb_colorspace();
        CGFloat comps[4] = { (CGFloat)r, (CGFloat)g, (CGFloat)b, (CGFloat)a };
        CGColorRef color = CGColorCreate(cs, comps);

        CFAttributedStringRef attr_str = create_attr_string(text_ptr, text_len, font_size, bold, color, 0);
        CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(attr_str);

        CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), NULL);
        CTFrameRef frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, NULL);

        CGPathRelease(path);
        CFRelease(framesetter);
        CFRelease(attr_str);
        CGColorRelease(color);

        return (void*)frame;
    }
}

#include "text_lines.inc"

void apple_text_release(void* frame_ref) {
    @autoreleasepool {
        if (frame_ref != NULL) {
            CFRelease((CFTypeRef)frame_ref);
        }
    }
}
