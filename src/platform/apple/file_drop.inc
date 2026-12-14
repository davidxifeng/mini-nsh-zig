#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "../../core/input.h"
#include "file_promises.inc"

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
        [all addObjectsFromArray:NSFilePromiseReceiver.readableDraggedTypes];
        kinds = all.copy;
    });
    return kinds;
}

static NshDropOffer *drag_offer(NSPasteboard *board, NSArray *rows, BOOL scripted) {
    NSInteger version = board.changeCount;
    NSArray<NSPasteboardItem *> *items = board ? board.pasteboardItems : test_board_items(rows);
    NSArray *unpaired = nil;
    NSDictionary *indexed = board ? indexed_promises(board,items,version,&unpaired) : nil;
    if (!items || (board && board.changeCount != version)) return nil;
    NSMutableArray *promises = nil;
    NSMutableArray *uris = [NSMutableArray array], *types = [NSMutableArray array], *links = [NSMutableArray array];
    NSMutableArray *offered = [NSMutableArray array], *paths = [NSMutableArray array];
    BOOL pictures = NO;
    NSUInteger local = 0;
    for (NSUInteger i = 0; i < items.count; i++) {
        NSPasteboardItem *item = items[i];
        NshFilePromise *promise = indexed[@(i)];
        if (rows[i][@"promise"]) {
            promise = test_promise(rows[i][@"promise"]);
            if (!promise) return nil;
        }
        if (promise) {
            if (!promises) promises = [NSMutableArray array];
            [promises addObject:promise];
        }
        NSURL *file = board_file(item);
        unsigned mask = board_pictures(item, file, NO);
        pictures |= mask != 0;
        if (file && !mask) {
            ++local;
            [offered addObject:scripted ? [item stringForType:NSPasteboardTypeFileURL] : file];
        } else if (promise) {
            [offered addObject:promise];
        } else if (mask) {
            [offered addObject:@{@"item":item, @"mask":@(mask),
                @"stem":file.lastPathComponent.stringByDeletingPathExtension ?: @""}];
        } else if (!unpaired || ![item availableTypeFromArray:NSFilePromiseReceiver.readableDraggedTypes]) {
            NSString *link = drop_link([item stringForType:NSPasteboardTypeURL]);
            if (link) [links addObject:link];
        }
    }
    // nsh keeps concrete URLs for an all-file drag. Otherwise promises
    // replace previews, except alongside unrelated links where order matters.
    NSArray *chosen = offered;
    if (unpaired.count && (links.count || !local || pictures)) chosen = unpaired;
    else if (promises.count && !links.count && (!local || pictures)) chosen = promises;
    if (!chosen.count && !links.count) return nil;
    // Without web links a mixed drag delivers all files as contents in
    // source order. With links, local URLs precede the inline picture types.
    NSMutableArray *contents = [NSMutableArray array], *contentTypes = [NSMutableArray array];
    for (id object in chosen) {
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
        } else if ([object isKindOfClass:NshFilePromise.class]) {
            if (!links.count && local && !pictures) continue;
            for (NSString *type in [object types]) {
                NSString *mime = nil;
                if (@available(macOS 11, *)) mime = [UTType typeWithIdentifier:type].preferredMIMEType;
                [contentTypes addObject:mime ?: @""];
            }
            [contents addObject:object];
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
@property(nonatomic, strong) NSOperationQueue *writers;
@property(nonatomic, strong) NSMutableArray<dispatch_block_t> *offscreen;
@end
@implementation NshDropSession
@end

static NSDictionary *pickedMetadata(NSURL *, NSDictionary *, BOOL, NSData **);
static NSDictionary *pickedFileDescriptor(int, NSURL *, NSDictionary *, BOOL, NSData **);
static const NSUInteger maxDropFiles = 100;
static const uint64_t maxDropBytes = 512ull * 1024 * 1024;

// AppKit owns the representations. Snapshot only the first nonempty one
// on drop, bounded by the same picture count as FilePickRequest.
static NSArray *take_drop(NSArray *offers, NSMutableArray *receivers) {
    NSMutableArray *taken = [NSMutableArray array];
    NSUInteger pictures = 0, index = 0;
    for (id object in offers) {
        ++index;
        if ([object isKindOfClass:NSURL.class]) {
            [taken addObject:object];
            continue;
        }
        if ([object isKindOfClass:NshFilePromise.class]) {
            [receivers addObject:object];
            [taken addObject:[NSMutableArray array]];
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
        if ([object isKindOfClass:NSURL.class] || object[@"promised"]) {
            NSDictionary *options = @{@"maxSize":@(maxDropBytes)};
            NSDictionary *meta;
            if ([object isKindOfClass:NSURL.class]) {
                NSURL *file = object;
                struct stat st;
                if (stat(file.fileSystemRepresentation,&st) || !S_ISREG(st.st_mode)) continue;
                meta = pickedMetadata(file,options,NO,&bytes);
            } else {
                NshPromiseFolder *dir = object[@"directory"];
                NSString *child = object[@"promised"];
                int fd = openat(dir.fd,child.fileSystemRepresentation,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY);
                meta = pickedFileDescriptor(fd,[dir.url URLByAppendingPathComponent:child],options,NO,&bytes);
            }
            if (!meta) continue;
            name = meta[@"name"];
            modified = meta[@"modified"];
            size = meta[@"size"];
            mime = meta[@"type"];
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
    NSMutableArray *receivers = [NSMutableArray array];
    NSArray *taken = take_drop(offer.contents,receivers);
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
    NSMutableArray *offscreen = session.offscreen;
    void (^read)(NSArray *) = ^(NSArray *items) {
        @autoreleasepool {
            if (!guard) return;
            NSArray *packet = drop_packet(items,event,paths,uriTypes,point);
            if (!packet) return;
            dispatch_block_t deliver = ^{
                NshMacSurface *live = guard.surface;
                NshHostView *view = original;
                // Reload can reuse a public ID. Require the very same view.
                if (!live || !view || live->views[@(node)] != view || !view.listenDrop || view.disabled) return;
                nsh_macos_transfer(live->userdata,node,NshFileDrop,(__bridge_retained void *)packet);
            };
            if (offscreen) [offscreen addObject:[deliver copy]];
            else dispatch_async(dispatch_get_main_queue(),deliver);
        }
    };
    if (receivers.count) {
        if (!session.writers) {
            session.writers = [NSOperationQueue new];
            session.writers.name = @"mini-nsh.file-promises";
            session.writers.maxConcurrentOperationCount = 1;
        }
        return receive_promises(receivers,taken,session.writers,session.reader,read);
    }
    dispatch_async(session.reader, ^{ read(taken); });
    return YES;
}

// Offscreen tests never pump the system event loop. Join just the test
// surface's own reads, then run the same delivery checks on the main thread.
static void test_finish_drops(NshDropSession *session) {
    if (!session.offscreen) return;
    [session.writers waitUntilAllOperationsAreFinished];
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
    for (NSView *p = view; p; p = p.superview)
        if ([p isKindOfClass:NshHostView.class]) return key_root(((NshHostView *)p).surfacePtr, view.window);
    return nil;
}

static void invalidate_drop(NshHostView *view) {
    NshHostView *root = drop_root(view);
    if (root.dragTarget == view) hover_drop(root,nil);
}

static BOOL finish_drop(NSView *view, id<NSDraggingInfo> sender) {
    NshHostView *root = drop_root(view);
    NSDragOperation mask = sender.draggingSourceOperationMask;
    // The offered items and allowed operations may change after entry.
    if (drop_operation(mask)) root.dragOffer = drag_offer(sender.draggingPasteboard,nil,NO);
    return perform_drop(root,[root convertPoint:sender.draggingLocation fromView:nil],mask);
}

static NSDragOperation update_drop(NSView *view, id<NSDraggingInfo> sender, BOOL begin) {
    NshHostView *root = drop_root(view);
    if (begin) root.dragOffer = drag_offer(sender.draggingPasteboard,nil,NO);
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
        root.dragOffer = drag_offer(nil,spec[@"items"],[spec[@"single"] boolValue]);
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
