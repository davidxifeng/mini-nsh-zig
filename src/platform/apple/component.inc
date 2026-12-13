// Startup collects trusted adapters before any surface or VM is created.
// Each surface snapshots the immutable application registry.
void *macos_components_prepare(NSDictionary<NSString *, Class> *(*load)(void)) {
    @autoreleasepool {
        NSDictionary *entries = load();
        if (![entries isKindOfClass:NSDictionary.class]) return NULL;
        NSMutableDictionary *next = [componentClasses mutableCopy] ?: [NSMutableDictionary dictionary];
        for (NSString *name in entries) {
            Class cls = entries[name];
            if (![name isKindOfClass:NSString.class] || !name.length ||
                !object_isClass(cls) || ![cls isSubclassOfClass:NSView.class] ||
                ![cls instancesRespondToSelector:@selector(initWithNshContext:)] ||
                ![cls instancesRespondToSelector:@selector(setNshProp:value:)]) return NULL;
            if ([name hasPrefix:@"nsh/"]) {
                NSLog(@"[nsh] reserved component name %@", name);
                continue;
            }
            next[name] = cls;
        }
        return (__bridge_retained void *)next.copy;
    }
}

void macos_components_finish(void *prepared, bool publish) {
    NSDictionary *classes = (__bridge_transfer NSDictionary *)prepared;
    if (publish) componentClasses = classes;
}

extern void nsh_macos_component_event(void *, uint64_t, uint32_t, const uint8_t *, size_t);
extern void nsh_macos_component_size(void *, uint64_t, uint32_t, float, float);

@interface NshComponentContext : NSObject <MiniNshComponentContext>
@property(nonatomic) NshMacSurface *surface; // accessed and invalidated only on main
@property(nonatomic) uint32_t node;
@property(nonatomic) uint64_t generation;
@property(nonatomic, weak) NSMutableArray<dispatch_block_t> *testQueue;
@property(nonatomic) BOOL offscreen, listens;
@end

// Offscreen execution deliberately never runs the AppKit event loop.
// Drain only callbacks posted by components of this test surface.
void macos_pump_components(NshMacSurface *s) {
    NSMutableArray *queue = s->componentQueue;
    if (!queue) return;
    NSArray *work;
    @synchronized(queue) {
        if (!queue.count) return;
        work = queue.copy;
        [queue removeAllObjects];
    }
    for (dispatch_block_t block in work) block();
}

@implementation NshComponentContext
- (void)enqueue:(dispatch_block_t)block {
    if (!_offscreen) {
        dispatch_async(dispatch_get_main_queue(), block);
        return;
    }
    NSMutableArray *queue = _testQueue;
    @synchronized(queue) { [queue addObject:[block copy]]; }
}
- (void)deliver:(NSData *)payload {
    if (_surface) nsh_macos_component_event(_surface->userdata, _generation, _node, payload.bytes, payload.length);
}
- (void)emit:(NSString *)name data:(id)data {
    if (!_listens || !name.length) return;
    [self emitFields:@[name, data ?: NSNull.null]];
}
- (void)emitFields:(NSArray *)pair {
    if (!_listens) return;
    if (![NSJSONSerialization isValidJSONObject:pair]) return;
    NSData *payload = [NSJSONSerialization dataWithJSONObject:pair options:0 error:NULL];
    if (!payload) return;
    if (NSThread.isMainThread) [self deliver:payload];
    else [self enqueue:^{ [self deliver:payload]; }];
}
- (void)setContentSize:(NSSize)size {
    if (!NSThread.isMainThread) {
        [self enqueue:^{ [self setContentSize:size]; }];
    } else if (_surface) {
        nsh_macos_component_size(_surface->userdata, _generation, _node, size.width, size.height);
    }
}
@end

