extern bool nsh_parse_color(const char *,size_t,float *);

@interface NshTray : NSObject
@property(nonatomic) BOOL offscreen, clicks;
@property(nonatomic,strong) NSStatusItem *status;
@property(nonatomic,strong) NSButton *button;
@property(nonatomic,strong) NSMenu *menu;
@property(nonatomic,strong) NshMenuTarget *target;
@property(nonatomic,copy) void (^emit)(NSDictionary *);
@property(nonatomic,strong) NSNumber *version;
@property(nonatomic,copy) NSString *icon;
@end

@implementation NshTray
- (void)remove {
    _target.live = NO;
    _button.target = nil;
    if (_status) {
        [_menu cancelTracking];
        [NSStatusBar.systemStatusBar removeStatusItem:_status];
    }
    _status = nil;
    _button = nil;
    _menu = nil;
    _target = nil;
}

- (void)emitClick:(id)bounds {
    _emit(@{@"event":@"tray",@"tag":@0,@"version":_version,@"bounds":bounds});
}

- (BOOL)testClick:(NSArray *)frame {
    if (!_offscreen || !_clicks || !_button || _status) return NO;
    if (!frame) { [self click:nil]; return YES; }
    if (![frame isKindOfClass:NSArray.class] || frame.count != 4) return NO;
    for (id n in frame) if (![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue])) return NO;
    if ([frame[2] doubleValue] < 0 || [frame[3] doubleValue] < 0) return NO;
    [self emitClick:@{@"origin":@{@"x":frame[0],@"y":frame[1]},
                      @"size":@{@"width":frame[2],@"height":frame[3]}}];
    return YES;
}

- (void)click:(NSButton *)sender {
    NSEvent *event = _offscreen ? nil : NSApp.currentEvent;
    if (!_clicks || event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        if (!_offscreen && _menu.numberOfItems)
            [_menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,NSMaxY(sender.bounds)) inView:sender];
        return;
    }
    id bounds = NSNull.null;
    if (!_offscreen && sender.window) {
        NSRect window = [sender convertRect:sender.bounds toView:nil];
        bounds = screenBounds([sender.window convertRectToScreen:window],NSHeight(NSScreen.screens.firstObject.frame));
    }
    [self emitClick:bounds];
}

- (void)configure:(NSDictionary *)cmd batch:(const void *)batch texts:(NSDictionary *)texts {
    if (![cmd[@"version"] isKindOfClass:NSNumber.class] || ![cmd[@"title"] isKindOfClass:NSArray.class]) return;
    if (!_button) {
        if (_offscreen) _button = [[NSButton alloc] initWithFrame:NSMakeRect(0,0,80,22)];
        else {
            _status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
            _button = _status.button;
        }
        _button.target = self;
        _button.action = @selector(click:);
        [_button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    }
    _target.live = NO;
    _version = cmd[@"version"];
    _clicks = [cmd[@"clicks"] isEqual:@YES];
    _target = [NshMenuTarget new];
    _target.live = YES;
    _target.texts = texts;
    __weak NshTray *weak = self;
    NSNumber *version = _version;
    _target.selectedAction = ^(uint32_t tag) {
        NshTray *tray = weak;
        if (tray) tray.emit(@{@"event":@"tray",@"version":version,@"tag":@(tag)});
    };
    _menu = build_menu(cmd[@"rows"],@"",_target,_offscreen,0,batch);
    NSString *tooltip = [cmd[@"tooltip"] isKindOfClass:NSString.class] ? cmd[@"tooltip"] : nil;
    _button.toolTip = tooltip.length ? tooltip : NSProcessInfo.processInfo.processName;
    _button.accessibilityLabel = _button.toolTip;
    NSString *icon = [cmd[@"icon"] isKindOfClass:NSString.class] ? cmd[@"icon"] : @"";
    if (![_icon isEqual:icon]) {
        _icon = [icon copy];
        NSImage *image = menu_image(icon,batch);
        if (!image && !_offscreen) {
            image = [NSApp.applicationIconImage copy];
            image.size = NSMakeSize(16,16);
        }
        _button.image = image;
    }
    NSMutableAttributedString *title = [NSMutableAttributedString new];
    for (NSDictionary *run in cmd[@"title"]) {
        if (![run isKindOfClass:NSDictionary.class] || ![run[@"text"] isKindOfClass:NSString.class]) continue;
        NSString *color = run[@"color"];
        float rgba[4];
        NSColor *ink = NSColor.labelColor;
        if ([color isKindOfClass:NSString.class] && nsh_parse_color(color.UTF8String,[color lengthOfBytesUsingEncoding:NSUTF8StringEncoding],rgba))
            ink = [NSColor colorWithSRGBRed:rgba[0] green:rgba[1] blue:rgba[2] alpha:rgba[3]];
        [title appendAttributedString:[[NSAttributedString alloc] initWithString:run[@"text"]
            attributes:@{NSForegroundColorAttributeName:ink}]];
    }
    _button.attributedTitle = title;
    _button.imagePosition = !title.length ? NSImageOnly : [cmd[@"left"] isEqual:@YES] ? NSImageRight : NSImageLeft;
}

- (BOOL)check:(NSDictionary *)test {
    if (!_offscreen || !_button || _status || _button.window) return NO;
    if (test[@"title"] && ![test[@"title"] isEqual:_button.attributedTitle.string]) return NO;
    if (test[@"tooltip"] && ![test[@"tooltip"] isEqual:_button.toolTip]) return NO;
    if (test[@"left"] && [test[@"left"] boolValue] != (_button.imagePosition == NSImageRight)) return NO;
    if (test[@"template"] && (!_button.image || [test[@"template"] boolValue] != _button.image.template)) return NO;
    if (test[@"path"] && !test_menu_item(_menu,test,false)) return NO;
    return YES;
}
@end
