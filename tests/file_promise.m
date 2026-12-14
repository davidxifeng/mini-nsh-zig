// Resolve an actual provider on a private pasteboard without a window.
// AppKit only permits receivePromisedFiles... during an OS drag operation.
// FileContents.tsx exercises the subsequent reader callbacks offscreen.
#import <AppKit/AppKit.h>
#include "../src/platform/apple/file_promises.inc"

@interface Provider : NSObject<NSFilePromiseProviderDelegate>
@end
@implementation Provider
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type {
    return @"file.txt";
}
- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url
          completionHandler:(void (^)(NSError *))done {
    abort(); // Discovery must never request the file.
}
@end

int main(void) {
    @autoreleasepool {
        Provider * __attribute__((objc_precise_lifetime)) delegate = [Provider new];
        NSFilePromiseProvider *source = [[NSFilePromiseProvider alloc] initWithFileType:@"public.plain-text"
                                                                              delegate:delegate];
        NSPasteboardItem *link = [NSPasteboardItem new];
        [link setString:@"https://example.org/" forType:NSPasteboardTypeURL];
        NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
        BOOL ok = [board writeObjects:@[link,source]];
        NSArray *unpaired = nil;
        NSInteger version = board.changeCount;
        NSDictionary *indexed = indexed_promises(board,board.pasteboardItems,version,&unpaired);
        NshFilePromise *promise = indexed[@1];
        ok = ok && !unpaired && indexed.count == 1 && [promise.types isEqual:@[@"public.plain-text"]];
        ok = ok && !indexed_promises(board,board.pasteboardItems,version-1,&unpaired);
        [board releaseGlobally];
        return ok ? 0 : 1;
    }
}
