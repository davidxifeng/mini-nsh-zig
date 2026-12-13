// AVFoundation asks for byte ranges on a private queue. Keep an archive lease
// across reloads. Never hand it a path derived from an app-supplied URL.
#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "http_policy.h"

extern void nsh_media_release(void *);
extern const uint8_t *nsh_media_asset(void *, const char *, size_t *);

@interface NshMediaStore : NSObject
@property(nonatomic) void *store;
@property(nonatomic) const void *rules;
@property(nonatomic) BOOL closed;
@end
@implementation NshMediaStore
// Closing a surface must release the Zig lease before its allocator shuts
// down. Late AVFoundation callbacks can see only an invalidated handle.
- (void)invalidate {
    @synchronized (self) {
        _closed = YES;
        if (_store) nsh_media_release(_store);
        _store = NULL;
        _rules = NULL;
    }
}
- (void)dealloc { [self invalidate]; }
- (BOOL)allows:(NSURLRequest *)request {
    @synchronized (self) {
        return !_closed && nsh_request_allowed(request,NO,_rules,-1);
    }
}
- (NSUInteger)length:(NSString *)src {
    if (![src hasPrefix:@"asset:/"] || strlen(src.UTF8String) != [src lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return 0;
    @synchronized (self) {
        size_t length = 0;
        if (_store) nsh_media_asset(_store,src.UTF8String,&length);
        return length;
    }
}
- (NSData *)read:(NSString *)src at:(NSUInteger)offset count:(NSUInteger)count {
    @synchronized (self) {
        if (!_store) return nil;
        size_t length = 0;
        const uint8_t *data = nsh_media_asset(_store,src.UTF8String,&length);
        if (!data || offset > length || count > length - offset) return nil;
        return [NSData dataWithBytes:data + offset length:count];
    }
}
@end

@interface NshVideoRead : NSObject
@property(nonatomic) AVAssetResourceLoadingRequest *request;
@property(nonatomic) NSURLSessionDataTask *task;
@property(nonatomic) long long skip, remaining;
@end
@implementation NshVideoRead
@end

static NSError *media_error(NSInteger code) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil];
}

// The session and resource loader share one serial queue. No buffering a
// whole movie on the JS heap, even for a server that ignores Range.
@interface NshMediaSource : NSObject <AVAssetResourceLoaderDelegate, NSURLSessionDataDelegate>
@property(nonatomic) NshMediaStore *lease;
@property(nonatomic) NSURL *url;
@property(nonatomic) NSString *asset;
@property(nonatomic) NSUInteger length;
@property(nonatomic) NSString *type;
@property(nonatomic) NSOperationQueue *queue;
@property(nonatomic,strong) dispatch_queue_t serial;
@property(nonatomic) NSURLSession *session;
@property(nonatomic) NSMutableDictionary<NSNumber *,NshVideoRead *> *reads;
@property(nonatomic) NSURLSessionDataTask *posterTask;
@property(nonatomic) NSMutableData *posterBytes;
@property(nonatomic,copy) void (^posterReady)(NSImage *);
@property(nonatomic,copy) dispatch_block_t denied;
@end

