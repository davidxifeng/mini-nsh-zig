#import "macos_shim.h"
#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <ImageIO/ImageIO.h>

// A test holds one private item. No system pasteboard access, URL dispatch,
// window creation or application activation occurs in this mode.
void macos_private_clipboard_release(void *item) {
    if (item) CFRelease(item);
}

static BOOL putItem(void **test, NSPasteboardItem *item) {
    if (test) {
        macos_private_clipboard_release(*test);
        *test = (__bridge_retained void *)item;
        return YES;
    }
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    return [board writeObjects:@[item]];
}

// Prefer the original bytes. Only the TIFF representation needs conversion
// on read, and many macOS paste targets ask for TIFF on demand.
static NSString *const formats[] = {@"public.png", @"public.jpeg", @"com.compuserve.gif",
                                    @"org.webmproject.webp", @"com.microsoft.bmp", @"public.tiff"};
static NSString *const mimes[] = {@"image/png", @"image/jpeg", @"image/gif",
                                  @"image/webp", @"image/bmp", @"image/tiff"};
static const size_t imageLimit = 48 * 1024 * 1024;

static NSData *convertImage(CGImageSourceRef source, CFStringRef type) {
    CGImageRef pixels = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    if (!pixels) return nil;
    NSMutableData *out = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, type, 1, NULL);
    if (dest) CGImageDestinationAddImage(dest, pixels, NULL);
    BOOL ok = dest && CGImageDestinationFinalize(dest);
    if (dest) CFRelease(dest);
    CGImageRelease(pixels);
    return ok ? out : nil;
}

static BOOL dimensions(CGImageSourceRef source, NshMacRequest *ctx) {
    if (!source || CGImageSourceGetCount(source) == 0) return NO;
    NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    ctx->width = [props[(__bridge id)kCGImagePropertyPixelWidth] unsignedIntValue];
    ctx->height = [props[(__bridge id)kCGImagePropertyPixelHeight] unsignedIntValue];
    return ctx->width && ctx->height;
}

@interface NshTiffProvider : NSObject <NSPasteboardItemDataProvider>
@property (nonatomic, strong) NSData *data;
@end

@implementation NshTiffProvider
- (void)pasteboard:(NSPasteboard *)board item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)self.data, NULL);
    NshMacRequest ctx = {0};
    if (dimensions(src, &ctx) && (uint64_t)ctx.width * ctx.height <= 32000000) {
        NSData *tiff = convertImage(src, CFSTR("public.tiff"));
        if (tiff) [item setData:tiff forType:type];
    }
    if (src) CFRelease(src);
}
@end

