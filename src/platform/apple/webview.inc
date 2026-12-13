// Use the native component lifecycle, but the manifest comes from the mounted
// generation. A caller of nativeComponent cannot grant itself web input.
#import <WebKit/WebKit.h>

@interface NshWebHost : NSView <MiniNshComponent,WKNavigationDelegate>
@property(nonatomic,strong) id<MiniNshComponentContext> context;
@property(nonatomic,strong) WKWebView *page;
@property(nonatomic,copy) NSArray<NSString *> *hosts;
@property(nonatomic) BOOL input;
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
    config.websiteDataStore = [(id)[kit classNamed:@"WKWebsiteDataStore"] nonPersistentDataStore];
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
    if (!allow) [_context emit:@"error" data:@{@"code":@"ERR_ACCESS_DENIED"}];
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationResponse:(WKNavigationResponse *)response
        decisionHandler:(void (^)(WKNavigationResponsePolicy))decide {
    decide([self allows:response.response.URL] ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyCancel);
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    [_context emit:@"load" data:@{@"url":web.URL.absoluteString ?: @"about:blank"}];
}
- (void)setNshProp:(NSString *)name value:(id)value {
    if (!_hosts || _context.offscreen) return;
    if (![name isEqual:@"html"] && ![name isEqual:@"src"]) return;
    if (![value isKindOfClass:NSString.class]) { [_page loadHTMLString:@"" baseURL:nil]; return; }
    if ([name isEqual:@"html"]) [_page loadHTMLString:value baseURL:nil];
    else {
        NSURL *url = [NSURL URLWithString:value];
        if ([self allows:url]) [_page loadRequest:[NSURLRequest requestWithURL:url]];
        else [_context emit:@"error" data:@{@"code":@"ERR_ACCESS_DENIED"}];
    }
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
    if (!s->offscreen) [host attachPage];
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
