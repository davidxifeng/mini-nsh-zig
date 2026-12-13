// Provider tables are immutable once the first VM starts. Device and
// renderer state are private to each surface and allocated on first use.
static NSMutableArray<NSValue *> *gpuApis;

void macos_gpu_register(const NshGpuApi *api) {
    if (!gpuApis) gpuApis = [NSMutableArray array];
    NSValue *key = [NSValue valueWithPointer:api];
    if (![gpuApis containsObject:key]) [gpuApis addObject:key];
}

bool macos_gpu_available(void) {
    if (!gpuApis.count) return false;
    static dispatch_once_t once;
    static bool available;
    dispatch_once(&once, ^{ available = MTLCreateSystemDefaultDevice() != nil; });
    return available;
}

#include <stdatomic.h>
#include <mach/mach.h>

// The worker sees only an atomic flag. Resolve the surface on the main
// thread, where close can detach it even after a wake has been queued.
enum { GpuIdle, GpuTicking, GpuNotified };
@interface NshGpuWake : NSObject {
@public
    atomic_int state;
    __weak NshWindowDelegate *owner;
}
@end
@implementation NshGpuWake
@end

static void gpu_notify(void *ptr, bool release) {
    if (release) {
        CFRelease(ptr);
        return;
    }
    NshGpuWake *wake = (__bridge NshGpuWake *)ptr;
    if (atomic_exchange(&wake->state, GpuNotified) != GpuIdle) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (atomic_load(&wake->state) == GpuNotified)
            macos_gpu_revisit(wake->owner.surface);
    });
}

@interface NshGpuDriver : NSObject {
@public
    const NshGpuApi *api;
    void *context;
    NSUInteger mounted;
    NshGpuWake *wake;
    // One bounded comparison grid, allocated by explicit offscreen samples only.
    NSMutableData *sampleGrid;
    uint32_t sampleNode;
    size_t sampleWidth, sampleHeight;
}
@end
@implementation NshGpuDriver
- (void)close {
    if (wake) {
        wake->owner = nil;
        atomic_store(&wake->state, GpuTicking);
        wake = nil;
    }
    if (context) api->close(context);
    context = NULL;
}
- (void)dealloc { [self close]; }
@end

// Mask the drawing, never the actual child views. The extra container
// must not intercept a press through an empty part of an effect.
@interface NshGpuContent : NSView {
@public
    NSUInteger covers;
}
@end
@implementation NshGpuContent
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)p {
    NSView *child = [super hitTest:p];
    return child == self ? nil : child;
}
@end

static void gpu_container(NshHostView *host) {
    if (!host || host.gpuContent) return;
    NshGpuContent *box = [[NshGpuContent alloc] initWithFrame:host.bounds];
    box.wantsLayer = YES;
    box.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    host.gpuContent = box;
    NSArray *children = host.subviews;
    [host addSubview:box positioned:NSWindowBelow relativeTo:nil];
    for (NshHostView *v in children) {
        if (![v isKindOfClass:NshHostView.class] || is_dialog(v) ||
            v.tagKind == 5 || v.tagKind == 10 || v == host.surfacePtr->errorOverlay) continue;
        [box addSubview:v];
    }
}

// Only GPU nodes carry a geometry cache. A mount owns its view until
// removal, and the driver keeps its device warm across ordinary swaps.
@interface NshGpuMount : NSObject {
@public
    NshHostView *view;
    NshGpuDriver *driver;
    NSSize size;
    CGFloat scale;
    BOOL synced, hidden;
    __weak NshHostView *target;
    CGFloat overflow;
    BOOL screen, reads, stale, covered;
    NSMutableData *picture;
    BOOL transition, running, backwards;
    NSString *navSource;
    float duration;
    NSData *before;
}
@end
@implementation NshGpuMount
@end

void macos_gpu_revisit(NshMacSurface *s) {
    if (!s || !s->gpuViews.count) return;
    // Once attached, move a screen's children before AppKit commits the
    // layer tree. Its marker may have been configured before insertion.
    for (NSNumber *key in s->gpuViews) {
        NshGpuMount *mount = s->gpuViews[key];
        if (mount->screen && !mount->synced) gpu_container(key_root(s,mount->view.window));
    }
    ensure_display_link_running(s);
}

