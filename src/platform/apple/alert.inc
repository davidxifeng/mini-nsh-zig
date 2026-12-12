// One FIFO per window generation. The engine owns the promises. AppKit
// sees only a request id and the immutable snapshot of the options.
@interface NshAlertRequest : NSObject
@property(nonatomic) NshMacRequest context;
@property(nonatomic) NshMacAnswer reply;
@property(nonatomic, strong) NSDictionary *options;
@end
@implementation NshAlertRequest
@end

@interface NshAlerts : NSObject <NSTextFieldDelegate>
@property(nonatomic, weak) NSWindow *parent;
@property(nonatomic, weak) NSMutableDictionary *sessions;
@property(nonatomic, strong) NSNumber *root;
@property(nonatomic) BOOL offscreen;
@property(nonatomic) BOOL closed;
@property(nonatomic, strong) NSMutableArray<NshAlertRequest *> *queue;
@property(nonatomic, strong) NSAlert *alert;
@property(nonatomic, strong) NSTextField *field;
@property(nonatomic, strong) NSArray<NSDictionary *> *order;
- (void)present;
- (void)stop:(BOOL)notify;
@end

@implementation NshAlerts
- (void)parentClosed:(NSNotification *)note {
    [self stop:YES];
    [_sessions removeObjectForKey:_root];
}
- (void)stop:(BOOL)notify {
    if (_closed) return;
    _closed = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    _field.delegate = nil;
    if (!_offscreen && _alert) {
        NSWindow *sheet = _alert.window;
        [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseAbort];
    }
    // A closed window settles both the current and queued promises. During
    // VM replacement the engine has already discarded the promises.
    if (notify) {
        static const uint8_t cancelled[] = "{\"action\":null,\"value\":null}";
        for (NshAlertRequest *request in _queue) {
            NshMacRequest context = request.context;
            if (request.reply) request.reply(&context,1,cancelled,sizeof(cancelled)-1);
        }
    }
    [_queue removeAllObjects];
}
- (void)updateButtons {
    if (![_queue.firstObject.options[@"input"][@"required"] boolValue]) return;
    BOOL valid = _field.stringValue.length > 0;
    NSArray<NSButton *> *buttons = _alert.buttons;
    for (NSUInteger i = 0; i < buttons.count; ++i)
        buttons[i].enabled = valid || [_order[i][@"role"] isEqual:@"cancel"];
}
- (void)controlTextDidChange:(NSNotification *)note {
    if (note.object == _field) [self updateButtons];
}
- (void)finish:(NSInteger)index {
    if (_closed || !_alert) return;
    NshAlertRequest *request = _queue.firstObject;
    [_queue removeObjectAtIndex:0];
    id action = index >= 0 && (NSUInteger)index < _order.count ? _order[index][@"id"] : NSNull.null;
    NSDictionary *result = @{@"action":action, @"value":_field ? _field.stringValue : NSNull.null};
    NSData *data = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
    _field.delegate = nil;
    _field = nil;
    _order = nil;
    _alert = nil;
    NshMacRequest context = request.context;
    if (request.reply) request.reply(&context, data ? 1 : -1, data.bytes, data.length);
    if (_queue.count) {
        if (_offscreen) [self present];
        else dispatch_async(dispatch_get_main_queue(), ^{ [self present]; });
    }
}
- (void)present {
    if (_closed || _alert || !_queue.count) return;
    NSDictionary *options = _queue.firstObject.options;
    NSAlert *alert = [NSAlert new];
    self.alert = alert;
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = options[@"title"] ?: options[@"description"] ?: @"";
    if (options[@"title"] && options[@"description"]) alert.informativeText = options[@"description"];

    // Match NSH's row and stack ordering. Return must never choose a
    // destructive action, even if it is the first button AppKit creates.
    NSArray *actions = options[@"actions"];
    BOOL stack = [options[@"sheet"] boolValue] || actions.count >= 3;
    NSDictionary *cancel = nil, *primary = nil;
    NSMutableArray *order = [NSMutableArray array];
    for (NSDictionary *action in actions) {
        if (!cancel && [action[@"role"] isEqual:@"cancel"]) { cancel = action; continue; }
        if (!stack && [action[@"role"] isEqual:@"default"]) primary = action;
        if (stack) [order addObject:action]; else [order insertObject:action atIndex:0];
    }
    if (cancel) [order addObject:cancel];
    self.order = order;
    for (NSDictionary *action in order) [alert addButtonWithTitle:action[@"label"]];
    for (NSUInteger i = 0; i < order.count; ++i) {
        NSDictionary *action = order[i];
        NSButton *button = alert.buttons[i];
        button.keyEquivalent = action == primary ? @"\r" : [action[@"role"] isEqual:@"cancel"] ? @"\033" : @"";
        if ([action[@"role"] isEqual:@"destructive"]) button.hasDestructiveAction = YES;
    }
    NSDictionary *input = options[@"input"];
    if (input) {
        self.field = [[NSTextField alloc] initWithFrame:NSMakeRect(0,0,260,24)];
        _field.placeholderString = input[@"placeholder"];
        _field.stringValue = input[@"defaultValue"];
        _field.delegate = self;
        alert.accessoryView = _field;
        [self updateButtons];
    }
    // Tests use the same NSButtons and field without presenting a sheet,
    // touching the key window or installing a first responder.
    if (_offscreen) return;
    NSWindow *parent = _parent;
    if (!parent) { [self finish:-1]; return; }
    alert.window.appearance = parent.contentView.effectiveAppearance;
    __weak NshAlerts *weak = self;
    [alert beginSheetModalForWindow:parent completionHandler:^(NSModalResponse response) {
        [weak finish:response - NSAlertFirstButtonReturn];
    }];
    if (_field && [alert.window makeFirstResponder:_field]) {
        NSUInteger n = _field.stringValue.length;
        _field.currentEditor.selectedRange = [input[@"selectTextOnFocus"] boolValue] ? NSMakeRange(0,n) : NSMakeRange(n,0);
    }
}
@end

