#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "../../core/input.h"

static void send_input_event(NshHostView *host, uint8_t kind, NSDictionary *event) {
    NshMacSurface *s = host.surfacePtr;
    if (!s || !s->on_input) return;
    NSData *data = event ? [NSJSONSerialization dataWithJSONObject:event options:0 error:nil] : nil;
    if (event && !data) return;
    s->on_input(s->userdata, host.nodeId, data.bytes, data.length, kind);
}

// Inspect URL representations only, never the files or the general clipboard.
// A Finder item can also advertise a web URL. Prefer its local representation.
static NSDictionary *drag_offer(NSArray<NSPasteboardItem *> *items) {
    NSMutableArray *uris = [NSMutableArray array], *types = [NSMutableArray array], *links = [NSMutableArray array];
    for (NSPasteboardItem *item in items) {
        NSString *local = [item stringForType:NSPasteboardTypeFileURL];
        NSString *other = [item stringForType:NSPasteboardTypeURL];
        // Inspect the decoded path for validity and MIME lookup. Keep the
        // caller's URI spelling (including spaces or escapes) in the event.
        NSString *source = local;
        NSURL *url = local.length ? [NSURL URLWithString:[local stringByReplacingOccurrencesOfString:@" " withString:@"%20"]] : nil;
        if (!url.isFileURL) {
            source = other;
            url = other.length ? [NSURL URLWithString:other] : nil;
        }
        if (url.isFileURL && url.path.isAbsolutePath) {
            [uris addObject:source];
            NSString *ext = url.pathExtension.lowercaseString;
            NSString *mime = nil;
            if (@available(macOS 11.0, *)) {
                if (ext.length) mime = [UTType typeWithFilenameExtension:ext].preferredMIMEType;
            }
            [types addObject:mime ?: @""];
        } else if (url.host.length && [@[@"https", @"http"] containsObject:url.scheme.lowercaseString]) {
            [links addObject:url.absoluteString];
        }
    }
    if (!uris.count && !links.count) return nil;
    return @{@"uris":uris, @"mimeTypes":types, @"links":links};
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
    if (next) send_input_event(next, NshFileEnter, root.dragOffer);
}

static void clear_drop(NshHostView *root) {
    hover_drop(root,nil);
    root.dragOffer = nil;
}

static void send_drop(NshHostView *target, NSDictionary *offer, NSPoint point) {
    NSMutableDictionary *payload = offer.mutableCopy;
    payload[@"files"] = @[];
    payload[@"pagePosition"] = @{@"x":@(point.x), @"y":@(point.y)};
    send_input_event(target,NshFileDrop,payload);
}

static BOOL perform_drop(NshHostView *root, NSPoint point) {
    NshHostView *target = root.dragOffer ? drop_target(root,point) : nil;
    hover_drop(root,target);
    if (target) send_drop(target, root.dragOffer, point);
    clear_drop(root);
    return target != nil;
}

static NshHostView *drop_root(NSView *view) {
    NSView *root = view.window.contentView;
    return [root isKindOfClass:NshHostView.class] ? (NshHostView *)root : nil;
}

static NSDragOperation update_drop(NSView *view, id<NSDraggingInfo> sender, BOOL begin) {
    NshHostView *root = drop_root(view);
    if (begin) root.dragOffer = drag_offer(sender.draggingPasteboard.pasteboardItems);
    NSDragOperation mask = sender.draggingSourceOperationMask;
    NSDragOperation op = (mask & NSDragOperationCopy) ?: (mask & NSDragOperationGeneric);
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
    NshHostView *root = drop_root(self);
    return perform_drop(root,[root convertPoint:sender.draggingLocation fromView:nil]);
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
    if ([phase isEqual:@"leave"]) { clear_drop(root); return true; }
    if (spec[@"items"]) {
        if (![spec[@"items"] isKindOfClass:NSArray.class]) return false;
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *row in spec[@"items"]) {
            if (![row isKindOfClass:NSDictionary.class]) return false;
            NSPasteboardItem *item = [NSPasteboardItem new];
            if ([row[@"file"] isKindOfClass:NSString.class]) [item setString:row[@"file"] forType:NSPasteboardTypeFileURL];
            if ([row[@"url"] isKindOfClass:NSString.class]) [item setString:row[@"url"] forType:NSPasteboardTypeURL];
            [items addObject:item];
        }
        root.dragOffer = drag_offer(items);
    }
    NSPoint point = [root convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) fromView:view];
    if ([phase isEqual:@"drop"]) {
        if (![spec[@"single"] boolValue]) return perform_drop(root,point);
        // A shared "event onFileDrop" requests one delivery. Native drag
        // tests still exercise enter and leave around a complete operation.
        NshHostView *target = root.dragOffer ? drop_target(root,point) : nil;
        if (target) send_drop(target, root.dragOffer, point);
        root.dragOffer = nil;
        root.dragTarget = nil;
        return target != nil;
    }
    if (![phase isEqual:@"move"]) return false;
    hover_drop(root,root.dragOffer ? drop_target(root,point) : nil);
    return true;
}
