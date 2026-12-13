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
@property(nonatomic,copy) NSArray *rows, *titleRuns;
@property(nonatomic) NSUInteger menuBuilds;
@end

@implementation NshTray
- (void)remove {
    _target.live = NO;
    _button.target = nil;
    _button.menu = nil;
    _status.menu = nil;
    [_menu cancelTracking];
    if (_status) {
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

// Keep the same top-level menu while AppKit is tracking it. Menu rows
// carry numeric tags only. Title or closure changes can reuse every item.
- (void)updateMenu:(NSArray *)rows batch:(const void *)batch texts:(NSDictionary *)texts {
    if ([_rows isEqual:rows]) return;
    _rows = rows;
    _target.live = NO;
    _target = nil;
    if (!rows.count) {
        [_menu cancelTracking];
        _menu = nil;
        return;
    }
    _target = [NshMenuTarget new];
    _target.live = YES;
    _target.texts = texts;
    __weak NshTray *weak = self;
    _target.selectedAction = ^(uint32_t tag) {
        NshTray *tray = weak;
        if (tray) tray.emit(@{@"event":@"tray",@"version":tray.version,@"tag":@(tag)});
    };
    NSMenu *next = build_menu(rows,@"",_target,_offscreen,0,batch);
    if (_offscreen) _menuBuilds++;
    if (_menu && next) {
        NSArray *items = next.itemArray;
        [next removeAllItems];
        [_menu removeAllItems];
        for (NSMenuItem *item in items) [_menu addItem:item];
    } else _menu = next;
}

- (void)configure:(NSDictionary *)cmd batch:(const void *)batch texts:(NSDictionary *)texts {
    if (![cmd[@"version"] isKindOfClass:NSNumber.class] || ![cmd[@"title"] isKindOfClass:NSArray.class]) return;
    if (!_button) {
        if (_offscreen) _button = [[NSButton alloc] initWithFrame:NSMakeRect(0,0,80,22)];
        else {
            _status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
            _button = _status.button;
        }
    }
    _version = cmd[@"version"];
    BOOL clicks = [cmd[@"clicks"] isEqual:@YES];
    BOOL attach = !_rows || _clicks != clicks;
    NSMenu *previousMenu = _menu;
    [self updateMenu:cmd[@"rows"] batch:batch texts:texts];
    _clicks = clicks;
    if (attach || previousMenu != _menu) {
        // Without a primary handler NSStatusItem owns tracking. Otherwise
        // expose a real context menu (including AXShowMenu) on the button.
        _button.target = clicks ? self : nil;
        _button.action = clicks ? @selector(click:) : NULL;
        [_button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
        _status.menu = clicks ? nil : _menu;
        _button.menu = clicks ? _menu : nil;
    }
    NSString *tooltip = [cmd[@"tooltip"] isKindOfClass:NSString.class] ? cmd[@"tooltip"] : nil;
    if (!tooltip.length) tooltip = NSProcessInfo.processInfo.processName;
    if (![_button.toolTip isEqual:tooltip]) {
        _button.toolTip = tooltip;
        _button.accessibilityLabel = tooltip;
    }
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
    NSArray *runs = cmd[@"title"];
    NSCellImagePosition position = !runs.count ? NSImageOnly : [cmd[@"left"] isEqual:@YES] ? NSImageRight : NSImageLeft;
    if (_button.imagePosition != position) _button.imagePosition = position;
    if ([_titleRuns isEqual:runs]) return;
    _titleRuns = runs;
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
}

- (BOOL)check:(NSDictionary *)test {
    if (!_offscreen || !_button || _status || _button.window) return NO;
    if (_button.menu != (_clicks ? _menu : nil)) return NO;
    if (test[@"menuBuilds"] && [test[@"menuBuilds"] unsignedIntegerValue] != _menuBuilds) return NO;
    if (test[@"title"] && ![test[@"title"] isEqual:_button.attributedTitle.string]) return NO;
    if (test[@"tooltip"] && ![test[@"tooltip"] isEqual:_button.toolTip]) return NO;
    if (test[@"left"] && [test[@"left"] boolValue] != (_button.imagePosition == NSImageRight)) return NO;
    if (test[@"template"] && (!_button.image || [test[@"template"] boolValue] != _button.image.template)) return NO;
    if (test[@"path"] && !test_menu_item(_menu,test,false)) return NO;
    return YES;
}
@end
