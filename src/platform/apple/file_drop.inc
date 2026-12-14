#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "../../core/input.h"

static void send_input_event(NshHostView *host, uint8_t kind, NSDictionary *event) {
    NshMacSurface *s = host.surfacePtr;
    if (!s || !s->on_input) return;
    NSData *data = event ? [NSJSONSerialization dataWithJSONObject:event options:0 error:nil] : nil;
    if (event && !data) return;
    s->on_input(s->userdata, host.nodeId, data.bytes, data.length, kind);
}

// Drag metadata is cheap to move between targets. Only a completed drop
// gives the JS callback a private path snapshot for exact read grants.
@interface NshDropOffer : NSObject
@property(nonatomic, strong) NSDictionary *event;
@property(nonatomic, strong) NSArray<NSData *> *paths;
@property(nonatomic, strong) NSArray *contents, *uriTypes;
@end
@implementation NshDropOffer
@end

// Match nsh-core's stable suffixes, including the empty type for unknown
// extensions, regardless of the user's installed file associations.
static NSString *drop_mime(NSString *uri) {
    static NSDictionary *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = @{
            @"png":@"image/png", @"jpg":@"image/jpeg", @"jpeg":@"image/jpeg", @"jpe":@"image/jpeg",
            @"gif":@"image/gif", @"webp":@"image/webp", @"avif":@"image/avif", @"heic":@"image/heic",
            @"heif":@"image/heif", @"svg":@"image/svg+xml", @"bmp":@"image/bmp", @"tif":@"image/tiff",
            @"tiff":@"image/tiff", @"ico":@"image/x-icon", @"mp4":@"video/mp4", @"m4v":@"video/mp4",
            @"mov":@"video/quicktime", @"webm":@"video/webm", @"mkv":@"video/x-matroska", @"avi":@"video/x-msvideo",
            @"mp3":@"audio/mpeg", @"m4a":@"audio/mp4", @"aac":@"audio/aac", @"wav":@"audio/wav",
            @"ogg":@"audio/ogg", @"oga":@"audio/ogg", @"opus":@"audio/ogg", @"flac":@"audio/flac",
            @"aif":@"audio/aiff", @"aiff":@"audio/aiff", @"caf":@"audio/x-caf", @"txt":@"text/plain",
            @"text":@"text/plain", @"log":@"text/plain", @"md":@"text/markdown", @"markdown":@"text/markdown",
            @"csv":@"text/csv", @"tsv":@"text/tab-separated-values", @"html":@"text/html", @"htm":@"text/html",
            @"css":@"text/css", @"js":@"text/javascript", @"mjs":@"text/javascript", @"json":@"application/json",
            @"xml":@"application/xml", @"yaml":@"application/yaml", @"yml":@"application/yaml",
            @"pdf":@"application/pdf", @"rtf":@"application/rtf", @"doc":@"application/msword",
            @"docx":@"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            @"xls":@"application/vnd.ms-excel", @"xlsx":@"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            @"ppt":@"application/vnd.ms-powerpoint", @"pptx":@"application/vnd.openxmlformats-officedocument.presentationml.presentation",
            @"zip":@"application/zip", @"gz":@"application/gzip", @"tgz":@"application/gzip", @"tar":@"application/x-tar",
            @"7z":@"application/x-7z-compressed", @"rar":@"application/vnd.rar", @"wasm":@"application/wasm",
            @"ttf":@"font/ttf", @"otf":@"font/otf", @"woff":@"font/woff", @"woff2":@"font/woff2"
        };
    });
    NSRange end = [uri rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
    NSString *path = end.location == NSNotFound ? uri : [uri substringToIndex:end.location];
    return [path hasSuffix:@"/"] ? @"" : types[path.pathExtension.lowercaseString] ?: @"";
}

