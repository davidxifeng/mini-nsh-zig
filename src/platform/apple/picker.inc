#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <ImageIO/ImageIO.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

extern void nsh_picked(const NshMacRequest *context, void *rows);

@interface NshPickerSession : NSObject
@property (nonatomic, strong) dispatch_queue_t worker;
@property (nonatomic, strong) NSMutableSet<NSSavePanel *> *panels;
@property (nonatomic) BOOL closed;
@property (nonatomic, strong) NSColorSampler *sampler API_AVAILABLE(macos(10.15));
@end
@implementation NshPickerSession
@end

void macos_picker_release(void *rows) { CFRelease(rows); }

void macos_picker_cancel(void *ptr) {
    NshPickerSession *session = (__bridge NshPickerSession *)ptr;
    if (@available(macOS 10.15, *)) session.sampler = nil;
    for (NSSavePanel *panel in session.panels.allObjects) [panel cancel:nil];
}

void macos_picker_close(void *ptr) {
    NshPickerSession *session = (__bridge_transfer NshPickerSession *)ptr;
    session.closed = YES;
    macos_picker_cancel(ptr);
    // No late callbacks into a destroyed engine. Pending sheets test closed
    // on main, and only this serial queue can already be sending an answer.
    dispatch_sync(session.worker, ^{});
}

static NSString *pickerMime(NSString *ext) {
    if (@available(macOS 11, *)) {
        NSString *mime = [UTType typeWithFilenameExtension:ext].preferredMIMEType;
        if (mime.length) return mime;
    }
    return @"application/octet-stream";
}

static NSData *preparePickedImage(NSData *bytes, NSDictionary *options, NSMutableDictionary *meta) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)bytes, NULL);
    if (!src) return nil;
    NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
    NSUInteger w = [props[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger h = [props[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    if (!w || !h) { CFRelease(src); return nil; }
    if ([props[(__bridge NSString *)kCGImagePropertyOrientation] integerValue] >= 5) {
        NSUInteger tmp = w; w = h; h = tmp;
    }
    NSString *uti = (__bridge NSString *)CGImageSourceGetType(src);
    if (@available(macOS 11, *)) {
        if (uti) meta[@"type"] = [UTType typeWithIdentifier:uti].preferredMIMEType ?: meta[@"type"];
    }
    NSString *mime = meta[@"type"];
    BOOL png = [mime isEqualToString:@"image/png"];
    BOOL jpeg = [mime isEqualToString:@"image/jpeg"];
    BOOL foreign = !png && !jpeg && ![mime isEqualToString:@"image/webp"] && ![mime isEqualToString:@"image/gif"];
    NSUInteger limit = [options[@"maxDimension"] unsignedIntegerValue];
    BOOL shrink = limit && limit < MAX(w, h);
    if (shrink || (jpeg && options[@"quality"]) || (foreign && ![options[@"format"] isEqual:@"current"])) {
        NSDictionary *settings = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@(shrink ? limit : MAX(w, h))};
        CGImageRef image = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)settings);
        if (!image) { CFRelease(src); return nil; }
        w = CGImageGetWidth(image); h = CGImageGetHeight(image);
        NSMutableData *out = [NSMutableData data];
        CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out,
            png ? CFSTR("public.png") : CFSTR("public.jpeg"), 1, NULL);
        NSDictionary *quality = png ? @{} : @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality:options[@"quality"] ?: @0.9};
        if (dest) CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)quality);
        bytes = dest && CGImageDestinationFinalize(dest) ? out : nil;
        if (dest) CFRelease(dest);
        CGImageRelease(image);
        meta[@"type"] = png ? @"image/png" : @"image/jpeg";
        meta[@"name"] = [[meta[@"name"] stringByDeletingPathExtension] stringByAppendingPathExtension:png ? @"png" : @"jpg"];
    }
    CFRelease(src);
    meta[@"width"] = @(w);
    meta[@"height"] = @(h);
    return bytes;
}