// Allocated only for registered controls. Keep per-frame sample delivery
// independent of JSON, dictionary lookup and JS.
@interface NshMountedComponent : NSObject
@property(nonatomic) NshComponentContext *context;
@property(nonatomic) NSView<MiniNshComponent> *control;
@property(nonatomic) NSDictionary *values;
@property(nonatomic) NSArray<NSString *> *slots;
@property(nonatomic) NSMutableData *previous;
@property(nonatomic) BOOL hasSamples, fastNumbers;
@end

@implementation NshMountedComponent
- (void)configure:(NSDictionary *)values slots:(NSArray<NSString *> *)slots {
    for (NSString *key in _values)
        if (!values[key] && ![slots containsObject:key]) [_control setNshProp:key value:nil];
    for (NSString *key in _slots)
        if (!values[key] && ![slots containsObject:key]) [_control setNshProp:key value:nil];
    for (NSString *key in values) {
        id old = _values[key], next = values[key];
        // NSNumber considers true and 1 equal, unlike JSON.
        if (old && CFGetTypeID((__bridge CFTypeRef)old) == CFGetTypeID((__bridge CFTypeRef)next)
                && [old isEqual:next]) continue;
        [_control setNshProp:key value:next];
    }
    _values = values;
    _slots = slots;
    _hasSamples = NO;
    _previous = slots.count ? [NSMutableData dataWithLength:slots.count * sizeof(float)] : nil;
}
- (void)sample:(const char *)data length:(size_t)len {
    if (!len || len != _previous.length) return;
    float *last = _previous.mutableBytes;
    for (NSUInteger i = 0; i < _slots.count; i++) {
        float value;
        memcpy(&value, data + i * sizeof(value), sizeof(value));
        if (_hasSamples && last[i] == value) continue;
        last[i] = value;
        if (_fastNumbers) [_control setNshAnimatedNumber:value forProp:_slots[i]];
        else [_control setNshProp:_slots[i] value:@(value)];
    }
    _hasSamples = YES;
}
@end

static void component_remove(NshHostView *v) {
    NshMountedComponent *mounted = v.component;
    if (!mounted) return;
    mounted.context.surface = NULL;
    v.component = nil;
    if ([mounted.control respondsToSelector:@selector(nshWillUnmount)]) [mounted.control nshWillUnmount];
    [mounted.control removeFromSuperview];
}

static void component_install(NshMacSurface *s, NshHostView *v, Class cls, BOOL listens, uint64_t generation) {
    component_remove(v);
    if (!cls) return;
    NshComponentContext *context = [NshComponentContext new];
    context.node = v.nodeId;
    context.offscreen = s->offscreen;
    context.generation = generation;
    if (s->offscreen) {
        if (!s->componentQueue) s->componentQueue = [NSMutableArray array];
        context.testQueue = s->componentQueue;
    }
    context.listens = listens;
    context.surface = s;
    NSView<MiniNshComponent> *control = [[cls alloc] initWithNshContext:context];
    if (!control) { context.surface = NULL; return; }
    NshMountedComponent *mounted = [NshMountedComponent new];
    mounted.control = control;
    mounted.context = context;
    mounted.fastNumbers = [control respondsToSelector:@selector(setNshAnimatedNumber:forProp:)];
    v.component = mounted;
    control.frame = v.bounds;
    [v addSubview:control];
}

static void component_update(NshMountedComponent *mounted, uint8_t kind, const char *bytes, size_t len) {
    if (kind == 3) {
        [mounted sample:bytes length:len];
        return;
    }
    NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:len freeWhenDone:NO];
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (kind == 2 && [json isKindOfClass:NSDictionary.class]) {
        [mounted configure:json slots:nil];
    } else if ([json isKindOfClass:NSArray.class] && [json count] == 2) {
        if (kind == 4) [mounted configure:json[0] slots:json[1]];
        else if (kind == 6 && [mounted.control respondsToSelector:@selector(nshCommand:args:)])
            [mounted.control nshCommand:json[0] args:json[1]];
    }
}
