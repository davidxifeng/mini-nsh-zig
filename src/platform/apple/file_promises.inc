// Only the main thread touches receivers or pasteboard items. Keep each
// receiver's advertised types with its position in the original drag.
@interface NshFilePromise : NSObject
@property(nonatomic,strong) NSFilePromiseReceiver *receiver;
@property(nonatomic,copy) NSArray<NSString *> *types;
@property(nonatomic,copy) NSArray *testWrites;
@end
@implementation NshFilePromise
@end

static NshFilePromise *file_promise(NSFilePromiseReceiver *receiver) {
    NSArray *types = receiver.fileTypes;
    if (!types.count) return nil;
    NshFilePromise *promise = [NshFilePromise new];
    promise.receiver = receiver;
    promise.types = types;
    return promise;
}

// AppKit can return fewer receivers than items. Only pair them with links
// if the originals still line up and the board hasn't changed underneath us.
static NSDictionary *indexed_promises(NSPasteboard *board, NSArray<NSPasteboardItem *> *items,
                                      NSInteger version, NSArray **unpaired) {
    NSArray *kinds = NSFilePromiseReceiver.readableDraggedTypes;
    BOOL offered = NO;
    for (NSPasteboardItem *item in items) {
        if ([item availableTypeFromArray:kinds]) { offered = YES; break; }
    }
    if (!offered) return nil;
    NSArray *objects = [board readObjectsForClasses:@[NSFilePromiseReceiver.class,NSPasteboardItem.class]
                                          options:nil];
    NSMutableDictionary *indexed = [NSMutableDictionary dictionary];
    BOOL paired = objects.count == items.count;
    for (NSUInteger i = 0; paired && i < objects.count; i++) {
        id object = objects[i];
        if ([object isKindOfClass:NSFilePromiseReceiver.class]) {
            paired = [items[i] availableTypeFromArray:kinds] != nil;
            NshFilePromise *promise = file_promise(object);
            if (promise) indexed[@(i)] = promise;
        } else {
            paired = [object isKindOfClass:NSPasteboardItem.class] && [board indexOfPasteboardItem:object] == i;
        }
    }
    if (board.changeCount != version) return nil;
    if (paired && indexed.count) return indexed;
    NSMutableArray *all = [NSMutableArray array];
    for (NSFilePromiseReceiver *receiver in [board readObjectsForClasses:@[NSFilePromiseReceiver.class] options:nil]) {
        NshFilePromise *promise = file_promise(receiver);
        if (promise) [all addObject:promise];
    }
    if (all.count) *unpaired = all;
    return nil;
}

// A private directory lives as long as the last reader block, including
// late callbacks from legacy sources that wrote more than advertised.
@interface NshPromiseFolder : NSObject
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,readonly) int fd;
@end
@implementation NshPromiseFolder
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _fd = -1;
    NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"mini-nsh-drop.XXXXXX"];
    char path[PATH_MAX];
    if (![pattern getFileSystemRepresentation:path maxLength:sizeof(path)] || !mkdtemp(path)) return nil;
    _url = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
    _fd = open(path,O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    return _fd < 0 ? nil : self;
}
- (void)dealloc {
    if (_fd >= 0) close(_fd);
    if (_url) [NSFileManager.defaultManager removeItemAtURL:_url error:nil];
}
@end

// A named file promised into our directory never grants access to a URL.
// Restrict it to an immediate child and open it without following symlinks.
static NSDictionary *promised_file(NshPromiseFolder *folder, NSURL *file) {
    if (!file.isFileURL || ![file.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath.path
                             isEqual:folder.url.URLByResolvingSymlinksInPath.path]) return nil;
    NSString *name = file.lastPathComponent;
    if (!name.length || [name isEqual:@"."] || [name isEqual:@".."]) return nil;
    return @{@"directory":folder,@"promised":name};
}

// NSFilePromiseReceiver refuses to start outside performDragOperation.
// Offscreen providers write real files on the same operation queue and
// deliberately allow failed and surplus callbacks.
typedef void (^NshPromiseReader)(NSURL *, NSError *);
static void test_promise_writes(NSArray *writes, NSURL *folder, NSOperationQueue *queue, NshPromiseReader reader) {
    [queue addOperationWithBlock:^{
        for (id row in writes) {
            if (row == NSNull.null) { reader(nil,[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]); continue; }
            NSURL *file = [folder URLByAppendingPathComponent:row[0]];
            NSError *error = nil;
            [row[1] writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:&error];
            reader(file,error);
        }
    }];
}

static NshFilePromise *test_promise(NSDictionary *spec) {
    if (![spec isKindOfClass:NSDictionary.class] || ![spec[@"types"] isKindOfClass:NSArray.class] ||
        ![spec[@"types"] count] || ![spec[@"writes"] isKindOfClass:NSArray.class]) return nil;
    for (id type in spec[@"types"]) if (![type isKindOfClass:NSString.class]) return nil;
    for (id row in spec[@"writes"]) {
        if (row == NSNull.null) continue;
        if (![row isKindOfClass:NSArray.class] || [row count] != 2 || ![row[0] isKindOfClass:NSString.class] ||
            ![row[1] isKindOfClass:NSString.class] || ![row[0] length] || ![row[0] isEqual:[row[0] lastPathComponent]] ||
            [row[0] isEqual:@"."] || [row[0] isEqual:@".."]) return nil;
    }
    NshFilePromise *promise = [NshFilePromise new];
    promise.types = spec[@"types"];
    promise.testWrites = spec[@"writes"];
    return promise;
}

// The AppKit call must start synchronously in performDragOperation. Each
// reader then reports into one serial queue, independent of completion order.
// Slots hold files only, never a receiver that could retain its own reader.
static BOOL receive_promises(NSArray<NshFilePromise *> *promises, NSArray *taken,
                             NSOperationQueue *writers, dispatch_queue_t queue, void (^read)(NSArray *)) {
    NshPromiseFolder *folder = [NshPromiseFolder new];
    if (!folder) return NO;
    NSMutableArray *slots = [NSMutableArray array];
    for (id item in taken) if ([item isKindOfClass:NSArray.class]) [slots addObject:item];
    __block NSUInteger remaining = promises.count;
    for (NSUInteger i = 0; i < promises.count; i++) {
        NSUInteger index = promises[i].testWrites ? promises.count-1-i : i;
        NshFilePromise *promise = promises[index];
        NSMutableArray *slot = slots[index];
        __block NSUInteger expected = promise.types.count;
        NshPromiseReader reader = ^(NSURL *url, NSError *error) {
            dispatch_async(queue, ^{
                if (!expected) return;
                NSDictionary *file = error ? nil : promised_file(folder,url);
                if (file) [slot addObject:file];
                if (--expected || --remaining) return;
                NSMutableArray *ordered = [NSMutableArray array];
                for (id item in taken) {
                    if ([item isKindOfClass:NSArray.class]) [ordered addObjectsFromArray:item];
                    else [ordered addObject:item];
                }
                read(ordered);
            });
        };
        if (promise.receiver) {
            [promise.receiver receivePromisedFilesAtDestination:folder.url options:@{}
                                                operationQueue:writers reader:reader];
        } else {
            test_promise_writes(promise.testWrites,folder.url,writers,reader);
        }
    }
    return YES;
}
