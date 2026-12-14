extern void nsh_macos_paste(void *userdata, uint32_t node, void *packet);

// Keep image bytes out of the event JSON. The engine releases this snapshot
// on delivery or discard, and a File retained by JS keeps just its own data.
static void post_paste(NshHostView *host, NSString *text, NSString *html, NSArray<NSPasteboardItem *> *items) {
    NshMacSurface *s = host.surfacePtr;
    BOOL rich = host.editor.richGeometry;
    if (!s || (!rich && !(host.inputFlags & NshObservePaste))) return;
    NSMutableArray *uris = [NSMutableArray array], *files = [NSMutableArray array], *large = [NSMutableArray array];
    // [JSON, rich file paths or null, image data...]. Only native file
    // items carry authority. Neither text nor the JS uris array is trusted.
    NSMutableArray *packet = [NSMutableArray arrayWithObjects:NSNull.null,NSNull.null,nil];
    NSMutableArray *paths = nil;
    NSArray *types = @[@"public.png",@"public.jpeg",@"com.compuserve.gif",@"org.webmproject.webp",@"com.microsoft.bmp",@"public.tiff"];
    NSArray *extensions = @[@"png",@"jpg",@"gif",@"webp",@"bmp",@"tiff"];
    NSArray *mimes = @[@"image/png",@"image/jpeg",@"image/gif",@"image/webp",@"image/bmp",@"image/tiff"];
    long long limit = host.pasteMaxSize ? host.pasteMaxSize.longLongValue : -1;
    for (NSPasteboardItem *item in items) {
        NSString *raw = [item stringForType:NSPasteboardTypeFileURL];
        NSURL *file = raw.length ? [NSURL URLWithString:raw] : nil;
        // Finder can offer an icon for the same file. Do not attach both.
        if (file.isFileURL && file.path.isAbsolutePath) {
            if (rich && !host.editor.pasteFiles) return;
            [uris addObject:file.absoluteString];
            if (rich && (!file.host.length || [file.host.lowercaseString isEqualToString:@"localhost"])) {
                NSData *path = [file.path dataUsingEncoding:NSUTF8StringEncoding];
                if (path) {
                    if (!paths) paths = [NSMutableArray array];
                    [paths addObject:path];
                }
            }
            continue;
        }
        NSUInteger i = 0;
        NSData *bytes = nil;
        for (; i < types.count; ++i) {
            if (![item.types containsObject:types[i]]) continue;
            if (rich && !host.editor.pasteFiles) return;
            bytes = [item dataForType:types[i]];
            if (bytes.length) break;
        }
        if (!bytes.length) continue;
        if (i >= 4 && (limit < 0 || bytes.length <= (uint64_t)limit)) {
            NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:bytes];
            NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            if (png.length) { bytes = png; i = 0; }
        }
        NSString *name = [@"image." stringByAppendingString:extensions[i]];
        NSDictionary *meta = @{@"name":name, (rich ? @"mime" : @"type"):mimes[i], @"size":@(bytes.length)};
        if (limit >= 0 && bytes.length > (uint64_t)limit) [large addObject:meta];
        else {
            [files addObject:rich ? @{@"name":name,@"mime":mimes[i]} : meta];
            [packet addObject:bytes.copy];
        }
    }
    NSDictionary *event = @{@"text":text ?: @"",@"html":html ?: @"",@"uris":uris,@"files":files,@"tooLarge":large};
    NSData *metadata = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (!metadata) return;
    packet[0] = metadata;
    if (rich && (uris.count || files.count || large.count)) packet[1] = paths ?: @[];
    nsh_macos_paste(s->userdata,host.nodeId,(__bridge_retained void *)packet);
}

static void paste_into(NshHostView *host, NSTextView *editor, NSString *text, NSString *html, NSArray *items) {
    if (!editor.editable || host.disabled || host.inputFlags & NshReadOnly) return;
    post_paste(host,text,html,items);
    if (!host.editor && !(host.inputFlags & NshReportPaste) && text.length)
        [editor insertText:text replacementRange:NSMakeRange(NSNotFound,0)];
}

// Test-only items are never written to any named pasteboard.
static BOOL test_paste(NshHostView *host, NSTextView *editor, NSDictionary *spec) {
    if (![spec isKindOfClass:NSDictionary.class]) return NO;
    if (spec[@"items"] && ![spec[@"items"] isKindOfClass:NSArray.class]) return NO;
    for (NSString *key in @[@"text",@"html"])
        if (spec[key] && ![spec[key] isKindOfClass:NSString.class]) return NO;
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *row in spec[@"items"]) {
        if (![row isKindOfClass:NSDictionary.class]) return NO;
        NSPasteboardItem *item = [NSPasteboardItem new];
        if ([row[@"file"] isKindOfClass:NSString.class])
            [item setString:row[@"file"] forType:NSPasteboardTypeFileURL];
        if ([row[@"data"] isKindOfClass:NSString.class] && [row[@"type"] isKindOfClass:NSString.class]) {
            NSData *bytes = [[NSData alloc] initWithBase64EncodedString:row[@"data"] options:0];
            if (!bytes || ![item setData:bytes forType:row[@"type"]]) return NO;
        }
        [items addObject:item];
    }
    paste_into(host,editor,spec[@"text"],spec[@"html"],items);
    return YES;
}
