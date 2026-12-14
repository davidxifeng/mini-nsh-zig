extern void nsh_macos_paste(void *userdata, uint32_t node, void *packet);

// PastedFile::image names the encoded bytes, even if the source
// advertised a different format. Unknown signatures default to PNG.
static BoardImage pasted_kind(NSData *bytes) {
    const uint8_t *p = bytes.bytes;
    NSUInteger n = bytes.length;
    if (n >= 3 && !memcmp(p, "\xff\xd8\xff", 3)) return BoardJPEG;
    if (n >= 4 && !memcmp(p, "GIF8", 4)) return BoardGIF;
    if (n >= 12 && !memcmp(p,"RIFF",4) && !memcmp(p+8,"WEBP",4)) return BoardWebP;
    if (n >= 12 && !memcmp(p+4,"ftyphei",7) && (p[11]=='c' || p[11]=='x')) return BoardHEIC;
    if (n >= 4 && (!memcmp(p,"II*\0",4) || !memcmp(p,"MM\0*",4))) return BoardTIFF;
    if (n >= 2 && !memcmp(p,"BM",2)) return BoardBMP;
    return BoardPNG;
}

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
    long long limit = host.pasteMaxSize ? host.pasteMaxSize.longLongValue : -1;
    for (NSPasteboardItem *item in items) {
        NSURL *file = board_file(item);
        unsigned pictures = board_pictures(item, file, YES);
        if (!file && !pictures) continue;
        if (rich && !host.editor.pasteFiles) return;
        BoardImage kind;
        NSData *bytes = board_picture(item, pictures, &kind);
        if (!bytes) {
            if (!file) continue;
            [uris addObject:file.absoluteString];
            if (rich) {
                NSData *path = [file.path dataUsingEncoding:NSUTF8StringEncoding];
                if (path) {
                    if (!paths) paths = [NSMutableArray array];
                    [paths addObject:path];
                }
            }
            continue;
        }
        if (kind == BoardBMP || kind == BoardTIFF) bytes = board_png(bytes) ?: bytes;
        kind = pasted_kind(bytes);
        NSString *name = [@"image." stringByAppendingString:boardExtensions[kind]];
        NSDictionary *meta = @{@"name":name, (rich ? @"mime" : @"type"):boardMimes[kind], @"size":@(bytes.length)};
        if (limit >= 0 && bytes.length > (uint64_t)limit) [large addObject:meta];
        else {
            [files addObject:rich ? @{@"name":name,@"mime":boardMimes[kind]} : meta];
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
    for (NSString *key in @[@"text",@"html"])
        if (spec[key] && ![spec[key] isKindOfClass:NSString.class]) return NO;
    NSArray *items = test_board_items(spec[@"items"]);
    if (!items) return NO;
    paste_into(host,editor,spec[@"text"],spec[@"html"],items);
    return YES;
}
