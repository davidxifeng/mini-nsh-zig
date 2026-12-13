// The URLSession queue never enters JS. Batch outstanding events into one
// engine wake. The lock also protects the engine pointer during hot reload.
#import <Foundation/Foundation.h>
#import "http.h"
#import <Network/Network.h>
@class MiniTCP;

static const NSUInteger highWater = 1024 * 1024;

@interface MiniExchange : NSObject
@property NSURLSessionTask *task;
@property NSNumber *token;
@property NSString *redirect;
@property NSUInteger unread;
@property BOOL suspended, redirected;
@property NSOutputStream *output;
@property dispatch_queue_t writer;
- (void)closeUpload;
@end
@implementation MiniExchange
- (void)closeUpload {
    NSOutputStream *output = _output;
    if (!output) return;
    _output = nil;
    dispatch_async(_writer, ^{ [output close]; });
}
@end

static const NSUInteger socketLimit = 8 * 1024 * 1024;
@interface MiniSocket : MiniExchange
@property NSUInteger messages, maxMessages;
@property BOOL receiving, closing, opened;
@end
@implementation MiniSocket
@end

@interface MiniTransport : NSObject <NSURLSessionDataDelegate, NSURLSessionWebSocketDelegate>
@property NSURLSession *session;
@property NSMutableDictionary<NSNumber *, MiniExchange *> *active;
@property NSMutableArray *events;
@property void *user;
@property const void *rules;
@property HttpWake wake;
@property uint64_t wakeID;
@property int32_t testPort;
@property NSUInteger socketCount;
@property NSMutableDictionary<NSNumber *, MiniTCP *> *tcp;
@property dispatch_queue_t tcpQueue;
- (void)readSocket:(MiniSocket *)socket;
@end

@implementation MiniTransport
- (BOOL)allows:(NSURLRequest *)request socket:(BOOL)socket {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:request.URL resolvingAgainstBaseURL:YES];
    NSString *scheme = parts.scheme.lowercaseString;
    NSString *host = parts.host.lowercaseString;
    BOOL plain = [scheme isEqual:socket ? @"ws" : @"http"];
    if ((!plain && ![scheme isEqual:socket ? @"wss" : @"https"]) || !host.length ||
        parts.user || parts.password || [parts.percentEncodedHost containsString:@"%"]) return NO;
    NSInteger port = parts.port ? parts.port.integerValue : (plain ? 80 : 443);
    if (port < 1 || port > 65535) return NO;
    if (_testPort >= 0 && (!plain ||
        ![host isEqual:@"127.0.0.1"] || _testPort != port)) return NO;
    NSString *path = parts.percentEncodedPath.length ? parts.percentEncodedPath : @"/";
    return nsh_http_granted(_rules, request.HTTPMethod.UTF8String, scheme.UTF8String,
                            host.UTF8String, (uint16_t)port, path.UTF8String);
}