static void gpu_cover(NshGpuMount *mount, BOOL hide) {
    NshGpuContent *box = (NshGpuContent *)mount->target.gpuContent;
    if (!box || hide == mount->covered) return;
    mount->covered = hide;
    if (hide) {
        if (!box->covers++) box.layer.mask = [CALayer layer];
    } else if (!--box->covers) box.layer.mask = nil;
}

// No ancestry walks in apps without a shader reading child pixels.
static BOOL gpu_reading(NshGpuMount *mount) {
    return mount->reads && (!mount->transition || mount->running);
}

bool macos_gpu_reads(NshMacSurface *s) {
    for (NSNumber *key in s->gpuViews) if (gpu_reading(s->gpuViews[key])) return true;
    return false;
}

void macos_gpu_changed(NshMacSurface *s, uint32_t id) {
    NSView *child = s->views[@(id)];
    if (!child) return;
    for (NSNumber *key in s->gpuViews) {
        NshGpuMount *mount = s->gpuViews[key];
        if (!gpu_reading(mount) || mount->stale || mount->view == child) continue;
        if (mount->target && [child isDescendantOf:mount->target.gpuContent]) mount->stale = YES;
    }
}

static void gpu_remove(NshMacSurface *s, uint32_t node) {
    NshGpuMount *mount = s->gpuViews[@(node)];
    if (!mount) return;
    NshGpuDriver *driver = mount->driver;
    gpu_cover(mount, NO);
    [mount->view.imageLayer removeFromSuperlayer];
    mount->view.imageLayer = nil;
    mount->view.gpuEffect = NO;
    mount->view.shaderResultToken = 0;
    driver->mounted--;
    if (driver->sampleNode == node) driver->sampleGrid = nil;
    driver->api->remove(driver->context, node);
    [s->gpuViews removeObjectForKey:@(node)];
    if (s->traceId) fprintf(stderr, "[trace] gpu_remove=%u remaining=%zu\n", node, (size_t)s->gpuViews.count);
    // Leave the surface's device and pipelines warm across mode switches.
    // The removed renderer and its model references retire on its worker.
    if (!s->gpuViews.count) s->gpuViews = nil;
}

// A generation boundary can destroy the surface with views still mounted.
// Retire every binding before closing the provider, even inside a long-lived
// autorelease pool. No old worker may publish into a reused node ID.
void macos_gpu_clear(NshMacSurface *s) {
    if (!s->gpuDrivers) return;
    for (NSNumber *key in s->gpuViews.allKeys) gpu_remove(s, key.unsignedIntValue);
    for (NshGpuDriver *driver in s->gpuDrivers.objectEnumerator) [driver close];
    s->gpuDrivers = nil;
}

