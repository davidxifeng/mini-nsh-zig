#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

extern void nsh_macos_transfer(void *userdata, uint32_t node, uint8_t kind, void *packet);

// Keep drag hover metadata-only. Read the first nonempty representation
// in nsh's order only once the user actually pastes or drops.
typedef NS_ENUM(NSUInteger, BoardImage) {
    BoardPNG, BoardJPEG, BoardGIF, BoardWebP, BoardBMP, BoardTIFF, BoardHEIC
};
static NSString *const boardKinds[] = {@"public.png", @"public.jpeg", @"com.compuserve.gif",
    @"org.webmproject.webp", @"com.microsoft.bmp", @"public.tiff"};
static NSString *const boardExtensions[] = {@"png", @"jpg", @"gif", @"webp", @"bmp", @"tiff", @"heic"};
static NSString *const boardMimes[] = {@"image/png", @"image/jpeg", @"image/gif", @"image/webp",
    @"image/bmp", @"image/tiff", @"image/heic"};

static NSURL *board_file(NSPasteboardItem *item) {
    NSString *raw = [item stringForType:NSPasteboardTypeFileURL];
    if (!raw.length) return nil;
    NSURL *url = [NSURL URLWithString:raw];
    if (!url.isFileURL || (url.host.length && [url.host caseInsensitiveCompare:@"localhost"] != NSOrderedSame))
        return nil;
    url = url.filePathURL; // Resolve Finder file references before the drag ends.
    return url.path.isAbsolutePath ? url : nil;
}

static unsigned board_pictures(NSPasteboardItem *item, NSURL *file, BOOL paste) {
    NSArray *types = item.types;
    if (file && ([types containsObject:@"com.apple.finder.node"] ||
                 [types containsObject:@"com.apple.finder.noderef"])) return 0;
    // A TIFF beside a pasted file URL is usually its icon.
    unsigned mask = 0;
    for (unsigned i = 0; i < (file && paste ? BoardTIFF : BoardHEIC); ++i)
        if ([types containsObject:boardKinds[i]]) mask |= 1u << i;
    if (!file || !mask) return mask;

    // Only an item with both a file and an image needs an access probe.
    // Never read the file here or open a directory, FIFO or device.
    const char *path = file.fileSystemRepresentation;
    struct stat st;
    if (!path || stat(path, &st)) return mask;
    if (!S_ISREG(st.st_mode)) return 0;
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOCTTY);
    if (fd < 0) return mask;
    close(fd);
    return 0;
}

static NSData *board_picture(NSPasteboardItem *item, unsigned mask, BoardImage *kind) {
    while (mask) {
        *kind = (BoardImage)__builtin_ctz(mask);
        NSData *bytes = [item dataForType:boardKinds[*kind]];
        if (bytes.length) return bytes;
        mask &= mask - 1;
    }
    return nil;
}

static NSData *board_png(NSData *bytes) {
    NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:bytes];
    return [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

// Test rows are unattached items. No access to the user's pasteboard.
static NSArray<NSPasteboardItem *> *test_board_items(NSArray *rows) {
    if (rows && ![rows isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class]) return nil;
        NSPasteboardItem *item = [NSPasteboardItem new];
        if (row[@"file"] && (![row[@"file"] isKindOfClass:NSString.class] ||
            ![item setString:row[@"file"] forType:NSPasteboardTypeFileURL])) return nil;
        if (row[@"url"] && (![row[@"url"] isKindOfClass:NSString.class] ||
            ![item setString:row[@"url"] forType:NSPasteboardTypeURL])) return nil;
        if ([row[@"finder"] boolValue]) [item setData:NSData.data forType:@"com.apple.finder.node"];
        NSDictionary *images = row[@"images"];
        if (row[@"data"] || row[@"type"]) {
            if (images || ![row[@"type"] isKindOfClass:NSString.class] || !row[@"data"]) return nil;
            images = @{row[@"type"]:row[@"data"]};
        }
        if (images && ![images isKindOfClass:NSDictionary.class]) return nil;
        for (NSString *type in images) {
            if (![images[type] isKindOfClass:NSString.class]) return nil;
            NSData *bytes = [[NSData alloc] initWithBase64EncodedString:images[type] options:0];
            if (!bytes || ![item setData:bytes forType:type]) return nil;
        }
        [items addObject:item];
    }
    return items;
}