static NSString *drop_link(NSString *raw) {
    if (!raw.length || [raw lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 16384) return nil;
    NSURLComponents *url = [NSURLComponents componentsWithString:raw];
    NSString *scheme = url.scheme.lowercaseString;
    if (!url.host.length || (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"])) return nil;
    url.scheme = scheme;
    url.host = url.host.lowercaseString;
    if (url.port && url.port.intValue == ([scheme isEqual:@"http"] ? 80 : 443)) url.port = nil;
    if (!url.path.length) url.path = @"/";
    NSString *link = url.URL.absoluteString;
    return [link lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 16384 ? link : nil;
}

static NSArray *drop_kinds(void) {
    static NSArray *kinds;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *all = [NSMutableArray arrayWithObjects:NSPasteboardTypeFileURL,NSPasteboardTypeURL,nil];
        for (unsigned i = 0; i < BoardHEIC; i++) [all addObject:boardKinds[i]];
        kinds = all.copy;
    });
    return kinds;
}

static NshDropOffer *drag_offer(NSArray<NSPasteboardItem *> *items, BOOL scripted) {
    NSMutableArray *uris = [NSMutableArray array], *types = [NSMutableArray array], *links = [NSMutableArray array];
    NSMutableArray *offered = [NSMutableArray array], *paths = [NSMutableArray array];
    BOOL pictures = NO;
    for (NSPasteboardItem *item in items) {
        NSURL *file = board_file(item);
        unsigned mask = board_pictures(item, file, NO);
        if (mask) {
            pictures = YES;
            [offered addObject:@{@"item":item, @"mask":@(mask),
                @"stem":file.lastPathComponent.stringByDeletingPathExtension ?: @""}];
        } else if (file) {
            [offered addObject:scripted ? [item stringForType:NSPasteboardTypeFileURL] : file];
        } else {
            NSString *link = drop_link([item stringForType:NSPasteboardTypeURL]);
            if (link) [links addObject:link];
        }
    }
    if (!offered.count && !links.count) return nil;
    // Without web links a mixed drag delivers all files as contents in
    // source order. With links, local URLs precede the inline picture types.
    NSMutableArray *contents = [NSMutableArray array], *contentTypes = [NSMutableArray array];
    for (id object in offered) {
        if ([object isKindOfClass:NSURL.class] || [object isKindOfClass:NSString.class]) {
            NSURL *file = scripted ? [NSURL URLWithString:object] : object;
            if (pictures && !links.count) {
                [contents addObject:file];
                [contentTypes addObject:drop_mime(file.absoluteString)];
                continue;
            }
            NSString *uri = scripted ? object : file.absoluteString;
            [uris addObject:uri];
            [types addObject:drop_mime(uri)];
            NSData *path = [file.path dataUsingEncoding:NSUTF8StringEncoding];
            if (path) [paths addObject:path];
        } else {
            unsigned kind = __builtin_ctz([object[@"mask"] unsignedIntValue]);
            [contentTypes addObject:boardMimes[kind >= BoardBMP ? BoardPNG : kind]];
            [contents addObject:object];
        }
    }
    NshDropOffer *offer = [NshDropOffer new];
    offer.uriTypes = types.copy;
    [types addObjectsFromArray:contentTypes];
    offer.event = @{@"uris":uris, @"mimeTypes":types, @"links":links, @"files":@[]};
    offer.paths = paths;
    offer.contents = contents;
    return offer;
}

static NshHostView *drop_target(NshHostView *root, NSPoint point) {
    NshMacSurface *s = root.surfacePtr;
    if (!s || s->errorOverlay) return nil;
    NSView *hit = host_at_root(s,root,point);
    if (root.activeDialog && ![hit isDescendantOf:root.activeDialog]) return nil;
    for (NSView *v = hit; v; v = v.superview) {
        if (![v isKindOfClass:NshHostView.class]) continue;
        NshHostView *host = (NshHostView *)v;
        if (host.disabled) return nil;
        if (host.listenDrop) return host;
        if (host == root || is_dialog(host)) break;
    }
    return nil;
}

static void hover_drop(NshHostView *root, NshHostView *next) {
    if (root.dragTarget == next) return;
    if (root.dragTarget) send_input_event(root.dragTarget, NshFileLeave, nil);
    root.dragTarget = next;
    if (next) send_input_event(next, NshFileEnter, root.dragOffer.event);
}

static void clear_drop(NshHostView *root) {
    hover_drop(root,nil);
    root.dragOffer = nil;
}

static void send_drop(NshHostView *target, NshDropOffer *offer, NSPoint point) {
    NSMutableDictionary *payload = offer.event.mutableCopy;
    payload[@"pagePosition"] = @{@"x":@(point.x), @"y":@(point.y)};
    NSData *meta = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (meta && target.surfacePtr)
        nsh_macos_transfer(target.surfacePtr->userdata,target.nodeId,NshFileDrop,
            (__bridge_retained void *)@[meta,offer.paths]);
}

// One serial queue per surface, allocated on the first content drop. Never
// touch a pasteboard, the destination or the engine from the reader queue.
@interface NshDropSession : NSObject
@property(nonatomic, assign) NshMacSurface *surface;
@property(nonatomic, strong) dispatch_queue_t reader;
@property(nonatomic, strong) NSMutableArray<dispatch_block_t> *offscreen;
@end
@implementation NshDropSession
@end

static NSDictionary *pickedMetadata(NSURL *, NSDictionary *, BOOL, NSData **);
static const NSUInteger maxDropFiles = 100;
static const uint64_t maxDropBytes = 512ull * 1024 * 1024;

// AppKit owns the representations. Snapshot only the first nonempty one
// on drop, bounded by the same picture count as FilePickRequest.
static NSArray *take_drop(NSArray *offers) {
    NSMutableArray *taken = [NSMutableArray array];
    NSUInteger pictures = 0, index = 0;
    for (id object in offers) {
        ++index;
        if ([object isKindOfClass:NSURL.class]) {
            [taken addObject:object];
            continue;
        }
        if (pictures >= maxDropFiles) continue;
        BoardImage kind;
        NSData *bytes = board_picture(object[@"item"], [object[@"mask"] unsignedIntValue], &kind);
        if (!bytes) continue;
        ++pictures;
        NSString *stem = object[@"stem"];
        if (!stem.length) stem = [NSString stringWithFormat:@"image-%lu",(unsigned long)index];
        [taken addObject:@{@"kind":@(kind), @"stem":stem, @"bytes":bytes.copy}];
    }
    return taken;
}

static NSArray *drop_packet(NSArray *taken, NSDictionary *event, NSArray *paths, NSArray *uriTypes, NSPoint point) {
    NSMutableArray *packet = [NSMutableArray arrayWithObjects:NSNull.null,paths,nil];
    NSMutableArray *files = [NSMutableArray array], *types = uriTypes.mutableCopy;
    for (id object in taken) {
        if (files.count == maxDropFiles) break;
        NSData *bytes = nil;
        NSString *name, *mime;
        NSNumber *size, *modified = nil;
        if ([object isKindOfClass:NSURL.class]) {
            NSURL *file = object;
            struct stat st;
            if (stat(file.fileSystemRepresentation,&st) || !S_ISREG(st.st_mode)) continue;
            NSDictionary *meta = pickedMetadata(file,@{@"maxSize":@(maxDropBytes)},NO,&bytes);
            if (!meta) continue;
            name = meta[@"name"];
            modified = meta[@"modified"];
            size = meta[@"size"];
            mime = drop_mime(file.absoluteString);
            if (!mime.length) mime = @"application/octet-stream";
        } else {
            BoardImage kind = [object[@"kind"] unsignedIntegerValue];
            bytes = object[@"bytes"];
            if (kind == BoardTIFF || kind == BoardBMP) {
                bytes = board_png(bytes);
                if (!bytes.length) continue;
                kind = BoardPNG;
            }
            mime = boardMimes[kind];
            name = [object[@"stem"] stringByAppendingPathExtension:boardExtensions[kind]];
            size = @(bytes.length);
            if (bytes.length > maxDropBytes) bytes = nil;
        }
        [types addObject:mime];
        [files addObject:@{@"name":name, @"type":mime, @"size":size, @"file":NSNull.null,
                           @"status":bytes ? @"read" : @"tooLarge"}];
        [packet addObject:bytes ? (modified ? @[bytes,modified] : @[bytes]) : NSNull.null];
    }
    if (!files.count && ![event[@"links"] count]) return nil;
    NSMutableDictionary *payload = event.mutableCopy;
    payload[@"files"] = files;
    payload[@"mimeTypes"] = types;
    payload[@"pagePosition"] = @{@"x":@(point.x), @"y":@(point.y)};
    NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (!json) return nil;
    packet[0] = json;
    return packet;
}

static BOOL send_contents(NshHostView *target, NshDropOffer *offer, NSPoint point) {
    NSArray *taken = take_drop(offer.contents);
    if (!taken.count && ![offer.event[@"links"] count]) return NO;
    NshMacSurface *s = target.surfacePtr;
    if (!s->drops) {
        s->drops = [NshDropSession new];
        s->drops.surface = s;
        s->drops.reader = dispatch_queue_create("mini-nsh.file-drop", DISPATCH_QUEUE_SERIAL);
        if (s->offscreen) s->drops.offscreen = [NSMutableArray array];
    }
    NshDropSession *session = s->drops;
    __weak NshDropSession *guard = session;
    __weak NshHostView *original = target;
    uint32_t node = target.nodeId;
    NSDictionary *event = offer.event;
    NSArray *paths = offer.paths, *uriTypes = offer.uriTypes;
    dispatch_async(session.reader, ^{
        @autoreleasepool {
            NSArray *packet = drop_packet(taken,event,paths,uriTypes,point);
            if (!packet) return;
            dispatch_block_t deliver = ^{
                NshMacSurface *live = guard.surface;
                NshHostView *view = original;
                // Reload can reuse a public ID. Require the very same view.
                if (!live || !view || live->views[@(node)] != view || !view.listenDrop || view.disabled) return;
                nsh_macos_transfer(live->userdata,node,NshFileDrop,(__bridge_retained void *)packet);
            };
            if (session.offscreen) [session.offscreen addObject:[deliver copy]];
            else dispatch_async(dispatch_get_main_queue(),deliver);
        }
    });
    return YES;
}

// Offscreen tests never pump the system event loop. Join just the test
// surface's own reads, then run the same delivery checks on the main thread.
static void test_finish_drops(NshDropSession *session) {
    if (!session.offscreen) return;
    __block NSArray *ready;
    dispatch_sync(session.reader,^{
        ready = session.offscreen.copy;
        [session.offscreen removeAllObjects];
    });
    for (dispatch_block_t deliver in ready) deliver();
}

static NSDragOperation drop_operation(NSDragOperation mask) {
    return (mask & NSDragOperationCopy) ?: (mask & NSDragOperationGeneric);
}

static BOOL perform_drop(NshHostView *root, NSPoint point, NSDragOperation mask) {
    if (!drop_operation(mask)) {
        clear_drop(root);
        return NO;
    }
    NshHostView *target = root.dragOffer ? drop_target(root,point) : nil;
    if (target && root.dragOffer.contents.count) {
        NshDropOffer *offer = root.dragOffer;
        clear_drop(root);
        return send_contents(target,offer,point);
    }
    hover_drop(root,target);
    if (target) send_drop(target, root.dragOffer, point);
    clear_drop(root);
    return target != nil;
}

static NshHostView *drop_root(NSView *view) {
    NSView *root = view.window.contentView;
    return [root isKindOfClass:NshHostView.class] ? (NshHostView *)root : nil;
}

static void invalidate_drop(NshHostView *view) {
    NshHostView *root = drop_root(view);
    if (root.dragTarget == view) hover_drop(root,nil);
}

static BOOL finish_drop(NSView *view, id<NSDraggingInfo> sender) {
    NshHostView *root = drop_root(view);
    NSDragOperation mask = sender.draggingSourceOperationMask;
    // The offered items and allowed operations may change after entry.
    if (drop_operation(mask)) root.dragOffer = drag_offer(sender.draggingPasteboard.pasteboardItems, NO);
    return perform_drop(root,[root convertPoint:sender.draggingLocation fromView:nil],mask);
}

static NSDragOperation update_drop(NSView *view, id<NSDraggingInfo> sender, BOOL begin) {
    NshHostView *root = drop_root(view);
    if (begin) root.dragOffer = drag_offer(sender.draggingPasteboard.pasteboardItems, NO);
    NSDragOperation mask = sender.draggingSourceOperationMask;
    NSDragOperation op = drop_operation(mask);
    NSPoint point = [root convertPoint:sender.draggingLocation fromView:nil];
    hover_drop(root, root.dragOffer && op ? drop_target(root,point) : nil);
    return root.dragTarget ? op : NSDragOperationNone;
}

@implementation NshHostView (FileDrop)
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender { return update_drop(self,sender,YES); }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender { return update_drop(self,sender,NO); }
- (void)draggingExited:(id<NSDraggingInfo>)sender { clear_drop(drop_root(self)); }
- (void)draggingEnded:(id<NSDraggingInfo>)sender { clear_drop(drop_root(self)); }
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender { return update_drop(self,sender,NO) != NSDragOperationNone; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    return finish_drop(self,sender);
}
@end

// Unattached pasteboard items take the same conversion and hit-test path.
bool macos_test_file_drag(NshMacSurface *s, uint32_t id, const uint8_t *json, size_t len) {
    if (!s || !s->offscreen) return false;
    NshHostView *view = s->views[@(id)], *root = drop_root(view);
    if (!root || !test_root(s,root.nodeId)) return false;
    NSDictionary *spec = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:len] options:0 error:nil];
    if (![spec isKindOfClass:NSDictionary.class]) return false;
    NSString *phase = spec[@"phase"];
    if ([phase isEqual:@"wait"]) { test_finish_drops(s->drops); return true; }
    if ([phase isEqual:@"leave"]) { clear_drop(root); return true; }
    NSString *operation = spec[@"operation"] ?: @"copy";
    NSDragOperation mask;
    if ([operation isEqual:@"copy"]) mask = NSDragOperationCopy;
    else if ([operation isEqual:@"generic"]) mask = NSDragOperationGeneric;
    else if ([operation isEqual:@"move"]) mask = NSDragOperationMove;
    else if ([operation isEqual:@"link"]) mask = NSDragOperationLink;
    else return false;
    if (spec[@"items"]) {
        NSArray *items = test_board_items(spec[@"items"]);
        if (!items) return false;
        root.dragOffer = drag_offer(items,[spec[@"single"] boolValue]);
    }
    NSPoint point = [root convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) fromView:view];
    if ([phase isEqual:@"drop"]) {
        if (![spec[@"single"] boolValue]) {
            BOOL accepted = perform_drop(root,point,mask);
            if (![spec[@"defer"] boolValue]) test_finish_drops(s->drops);
            return accepted == ![spec[@"rejected"] boolValue];
        }
        // A shared "event onFileDrop" requests one delivery. Native drag
        // tests still exercise enter and leave around a complete operation.
        NshHostView *target = root.dragOffer ? drop_target(root,point) : nil;
        if (target) send_drop(target, root.dragOffer, point);
        root.dragOffer = nil;
        root.dragTarget = nil;
        return target != nil;
    }
    if (![phase isEqual:@"move"]) return false;
    hover_drop(root,root.dragOffer && drop_operation(mask) ? drop_target(root,point) : nil);
    return true;
}
