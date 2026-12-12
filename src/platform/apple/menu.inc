// AppKit owns presentation and responder-chain actions. Only a generation,
// request id and numeric tag travel back to the engine.
extern void nsh_menu_chosen(const NshMacRequest *ctx, uint32_t tag);

@interface NshMenuTarget : NSObject <NSMenuItemValidation>
@property(nonatomic) NshMacRequest request;
@property(nonatomic, weak) NSWindow *window;
@property(nonatomic) BOOL live, popup;
@property(nonatomic) uint32_t selection;
@property(nonatomic,copy) void (^selectedAction)(uint32_t);
@end

@implementation NshMenuTarget
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (!_live) return NO;
    if (NSApp.currentEvent.type == NSEventTypeKeyDown && [item.representedObject[@"skipEditing"] boolValue]) {
        NSResponder *r = (_popup ? self.window : NSApp.keyWindow).firstResponder;
        if ([r isKindOfClass:NSTextView.class] || [r isKindOfClass:NSTextField.class]) return NO;
    }
    return YES;
}
- (void)choose:(NSMenuItem *)item {
    if (!_live || item.tag <= 0) return;
    if (_selectedAction) _selectedAction((uint32_t)item.tag);
    else if (_popup) _selection = (uint32_t)item.tag;
    else nsh_menu_chosen(&_request, (uint32_t)item.tag);
}
@end

@interface NshMenus : NSObject
@property(nonatomic) BOOL offscreen;
@property(nonatomic, strong) NSMenu *bar, *original, *windows, *services;
@property(nonatomic, strong) NshMenuTarget *target, *popupTarget;
@property(nonatomic, strong) NSMenu *popup;
@property(nonatomic) NSPoint location;
@property(nonatomic) SEL performed;
@end
@implementation NshMenus
@end

static SEL menu_role(NSString *role) {
    if (!role) return NULL;
    // Keep selectors restricted to the desktop API, including for bytecode.
    static NSDictionary *actions;
    if (!actions) actions = @{
        @"about":@"orderFrontStandardAboutPanel:", @"hide":@"hide:", @"hideOthers":@"hideOtherApplications:",
        @"showAll":@"unhideAllApplications:", @"quit":@"terminate:", @"close":@"performClose:",
        @"undo":@"undo:", @"redo":@"redo:", @"cut":@"cut:", @"copy":@"copy:", @"paste":@"paste:",
        @"selectAll":@"selectAll:", @"minimize":@"performMiniaturize:", @"zoom":@"performZoom:",
        @"toggleFullScreen":@"toggleFullScreen:"
    };
    NSString *selector = actions[role];
    return selector ? NSSelectorFromString(selector) : NULL;
}

static NSString *role_label(NSString *role) {
    if (!role) return @"";
    static NSDictionary *labels;
    if (!labels) {
        NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?:
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: NSProcessInfo.processInfo.processName;
        labels = @{@"about":[@"About " stringByAppendingString:name], @"hide":[@"Hide " stringByAppendingString:name],
            @"quit":[@"Quit " stringByAppendingString:name], @"hideOthers":@"Hide Others", @"showAll":@"Show All",
            @"selectAll":@"Select All", @"toggleFullScreen":@"Enter Full Screen"};
    }
    return labels[role] ?: role.capitalizedString;
}

static NSString *menu_equivalent(uint8_t key) {
    static const unichar named[] = {13,27,9,127,NSDeleteFunctionKey,NSInsertFunctionKey,
        NSUpArrowFunctionKey,NSDownArrowFunctionKey,NSLeftArrowFunctionKey,NSRightArrowFunctionKey,
        NSHomeFunctionKey,NSEndFunctionKey,NSPageUpFunctionKey,NSPageDownFunctionKey};
    unichar ch = key;
    if (key >= 128 && key < 128 + sizeof(named)/sizeof(*named)) ch = named[key-128];
    else if (key > 160 && key <= 184) ch = NSF1FunctionKey + key-161;
    else if (!key || key >= 128) return @"";
    return [NSString stringWithCharacters:&ch length:1];
}

