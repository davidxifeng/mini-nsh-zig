#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#import "font_names.h"

extern size_t nsh_decode_font(const uint8_t *,size_t,bool (*)(const uint8_t *,size_t),uint8_t *);

// CoreText needs a stable file URL for synchronous process registration.
// Keep the files private to the process and remove them at normal exit.
static NSURL *folder;
static void cleanup_fonts(void) {
    @autoreleasepool {
        if (folder) [[NSFileManager defaultManager] removeItemAtURL:folder error:nil];
    }
}

static bool register_face(const uint8_t *bytes,size_t count) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSString *name = [NSTemporaryDirectory() stringByAppendingPathComponent:@"nsh-fonts.XXXXXX"];
        char path[PATH_MAX];
        if ([name getFileSystemRepresentation:path maxLength:sizeof(path)] && mkdtemp(path)) {
            folder = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
            atexit(cleanup_fonts);
        }
    });
    if (!folder) return false;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes,(CC_LONG)count,digest);
    char name[2*sizeof(digest)+1];
    for (size_t i=0;i<sizeof(digest);i++) snprintf(name+2*i,3,"%02x",digest[i]);
    NSURL *url = [folder URLByAppendingPathComponent:[NSString stringWithUTF8String:name]];
    @synchronized (folder) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:url.path]) return true;
        NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:count freeWhenDone:NO];
        if (![data writeToURL:url options:NSDataWritingAtomic error:nil]) return false;
        CFErrorRef error = NULL;
        bool ok = CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url,kCTFontManagerScopeProcess,&error);
        if (error) {
            if (CFErrorGetCode(error)==kCTFontManagerErrorAlreadyRegistered) ok=true;
            CFRelease(error);
        }
        if (!ok) [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        else nsh_font_changed();
        return ok;
    }
}

size_t nsh_install_font(const uint8_t *data,size_t len,uint8_t *out) {
    @autoreleasepool { return nsh_decode_font(data,len,register_face,out); }
}
