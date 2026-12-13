#pragma once
#import "http.h"
#import <Foundation/Foundation.h>

// Check both the initial request and every redirect against the mounted policy.
static inline BOOL nsh_request_allowed(NSURLRequest *request, BOOL socket, const void *rules, int32_t testPort) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:request.URL resolvingAgainstBaseURL:YES];
    NSString *scheme = parts.scheme.lowercaseString;
    NSString *host = parts.host.lowercaseString;
    BOOL plain = [scheme isEqual:socket ? @"ws" : @"http"];
    if ((!plain && ![scheme isEqual:socket ? @"wss" : @"https"]) || !host.length ||
        parts.user || parts.password || [parts.percentEncodedHost containsString:@"%"]) return NO;
    NSInteger port = parts.port ? parts.port.integerValue : (plain ? 80 : 443);
    if (port < 1 || port > 65535) return NO;
    if (testPort >= 0 && (!plain ||
        ![host isEqual:@"127.0.0.1"] || testPort != port)) return NO;
    NSString *path = parts.percentEncodedPath.length ? parts.percentEncodedPath : @"/";
    return nsh_http_granted(rules, request.HTTPMethod.UTF8String, scheme.UTF8String,
                            host.UTF8String, (uint16_t)port, path.UTF8String);
}