static NSEventModifierFlags menu_modifiers(uint8_t mods) {
    return ((mods & 1) ? NSEventModifierFlagControl : 0) | ((mods & 2) ? NSEventModifierFlagOption : 0) |
        ((mods & 4) ? NSEventModifierFlagShift : 0) | ((mods & 8) ? NSEventModifierFlagCommand : 0);
}

extern const uint8_t *nsh_desktop_image(const void *batch, const char *url, size_t len, size_t *size);

// Only data URIs or assets from the immutable project store are read here.
static NSImage *menu_image(NSString *url, const void *batch) {
    if (![url isKindOfClass:NSString.class] || !url.length) return nil;
    NSImage *image = nil;
    BOOL svg = [url hasPrefix:@"data:image/svg+xml"] || [url.pathExtension.lowercaseString isEqual:@"svg"];
    if ([url hasPrefix:@"data:image/"]) image = data_image(url);
    else {
        size_t size = 0;
        const uint8_t *data = nsh_desktop_image(batch,url.UTF8String,[url lengthOfBytesUsingEncoding:NSUTF8StringEncoding],&size);
        if (data && size) image = [[NSImage alloc] initWithData:[NSData dataWithBytes:data length:size]];
    }
    image.size = NSMakeSize(16,16);
    image.template = svg;
    return image;
}

static NSMenu *build_menu(NSArray *rows, NSString *title, NshMenuTarget *target, BOOL offscreen, int depth, const void *batch) {
    if (depth > 64 || ![rows isKindOfClass:NSArray.class]) return nil;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    menu.autoenablesItems = !offscreen;
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class]) return nil;
        for (NSString *field in @[@"role",@"label",@"symbol"])
            if (row[field] && ![row[field] isKindOfClass:NSString.class]) return nil;
        for (NSString *field in @[@"tag",@"checked",@"disabled",@"stroke",@"skipEditing",@"separator"])
            if (row[field] && ![row[field] isKindOfClass:NSNumber.class]) return nil;
        if ([row[@"separator"] boolValue]) { [menu addItem:NSMenuItem.separatorItem]; continue; }
        NSString *role = row[@"role"];
        NSString *label = row[@"label"] ?: role_label(role);
        uint16_t stroke = [row[@"stroke"] unsignedShortValue];
        BOOL enabled = ![row[@"disabled"] boolValue];
        SEL action = role ? menu_role(role) : row[@"tag"] ? @selector(choose:) : NULL;
        if (!enabled) action = @selector(nshDisabledMenuItem:);
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:label action:action keyEquivalent:menu_equivalent(stroke & 255)];
        item.keyEquivalentModifierMask = menu_modifiers(stroke >> 8);
        item.state = [row[@"checked"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
        item.representedObject = row;
        if (action == @selector(choose:)) {
            item.tag = [row[@"tag"] integerValue];
            item.target = target;
        }
        if (row[@"symbol"]) {
            if (@available(macOS 11.0, *)) item.image = [NSImage imageWithSystemSymbolName:row[@"symbol"] accessibilityDescription:nil];
        }
        if (!item.image && row[@"icon"]) item.image = menu_image(row[@"icon"],batch);
        [menu addItem:item];
        if (row[@"children"]) {
            NSMenu *sub = build_menu(row[@"children"], label, target, offscreen, depth+1, batch);
            if (!sub) return nil;
            item.submenu = sub;
        }
        item.enabled = enabled && (item.submenu || action);
    }
    return menu;
}

static void restore_menu(NshMenus *session) {
    session.target.live = NO;
    if (!session.offscreen && session.bar && NSApp.mainMenu == session.bar) {
        NSApp.mainMenu = session.original;
        NSApp.windowsMenu = session.windows;
        NSApp.servicesMenu = session.services;
    }
    session.target = nil;
    session.bar = session.original = session.windows = session.services = nil;
}

static void end_popup(NshMenus *session, BOOL notify) {
    NshMenuTarget *target = session.popupTarget;
    if (!target) return;
    target.live = NO;
    session.popupTarget = nil;
    NSMenu *menu = session.popup;
    session.popup = nil;
    if (notify) {
        NshMacRequest context = target.request;
        nsh_menu_chosen(&context,target.selection);
    } else if (!session.offscreen) [menu cancelTracking];
}

