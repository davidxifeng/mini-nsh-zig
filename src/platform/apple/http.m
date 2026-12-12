// The URLSession queue never enters JS. Batch outstanding events into one
// engine wake. The lock also protects the engine pointer during hot reload.
#import <Foundation/Foundation.h>
#import "http.h"

static const NSUInteger highWater = 1024 * 1024;

@interface MiniExchange : NSObject
@property NSURLSessionDataTask *task;
@property NSNumber *token;
@property NSString *redirect;
@property NSUInteger unread;
@property BOOL suspended, redirected;
@end
@implementation MiniExchange
@end

@interface MiniTransport : NSObject <NSURLSessionDataDelegate>
@property NSURLSession *session;
@property NSMutableDictionary<NSNumber *, MiniExchange *> *active;
@property NSMutableArray *events;
@property void *user;
@property const void *rules;
@property HttpWake wake;
@property uint64_t wakeID;
@property int32_t testPort;
@end

@implementation MiniTransport
- (BOOL)allows:(NSURLRequest *)request {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:request.URL resolvingAgainstBaseURL:YES];
    NSString *scheme = parts.scheme.lowercaseString;
    NSString *host = parts.host.lowercaseString;
    if (!([scheme isEqual:@"http"] || [scheme isEqual:@"https"]) || !host.length ||
        parts.user || parts.password || [parts.percentEncodedHost containsString:@"%"]) return NO;
    NSInteger port = parts.port ? parts.port.integerValue : ([scheme isEqual:@"http"] ? 80 : 443);
    if (port < 1 || port > 65535) return NO;
    if (_testPort >= 0 && (![scheme isEqual:@"http"] ||
        ![host isEqual:@"127.0.0.1"] || _testPort != port)) return NO;
    NSString *path = parts.percentEncodedPath.length ? parts.percentEncodedPath : @"/";
    return nsh_http_granted(_rules, request.HTTPMethod.UTF8String, scheme.UTF8String,
                            host.UTF8String, (uint16_t)port, path.UTF8String);
}

- (void)enqueue:(MiniExchange *)exchange kind:(enum HttpEvent)kind data:(NSData *)data {
    if (!exchange || !_user) return;
    if (kind >= HttpEnd) [_active removeObjectForKey:exchange.token];
    [_events addObject:@[exchange.token, @(kind), data ?: NSData.data]];
    if (_events.count == 1) _wake(_user, _wakeID);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)next
    completionHandler:(void (^)(NSURLRequest *))complete {
    NSURLRequest *follow = nil;
    @synchronized (self) {
        MiniExchange *exchange = _active[@(task.taskDescription.intValue)];
        if (exchange && ![exchange.redirect isEqual:@"manual"]) {
            if ([exchange.redirect isEqual:@"error"]) {
                [self enqueue:exchange kind:HttpError data:[@"Redirect refused" dataUsingEncoding:NSUTF8StringEncoding]];
            } else if (![self allows:next]) {
                [self enqueue:exchange kind:HttpDenied data:[next.URL.absoluteString dataUsingEncoding:NSUTF8StringEncoding]];
            } else {
                exchange.redirected = YES;
                NSMutableURLRequest *request = next.mutableCopy;
                NSURL *old = response.URL, *url = next.URL;
                if (![old.scheme isEqual:url.scheme] || ![old.host isEqual:url.host] ||
                    !((old.port == url.port) || [old.port isEqual:url.port])) {
                    [request setValue:nil forHTTPHeaderField:@"Authorization"];
                    [request setValue:nil forHTTPHeaderField:@"Cookie"];
                }
                follow = request;
            }
        }
    }
    complete(follow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))complete {
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    BOOL accept = NO;
    @synchronized (self) {
        MiniExchange *exchange = _active[@(task.taskDescription.intValue)];
        if (exchange && [http isKindOfClass:NSHTTPURLResponse.class]) {
            NSDictionary *info = @{@"url": http.URL.absoluteString, @"status": @(http.statusCode),
                                   @"headers": http.allHeaderFields, @"redirected": @(exchange.redirected)};
            NSData *json = [NSJSONSerialization dataWithJSONObject:info options:0 error:NULL];
            if (json) {
                [self enqueue:exchange kind:HttpHead data:json];
                accept = YES;
            }
        }
    }
    complete(accept ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    @synchronized (self) {
        MiniExchange *exchange = _active[@(task.taskDescription.intValue)];
        if (!exchange || !data.length) return;
        exchange.unread += data.length;
        if (!exchange.suspended && exchange.unread >= highWater) {
            exchange.suspended = YES;
            [task suspend];
        }
        [self enqueue:exchange kind:HttpData data:data];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    @synchronized (self) {
        MiniExchange *exchange = _active[@(task.taskDescription.intValue)];
        [self enqueue:exchange kind:error ? HttpError : HttpEnd
                 data:[error.localizedDescription dataUsingEncoding:NSUTF8StringEncoding]];
    }
}
@end

void *nsh_http_create(void *user, HttpWake wake, uint64_t *id) {
    MiniTransport *bank = [MiniTransport new];
    int32_t port;
    bank.rules = nsh_http_setup(user, id, &port);
    bank.testPort = port;
    bank.user = user;
    bank.wake = wake;
    bank.wakeID = *id;
    bank.active = [NSMutableDictionary new];
    bank.events = [NSMutableArray new];
    return (__bridge_retained void *)bank;
}

void nsh_http_destroy(void *ptr) {
    MiniTransport *bank = (__bridge_transfer MiniTransport *)ptr;
    @synchronized (bank) {
        bank.user = NULL;
        bank.rules = NULL;
        [bank.active removeAllObjects];
        [bank.events removeAllObjects];
    }
    [bank.session invalidateAndCancel];
    bank.session = nil;
}

int nsh_http_start(void *ptr, uint32_t token, const char *json, size_t len, const void *body, size_t size) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @autoreleasepool {
        @try {
            NSData *meta = [NSData dataWithBytesNoCopy:(void *)json length:len freeWhenDone:NO];
            NSDictionary *info = [NSJSONSerialization JSONObjectWithData:meta options:0 error:NULL];
            NSURL *url = [NSURL URLWithString:info[@"url"]];
            if (!url || !url.host.length || url.user || url.password) return HttpError;
            NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url.standardizedURL];
            request.HTTPMethod = info[@"method"];
            if (![bank allows:request]) return HttpDenied;
            for (NSArray *pair in info[@"headers"]) {
                NSString *name = [pair[0] lowercaseString];
                if ([@[@"host", @"connection", @"content-length", @"transfer-encoding",
                       @"proxy-authorization", @"proxy-connection", @"upgrade"] containsObject:name]) continue;
                [request setValue:pair[1] forHTTPHeaderField:name];
            }
            if (size) request.HTTPBody = [NSData dataWithBytes:body length:size];
            if (!bank.session) {
                NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
                cfg.HTTPCookieStorage = nil;
                cfg.URLCredentialStorage = nil;
                cfg.URLCache = nil;
                cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
                if (bank.testPort >= 0) cfg.connectionProxyDictionary = @{};
                bank.session = [NSURLSession sessionWithConfiguration:cfg delegate:bank delegateQueue:nil];
            }
            MiniExchange *exchange = [MiniExchange new];
            exchange.token = @(token);
            exchange.redirect = info[@"redirect"];
            @synchronized (bank) {
                if (bank.active.count >= 128 || bank.active[exchange.token]) return HttpError;
                exchange.task = [bank.session dataTaskWithRequest:request];
                exchange.task.taskDescription = exchange.token.stringValue;
                bank.active[exchange.token] = exchange;
            }
            [exchange.task resume];
            return 0;
        } @catch (NSException *error) {
            return HttpError;
        }
    }
}