static NSDictionary *pickedMetadata(NSURL *url, NSDictionary *options, BOOL image, NSData **out) {
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    return pickedFileDescriptor(fd,url,options,image,out);
}

static NSDictionary *pickedFileDescriptor(int fd, NSURL *url, NSDictionary *options, BOOL image, NSData **out) {
    if (fd < 0) return nil;
    struct stat st;
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size < 0) { close(fd); return nil; }
    NSMutableDictionary *meta = [@{@"name": url.lastPathComponent, @"type": image ? pickerMime(url.pathExtension) : @"",
        @"size": @(st.st_size), @"modified": @(st.st_mtimespec.tv_sec * 1000.0 + st.st_mtimespec.tv_nsec / 1e6)} mutableCopy];
    uint64_t limit = 512ull * 1024 * 1024;
    if (!image) limit = MIN(limit, [options[@"maxSize"] unsignedLongLongValue]);
    NSData *bytes = nil;
    if ((uint64_t)st.st_size <= limit) {
        size_t len = (size_t)st.st_size;
        void *buffer = malloc(MAX(len, 1));
        if (!buffer) { close(fd); return nil; }
        size_t offset = 0;
        while (offset < len) {
            ssize_t n = read(fd, (char *)buffer + offset, len - offset);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) { free(buffer); close(fd); return nil; }
            offset += n;
        }
        bytes = [NSData dataWithBytesNoCopy:buffer length:len freeWhenDone:YES];
    }
    close(fd);
    if (image) {
        if (!bytes || !(bytes = preparePickedImage(bytes, options, meta))) return nil;
        meta[@"size"] = @(bytes.length);
    } else {
        meta[@"type"] = file_content_mime(url.lastPathComponent,bytes);
    }
    *out = bytes;
    return meta;
}

static NSArray *pickedRow(NSURL *url, NSDictionary *options, BOOL image) {
    NSData *bytes = nil;
    NSDictionary *meta = pickedMetadata(url,options,image,&bytes);
    if (!meta) return nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    if (!json) return nil;
    return bytes ? @[json, bytes] : @[json];
}

// Recheck the shape at the native boundary before sending Objective-C
// messages. A JS application may have replaced JSON.stringify.
static BOOL validPick(NSDictionary *options, BOOL image) {
    if (![options isKindOfClass:NSDictionary.class] || ![options[@"limit"] isKindOfClass:NSNumber.class]) return NO;
    if (image) {
        if (![options[@"format"] isKindOfClass:NSString.class]) return NO;
        if (options[@"quality"] && ![options[@"quality"] isKindOfClass:NSNumber.class]) return NO;
        if (options[@"maxDimension"] && ![options[@"maxDimension"] isKindOfClass:NSNumber.class]) return NO;
    } else {
        if (![options[@"maxSize"] isKindOfClass:NSNumber.class] || ![options[@"extensions"] isKindOfClass:NSArray.class]) return NO;
        for (id ext in options[@"extensions"]) if (![ext isKindOfClass:NSString.class]) return NO;
    }
    return YES;
}

static NshPickerSession *pickerSession(void **owner) {
    NshPickerSession *session = (__bridge NshPickerSession *)*owner;
    if (!session) {
        session = [NshPickerSession new];
        session.worker = dispatch_queue_create("mini-nsh.picker", DISPATCH_QUEUE_SERIAL);
        session.panels = [NSMutableSet set];
        *owner = (__bridge_retained void *)session;
    }
    return session;
}

