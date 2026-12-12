// Query raster dimensions without decompressing or creating an NSApplication.
#include <ImageIO/ImageIO.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdbool.h>

bool nsh_image_dimensions(const uint8_t* data, size_t len, double* width, double* height) {
    CFDataRef bytes = CFDataCreateWithBytesNoCopy(NULL, data, (CFIndex)len, kCFAllocatorNull);
    if (!bytes) return false;
    CGImageSourceRef source = CGImageSourceCreateWithData(bytes, NULL);
    CFRelease(bytes);
    if (!source) return false;
    CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!props) return false;
    CFNumberRef w = CFDictionaryGetValue(props, kCGImagePropertyPixelWidth);
    CFNumberRef h = CFDictionaryGetValue(props, kCGImagePropertyPixelHeight);
    bool ok = w && h && CFNumberGetValue(w, kCFNumberDoubleType, width)
        && CFNumberGetValue(h, kCFNumberDoubleType, height);
    CFRelease(props);
    return ok;
}