void nsh_http_cancel(void *ptr, uint32_t token) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) {
        MiniExchange *exchange = bank.active[@(token)];
        [bank.active removeObjectForKey:@(token)];
        [exchange.task cancel];
    }
}

void nsh_http_consumed(void *ptr, uint32_t token, size_t count) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) {
        MiniExchange *exchange = bank.active[@(token)];
        exchange.unread -= MIN(exchange.unread, count);
        if (exchange.suspended && exchange.unread < highWater / 2) {
            exchange.suspended = NO;
            [exchange.task resume];
        }
    }
}

bool nsh_http_pending(void *ptr) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) { return bank.active.count || bank.events.count; }
}

void nsh_http_drain(void *ptr, HttpReceive receive, void *ctx) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @autoreleasepool {
        NSArray *batch;
        @synchronized (bank) {
            batch = bank.events;
            bank.events = [NSMutableArray new];
        }
        for (NSArray *event in batch) {
            NSData *data = event[2];
            receive(ctx, [event[0] unsignedIntValue], [event[1] intValue], data.bytes, data.length);
        }
    }
}

#import <arpa/inet.h>

// URL construction does no I/O. Keep percent escapes for the JS accessors.
char *nsh_parse_url(const char *input, const char *base) {
    @autoreleasepool {
        NSURL *root = base ? [NSURL URLWithString:@(base)] : nil;
        if (base && !root.scheme.length) return NULL;
        NSURL *url = [NSURL URLWithString:@(input) relativeToURL:root].absoluteURL.standardizedURL;
        NSURLComponents *c = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
        NSString *scheme = c.scheme.lowercaseString;
        if (!scheme.length || c.port.integerValue > 65535) return NULL;
        NSString *host;
        if (@available(macOS 13.0, *)) host = c.encodedHost.lowercaseString ?: @"";
        else host = url.host.lowercaseString ?: @"";
        if (!host.length && [@[@"https",@"http",@"wss",@"ws",@"ftp"] containsObject:scheme]) return NULL;
        if ([host hasPrefix:@"["] && [host hasSuffix:@"]"]) {
            struct in6_addr ip;
            char text[INET6_ADDRSTRLEN];
            NSString *literal = [host substringWithRange:NSMakeRange(1,host.length-2)];
            if (inet_pton(AF_INET6, literal.UTF8String, &ip) == 1 && inet_ntop(AF_INET6,&ip,text,sizeof(text)))
                host = [NSString stringWithFormat:@"[%s]",text];
        } else if (host.length) {
            struct in_addr ip;
            char text[INET_ADDRSTRLEN];
            if (inet_aton(host.UTF8String,&ip) && inet_ntop(AF_INET,&ip,text,sizeof(text))) host = @(text);
        }
        NSArray *parts = @[scheme, c.percentEncodedUser ?: @"", c.percentEncodedPassword ?: @"", host,
                           c.port.stringValue ?: @"", c.percentEncodedPath ?: @"",
                           c.percentEncodedQuery ?: NSNull.null, c.percentEncodedFragment ?: NSNull.null];
        NSData *data = [NSJSONSerialization dataWithJSONObject:parts options:0 error:NULL];
        return data ? strndup(data.bytes,data.length) : NULL;
    }
}