void macos_component_set(NshMacSurface *s, uint64_t generation, uint32_t node, uint8_t kind, uint32_t token, const char *data, size_t len) {
    NSNumber *key = @(node);
    NshHostView *v = s->views[key];
    if (!v) return;
    if (kind == 5) {
        NSString *name = [[NSString alloc] initWithBytes:data length:len encoding:NSUTF8StringEncoding];
        if (name) component_install(s, v, s->componentRegistry[name], token != 0, generation);
        return;
    }
    if (v.component) {
        component_update(v.component, kind, data, len);
        return;
    }
    if (!macos_gpu_available()) return;
    if (s->traceId) fprintf(stderr, "[trace] gpu_set=%u kind=%u bytes=%zu\n", node, kind, len);
    if (kind == 1) v.shaderResultToken = token;
    if (kind == 0) {
        v.gpuRenderer = YES;
        v.gpuListens = token != 0;
    }
    NshGpuMount *mount = s->gpuViews[key];
    NshGpuDriver *driver;
    if (kind == 8) {
        gpu_remove(s, node);
        return;
    }
    if (kind == 7 && mount) {
        NSArray *config = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:(void *)data
            length:len freeWhenDone:NO] options:0 error:nil];
        if (![config isKindOfClass:NSArray.class] || config.count != 3) return;
        int role = [config[0] intValue];
        mount->screen = role >= 3;
        mount->transition = role == 2 || role == 4;
        mount->overflow = [config[1] doubleValue];
        mount->reads = [config[2] boolValue];
        mount->synced = NO;
        if (!mount->reads) mount->picture = nil;
        v.gpuEffect = YES;
        v.imageLayer.zPosition = 1e6;
        if (!mount->screen) gpu_container(v);
        return;
    }
    if (mount) {
        driver = mount->driver;
        if (driver->api->set(driver->context, node, kind, data, len) && s->offscreen && (kind != 3 || v.gpuRenderer))
            v.imageLayer.contents = nil;
        return;
    }
    if (kind >= 2) return;
    for (NSValue *value in gpuApis) {
        driver = s->gpuDrivers[value];
        if (!driver) {
            driver = [NshGpuDriver new];
            driver->api = value.pointerValue;
            driver->context = driver->api->open(s->offscreen);
            if (!driver->context) continue;
            // Offscreen frames advance explicitly, never on wall-clock wakes.
            if (!s->offscreen) {
                driver->wake = [NshGpuWake new];
                driver->wake->owner = s->delegate;
                atomic_init(&driver->wake->state, GpuIdle);
                driver->api->on_ready(
                    driver->context, (__bridge_retained void *)driver->wake, gpu_notify);
            }
        }
        if (!driver->api->set(driver->context, node, kind, data, len)) continue;
        if (!s->gpuDrivers) s->gpuDrivers = [NSMutableDictionary dictionary];
        if (!s->gpuViews) s->gpuViews = [NSMutableDictionary dictionary];
        s->gpuDrivers[value] = driver;
        mount = [NshGpuMount new];
        mount->view = v;
        mount->driver = driver;
        driver->mounted++;
        s->gpuViews[key] = mount;
        CALayer *layer = [CALayer layer];
        layer.zPosition = -0.5;
        layer.frame = v.bounds;
        [v.layer insertSublayer:layer atIndex:0];
        v.imageLayer = layer;
        return;
    }
}

extern void nsh_macos_shader_result(void *, uint32_t, uint32_t, bool);

static void gpu_ready(NshMacSurface *s, NshHostView *v) {
    uint32_t token = v.shaderResultToken;
    if (!token || !v.imageLayer.contents) return;
    v.shaderResultToken = 0;
    nsh_macos_shader_result(s->userdata, v.nodeId, token, false);
}

static void gpu_present(void *ptr, uint32_t node, const void *io, const uint8_t *pixels,
                        uint32_t width, uint32_t height, uint32_t stride) {
    NshMacSurface *s = ptr;
    NshGpuMount *mount = s->gpuViews[@(node)];
    if (!mount) return;
    NshHostView *v = mount->view;
    CALayer *layer = v.imageLayer;
    if (!mount->screen && s->gpuViews.count > 1) macos_gpu_changed(s, node);
    if (s->traceId && !layer.contents && (io || pixels))
        fprintf(stderr, "[trace] gpu_first_frame=%u width=%u height=%u\n", node, width, height);
    if (!pixels) {
        layer.contents = (__bridge id)io;
        if (mount->transition && !io) {
            mount->running = mount->stale = NO;
            mount->picture = nil;
            if (s->traceId) fprintf(stderr,"[trace] gpu_transition_done=%u\n",node);
        }
        if (v.gpuEffect) gpu_cover(mount, io != NULL);
        gpu_ready(s, v);
        return;
    }
    // Snapshot or device without shareable textures. Copy padded rows
    // before returning the borrowed mapping to the renderer.
    CFDataRef bytes = CFDataCreate(NULL, pixels, (CFIndex)stride * height);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(bytes);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(width, height, 8, 32, stride, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big, provider, NULL, false, kCGRenderingIntentDefault);
    layer.contents = (__bridge id)image;
    if (v.gpuEffect) gpu_cover(mount, image != NULL);
    gpu_ready(s, v);
    CGImageRelease(image);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    CFRelease(bytes);
}

static BOOL gpu_visible(NshMacSurface *s, NshHostView *v) {
    return v.window && !v.isHiddenOrHasHiddenAncestor && !NSIsEmptyRect(v.bounds) &&
        !NSIsEmptyRect(NSIntersectionRect(v.visibleRect, v.bounds)) &&
        (s->offscreen || (v.window.occlusionState & NSWindowOcclusionStateVisible));
}