// AppKit delivers the one user-selected pixel to this main-thread
// handler. A reload drops the sampler and invalidates its callback.
void macos_sample_color(void **owner, NshMacSurface *surface, bool privateMode,
                        const NshMacRequest *context, NshMacAnswer answer) {
    if (privateMode || !surface || surface->offscreen) return answer(context, 0, NULL, 0);
    if (@available(macOS 10.15, *)) {
        NshPickerSession *session = pickerSession(owner);
        if (session.closed || session.sampler) return answer(context, 0, NULL, 0);
        session.sampler = [NSColorSampler new];
        if (!session.sampler) return answer(context, 0, NULL, 0);
        __weak NshPickerSession *weakSession = session;
        __weak NSColorSampler *weakSampler = session.sampler;
        NshMacRequest request = *context;
        [session.sampler showSamplerWithSelectionHandler:^(NSColor *picked) {
            NshPickerSession *live = weakSession;
            if (live.closed || !live.sampler || live.sampler != weakSampler) return;
            live.sampler = nil;
            NSColor *rgb = [picked colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (!rgb) return answer(&request, 0, NULL, 0);
            CGFloat components[4];
            [rgb getRed:&components[0] green:&components[1] blue:&components[2] alpha:&components[3]];
            const char *hex = "0123456789abcdef";
            uint8_t text[9] = {'#'};
            for (int i=0;i<4;i++) {
                unsigned v = (unsigned)round(fmin(1,fmax(0,components[i]))*255);
                text[1+i*2] = hex[v >> 4];
                text[2+i*2] = hex[v & 15];
            }
            answer(&request, 1, text, sizeof(text));
        }];
    } else answer(context, 0, NULL, 0);
}

// Only the live backend may dispatch to Finder, launch an application
// or mutate the Trash. The worker is drained before its engine goes away.
void macos_file_action(void **owner, NshMacSurface *surface, bool privateMode, bool trash, bool reveal,
                       const uint8_t *data, size_t len, const NshMacRequest *context, NshMacAnswer answer) {
    if (privateMode || !surface || surface->offscreen) return answer(context, -3, NULL, 0);
    NSString *path = [[NSString alloc] initWithBytes:data length:len encoding:NSUTF8StringEncoding];
    if (!path.isAbsolutePath) return answer(context, -1, NULL, 0);
    if (trash) {
        NshMacRequest request = *context;
        dispatch_async(pickerSession(owner).worker, ^{
            @autoreleasepool {
                NSURL *destination = nil;
                NSURL *item = [NSURL fileURLWithPath:path isDirectory:NO];
                BOOL moved = [NSFileManager.defaultManager trashItemAtURL:item resultingItemURL:&destination error:nil];
                NSData *bytes = [destination.path dataUsingEncoding:NSUTF8StringEncoding];
                answer(&request, moved ? 1 : -1, bytes.bytes, bytes.length);
            }
        });
        return;
    }
    NSURL *item = [NSURL fileURLWithPath:path];
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    if (reveal) {
        [workspace activateFileViewerSelectingURLs:@[item]];
        answer(context, 1, NULL, 0);
    } else {
        answer(context, [workspace openURL:item] ? 1 : -1, NULL, 0);
    }
}

void macos_pick_save(void **owner, NshMacSurface *surface, bool privateMode, const uint8_t *data, size_t len,
                     const char *sample, const NshMacRequest *context, NshMacAnswer answer) {
    NSDictionary *opts = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:data length:len] options:0 error:nil];
    if (![opts isKindOfClass:NSDictionary.class] || ![opts[@"extensions"] isKindOfClass:NSArray.class])
        return answer(context, -1, NULL, 0);
    for (NSString *key in @[@"title", @"buttonLabel", @"directory", @"fileName"])
        if (opts[key] && ![opts[key] isKindOfClass:NSString.class]) return answer(context, -1, NULL, 0);
    for (id ext in opts[@"extensions"])
        if (![ext isKindOfClass:NSString.class] || ![ext length]) return answer(context, -1, NULL, 0);

    NshMacRequest request = *context;
    void (^finish)(NSString *) = ^(NSString *path) {
        NSData *bytes = [path dataUsingEncoding:NSUTF8StringEncoding];
        answer(&request, path ? 1 : 0, bytes.bytes, bytes.length);
    };
    if (privateMode || !surface || surface->offscreen) {
        NSString *path = sample ? [NSString stringWithUTF8String:sample] : nil;
        finish(path.length ? [NSURL fileURLWithPath:path isDirectory:NO].path : nil);
        return;
    }
    NshPickerSession *session = pickerSession(owner);
    NSSavePanel *panel = NSSavePanel.savePanel;
    panel.canCreateDirectories = YES;
    if (opts[@"title"]) panel.message = opts[@"title"];
    if (opts[@"buttonLabel"]) panel.prompt = opts[@"buttonLabel"];
    if (opts[@"fileName"]) panel.nameFieldStringValue = opts[@"fileName"];
    if (opts[@"directory"]) panel.directoryURL = [NSURL fileURLWithPath:opts[@"directory"] isDirectory:YES];
    if ([opts[@"extensions"] count]) panel.allowedFileTypes = opts[@"extensions"];
    [session.panels addObject:panel];
    void (^completion)(NSModalResponse) = ^(NSModalResponse response) {
        [session.panels removeObject:panel];
        if (!session.closed) finish(response == NSModalResponseOK ? panel.URL.path : nil);
    };
    NSWindow *parent = sheet_parent(surface);
    if (parent.visible) [panel beginSheetModalForWindow:parent completionHandler:completion];
    else [panel beginWithCompletionHandler:completion];
}

