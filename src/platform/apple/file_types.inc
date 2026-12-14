// nsh-core uses different suffix lists for reading contents (picker.rs)
// and advertising URL metadata (platform.rs). Neither consults Launch Services.
static NSString *file_suffix_mime(NSString *ext, BOOL url) {
    static NSDictionary *common, *urls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        common = @{
            @"png":@"image/png", @"jpg":@"image/jpeg", @"jpeg":@"image/jpeg", @"jpe":@"image/jpeg",
            @"gif":@"image/gif", @"webp":@"image/webp", @"avif":@"image/avif", @"heic":@"image/heic",
            @"heif":@"image/heif", @"bmp":@"image/bmp", @"tif":@"image/tiff", @"tiff":@"image/tiff",
            @"pdf":@"application/pdf", @"txt":@"text/plain", @"log":@"text/plain", @"md":@"text/markdown",
            @"markdown":@"text/markdown", @"csv":@"text/csv", @"html":@"text/html", @"htm":@"text/html",
            @"css":@"text/css", @"js":@"text/javascript", @"mjs":@"text/javascript",
            @"json":@"application/json", @"xml":@"application/xml", @"svg":@"image/svg+xml",
            @"zip":@"application/zip", @"gz":@"application/gzip", @"tar":@"application/x-tar",
            @"7z":@"application/x-7z-compressed", @"doc":@"application/msword",
            @"docx":@"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            @"xls":@"application/vnd.ms-excel",
            @"xlsx":@"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            @"ppt":@"application/vnd.ms-powerpoint",
            @"pptx":@"application/vnd.openxmlformats-officedocument.presentationml.presentation",
            @"mp3":@"audio/mpeg", @"m4a":@"audio/mp4", @"wav":@"audio/wav", @"ogg":@"audio/ogg",
            @"flac":@"audio/flac", @"mp4":@"video/mp4", @"m4v":@"video/mp4", @"mov":@"video/quicktime",
            @"webm":@"video/webm",
        };
        urls = @{
            @"ico":@"image/x-icon", @"mkv":@"video/x-matroska", @"avi":@"video/x-msvideo",
            @"aac":@"audio/aac", @"oga":@"audio/ogg", @"opus":@"audio/ogg", @"aif":@"audio/aiff",
            @"aiff":@"audio/aiff", @"caf":@"audio/x-caf", @"text":@"text/plain",
            @"tsv":@"text/tab-separated-values", @"yaml":@"application/yaml", @"yml":@"application/yaml",
            @"rtf":@"application/rtf", @"tgz":@"application/gzip", @"rar":@"application/vnd.rar",
            @"wasm":@"application/wasm", @"ttf":@"font/ttf", @"otf":@"font/otf", @"woff":@"font/woff",
            @"woff2":@"font/woff2",
        };
    });
    return common[ext] ?: (url ? urls[ext] : nil);
}

static NSString *drop_mime(NSString *uri) {
    NSRange end = [uri rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
    NSString *path = end.location == NSNotFound ? uri : [uri substringToIndex:end.location];
    return [path hasSuffix:@"/"] ? @"" : file_suffix_mime(path.pathExtension.lowercaseString,YES) ?: @"";
}

// Match the 12-byte minimum in nsh-core's image header reader. The HEIF
// container can identify the codec in a compatible brand after the version.
static BOOL file_generic_brand(const uint8_t *p) {
    return !memcmp(p,"mif1",4) || !memcmp(p,"msf1",4) || !memcmp(p,"mif2",4) || !memcmp(p,"miaf",4);
}

static NSString *file_content_mime(NSString *name, NSData *bytes) {
    if (bytes.length >= 12) {
        const uint8_t *p = bytes.bytes;
        if (!memcmp(p,"\x89PNG",4)) return @"image/png";
        if (!memcmp(p,"\xff\xd8\xff",3)) return @"image/jpeg";
        if (!memcmp(p,"GIF8",4)) return @"image/gif";
        if (!memcmp(p,"RIFF",4) && !memcmp(p+8,"WEBP",4)) return @"image/webp";
        if (!memcmp(p,"BM",2)) return @"image/bmp";
        if ((!memcmp(p,"II",2) && (p[2] == 42 || p[2] == 43) && !p[3]) ||
            (!memcmp(p,"MM\0",3) && (p[3] == 42 || p[3] == 43))) return @"image/tiff";
        if (!memcmp(p+4,"ftyp",4)) {
            const uint8_t *brand = p+8;
            if (bytes.length >= 24 && file_generic_brand(brand))
                brand = file_generic_brand(p+16) ? p+20 : p+16;
            if (!memcmp(brand,"avif",4) || !memcmp(brand,"avio",4) || !memcmp(brand,"avis",4) ||
                !memcmp(brand,"MA1A",4) || !memcmp(brand,"MA1B",4)) return @"image/avif";
            // Video containers also have ftyp. Do not turn a MOV or MP4
            // into a still image just because it uses the same container.
            if (file_generic_brand(p+8) || !memcmp(brand,"heic",4) || !memcmp(brand,"heix",4) ||
                !memcmp(brand,"heis",4) || !memcmp(brand,"hevs",4) || !memcmp(brand,"heim",4) ||
                !memcmp(brand,"hevm",4) || !memcmp(brand,"hevc",4) || !memcmp(brand,"hevx",4))
                return @"image/heic";
        }
    }
    return file_suffix_mime(name.pathExtension.lowercaseString,NO) ?: @"application/octet-stream";
}