extern void nsh_macos_gpu_event(void *, uint32_t, const uint8_t *, size_t);
static void gpu_event(void *ptr, uint32_t node, const uint8_t *bytes, size_t size) {
    NshMacSurface *s = ptr;
    NshGpuMount *mount = s->gpuViews[@(node)];
    if (mount && !mount->view.gpuRenderer && !bytes && !size) {
        NshHostView *v = mount->view;
        uint32_t token = v.shaderResultToken;
        v.shaderResultToken = 0;
        v.imageLayer.contents = nil;
        gpu_cover(mount, NO);
        if (token) nsh_macos_shader_result(s->userdata,node,token,true);
        return;
    }
    if (mount && bytes && mount->view.gpuListens) nsh_macos_gpu_event(s->userdata, node, bytes, size);
}

static void gpu_display_tree(CALayer *layer) {
    [layer displayIfNeeded];
    for (CALayer *sub in layer.sublayers) gpu_display_tree(sub);
}

// Only content-dependent effects need a bitmap. Reuse its storage and
// skip both the layer walk and the upload on uniform-only frames.
static NSData *gpu_capture(NshMacSurface *s, NshGpuMount *mount, NshHostView *target, CGFloat scale) {
    CGFloat pad = mount->overflow;
    CGFloat boxW = NSWidth(target.bounds) + 2 * pad, boxH = NSHeight(target.bounds) + 2 * pad;
    scale = MIN(scale,4096.0 / MAX(boxW,boxH));
    CGFloat w = MAX(1,round(boxW * scale)), h = MAX(1,round(boxH * scale));
    if (!(w <= 4096 && h <= 4096)) return nil;
    uint32_t width = w, height = h, stride = width * 4;
    NSUInteger length = 12 + stride * height;
    if (mount->picture.length != length) mount->picture = [NSMutableData dataWithLength:length];
    uint32_t *words = mount->picture.mutableBytes;
    if (!words) return nil;
    words[0] = width; words[1] = height; words[2] = stride;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(words + 3, width, height, 8, stride, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!c) return nil;
    CGContextClearRect(c, CGRectMake(0,0,w,h));
    CGContextTranslateCTM(c,0,h);
    CGContextScaleCTM(c,scale,-scale);
    CGContextTranslateCTM(c,pad,pad);
    CALayer *content = target.gpuContent.layer;
    CALayer *layer = mount->screen ? target.layer : content;
    gpu_display_tree(layer);
    CALayer *mask = content.mask;
    if (mask) content.mask = nil;
    NSMutableArray *over = nil;
    if (mount->screen) for (CALayer *child in layer.sublayers) {
        if (child.zPosition < 1e6 || child.hidden) continue;
        if (!over) over = [NSMutableArray array];
        [over addObject:child];
        child.hidden = YES;
    }
    [layer renderInContext:c];
    for (CALayer *child in over) child.hidden = NO;
    if (mask) content.mask = mask;
    CGContextRelease(c);
    if (s->traceId) fprintf(stderr, "[trace] gpu_picture=%u width=%u height=%u\n",mount->view.nodeId,width,height);
    return mount->picture;
}