static void present_popup(NshMenus *session, NshMacSurface *s, NSDictionary *options, NshMenuTarget *target, const void *batch) {
    end_popup(session, NO);
    NshHostView *content = s->eventRoot ?: s->root_view;
    target.window = content.window;
    target.popup = YES;
    session.popupTarget = target;
    NSMenu *menu = build_menu(options[@"rows"], @"", target, s->offscreen, 0, batch);
    NSDictionary *point = options[@"point"];
    if (!target.window || !menu || !menu.numberOfItems || (point && (![point isKindOfClass:NSDictionary.class] ||
        ![point[@"x"] isKindOfClass:NSNumber.class] || ![point[@"y"] isKindOfClass:NSNumber.class]))) {
        end_popup(session,YES);
        return;
    }
    session.popup = menu;
    session.location = point ? NSMakePoint([point[@"x"] doubleValue],[point[@"y"] doubleValue])
        : s->pointerRoot == content ? s->lastPointer
        : s->offscreen ? NSZeroPoint : [content convertPoint:target.window.mouseLocationOutsideOfEventStream fromView:nil];
    if (s->offscreen) return;
    // AppKit tracks in a nested run loop. Keep the main dispatch queue
    // free for commits (including a close or replacement during tracking).
    __weak NshHostView *root = content;
    __weak NshWindowDelegate *owner = s->delegate;
    [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{
        NshHostView *view = root;
        if (session.popupTarget != target) return;
        if (view.window && view.window == target.window)
            [menu popUpMenuPositioningItem:nil atLocation:session.location inView:view];
        if (session.popupTarget == target) {
            if (view) cancel_touch(owner.surface,view);
            end_popup(session,YES);
        }
    }];
}

void macos_menus_close(void *owner) {
    NshMenus *session = (__bridge_transfer NshMenus *)owner;
    end_popup(session, NO);
    restore_menu(session);
}

void macos_set_menu(void **owner, NshMacSurface *s, uint8_t kind, const uint8_t *bytes, size_t len, const NshMacRequest *ctx, const void *batch) {
    NshMenus *session = (__bridge NshMenus *)*owner;
    if (!session) {
        session = [NshMenus new];
        session.offscreen = s->offscreen;
        *owner = (__bridge_retained void *)session;
    }
    if (kind == 2) {
        SEL action = menu_role([[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding]);
        if (s->offscreen) session.performed = action;
        else if (action) [NSApp sendAction:action to:nil from:nil];
        return;
    }
    id rows = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len]
        options:NSJSONReadingFragmentsAllowed error:nil];
    if (!kind && rows == NSNull.null) { restore_menu(session); return; }
    NshMenuTarget *target = [NshMenuTarget new];
    target.request = *ctx;
    target.live = YES;
    target.window = s->window;
    if (kind == 1) {
        present_popup(session,s,[rows isKindOfClass:NSDictionary.class] ? rows : nil,target,batch);
        return;
    }
    NSMenu *bar = build_menu(rows, @"", target, s->offscreen, 0, batch);
    if (!bar) return;
    if (!s->offscreen && !session.bar) {
        session.original = NSApp.mainMenu;
        session.windows = NSApp.windowsMenu;
        session.services = NSApp.servicesMenu;
    }
    session.target.live = NO;
    session.target = target;
    session.bar = bar;
    if (s->offscreen) return;
    NSMenu *appMenu = bar.itemArray.firstObject.submenu;
    NSMenu *services = nil;
    if (appMenu && [appMenu indexOfItemWithTarget:nil andAction:@selector(terminate:)] >= 0) {
        NSInteger index = [appMenu indexOfItemWithTarget:nil andAction:@selector(hide:)];
        if (index < 0) index = [appMenu indexOfItemWithTarget:nil andAction:@selector(terminate:)];
        services = [[NSMenu alloc] initWithTitle:@"Services"];
        NSMenuItem *entry = [appMenu insertItemWithTitle:@"Services" action:NULL keyEquivalent:@"" atIndex:index];
        entry.submenu = services;
        [appMenu insertItem:NSMenuItem.separatorItem atIndex:index+1];
    }
    NSMenu *windows = nil;
    for (NSMenuItem *top in bar.itemArray)
        if (top.submenu && [top.submenu indexOfItemWithTarget:nil andAction:@selector(performMiniaturize:)] >= 0)
            windows = top.submenu;
    NSApp.mainMenu = bar;
    NSApp.windowsMenu = windows;
    NSApp.servicesMenu = services;
}

