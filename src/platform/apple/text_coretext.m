#import "apple_text.h"
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#include <math.h>

static CFAttributedStringRef create_attr_string(
    const char* text_ptr,
    size_t text_len,
    float font_size,
    uint8_t bold,
    CGColorRef color_ref
) {
    NSString* str = @"";
    if (text_ptr != NULL && text_len > 0) {
        str = [[NSString alloc] initWithBytes:text_ptr length:text_len encoding:NSUTF8StringEncoding];
        if (!str) {
            str = @"";
        }
    }

    CTFontRef font = CTFontCreateUIFontForLanguage(
        bold ? kCTFontUIFontEmphasizedSystem : kCTFontUIFontSystem,
        (CGFloat)font_size,
        NULL
    );

    CFMutableDictionaryRef attrs = CFDictionaryCreateMutable(
        kCFAllocatorDefault,
        2,
        &kCFTypeDictionaryKeyCallBacks,
        &kCFTypeDictionaryValueCallBacks
    );
    CFDictionarySetValue(attrs, kCTFontAttributeName, font);
    if (color_ref != NULL) {
        CFDictionarySetValue(attrs, kCTForegroundColorAttributeName, color_ref);
    }

    CFAttributedStringRef attr_str = CFAttributedStringCreate(
        kCFAllocatorDefault,
        (__bridge CFStringRef)str,
        attrs
    );

    CFRelease(attrs);
    CFRelease(font);
    return attr_str;
}

AppleTextSize apple_text_measure(
    const char* text_ptr,
    size_t text_len,
    float font_size,
    uint8_t bold,
    float max_width,
    uint8_t has_max_width
) {
    if (text_ptr == NULL || text_len == 0) {
        return (AppleTextSize){ .width = 0.0f, .height = ceilf(font_size * 1.25f) };
    }

    CFAttributedStringRef attr_str = create_attr_string(text_ptr, text_len, font_size, bold, NULL);
    CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(attr_str);

    CGFloat constraint_w = (has_max_width != 0 && max_width > 0.0f) ? (CGFloat)max_width : CGFLOAT_MAX;
    CGSize suggested = CTFramesetterSuggestFrameSizeWithConstraints(
        framesetter,
        CFRangeMake(0, 0),
        NULL,
        CGSizeMake(constraint_w, CGFLOAT_MAX),
        NULL
    );

    CFRelease(framesetter);
    CFRelease(attr_str);

    return (AppleTextSize){
        .width = ceilf((float)suggested.width),
        .height = ceilf((float)suggested.height)
    };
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
    if (width <= 0.0f || height <= 0.0f) {
        return NULL;
    }

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGFloat comps[4] = { (CGFloat)r, (CGFloat)g, (CGFloat)b, (CGFloat)a };
    CGColorRef color = CGColorCreate(cs, comps);
    CGColorSpaceRelease(cs);

    CFAttributedStringRef attr_str = create_attr_string(text_ptr, text_len, font_size, bold, color);
    CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(attr_str);

    CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, NULL);

    CGPathRelease(path);
    CFRelease(framesetter);
    CFRelease(attr_str);
    CGColorRelease(color);

    return (void*)frame;
}

void apple_text_release(void* frame_ref) {
    if (frame_ref != NULL) {
        CFRelease((CFTypeRef)frame_ref);
    }
}
