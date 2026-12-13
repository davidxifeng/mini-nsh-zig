#pragma once
#include "../../core/canvas.h"
#include <CoreText/CoreText.h>
#include <strings.h>
#include <ctype.h>

static CTFontRef canvas_font(NshCanvasFont spec,const char *src,size_t n) {
    CTFontRef font = NULL;
    size_t i = spec.family_at;
    while (i<n && !font) {
        while (i<n && (isspace((unsigned char)src[i]) || src[i]==',')) i++;
        char quote = i<n && (src[i]=='"' || src[i]==39) ? src[i++] : 0;
        size_t start = i;
        while (i<n && src[i]!=(quote ? quote : ',')) i++;
        size_t end = i;
        if (i<n) i++;
        while (end>start && isspace((unsigned char)src[end-1])) end--;
        if (start==end) continue;
        CFStringRef name = CFStringCreateWithBytes(NULL,(const UInt8 *)src+start,end-start,kCFStringEncodingUTF8,false);
        if (!name) continue;
        if (!quote && (CFEqual(name,CFSTR("system-ui")) || CFEqual(name,CFSTR("sans-serif")))) {
            CFRelease(name);
            break;
        }
        CFStringRef use = !quote && CFEqual(name,CFSTR("monospace")) ? CFSTR("Menlo") :
                          !quote && CFEqual(name,CFSTR("serif")) ? CFSTR("Times") : name;
        font = CTFontCreateWithName(use,spec.size,NULL);
        if (font && i<n) {
            CFStringRef family = CTFontCopyFamilyName(font);
            CFStringRef post = CTFontCopyPostScriptName(font);
            if (CFStringCompare(use,family,kCFCompareCaseInsensitive) && CFStringCompare(use,post,kCFCompareCaseInsensitive)) {
                CFRelease(font);
                font = NULL;
            }
            CFRelease(family);
            CFRelease(post);
        }
        CFRelease(name);
    }
    if (!font) font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem,spec.size,NULL);
    CTFontSymbolicTraits wanted = (spec.weight>=600 ? kCTFontBoldTrait : 0) | (spec.italic ? kCTFontItalicTrait : 0);
    if (font && wanted) {
        CTFontRef styled = CTFontCreateCopyWithSymbolicTraits(font,spec.size,NULL,wanted,wanted);
        if (styled) { CFRelease(font); font = styled; }
    }
    return font;
}

static CTLineRef canvas_line(CTFontRef font,const char *bytes,size_t len) {
    if (!font) return NULL;
    CFStringRef text = CFStringCreateWithBytes(NULL,(const UInt8 *)bytes,len,kCFStringEncodingUTF8,false);
    if (!text) return NULL;
    const void *keys[] = {kCTFontAttributeName,kCTForegroundColorFromContextAttributeName};
    const void *values[] = {font,kCFBooleanTrue};
    CFDictionaryRef attrs = CFDictionaryCreate(NULL,keys,values,2,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef str = CFAttributedStringCreate(NULL,text,attrs);
    CTLineRef line = CTLineCreateWithAttributedString(str);
    CFRelease(str);
    CFRelease(attrs);
    CFRelease(text);
    return line;
}