static void readImage(NSData *data, int index, NshMacRequest req, NshMacAnswer answer) {
    if (!data || !data.length) { answer(&req, 0, NULL, 0); return; }
    if (data.length > imageLimit) { answer(&req, -2, NULL, 0); return; }
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!dimensions(src, &req)) {
        if (src) CFRelease(src);
        answer(&req, 0, NULL, 0);
        return;
    }
    if (index == 5) {
        if ((uint64_t)req.width * req.height > 32000000) {
            CFRelease(src);
            answer(&req, -2, NULL, 0);
            return;
        }
        data = convertImage(src, CFSTR("public.png"));
        index = 0;
    }
    CFRelease(src);
    if (!data) { answer(&req, 0, NULL, 0); return; }
    if (data.length > imageLimit) { answer(&req, -2, NULL, 0); return; }
    NSString *header = [NSString stringWithFormat:@"data:%@;base64,", mimes[index]];
    NSMutableData *uri = [[header dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [uri appendData:[data base64EncodedDataWithOptions:0]];
    answer(&req, 1, uri.bytes, uri.length);
}

// Keep reads and writes ordered without blocking the main or engine thread.
// Status requiresApproval means registration succeeded but startup is off.
static int32_t loginItem(int32_t action) {
    if (@available(macOS 13, *)) {
        SMAppService *service = SMAppService.mainAppService;
        if (!service) return action < 0 ? 0 : -3;
        if (action < 0) return service.status == SMAppServiceStatusEnabled;
        NSError *error = nil;
        BOOL ok = action ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
        if (ok) return 1;
        SMAppServiceStatus status = service.status;
        BOOL appError = [error.domain isEqualToString:@"SMAppServiceErrorDomain"];
        if (action && (status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval)) return 1;
        if (!action && (status == SMAppServiceStatusNotRegistered ||
            (status == SMAppServiceStatusNotFound && appError && error.code == 6))) return 1;
        // NSH maps not permitted, invalid signature, authorization failure
        // and denial by the user to EACCES, preserving capability denial separately.
        if (appError && (error.code == 1 || error.code == 3 || error.code == 4 || error.code == 11)) return -4;
        return -1;
    }
    return action < 0 ? 0 : -3;
}

void macos_login_item(void **queue, int32_t action, const NshMacRequest *ctx, NshMacAnswer answer) {
    if (!*queue) *queue = (__bridge_retained void *)dispatch_queue_create("mini-nsh.login-item", DISPATCH_QUEUE_SERIAL);
    NshMacRequest request = *ctx;
    dispatch_async((__bridge dispatch_queue_t)*queue, ^{
        @autoreleasepool { answer(&request, loginItem(action), NULL, 0); }
    });
}

void macos_drain_queue(void *queue) {
    if (!queue) return;
    dispatch_queue_t reads = (__bridge_transfer dispatch_queue_t)queue;
    dispatch_sync(reads, ^{});
}

static void answerBytes(const NshMacRequest *context, NshMacAnswer answer, NSData *data) {
    if (!data) answer(context, -1, NULL, 0);
    else if (data.length > 48 * 1024 * 1024) answer(context, -2, NULL, 0);
    else answer(context, 1, data.bytes, data.length);
}

// Pasteboard access stays on the main thread. Image processing copies the
// request by value and posts directly to the engine queue on completion.
void macos_desktop_command(void **test, void **queue, uint8_t op, const uint8_t *data, size_t len,
                           const uint8_t *html, size_t hlen, const NshMacRequest *context, NshMacAnswer answer) {
    @autoreleasepool {
        NSPasteboardItem *local = test ? (__bridge NSPasteboardItem *)*test : nil;
        switch (op) {
            case 0: case 1: { // writeText, write
                NSString *str = [[NSString alloc] initWithBytes:data length:len encoding:NSUTF8StringEncoding];
                NSPasteboardItem *item = [NSPasteboardItem new];
                BOOL ok = str && [item setString:str forType:NSPasteboardTypeString];
                if (ok && hlen) {
                    NSString *fragment = [[NSString alloc] initWithBytes:html length:hlen encoding:NSUTF8StringEncoding];
                    ok = fragment && [item setString:fragment forType:NSPasteboardTypeHTML];
                }
                answer(context, ok && putItem(test, item), NULL, 0);
                return;
            }
            case 2: { // readText
                NSString *text = test ? [local stringForType:NSPasteboardTypeString] :
                    [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
                answerBytes(context, answer, [(text ?: @"") dataUsingEncoding:NSUTF8StringEncoding]);
                return;
            }
            case 3: { // hasText
                NSArray *types = test ? local.types : NSPasteboard.generalPasteboard.types;
                answer(context, [types containsObject:NSPasteboardTypeString], NULL, 0);
                return;
            }
            case 4: { // readFiles
                NSMutableArray *files = [NSMutableArray array];
                if (!test) {
                    NSArray *urls = [NSPasteboard.generalPasteboard readObjectsForClasses:@[NSURL.class]
                        options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
                    for (NSURL *url in urls) if (url.isFileURL) [files addObject:url.absoluteString];
                }
                answerBytes(context, answer, [NSJSONSerialization dataWithJSONObject:files options:0 error:NULL]);
                return;
            }
            case 5: { // openUrl
                NSString *text = [[NSString alloc] initWithBytes:data length:len encoding:NSUTF8StringEncoding];
                NSURL *url = text ? [NSURL URLWithString:text] : nil;
                BOOL valid = url.scheme.length > 1 && !url.isFileURL;
                answer(context, !test && valid && [NSWorkspace.sharedWorkspace openURL:url], NULL, 0);
                return;
            }
            case 6: { // writeImage. The engine has already decoded the base64 payload.
                NSString *mime = [[NSString alloc] initWithBytes:html length:hlen encoding:NSASCIIStringEncoding];
                int index = 0;
                while (index < 6 && ![mime isEqualToString:mimes[index]]) index++;
                if (index == 6 || !len) { answer(context, 0, NULL, 0); return; }
                NSData *image = [NSData dataWithBytes:data length:len];
                NSPasteboardItem *item = [NSPasteboardItem new];
                BOOL ok = [item setData:image forType:formats[index]];
                if (ok && index != 5 && !test) {
                    NshTiffProvider *provider = [NshTiffProvider new];
                    provider.data = image;
                    [item setDataProvider:provider forTypes:@[NSPasteboardTypeTIFF]];
                }
                answer(context, ok && putItem(test, item), NULL, 0);
                return;
            }
            case 7: case 8: { // hasImage, readImage
                NSArray *types = test ? local.types : NSPasteboard.generalPasteboard.types;
                int index = 0;
                while (index < 6 && ![types containsObject:formats[index]]) index++;
                if (op == 7 || index == 6) { answer(context, index < 6, NULL, 0); return; }
                NSData *image = test ? [local dataForType:formats[index]] :
                    [NSPasteboard.generalPasteboard dataForType:formats[index]];
                if (!*queue) *queue = (__bridge_retained void *)dispatch_queue_create("mini-nsh.clipboard", DISPATCH_QUEUE_SERIAL);
                NshMacRequest request = *context;
                dispatch_async((__bridge dispatch_queue_t)*queue, ^{
                    @autoreleasepool { readImage(image, index, request, answer); }
                });
                return;
            }
            default: answer(context, -1, NULL, 0);
        }
    }
}