- (void)enqueue:(MiniExchange *)exchange kind:(enum HttpEvent)kind data:(NSData *)data {
    if (!exchange || !_user) return;
    if ((kind >= HttpEnd && kind <= HttpDenied) || kind == SocketClose || kind == SocketError) {
        if ([exchange isKindOfClass:MiniSocket.class]) _socketCount--;
        [exchange closeUpload];
        [_active removeObjectForKey:exchange.token];
    }
    [_events addObject:@[exchange.token, @(kind), data ?: NSData.data]];
    if (_events.count == 1) _wake(_user, _wakeID);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)next
    completionHandler:(void (^)(NSURLRequest *))complete {
    NSURLRequest *follow = nil;
    @synchronized (self) {
        MiniExchange *exchange = _active[@(task.taskDescription.intValue)];
        if ([exchange isKindOfClass:MiniSocket.class]) {
            // Like the reference client, do not follow handshake redirects.
            [self enqueue:exchange kind:SocketError data:[@"WebSocket redirect refused" dataUsingEncoding:NSUTF8StringEncoding]];
        } else if (exchange && ![exchange.redirect isEqual:@"manual"]) {
            if (exchange.writer && (response.statusCode == 307 || response.statusCode == 308)) {
                [self enqueue:exchange kind:HttpError data:[@"Cannot replay a streamed body" dataUsingEncoding:NSUTF8StringEncoding]];
            } else if ([exchange.redirect isEqual:@"error"]) {
                [self enqueue:exchange kind:HttpError data:[@"Redirect refused" dataUsingEncoding:NSUTF8StringEncoding]];
            } else if (![self allows:next socket:NO]) {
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

#include "socket_delegate.inc"

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    @synchronized (self) {
        MiniExchange *exchange = _active[@(task.taskDescription.intValue)];
        if ([exchange isKindOfClass:MiniSocket.class]) {
            NSURLSessionWebSocketTask *ws = (NSURLSessionWebSocketTask *)task;
            [self finishSocket:(MiniSocket *)exchange code:ws.closeCode reason:ws.closeReason error:error];
            return;
        }
        [self enqueue:exchange kind:error ? HttpError : HttpEnd
                 data:[error.localizedDescription dataUsingEncoding:NSUTF8StringEncoding]];
    }
}
@end

#include "tcp.inc"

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
        for (MiniTCP *socket in bank.tcp.objectEnumerator) [socket stop];
        [bank.tcp removeAllObjects];
        bank.rules = NULL;
        for (MiniExchange *exchange in bank.active.objectEnumerator) [exchange closeUpload];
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
            BOOL socket = [info[@"socket"] boolValue];
            if (![bank allows:request socket:socket]) return HttpDenied;
            if (socket && [info[@"protocols"] count])
                [request setValue:[info[@"protocols"] componentsJoinedByString:@", "] forHTTPHeaderField:@"Sec-WebSocket-Protocol"];
            for (NSArray *pair in info[@"headers"]) {
                NSString *name = [pair[0] lowercaseString];
                if ([@[@"host", @"connection", @"content-length", @"transfer-encoding",
                       @"proxy-authorization", @"proxy-connection", @"upgrade"] containsObject:name]) continue;
                if (socket && [name hasPrefix:@"sec-websocket-"]) return HttpError;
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
            MiniExchange *exchange = socket ? [MiniSocket new] : [MiniExchange new];
            exchange.token = @(token);
            exchange.redirect = info[@"redirect"];
            @synchronized (bank) {
                if (bank.active[exchange.token]) return HttpError;
                if (socket) {
                    if (bank.socketCount >= 32) return SocketQuota;
                    NSURLSessionWebSocketTask *task = [bank.session webSocketTaskWithRequest:request];
                    task.maximumMessageSize = socketLimit;
                    exchange.task = task;
                    ((MiniSocket *)exchange).maxMessages = [info[@"pull"] boolValue] ? 8 : 32;
                    bank.socketCount++;
                } else {
                    if (bank.active.count - bank.socketCount >= 128) return HttpError;
                    if ([info[@"upload"] boolValue]) {
                        NSInputStream *input;
                        NSOutputStream *output;
                        [NSStream getBoundStreamsWithBufferSize:64 << 10 inputStream:&input outputStream:&output];
                        if (!input || !output) return HttpError;
                        request.HTTPBodyStream = input;
                        exchange.output = output;
                        exchange.writer = dispatch_queue_create("mini-nsh.upload", DISPATCH_QUEUE_SERIAL);
                        dispatch_async(exchange.writer, ^{ [output open]; });
                    }
                    exchange.task = [bank.session dataTaskWithRequest:request];
                }
                exchange.task.taskDescription = exchange.token.stringValue;
                bank.active[exchange.token] = exchange;
                if (exchange.output) [bank enqueue:exchange kind:HttpBodyWanted data:nil];
            }
            [exchange.task resume];
            return 0;
        } @catch (NSException *error) {
            return HttpError;
        }
    }
}

// One outstanding JS read per request. The bound stream blocks only its
// writer queue when NSURLSession slows down, never the VM or delegate.
void nsh_http_upload(void *ptr, uint32_t token, const void *bytes, size_t size, bool done) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) {
        MiniExchange *exchange = bank.active[@(token)];
        NSOutputStream *output = exchange.output;
        if (!output) return;
        if (done) { [exchange closeUpload]; return; }
        NSData *chunk = [NSData dataWithBytes:bytes length:size];
        dispatch_async(exchange.writer, ^{
            const uint8_t *data = chunk.bytes;
            NSUInteger offset = 0;
            while (offset < chunk.length) {
                NSInteger n = [output write:data+offset maxLength:chunk.length-offset];
                if (n <= 0) break;
                offset += n;
            }
            @synchronized (bank) {
                if (bank.active[@(token)] != exchange || !exchange.output) return;
                if (offset < chunk.length) {
                    [bank enqueue:exchange kind:HttpError data:[@"Body write failed" dataUsingEncoding:NSUTF8StringEncoding]];
                    [exchange.task cancel];
                } else [bank enqueue:exchange kind:HttpBodyWanted data:nil];
            }
        });
    }
}