// Called before applying *any* item in the changing batch. Children can
// be updated or deleted before the transition value reaches the mount.
void macos_gpu_transition(NshMacSurface *s, uint32_t id, float ms) {
    NshGpuMount *mount = s->gpuViews[@(id)];
    if (!mount || !mount->transition || ms == 0 || !isfinite(ms)) return;
    NshHostView *v = mount->view;
    NshHostView *target = mount->screen ? key_root(s,v.window) : v;
    if (!gpu_visible(s,target) || v.isHiddenOrHasHiddenAncestor) return;
    NshGpuDriver *driver = mount->driver;
    mount->backwards = ms < 0;
    if (mount->running && v.imageLayer.contents && driver->api->set(driver->context,id,mount->backwards ? 9 : 8,"",0)) {
        // Interrupt from the actual displayed frame, keeping a live
        // IOSurface on the GPU instead of reading it back through AppKit.
        mount->before = nil;
    } else {
        if (s->offscreen) {
            [target layoutSubtreeIfNeeded];
            [CATransaction flush];
            [target displayIfNeeded];
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        mount->before = gpu_capture(s,mount,target,v.window.backingScaleFactor);
        mount->picture = nil;
        [CATransaction commit];
        if (!mount->before) return;
    }
    mount->duration = ms;
    mount->stale = mount->reads;
    mount->running = YES;
    if (s->traceId) fprintf(stderr,"[trace] gpu_transition=%u duration_ms=%g\n",id,ms);
}

// The stack and dialog marker survive removal of the leaving branch.
// On pop the outgoing picture is the upper side (to), and the new live
// side is the lower one (from). The shader clock then runs backwards.
void macos_gpu_navigation(NshMacSurface *s, uint32_t id, const char *data, size_t len) {
    NshHostView *v = s->views[@(id)];
    if (!v.window || !macos_gpu_available()) return;
    NSArray *packet = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:(void *)data
        length:len freeWhenDone:NO] options:0 error:nil];
    if (![packet isKindOfClass:NSArray.class] || packet.count != 4) return;
    NSString *source = packet[0], *props = packet[3];
    BOOL screen = [packet[1] boolValue];
    NshGpuMount *mount = s->gpuViews[@(id)];
    if (!mount || ![mount->navSource isEqualToString:source]) {
        macos_component_set(s,0,id,1,0,source.UTF8String,[source lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
        mount = s->gpuViews[@(id)];
        if (!mount) return;
        mount->navSource = source;
        mount->screen = screen;
        mount->transition = mount->reads = YES;
        mount->synced = NO;
        v.gpuEffect = YES;
        v.imageLayer.zPosition = 1e6;
        gpu_container(screen ? key_root(s,v.window) : v);
    }
    macos_gpu_transition(s,id,[packet[2] floatValue]);
    macos_component_set(s,0,id,2,0,props.UTF8String,[props lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}

static BOOL gpu_tick(NshMacSurface *s) {
    BOOL pending = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSNumber *key in s->gpuViews) {
        NshGpuMount *mount = s->gpuViews[key];
        NshHostView *v = mount->view;
        CGFloat scale = v.window.backingScaleFactor ?: s->window.backingScaleFactor;
        NshHostView *target = mount->screen ? key_root(s,v.window) : v;
        if (v.gpuEffect && mount->target != target) {
            gpu_cover(mount,NO);
            mount->target = target;
            gpu_container(target);
            if (v.imageLayer.superlayer != target.layer) {
                [v.imageLayer removeFromSuperlayer];
                [target.layer addSublayer:v.imageLayer];
            }
            mount->synced = NO;
        }
        NSSize size = target.bounds.size;
        BOOL hidden = !gpu_visible(s, target) || (mount->screen && v.isHiddenOrHasHiddenAncestor);
        if (!mount->synced || mount->scale != scale || mount->hidden != hidden ||
            !NSEqualSizes(mount->size, size)) {
            mount->synced = YES;
            mount->size = size;
            mount->scale = scale;
            mount->hidden = hidden;
            if (v.gpuEffect) {
                v.imageLayer.hidden = hidden;
                gpu_cover(mount, !hidden && v.imageLayer.contents != nil);
                v.imageLayer.frame = NSInsetRect(target.bounds,-mount->overflow,-mount->overflow);
                mount->stale = gpu_reading(mount);
                if (s->offscreen) v.imageLayer.contents = nil;
            }
            if (v.imageLayer.contentsScale != scale) v.imageLayer.contentsScale = scale;
            NshGpuDriver *driver = mount->driver;
            driver->api->resize(driver->context, v.nodeId, size.width, size.height, scale, hidden);
        }
        if (!hidden && (mount->stale || mount->duration != 0)) {
            NshGpuDriver *driver = mount->driver;
            if (!driver->api->set(driver->context,v.nodeId,7,"",0)) {
                pending = YES;
                continue;
            }
            if (s->offscreen) v.imageLayer.contents = nil;
            if (mount->before) {
                driver->api->set(driver->context,v.nodeId,mount->backwards ? 9 : 8,mount->before.bytes,mount->before.length);
                mount->before = nil;
            }
            if (mount->stale) {
                NSData *pixels = gpu_capture(s,mount,target,scale);
                if (pixels) driver->api->set(driver->context,v.nodeId,mount->transition ? (mount->backwards ? 8 : 9) : 7,pixels.bytes,pixels.length);
                mount->stale = NO;
            }
            if (mount->duration != 0) {
                driver->api->set(driver->context,v.nodeId,10,(const char *)&mount->duration,sizeof(float));
                mount->duration = 0;
            }
        }
    }
    for (NSValue *key in s->gpuDrivers) {
        NshGpuDriver *driver = s->gpuDrivers[key];
        if (!driver->mounted) continue;
        NshGpuWake *wake = driver->wake;
        if (wake) atomic_store(&wake->state, GpuTicking);
        BOOL more = driver->api->tick(driver->context, s, gpu_present, gpu_event);
        // A notification arriving during the final tick needs one trailing
        // frame. Later notifications observe idle and restart the clock.
        if (wake && !more) more = atomic_exchange(&wake->state, GpuIdle) == GpuNotified;
        pending |= more;
    }
    if (!pending && s->gpuViews.count > 1) {
        // A nested shader may have produced a new child frame.
        for (NSNumber *key in s->gpuViews) {
            NshGpuMount *mount = s->gpuViews[key];
            if (mount->stale && !mount->hidden) { pending = YES; break; }
        }
    }
    [CATransaction commit];
    return pending;
}

// Only headless snapshots wait. Animated views may never go idle, so
// finish as soon as each visible layer has produced its first frame.
bool macos_gpu_snapshot(NshMacSurface *s) {
    if (!s || !s->offscreen) return false;
    if (!s->gpuViews.count) return true;
    for (NshHostView *view in s->views.allValues) commit_scroll_bounds(view);
    [s->root_view layoutSubtreeIfNeeded];
    // Hidden windows do not automatically attach AppKit's sublayers.
    if (macos_gpu_reads(s)) {
        [CATransaction flush];
        [s->root_view displayIfNeeded];
    }
    CFTimeInterval deadline = CACurrentMediaTime() + 10;
    for (NSNumber *key in s->gpuViews) {
        NshHostView *v = s->views[key];
        if (s->traceId) fprintf(stderr, "[trace] gpu_snapshot=%u size=%.0fx%.0f visible=%d\n",
                                v.nodeId, NSWidth(v.bounds), NSHeight(v.bounds), gpu_visible(s, v));
    }
    while (gpu_tick(s)) {
        BOOL ready = YES;
        for (NSNumber *key in s->gpuViews) {
            NshHostView *v = s->views[key];
            NshGpuMount *mount = s->gpuViews[key];
            if (mount->transition && !mount->running) continue;
            if (!mount->hidden && (mount->stale || !v.imageLayer.contents)) { ready = NO; break; }
        }
        if (ready) break;
        if (CACurrentMediaTime() >= deadline) {
            fprintf(stderr, "[gpu] snapshot timed out waiting for visible layers\n");
            return NO;
        }
        [NSThread sleepForTimeInterval:0.002];
    }
    return YES;
}

// Test-only measurements of the renderer's own RGBA image, before AppKit
// composition. A live sample skips a frame that may already be in flight.
uint8_t macos_gpu_sample(NshMacSurface *s, uint32_t parent, uint8_t frames, bool idle, uint64_t result[10]) {
    if (!s || !s->offscreen) return 0;
    NshHostView *root = s->views[@(parent)], *target = nil;
    if (!root) return 0;
    for (NSNumber *key in s->gpuViews) {
        NshHostView *view = s->views[key];
        if (s->gpuViews[key]->transition && !s->gpuViews[key]->running) continue;
        if (!(view == root || [view isDescendantOf:root]) || !gpu_visible(s, s->gpuViews[key]->screen ? key_root(s,view.window) : view)) continue;
        if (target) return 2;
        target = view;
    }
    if (!target) return 0;
    const CFTimeInterval deadline = CACurrentMediaTime() + 3;
    if (idle) {
        // A model upload can take longer than a quiet interval. When this
        // is the only mount the provider's pending bit is authoritative.
        // Use a local quiet interval only if other views can keep ticking.
        const BOOL shared = s->gpuViews.count > 1;
        CFTimeInterval since = CACurrentMediaTime();
        for (;;) {
            id previous = target.imageLayer.contents;
            BOOL pending = gpu_tick(s);
            CFTimeInterval now = CACurrentMediaTime();
            if (target.imageLayer.contents != previous) since = now;
            if (target.imageLayer.contents && (!pending || (shared && now - since >= 0.100))) break;
            if (now >= deadline) return 3;
            [NSThread sleepForTimeInterval:0.002];
        }
    } else if (frames) {
        for (int i = 0; i < frames; ++i) {
            id previous = target.imageLayer.contents;
            do {
                gpu_tick(s);
                if (target.imageLayer.contents && target.imageLayer.contents != previous) break;
                if (CACurrentMediaTime() >= deadline) return 3;
                [NSThread sleepForTimeInterval:0.002];
            } while (true);
        }
    }
    CGImageRef image = (__bridge CGImageRef)target.imageLayer.contents;
    if (!image || CFGetTypeID(image) != CGImageGetTypeID() || CGImageGetBitsPerPixel(image) != 32) return 0;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image), stride = CGImageGetBytesPerRow(image);
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(image));
    if (!data) return 0;
    const uint8_t *bytes = CFDataGetBytePtr(data);
    // Preserve the four-pixel coverage grid. Compare at most 256 x 256
    // premultiplied RGBA samples, ignoring row padding and very small noise.
    NshGpuDriver *driver = s->gpuViews[@(target.nodeId)]->driver;
    const size_t stepX = 4 * MAX(1, (width + 1023) / 1024);
    const size_t stepY = 4 * MAX(1, (height + 1023) / 1024);
    const BOOL compare = driver->sampleGrid && driver->sampleNode == target.nodeId &&
        driver->sampleWidth == width && driver->sampleHeight == height;
    if (!compare) {
        const size_t count = ((width + stepX - 1) / stepX) * ((height + stepY - 1) / stepY);
        driver->sampleGrid = [NSMutableData dataWithLength:count * 4];
        driver->sampleNode = target.nodeId;
        driver->sampleWidth = width;
        driver->sampleHeight = height;
    }
    uint8_t *previous = driver->sampleGrid.mutableBytes;
    uint64_t samples = 0, visible = 0, totalX = 0, totalY = 0, rgb[3] = {0};
    uint64_t compared = 0, changed = 0, changeX = 0, changeY = 0;
    for (size_t y = 0; y < height; y += 4) {
        const uint8_t *row = bytes + y * stride;
        for (size_t x = 0; x < width; x += 4) {
            const uint8_t *pixel = row + x * 4;
            ++samples;
            if (pixel[3] < 128) continue;
            ++visible;
            totalX += x;
            totalY += y;
            for (int c = 0; c < 3; ++c) rgb[c] += pixel[c];
        }
    }
    for (size_t y = 0; y < height; y += stepY) {
        const uint8_t *row = bytes + y * stride;
        for (size_t x = 0; x < width; x += stepX) {
            const uint8_t *pixel = row + x * 4;
            if (compare) {
                ++compared;
                for (int c = 0; c < 4; ++c) {
                    if (abs(pixel[c] - previous[c]) <= 8) continue;
                    ++changed;
                    changeX += x;
                    changeY += y;
                    break;
                }
            }
            memcpy(previous, pixel, 4);
            previous += 4;
        }
    }
    CFRelease(data);
    if (!samples) return 0;
    // Explicit test samples only. Physical footprint includes process and
    // driver allocations charged to this task, not just live model handles.
    if (s->traceId) {
        task_vm_info_data_t info;
        mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
        if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS)
            fprintf(stderr, "[trace] gpu_sample=%u footprint_bytes=%llu\n", target.nodeId,
                    (unsigned long long)info.phys_footprint);
    }
    result[0] = target.nodeId;
    result[1] = visible * 10000 / samples;
    result[2] = visible ? totalX * 10000 / (visible * width) : 0;
    result[3] = visible ? totalY * 10000 / (visible * height) : 0;
    for (int c = 0; c < 3; ++c) result[4 + c] = visible ? rgb[c] / visible : 0;
    result[7] = compared ? changed * 10000 / compared : UINT64_MAX;
    result[8] = changed ? changeX * 10000 / (changed * width) : 0;
    result[9] = changed ? changeY * 10000 / (changed * height) : 0;
    return 1;
}