static NSDictionary *alert_json(const uint8_t *bytes, size_t len) {
    if (!len) return nil;
    id value = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static BOOL valid_alert(NSDictionary *options) {
    NSArray *actions = options[@"actions"];
    if (![actions isKindOfClass:NSArray.class] || !actions.count) return NO;
    for (NSString *key in @[@"title",@"description"])
        if (options[key] && ![options[key] isKindOfClass:NSString.class]) return NO;
    if (![options[@"sheet"] isKindOfClass:NSNumber.class]) return NO;
    for (NSDictionary *a in actions) {
        if (![a isKindOfClass:NSDictionary.class] || ![a[@"id"] isKindOfClass:NSString.class] ||
            ![a[@"label"] isKindOfClass:NSString.class] || ![@[@"cancel",@"default",@"destructive"] containsObject:a[@"role"]]) return NO;
    }
    NSDictionary *input = options[@"input"];
    return !input || (![options[@"sheet"] boolValue] && [input isKindOfClass:NSDictionary.class] &&
        [input[@"defaultValue"] isKindOfClass:NSString.class] &&
        (!input[@"placeholder"] || [input[@"placeholder"] isKindOfClass:NSString.class]) &&
        [input[@"required"] isKindOfClass:NSNumber.class] && [input[@"selectTextOnFocus"] isKindOfClass:NSNumber.class]);
}

void macos_alert(void **owner, NshMacSurface *s, const uint8_t *bytes, size_t len,
                 const NshMacRequest *context, NshMacAnswer reply) {
    NSDictionary *options = alert_json(bytes,len);
    if (!valid_alert(options)) { reply(context,-1,NULL,0); return; }
    NSMutableDictionary *sessions = (__bridge NSMutableDictionary *)*owner;
    if (!sessions) {
        sessions = [NSMutableDictionary dictionary];
        *owner = (__bridge_retained void *)sessions;
    }
    NSWindow *parent = sheet_parent(s);
    NSNumber *root = @(key_root(s,parent).nodeId);
    NshAlerts *session = sessions[root];
    if (!session) {
        session = [NshAlerts new];
        session.sessions = sessions;
        session.root = root;
        session.parent = parent;
        session.offscreen = s->offscreen;
        session.queue = [NSMutableArray array];
        sessions[root] = session;
        [NSNotificationCenter.defaultCenter addObserver:session selector:@selector(parentClosed:)
            name:NSWindowWillCloseNotification object:parent];
    }
    NshAlertRequest *request = [NshAlertRequest new];
    request.options = options;
    request.context = *context;
    request.reply = reply;
    [session.queue addObject:request];
    [session present];
}

// The engine has already answered this request. A displayed sheet leaves
// the queue through its normal completion handler, exactly once.
void macos_alert_dismiss(void *ptr, uint64_t requestId) {
    NSDictionary *sessions = (__bridge NSDictionary *)ptr;
    for (NshAlerts *session in sessions.allValues) {
        for (NSUInteger i = 0; i < session.queue.count; ++i) {
            NshAlertRequest *request = session.queue[i];
            if (request.context.id != requestId) continue;
            request.reply = NULL;
            if (i || !session.alert) {
                [session.queue removeObjectAtIndex:i];
            } else if (session.offscreen) {
                [session finish:-1];
            } else {
                NSWindow *sheet = session.alert.window;
                [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseAbort];
            }
            return;
        }
    }
}

void macos_alert_close(void *ptr) {
    NSMutableDictionary *sessions = (__bridge_transfer NSMutableDictionary *)ptr;
    for (NshAlerts *session in sessions.allValues) [session stop:NO];
}

bool macos_alert_pending(void *ptr, uint32_t root, const uint8_t *bytes, size_t len) {
    NSMutableDictionary *sessions = (__bridge NSMutableDictionary *)ptr;
    NshAlerts *session = sessions[@(root)];
    if (!session.offscreen || !session.alert) return false;
    return [session.alert.messageText isEqualToString:[[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding]];
}

uint8_t macos_alert_test(void *ptr, uint32_t root, const uint8_t *bytes, size_t len) {
    NSMutableDictionary *sessions = (__bridge NSMutableDictionary *)ptr;
    NshAlerts *session = sessions[@(root)];
    NSDictionary *answer = alert_json(bytes,len);
    if (!session.offscreen || !session.alert || !answer) return 0;
    if (answer[@"title"] && ![answer[@"title"] isEqual:session.alert.messageText]) return 0;
    if (answer[@"value"]) {
        if (!session.field || ![answer[@"value"] isKindOfClass:NSString.class]) return 0;
        session.field.stringValue = answer[@"value"];
        [session updateButtons];
    }
    NSString *key = [answer[@"key"] isEqual:@"return"] ? @"\r" : [answer[@"key"] isEqual:@"escape"] ? @"\033" : nil;
    if (answer[@"expectDisabled"] && ![answer[@"expectDisabled"] isKindOfClass:NSNumber.class]) return 0;
    BOOL disabled = [answer[@"expectDisabled"] boolValue];
    for (NSUInteger i = 0; i < session.order.count; ++i) {
        NSButton *button = session.alert.buttons[i];
        if (key ? ![key isEqual:button.keyEquivalent] : ![answer[@"action"] isEqual:session.order[i][@"id"]]) continue;
        if (!button.enabled) return disabled ? 2 : 0;
        if (disabled) return 0;
        [session finish:i];
        return 1;
    }
    // No key equivalent is also a disabled shortcut, e.g. Return
    // when all buttons are destructive or cancel.
    return key && disabled ? 2 : 0;
}