void nsh_http_cancel(void *ptr, uint32_t token) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) {
        MiniExchange *exchange = bank.active[@(token)];
        if ([exchange isKindOfClass:MiniSocket.class]) bank.socketCount--;
        [bank.active removeObjectForKey:@(token)];
        [exchange.task cancel];
        [exchange closeUpload];
    }
}

void nsh_http_consumed(void *ptr, uint32_t token, size_t count) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) {
        MiniExchange *exchange = bank.active[@(token)];
        exchange.unread -= MIN(exchange.unread, count);
        if ([exchange isKindOfClass:MiniSocket.class]) {
            MiniSocket *socket = (MiniSocket *)exchange;
            if (socket.messages) socket.messages--;
            [bank readSocket:socket];
        } else if (exchange.suspended && exchange.unread < highWater / 2) {
            exchange.suspended = NO;
            [exchange.task resume];
        }
    }
}

bool nsh_http_pending(void *ptr) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) {
        if (bank.active.count || bank.events.count) return true;
        for (MiniTCP *socket in bank.tcp.objectEnumerator) {
            if (socket.connecting || socket.reading || socket.writing) return true;
        }
        return false;
    }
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

bool nsh_socket_send(void *ptr, uint32_t token, bool text, const void *data, size_t size) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    if (size > socketLimit) return false;
    @autoreleasepool {
        @synchronized (bank) {
            MiniSocket *socket = (MiniSocket *)bank.active[@(token)];
            if (![socket isKindOfClass:MiniSocket.class] || !socket.opened || socket.closing) return false;
            NSURLSessionWebSocketTask *ws = (NSURLSessionWebSocketTask *)socket.task;
            NSURLSessionWebSocketMessage *message;
            if (text) {
                NSString *str = [[NSString alloc] initWithBytes:data length:size encoding:NSUTF8StringEncoding];
                if (!str) return false;
                message = [[NSURLSessionWebSocketMessage alloc] initWithString:str];
            } else {
                message = [[NSURLSessionWebSocketMessage alloc] initWithData:[NSData dataWithBytes:data length:size]];
            }
            [ws sendMessage:message completionHandler:^(NSError *error) {
                @synchronized (bank) {
                    if (bank.active[@(token)] != socket) return;
                    if (error) {
                        [bank finishSocket:socket code:ws.closeCode reason:ws.closeReason error:error];
                        [ws cancel];
                    } else [bank enqueue:socket kind:SocketSent data:nil];
                }
            }];
            return true;
        }
    }
}

void nsh_socket_close(void *ptr, uint32_t token, uint16_t code, const void *reason, size_t len) {
    MiniTransport *bank = (__bridge MiniTransport *)ptr;
    @synchronized (bank) {
        MiniSocket *socket = (MiniSocket *)bank.active[@(token)];
        if (![socket isKindOfClass:MiniSocket.class] || socket.closing) return;
        socket.closing = YES;
        NSURLSessionWebSocketTask *ws = (NSURLSessionWebSocketTask *)socket.task;
        if (!socket.opened) {
            [bank finishSocket:socket code:0 reason:nil error:nil];
            [ws cancel];
        } else [ws cancelWithCloseCode:code reason:[NSData dataWithBytes:reason length:len]];
    }
}
