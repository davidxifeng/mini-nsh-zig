#include "font_names.h"
#include <stdatomic.h>
#include <pthread.h>
#include <string.h>

// Each immutable name is shared by the layout and main threads, including
// batches that outlive a reload. An app cannot grow the pool without bound.
#define MAX_NAMES 4096
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static CFMutableDictionaryRef index_by_name;
static CFStringRef names[MAX_NAMES+1];
static uint32_t used;
static _Atomic(uint32_t) revision;

void nsh_font_changed(void) { atomic_fetch_add(&revision,1); }
uint32_t nsh_font_revision(void) { return atomic_load(&revision); }

uint32_t nsh_font_name(const char *s, size_t len) {
    if (!s || !len || len>1024 || memchr(s,0,len)) return 0;
    CFStringRef family = CFStringCreateWithBytes(NULL,(const UInt8 *)s,len,kCFStringEncodingUTF8,false);
    if (!family) return 0;
    pthread_mutex_lock(&lock);
    if (!index_by_name)
        index_by_name = CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,NULL);
    uint32_t key = (uintptr_t)CFDictionaryGetValue(index_by_name,family);
    if (!key && used < MAX_NAMES) {
        key = ++used;
        names[key] = family;
        CFDictionarySetValue(index_by_name,family,(const void *)(uintptr_t)key);
    }
    pthread_mutex_unlock(&lock);
    CFRelease(family);
    return key;
}

CTFontRef nsh_copy_family_font(uint32_t key, CGFloat size, bool bold) {
    if (!key) return NULL;
    pthread_mutex_lock(&lock);
    CFStringRef name = key <= used ? names[key] : NULL;
    pthread_mutex_unlock(&lock);
    if (!name) return NULL;
    CTFontRef font = CTFontCreateWithName(name,size,NULL);
    if (!font) return NULL;
    CFStringRef family = CTFontCopyFamilyName(font);
    CFStringRef ps = CTFontCopyPostScriptName(font);
    bool match = (family && CFStringCompare(family,name,kCFCompareCaseInsensitive)==kCFCompareEqualTo) ||
                 (ps && CFStringCompare(ps,name,kCFCompareCaseInsensitive)==kCFCompareEqualTo);
    if (family) CFRelease(family);
    if (ps) CFRelease(ps);
    if (!match) { CFRelease(font); return NULL; }
    if (bold) {
        CTFontRef strong = CTFontCreateCopyWithSymbolicTraits(font,0,NULL,kCTFontBoldTrait,kCTFontBoldTrait);
        if (strong) { CFRelease(font); font = strong; }
    }
    return font;
}