// Detached menus have no first responder and never use NSApp's menu bar.
// Exercise the actual target, modifier mask and key equivalent. Native
// responder actions (including quit and hide) must never be sent in tests.
static BOOL test_menu_choose(NSMenuItem *item) {
    if (!item.enabled || item.action != @selector(choose:) || !item.target) return NO;
    [(NshMenuTarget *)item.target choose:item];
    return YES;
}

static BOOL test_menu_key(NSMenu *menu, NSString *key, NSEventModifierFlags mods, BOOL editing) {
    for (NSMenuItem *item in menu.itemArray) {
        if (!item.enabled) continue;
        if (item.submenu && test_menu_key(item.submenu,key,mods,editing)) return YES;
        if (editing && [item.representedObject[@"skipEditing"] boolValue]) continue;
        if (item.keyEquivalentModifierMask == mods && [item.keyEquivalent isEqual:key] && test_menu_choose(item)) return YES;
    }
    return NO;
}

bool macos_menu_key(void *owner, uint8_t key, uint8_t mods, bool editing) {
    NshMenus *session = (__bridge NshMenus *)owner;
    return session.offscreen && test_menu_key(session.bar,menu_equivalent(key),menu_modifiers(mods),editing);
}

static bool test_menu_item(NSMenu *menu, NSDictionary *test, bool choose) {
    NSArray *path = test[@"path"];
    if (![path isKindOfClass:NSArray.class] || !path.count) return false;
    NSMenuItem *item = nil;
    for (id component in path) {
        if ([component isKindOfClass:NSString.class]) item = [menu itemWithTitle:component];
        else if ([component isKindOfClass:NSNumber.class] && [component unsignedIntegerValue] < menu.numberOfItems)
            item = [menu itemAtIndex:[component integerValue]];
        else return false;
        if (!item || (choose && !item.enabled)) return false;
        menu = item.submenu;
    }
    if (test[@"disabled"] && [test[@"disabled"] boolValue] == item.enabled) return false;
    if (test[@"checked"] && [test[@"checked"] boolValue] != (item.state == NSControlStateValueOn)) return false;
    if (test[@"separator"] && [test[@"separator"] boolValue] != item.isSeparatorItem) return false;
    if (test[@"role"] && (!menu_role(test[@"role"]) || menu_role(test[@"role"]) != item.action || item.target)) return false;
    if (test[@"key"] && ![test[@"key"] isEqual:item.keyEquivalent]) return false;
    if (test[@"mods"] && [test[@"mods"] intValue] != modifier_bits(item.keyEquivalentModifierMask)) return false;
    if (test[@"icon"] && [test[@"icon"] boolValue] != (item.image != nil)) return false;
    return !choose || test_menu_choose(item);
}

bool macos_test_menu(void *owner, uint32_t root, const uint8_t *bytes, size_t len, bool choose) {
    NshMenus *session = (__bridge NshMenus *)owner;
    if (!session.offscreen) return false;
    NSDictionary *test = alert_json(bytes,len);
    if (test[@"performed"]) return !choose && session.performed && session.performed == menu_role(test[@"performed"]);
    BOOL popup = [test[@"popup"] isEqual:@YES];
    NSMenu *menu = popup ? session.popup : session.bar;
    if (popup && menu) {
        NSWindow *window = session.popupTarget.window;
        if (window.visible || window.keyWindow || ![window.contentView isKindOfClass:NshHostView.class] ||
            ((NshHostView *)window.contentView).nodeId != root) return false;
    }
    if (popup && [test[@"dismiss"] isEqual:@YES] && menu && choose) {
        end_popup(session,YES);
        return true;
    }
    if (popup && test[@"x"] && [test[@"x"] doubleValue] != session.location.x) return false;
    if (popup && test[@"y"] && [test[@"y"] doubleValue] != session.location.y) return false;
    if ([test[@"absent"] isEqual:@YES]) return !choose && !menu;
    if (!test_menu_item(menu,test,choose)) return false;
    if (popup && choose) end_popup(session,YES);
    return true;
}
