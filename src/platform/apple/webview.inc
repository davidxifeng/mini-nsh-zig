// Use the native component lifecycle, but the manifest comes from the mounted
// generation. A caller of nativeComponent cannot grant itself web input.
#import <WebKit/WebKit.h>

@interface NshWebHost : NSView <MiniNshComponent,WKNavigationDelegate>
@property(nonatomic,strong) id<MiniNshComponentContext> context;
@property(nonatomic,strong) WKWebView *page;
@property(nonatomic,copy) NSArray<NSString *> *hosts;
@property(nonatomic) BOOL input, runtimeOrigin;
@property(nonatomic,copy) NSDictionary *document;
@property(nonatomic,strong) NSMutableSet *evaluations;
@end

@implementation NshWebHost
- (instancetype)initWithNshContext:(id<MiniNshComponentContext>)context {
    if ((self = [super initWithFrame:NSZeroRect])) _context = context;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)attachPage {
    if (_page || !_hosts) return;
    // Do not initialize WebKit for windows that never host a page.
    NSBundle *kit = [NSBundle bundleWithPath:@"/System/Library/Frameworks/WebKit.framework"];
    Class web = [kit classNamed:@"WKWebView"];
    WKWebViewConfiguration *config = [[kit classNamed:@"WKWebViewConfiguration"] new];
    if (!config || !web) return;
    if (_context.offscreen || [_document[@"incognito"] boolValue])
        config.websiteDataStore = [(id)[kit classNamed:@"WKWebsiteDataStore"] nonPersistentDataStore];
    config.defaultWebpagePreferences.allowsContentJavaScript = [_document[@"javaScriptEnabled"] boolValue];
    _page = [[web alloc] initWithFrame:self.bounds configuration:config];
    _page.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _page.navigationDelegate = self;
    if (_page) [self addSubview:_page];
}
- (BOOL)allows:(NSURL *)url {
    if (!_hosts || !url) return NO;
    if ([url.absoluteString isEqualToString:@"about:blank"]) return YES;
    NSString *scheme = url.scheme.lowercaseString, *host = url.host.lowercaseString;
    if (!host.length || (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"])) return NO;
    if (_runtimeOrigin && [_document[@"allowOrigin"] isKindOfClass:NSString.class]) {
        NSURL *origin = [NSURL URLWithString:_document[@"allowOrigin"]];
        NSNumber *port = [scheme isEqual:@"https"] ? @443 : @80;
        if ([scheme isEqual:origin.scheme.lowercaseString] && [host isEqual:origin.host.lowercaseString] &&
                [(url.port ?: port) isEqual:(origin.port ?: port)]) return YES;
    }
    for (NSString *entry in _hosts) {
        NSString *pattern = entry.lowercaseString;
        if ([pattern isEqual:@"*"] || [pattern isEqual:host] ||
            ([pattern hasPrefix:@"*."] && [host hasSuffix:[pattern substringFromIndex:1]])) return YES;
    }
    return NO;
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
        decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    BOOL allow = [self allows:action.request.URL];
    decide(allow ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
    if (!allow) [_context emit:@"error" data:@{@"code":@"ERR_ACCESS_DENIED",@"message":@"Navigation denied"}];
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationResponse:(WKNavigationResponse *)response
        decisionHandler:(void (^)(WKNavigationResponsePolicy))decide {
    decide([self allows:response.response.URL] ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyCancel);
}
- (NSDictionary *)navigation {
    return @{@"url":_page.URL.absoluteString ?: @"about:blank", @"title":_page.title ?: @"",
             @"loading":@(_page.loading), @"canGoBack":@(_page.canGoBack), @"canGoForward":@(_page.canGoForward)};
}
- (void)abortEvaluations {
    for (NSNumber *token in _evaluations)
        [_context emit:@"evaluation" data:@{@"token":token, @"code":@"ERR_NSH_WEBVIEW_ABORTED"}];
    [_evaluations removeAllObjects];
}
- (void)webView:(WKWebView *)web didStartProvisionalNavigation:(WKNavigation *)navigation {
    [self abortEvaluations];
    [_context emit:@"loadStart" data:[self navigation]];
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    NSDictionary *state = [self navigation];
    [_context emit:@"navigationStateChange" data:state];
    [_context emit:@"load" data:state];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
    [self abortEvaluations];
    [_context emit:@"error" data:@{@"code":@"ERR_NSH_WEBVIEW_TERMINATED",@"message":@"Web content process ended"}];
}
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)nav withError:(NSError *)error {
    [_context emit:@"error" data:@{@"message":error.localizedDescription}];
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)nav withError:(NSError *)error {
    [self webView:web didFailNavigation:nav withError:error];
}
- (void)loadSource:(id)source headers:(NSDictionary *)fields {
    NSURL *url = [source isKindOfClass:NSString.class] ? [NSURL URLWithString:source] : nil;
    if (![self allows:url]) {
        [_context emit:@"error" data:@{@"code":@"ERR_ACCESS_DENIED",@"message":@"Navigation denied"}];
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    if (fields) {
        if (![fields isKindOfClass:NSDictionary.class]) return;
        NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:
            @"!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"].invertedSet;
        for (NSString *key in fields) {
            NSString *value = fields[key];
            if (!key.length || [key rangeOfCharacterFromSet:invalid].location != NSNotFound ||
                ![value isKindOfClass:NSString.class] || [value rangeOfCharacterFromSet:
                [NSCharacterSet characterSetWithCharactersInString:@"\n\r\0"]].location != NSNotFound) return;
            [request setValue:value forHTTPHeaderField:key];
        }
    }
    [_page loadRequest:request];
}
- (void)setNshProp:(NSString *)name value:(id)value {
    if (!_hosts || ![name isEqual:@"document"] || ![value isKindOfClass:NSDictionary.class]) return;
    NSDictionary *old = _document;
    _document = value;
    if (_context.offscreen) return;
    // Apply a complete document atomically. Only immutable configuration
    // changes require replacing WebKit; other props keep the page alive.
    if (_page && (![_document[@"incognito"] isEqual:old[@"incognito"]] ||
                  ![_document[@"javaScriptEnabled"] isEqual:old[@"javaScriptEnabled"]])) {
        [self abortEvaluations];
        _page.navigationDelegate = nil;
        [_page stopLoading];
        [_page removeFromSuperview];
        _page = nil;
    }
    BOOL created = !_page;
    [self attachPage];
    _page.customUserAgent = [_document[@"userAgent"] isKindOfClass:NSString.class] ? _document[@"userAgent"] : nil;
    _page.allowsMagnification = [_document[@"zoomable"] boolValue];
    WKUserContentController *controller = _page.configuration.userContentController;
    [controller removeAllUserScripts];
    Class script = NSClassFromString(@"WKUserScript");
    for (NSString *key in @[@"injectedJavaScriptBeforeContentLoaded",@"injectedJavaScript"]) {
        NSString *source = _document[key];
        if ([source isKindOfClass:NSString.class] && source.length)
            [controller addUserScript:[[script alloc] initWithSource:source injectionTime:
                [key isEqual:@"injectedJavaScript"] ? WKUserScriptInjectionTimeAtDocumentEnd :
                WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
    }
    if (![_document[@"scrollable"] boolValue]) {
        [controller addUserScript:[[script alloc] initWithSource:@"document.documentElement.style.overflow='hidden'"
            injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];
    }
    if (!created) {
        BOOL changed = NO;
        for (NSString *key in @[@"html",@"src",@"baseUrl",@"allowOrigin"])
            if (_document[key] != old[key] && ![_document[key] isEqual:old[key]]) changed = YES;
        if (!changed) return;
    }
    NSString *html = _document[@"html"], *base = _document[@"baseUrl"];
    if ([html isKindOfClass:NSString.class]) {
        NSURL *url = [base isKindOfClass:NSString.class] ? [NSURL URLWithString:base] : nil;
        if (base && ![self allows:url]) {
            [_context emit:@"error" data:@{@"code":@"ERR_ACCESS_DENIED",@"message":@"Base URL denied"}];
            return;
        }
        [_page loadHTMLString:html baseURL:url];
    } else if (_document[@"src"]) [self loadSource:_document[@"src"] headers:nil];
    else if (!created) [_page loadHTMLString:@"" baseURL:nil];
}
- (void)evaluate:(NSDictionary *)args {
    NSNumber *token = args[@"token"];
    NSString *script = args[@"script"];
    if (![token isKindOfClass:NSNumber.class] || ![script isKindOfClass:NSString.class]) return;
    if (!_evaluations) _evaluations = [NSMutableSet set];
    [_evaluations addObject:token];
    __weak NshWebHost *weak = self;
    [_page callAsyncJavaScript:@"return await (0,eval)(source)" arguments:@{@"source":script}
        inFrame:nil inContentWorld:[(id)NSClassFromString(@"WKContentWorld") pageWorld]
        completionHandler:^(id result, NSError *error) {
            NshWebHost *host = weak;
            if (![host.evaluations containsObject:token]) return;
            [host.evaluations removeObject:token];
            id value = result ?: NSNull.null;
            BOOL valid = !error && [NSJSONSerialization isValidJSONObject:@[value]];
            [host.context emit:@"evaluation" data:valid ? @{@"token":token,@"value":value} :
                @{@"token":token,@"code":@"ERR_NSH_WEBVIEW_SCRIPT"}];
        }];
}
- (void)typeCharacter:(NSString *)text code:(unsigned short)code {
    NSString *plain = text;
    NSEventModifierFlags mods = 0;
    if (code == UINT16_MAX && text.length == 1) {
        // macOS US virtual key positions. A Unicode character outside the
        // layout still carries its text, without borrowing a physical key.
        NSString *keys = @"asdfhgzxcv\0bqweryt123465=97-80]ou[ip\rlj'k;\\,/nm.\t \x60";
        NSString *shifted = @"ASDFHGZXCV\0BQWERYT!@#$^%+(&_*)}OU{IP\rLJ\"K:|<?NM>\t ~";
        NSRange index = [keys rangeOfString:text];
        if (index.location == NSNotFound) {
            index = [shifted rangeOfString:text];
            if (index.location != NSNotFound) { mods = NSEventModifierFlagShift; plain = [keys substringWithRange:index]; }
        }
        if (index.location != NSNotFound) code = (unsigned short)index.location;
    }
    for (int i = 0; i < 2; i++) {
        NSEvent *event = [NSEvent keyEventWithType:i ? NSEventTypeKeyUp : NSEventTypeKeyDown
            location:NSZeroPoint modifierFlags:mods timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:_page.window.windowNumber context:nil characters:text charactersIgnoringModifiers:plain isARepeat:NO keyCode:code];
        if (i) [_page keyUp:event]; else [_page keyDown:event];
    }
}
- (void)nshCommand:(NSString *)name args:(id)value {
    if (_context.offscreen || !_page || ![name isKindOfClass:NSString.class]) return;
    if ([name isEqual:@"load"] && [value isKindOfClass:NSDictionary.class]) {
        [self loadSource:value[@"src"] headers:value[@"headers"]]; return;
    }
    if ([name isEqual:@"postMessage"] && [value isKindOfClass:NSString.class]) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:nil];
        if (!json) return;
        NSString *literal = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        NSString *script = [NSString stringWithFormat:@"window.dispatchEvent(new MessageEvent('message', {data: %@}));",literal];
        [_page evaluateJavaScript:script completionHandler:nil];
        return;
    }
    if ([name isEqual:@"injectJavaScript"] && [value isKindOfClass:NSString.class]) {
        [_page evaluateJavaScript:value completionHandler:nil]; return;
    }
    if ([name isEqual:@"evaluate"] && [value isKindOfClass:NSDictionary.class]) { [self evaluate:value]; return; }
    if ([name isEqual:@"cancelEvaluation"]) { [_evaluations removeObject:value]; return; }
    if ([name isEqual:@"reload"]) { [_page reload]; return; }
    if ([name isEqual:@"goBack"]) { [_page goBack]; return; }
    if ([name isEqual:@"goForward"]) { [_page goForward]; return; }
    if ([name isEqual:@"stopLoading"]) { [_page stopLoading]; return; }
    NSWindow *window = _page.window;
    if (!_input || !window || !window.visible || _page.isHiddenOrHasHiddenAncestor) return;
    if ([name isEqual:@"click"] && [value isKindOfClass:NSArray.class] && [value count] == 2 &&
        [value[0] isKindOfClass:NSNumber.class] && [value[1] isKindOfClass:NSNumber.class]) {
        CGFloat scale = _page.pageZoom * _page.magnification;
        NSPoint point = NSMakePoint([value[0] doubleValue]*scale,[value[1] doubleValue]*scale);
        if (!NSPointInRect(point,_page.bounds)) return;
        point = [_page convertPoint:point toView:nil];
        [window makeFirstResponder:_page];
        for (int i=0; i<2; i++) {
            NSEvent *event = [NSEvent mouseEventWithType:i ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDown
                location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
                context:nil eventNumber:0 clickCount:1 pressure:i ? 0 : 1];
            if (i) [_page mouseUp:event]; else [_page mouseDown:event];
        }
    } else if ([value isKindOfClass:NSString.class] && [name isEqual:@"text"]) {
        [window makeFirstResponder:_page];
        [value enumerateSubstringsInRange:NSMakeRange(0,[value length]) options:NSStringEnumerationByComposedCharacterSequences
            usingBlock:^(NSString *ch,NSRange a,NSRange b,BOOL *stop) {
                [self typeCharacter:[ch isEqual:@"\n"] ? @"\r" : ch code:UINT16_MAX];
            }];
    } else if ([value isKindOfClass:NSString.class] && [name isEqual:@"key"]) {
        NSArray *key = @{@"Enter":@[@"\r",@36],@"Tab":@[@"\t",@48],@"Escape":@[@"\x1b",@53],@"Backspace":@[@"\x7f",@51]}[value];
        if (!key) return;
        [window makeFirstResponder:_page];
        [self typeCharacter:key[0] code:[key[1] unsignedShortValue]];
    }
}
- (void)nshWillUnmount {
    [_evaluations removeAllObjects];
    _page.navigationDelegate = nil;
    [_page stopLoading];
    [_page removeFromSuperview];
    _page = nil;
    _context = nil;
}
@end

void macos_web_mount(NshMacSurface *s,uint64_t generation,uint32_t id,bool listen,const uint8_t *bytes,size_t len) {
    NshHostView *v = s->views[@(id)];
    if (!v) return;
    component_install(s,v,NshWebHost.class,listen,generation);
    NshWebHost *host = (NshWebHost *)v.component.control;
    NSDictionary *policy = len ? alert_json(bytes,len)[@"webview"] : @{@"hosts":@[@"*"]};
    if (![policy isKindOfClass:NSDictionary.class]) return;
    host.hosts = policy[@"hosts"];
    host.input = [policy[@"input"] boolValue];
    host.runtimeOrigin = !len || [policy[@"runtimeOrigin"] boolValue];
}

// Read the atomic configuration seen by the mounted control. Zero means
// the target is a different kind of view.
int macos_media_property(NshMacSurface *s, uint32_t id, const char *bytes, size_t length) {
    NshHostView *v = s->views[@(id)];
    NshWebHost *host = (NshWebHost *)v.component.control;
    if (!s->offscreen) return 0;
    const BOOL video = [host isKindOfClass:NshVideoHost.class];
    if (!video && ![host isKindOfClass:NshWebHost.class]) return 0;
    NSString *pair = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    NSRange sep = [pair rangeOfString:@" "];
    NSString *path = sep.location == NSNotFound ? pair : [pair substringToIndex:sep.location];
    NSObject *field = video ? [(NshVideoHost *)host snapshot] : host.document;
    for (NSString *part in [path componentsSeparatedByString:@"."]) {
        if (![field isKindOfClass:NSDictionary.class]) return -1;
        field = [(NSDictionary *)field objectForKey:part];
    }
    if (sep.location == NSNotFound) return field ? -1 : 1;
    if ([field isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)field) == CFBooleanGetTypeID())
        field = [(NSNumber *)field boolValue] ? @"true" : @"false";
    else if ([field isKindOfClass:NSNumber.class]) field = [(NSNumber *)field stringValue];
    return [field isEqual:[pair substringFromIndex:NSMaxRange(sep)]] ? 1 : -1;
}

// The native probe attaches an empty WKWebView. No document loads, event
// injection, activation, or AppKit event loop are needed to inspect its host.
bool macos_web_test(NshMacSurface *s,uint32_t id,uint8_t grant) {
    if (!s || !s->offscreen) return false;
    NshHostView *v = s->views[@(id)];
    NshWebHost *host = (NshWebHost *)v.component.control;
    if (![host isKindOfClass:NshWebHost.class] || !host.context.offscreen || !v.window || v.window.visible || v.window.keyWindow) return false;
    if (grant != (host.hosts ? 1 : 0) + (host.input ? 2 : 0)) return false;
    if (!grant) return !host.page;
    [host attachPage];
    return host.page.superview == host && NSEqualRects(host.page.frame, v.bounds) &&
        !host.page.loading && !v.window.visible && !v.window.keyWindow;
}
