#import "macos_shim.h"
#import <AppKit/AppKit.h>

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

static void answerBytes(void *context, NshMacAnswer answer, NSData *data) {
    if (!data) answer(context, -1, NULL, 0);
    else if (data.length > 48 * 1024 * 1024) answer(context, -2, NULL, 0);
    else answer(context, 1, data.bytes, data.length);
}

// Answers synchronously on the UI thread. The callback copies any payload
// into the engine queue before returning. No reference to the VM crosses over.
void macos_desktop_command(void **test, uint8_t op, const uint8_t *data, size_t len,
                           const uint8_t *html, size_t hlen, void *context, NshMacAnswer answer) {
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
            default: answer(context, -1, NULL, 0);
        }
    }
}