void macos_pick(void **owner, NshMacSurface *surface, bool privateMode, bool image, const uint8_t *data,
                size_t len, const char *const *paths, size_t count, const NshMacRequest *context) {
    NshPickerSession *session = pickerSession(owner);
    NshMacRequest request = *context;
    NSDictionary *options = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:data length:len] options:0 error:nil];
    if (!validPick(options, image)) {
        nsh_picked(context, (__bridge_retained void *)@[]);
        return;
    }
    const NSUInteger limit = MIN(100, [options[@"limit"] unsignedIntegerValue]);
    void (^finish)(NSArray<NSURL *> *) = ^(NSArray<NSURL *> *urls) {
        if (session.closed) return;
        dispatch_async(session.worker, ^{
            @autoreleasepool {
                NSMutableArray *rows = [NSMutableArray array];
                for (NSUInteger i = 0; i < MIN(urls.count, limit); i++) {
                    @autoreleasepool {
                        NSArray *row = pickedRow(urls[i], options, image);
                        if (row) [rows addObject:row];
                    }
                }
                nsh_picked(&request, (__bridge_retained void *)rows);
            }
        });
    };
    if (privateMode || !surface || surface->offscreen) {
        NSMutableArray *urls = [NSMutableArray array];
        for (size_t i = 0; i < count; ++i) {
            NSString *path = [NSString stringWithUTF8String:paths[i]];
            if (path.length) [urls addObject:[NSURL fileURLWithPath:path]];
        }
        finish(urls);
        return;
    }
    NSOpenPanel *panel = NSOpenPanel.openPanel;
    panel.canChooseDirectories = NO;
    panel.canChooseFiles = YES;
    panel.allowsMultipleSelection = limit > 1;
    if (@available(macOS 11, *)) {
        NSMutableArray *types = [NSMutableArray array];
        if (image) [types addObject:UTTypeImage];
        else for (NSString *ext in options[@"extensions"]) {
            UTType *type = [UTType typeWithFilenameExtension:ext];
            if (type) [types addObject:type];
        }
        if (types.count) panel.allowedContentTypes = types;
    }
    [session.panels addObject:panel];
    void (^completion)(NSModalResponse) = ^(NSModalResponse answer) {
        [session.panels removeObject:panel];
        finish(answer == NSModalResponseOK ? panel.URLs : @[]);
    };
    NSWindow *parent = sheet_parent(surface);
    if (parent.visible) [panel beginSheetModalForWindow:parent completionHandler:completion];
    else [panel beginWithCompletionHandler:completion];
}