@implementation NshMediaSource
- (instancetype)initWithLease:(NshMediaStore *)lease {
    if ((self = [super init])) {
        _lease = lease;
        _queue = [NSOperationQueue new];
        _queue.maxConcurrentOperationCount = 1;
        _serial = dispatch_queue_create("nsh.video.io", DISPATCH_QUEUE_SERIAL);
        _queue.underlyingQueue = _serial;
        _reads = [NSMutableDictionary dictionary];
    }
    return self;
}
- (NSURLSession *)transport {
    if (!_session) {
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.URLCache = nil;
        config.HTTPCookieStorage = nil;
        config.URLCredentialStorage = nil;
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:_queue];
    }
    return _session;
}
- (AVURLAsset *)open:(NSString *)src {
    NSString *ext = [NSURL URLWithString:src].pathExtension ?: src.pathExtension;
    _type = [UTType typeWithFilenameExtension:ext].identifier ?: @"public.mpeg-4";
    if ([src hasPrefix:@"asset:/"]) {
        _length = [_lease length:src];
        if (!_length) return nil;
        _asset = src;
    } else {
        _url = [NSURL URLWithString:src];
        if (!_url || ![_lease allows:[NSURLRequest requestWithURL:_url]]) return nil;
        // With no network restrictions AVFoundation can stream adaptive
        // playlists itself. Restricted projects use the checked range loader.
        if (!_lease.rules) return [AVURLAsset URLAssetWithURL:_url options:nil];
    }
    NSURL *target = [NSURL URLWithString:@"nsh-media://bundle/file"];
    if (ext.length) target = [target URLByAppendingPathExtension:ext];
    AVURLAsset *movie = [AVURLAsset URLAssetWithURL:target options:@{
        AVURLAssetReferenceRestrictionsKey:@(AVAssetReferenceRestrictionForbidAll)}];
    [movie.resourceLoader setDelegate:self queue:_serial];
    return movie;
}
- (void)poster:(NSString *)src ready:(void (^)(NSImage *))ready {
    [_queue addOperationWithBlock:^{
        if ([src hasPrefix:@"asset:/"]) {
            NSUInteger size = [self.lease length:src];
            if (!size || size > (16u << 20)) return;
            NSData *data = [self.lease read:src at:0 count:size];
            if (data) ready([[NSImage alloc] initWithData:data]);
            return;
        }
        NSURL *url = [NSURL URLWithString:src];
        if (!url || ![self.lease allows:[NSURLRequest requestWithURL:url]]) return;
        self.posterReady = ready;
        self.posterBytes = [NSMutableData data];
        self.posterTask = [[self transport] dataTaskWithURL:url];
        [self.posterTask resume];
    }];
}
- (void)stop {
    [_queue addOperationWithBlock:^{
        [self.session invalidateAndCancel];
        self.session = nil;
        self.posterReady = nil;
        self.denied = nil;
        [self.reads removeAllObjects];
        self.asset = nil;
        self.url = nil;
    }];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
        completionHandler:(void (^)(NSURLRequest *))complete {
    BOOL allowed = [_lease allows:request];
    complete(allowed ? request : nil);
    if (!allowed && _denied) _denied();
}
- (BOOL)resourceLoader:(AVAssetResourceLoader *)loader shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)req {
    AVAssetResourceLoadingDataRequest *data = req.dataRequest;
    AVAssetResourceLoadingContentInformationRequest *info = req.contentInformationRequest;
    long long offset = data.currentOffset;
    if (offset < 0) return NO;
    if (_asset) {
        if (offset > (long long)_length) return NO;
        info.contentType = _type;
        info.contentLength = _length;
        info.byteRangeAccessSupported = YES;
        if (data) {
            NSUInteger count = _length - offset;
            if (!data.requestsAllDataToEndOfResource) count = MIN(count,(NSUInteger)data.requestedLength);
            while (count && !req.cancelled) @autoreleasepool {
                NSUInteger take = MIN(count,256u << 10);
                NSData *chunk = [_lease read:_asset at:offset count:take];
                if (!chunk) { [req finishLoadingWithError:media_error(NSURLErrorCancelled)]; return YES; }
                [data respondWithData:chunk];
                offset += take;
                count -= take;
            }
        }
        [req finishLoading];
        return YES;
    }
    if (!_url) return NO;
    NshVideoRead *read = [NshVideoRead new];
    read.request = req;
    read.remaining = !data ? 0 : data.requestsAllDataToEndOfResource ? LLONG_MAX : data.requestedLength;
    NSMutableURLRequest *http = [NSMutableURLRequest requestWithURL:_url];
    NSString *range = read.remaining >= LLONG_MAX-offset ? [NSString stringWithFormat:@"bytes=%lld-",offset] :
        [NSString stringWithFormat:@"bytes=%lld-%lld",offset,offset + MAX(1,read.remaining) - 1];
    [http setValue:range forHTTPHeaderField:@"Range"];
    [http setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    read.task = [[self transport] dataTaskWithRequest:http];
    _reads[@(read.task.taskIdentifier)] = read;
    [read.task resume];
    return YES;
}
- (void)resourceLoader:(AVAssetResourceLoader *)loader didCancelLoadingRequest:(AVAssetResourceLoadingRequest *)req {
    for (NshVideoRead *read in _reads.allValues) {
        if (read.request != req) continue;
        [_reads removeObjectForKey:@(read.task.taskIdentifier)];
        [read.task cancel];
        break;
    }
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveResponse:(NSHTTPURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))complete {
    BOOL valid = response.statusCode == 200 || response.statusCode == 206;
    NshVideoRead *read = _reads[@(task.taskIdentifier)];
    if (valid && read) {
        AVAssetResourceLoadingContentInformationRequest *info = read.request.contentInformationRequest;
        long long total = response.expectedContentLength, first, last;
        if (response.statusCode == 206) {
            NSString *range = [response valueForHTTPHeaderField:@"Content-Range"];
            valid = range && sscanf(range.UTF8String,"bytes %lld-%lld/%lld",&first,&last,&total) == 3 &&
                first == read.request.dataRequest.currentOffset && first <= last && last < total;
        } else read.skip = read.request.dataRequest.currentOffset;
        info.contentType = [UTType typeWithMIMEType:response.MIMEType ?: @""].identifier ?: _type;
        info.contentLength = total;
        info.byteRangeAccessSupported = response.statusCode == 206;
        if (valid && !read.remaining) {
            [_reads removeObjectForKey:@(task.taskIdentifier)];
            [read.request finishLoading];
            valid = NO;
        }
    }
    complete(valid ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (task == _posterTask) {
        if (_posterBytes.length + data.length > (16u << 20)) [task cancel];
        else [_posterBytes appendData:data];
        return;
    }
    NshVideoRead *read = _reads[@(task.taskIdentifier)];
    if (!read) return;
    NSUInteger skip = MIN((NSUInteger)read.skip,data.length);
    read.skip -= skip;
    NSUInteger count = MIN((NSUInteger)read.remaining,data.length-skip);
    if (count) [read.request.dataRequest respondWithData:count == data.length ? data :
        [data subdataWithRange:NSMakeRange(skip,count)]];
    read.remaining -= count;
    if (!read.remaining) {
        [_reads removeObjectForKey:@(task.taskIdentifier)];
        [task cancel];
        [read.request finishLoading];
    }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (task == _posterTask) {
        if (!error && _posterReady) _posterReady([[NSImage alloc] initWithData:_posterBytes]);
        _posterTask = nil;
        _posterBytes = nil;
        _posterReady = nil;
        return;
    }
    NshVideoRead *read = _reads[@(task.taskIdentifier)];
    [_reads removeObjectForKey:@(task.taskIdentifier)];
    if (!read) return;
    if (error || read.skip) [read.request finishLoadingWithError:error ?: media_error(NSURLErrorBadServerResponse)];
    else [read.request finishLoading];
}
@end
