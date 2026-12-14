#import "NSHAppView.h"

typedef struct NshEmbedded NshEmbedded;
extern NshEmbedded *nsh_embed_create(void *container, float width, float height,
                                     const void *bytes, size_t len, const char *directory);
extern bool nsh_embed_reload(NshEmbedded *, const void *, size_t);
extern BOOL nsh_macos_contains_responder(NSView *root);
extern void nsh_embed_stop(NshEmbedded *);

@implementation NSHAppView {
    NshEmbedded *_engine;
}

- (instancetype)initWithFrame:(NSRect)frame bundle:(NSData *)bundle storageDirectory:(NSURL *)directory {
    if (!NSThread.isMainThread || !NSApp || (directory && (!directory.isFileURL || !directory.path.isAbsolutePath)))
        return nil;
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = YES;
        _engine = nsh_embed_create((__bridge void *)self, frame.size.width, frame.size.height,
                                   bundle.bytes, bundle.length, directory.fileSystemRepresentation);
        if (!_engine) return nil;
    }
    return self;
}

- (BOOL)containsFirstResponder {
    return _engine && nsh_macos_contains_responder(self);
}

- (BOOL)reloadBundle:(NSData *)bundle {
    return NSThread.isMainThread && _engine && nsh_embed_reload(_engine, bundle.bytes, bundle.length);
}

- (void)stop {
    NSAssert(NSThread.isMainThread, @"NSHAppView must be stopped on the main thread");
    if (!_engine) return;
    NshEmbedded *engine = _engine;
    _engine = NULL;
    nsh_embed_stop(engine);
}

- (void)dealloc {
    if (_engine) [self stop];
}
@end
