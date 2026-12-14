// AppKit owns presentation and responder-chain actions. Only a generation,
// request id and numeric tag travel back to the engine.
extern void nsh_menu_chosen(const NshMacRequest *ctx, uint32_t tag);

// Keep the macOS 27 selector available to clients built with older SDKs.
@protocol NshMenuImageVisibility <NSObject>
- (void)setPreferredImageVisibility:(NSInteger)visibility;
@end

@interface NshMenuTarget : NSObject <NSMenuItemValidation>
@property(nonatomic) NshMacRequest request;
@property(nonatomic, weak) NSWindow *window;
@property(nonatomic) BOOL live, popup;
@property(nonatomic,strong) NSDictionary *texts;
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
@property(nonatomic,strong) NSDictionary *texts;
@property(nonatomic, strong) NSMenu *bar, *original, *windows, *services;
@property(nonatomic, strong) NshMenuTarget *target, *popupTarget;
@property(nonatomic, strong) NSMenu *popup;
@property(nonatomic) NSPoint location;
@property(nonatomic) SEL performed;
@property(nonatomic,weak) NSMenu *standard;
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

static NSString *menu_app_name(void) {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?:
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: NSProcessInfo.processInfo.processName;
}

extern const uint8_t *nsh_menu_catalog(size_t *len);

// Decode the shared NSH catalog once on the main thread. Only the selected
// dictionary is kept per desktop session.
static NSDictionary *menu_catalog(void) {
    static NSDictionary *catalog;
    if (!catalog) {
        size_t len;
        const uint8_t *bytes = nsh_menu_catalog(&len);
        NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:len freeWhenDone:NO];
        catalog = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    }
    return catalog;
}

static NSDictionary *menu_texts(NSString *locale) {
    NSDictionary *catalog = menu_catalog();
    NSString *tag = [[locale stringByReplacingOccurrencesOfString:@"_" withString:@"-"] lowercaseString];
    NSString *language = [tag componentsSeparatedByString:@"-"].firstObject;
    if ([tag isEqual:@"zh-tw"] || [tag isEqual:@"zh-hk"] || [tag isEqual:@"zh-mo"] ||
        [tag isEqual:@"zh-hant"] || [tag hasPrefix:@"zh-hant-"]) return catalog[@"zh-Hant"];
    return language.length ? (catalog[language] ?: catalog[@"en"]) : catalog[@"en"];
}

static NSDictionary *default_texts(void) {
    return menu_texts([NSLocale.currentLocale.localeIdentifier componentsSeparatedByString:@"@"].firstObject);
}

static NSString *role_label(NSString *role, NSDictionary *texts) {
    if (!role) return @"";
    static NSDictionary *keys;
    if (!keys) keys = @{@"about":@"About App", @"hide":@"Hide App", @"quit":@"Quit App",
        @"hideOthers":@"Hide Others", @"showAll":@"Show All", @"selectAll":@"Select All",
        @"toggleFullScreen":@"Enter Full Screen"};
    NSString *key = keys[role] ?: role.capitalizedString;
    NSString *title = texts[key] ?: menu_catalog()[@"en"][key] ?: key;
    return [title containsString:@"%{app}"] ?
        [title stringByReplacingOccurrencesOfString:@"%{app}" withString:menu_app_name()] : title;
}

static void relabel_menu(NSMenu *menu, NSDictionary *texts) {
    for (NSMenuItem *item in menu.itemArray) {
        NSDictionary *row = item.representedObject;
        if (![row isKindOfClass:NSDictionary.class]) continue; // AppKit-owned items, including Services
        if (row[@"role"] && !row[@"label"]) item.title = role_label(row[@"role"],texts);
        if (row[@"standardTitle"]) item.submenu.title = item.title = texts[row[@"standardTitle"]];
        if (item.submenu) relabel_menu(item.submenu,texts);
    }
}

static __weak NSMenu *standalone_bar;
static void relabel_tray(NshShell *shell, NSDictionary *texts);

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
        for (NSString *field in @[@"role",@"label",@"symbol",@"subtitle"])
            if (row[field] && ![row[field] isKindOfClass:NSString.class]) return nil;
        for (NSString *field in @[@"tag",@"checked",@"disabled",@"stroke",@"skipEditing",@"separator"])
            if (row[field] && ![row[field] isKindOfClass:NSNumber.class]) return nil;
        if ([row[@"separator"] boolValue]) { [menu addItem:NSMenuItem.separatorItem]; continue; }
        NSString *role = row[@"role"];
        NSString *label = row[@"label"] ?: role_label(role,target.texts);
        uint16_t stroke = [row[@"stroke"] unsignedShortValue];
        BOOL enabled = ![row[@"disabled"] boolValue];
        SEL action = role ? menu_role(role) : row[@"tag"] ? @selector(choose:) : NULL;
        if (!enabled) action = @selector(nshDisabledMenuItem:);
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:label action:action keyEquivalent:menu_equivalent(stroke & 255)];
        item.keyEquivalentModifierMask = menu_modifiers(stroke >> 8);
        item.state = [row[@"checked"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
        if (@available(macOS 14.4, *)) item.subtitle = row[@"subtitle"];
        item.representedObject = row;
        if (action == @selector(choose:)) {
            item.tag = [row[@"tag"] integerValue];
            item.target = target;
        }
        if (row[@"symbol"]) {
            if (@available(macOS 11.0, *)) item.image = [NSImage imageWithSystemSymbolName:row[@"symbol"] accessibilityDescription:nil];
        }
        if (!item.image && row[@"icon"]) item.image = menu_image(row[@"icon"],batch);
        // From macOS 27 AppKit can hide even an explicitly supplied symbol.
        if (item.image && [item respondsToSelector:@selector(setPreferredImageVisibility:)])
            [(id<NshMenuImageVisibility>)item setPreferredImageVisibility:1]; // NSMenuItemImageVisibilityVisible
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

// Use the same role items for the standalone bar and missing app menus.
// Their nil target lets AppKit resolve each action on the responder chain.
static NSMenu *insert_group(NSMenu *bar, NSInteger index, NSString *keyTitle, NSDictionary *texts, NSArray *roles) {
    NSString *title = keyTitle ? texts[keyTitle] : menu_app_name();
    static NSDictionary *keys;
    if (!keys) keys = @{@"hide":@"h", @"hideOthers":@"h", @"quit":@"q", @"undo":@"z", @"redo":@"z",
                        @"cut":@"x", @"copy":@"c", @"paste":@"v", @"selectAll":@"a",
                        @"minimize":@"m", @"toggleFullScreen":@"f", @"close":@"w"};
    NSMenu *group = [[NSMenu alloc] initWithTitle:title];
    group.autoenablesItems = bar.autoenablesItems;
    for (NSString *role in roles) {
        if (!role.length) { [group addItem:NSMenuItem.separatorItem]; continue; }
        NSString *key = keys[role];
        NSMenuItem *item = [group addItemWithTitle:role_label(role,texts) action:menu_role(role) keyEquivalent:key ?: @""];
        NSEventModifierFlags mods = key ? NSEventModifierFlagCommand : 0;
        if ([role isEqual:@"hideOthers"]) mods |= NSEventModifierFlagOption;
        if ([role isEqual:@"redo"]) mods |= NSEventModifierFlagShift;
        if ([role isEqual:@"toggleFullScreen"]) mods |= NSEventModifierFlagControl;
        item.keyEquivalentModifierMask = mods;
        item.representedObject = @{@"role":role};
    }
    NSMenuItem *holder = [bar insertItemWithTitle:title action:NULL keyEquivalent:@"" atIndex:index];
    holder.submenu = group;
    holder.representedObject = keyTitle ? @{@"standardTitle":keyTitle} : @{};
    return group;
}

enum { MenuApp = 1, MenuQuit = 2, MenuEdit = 4, MenuWindow = 8, MenuFullScreen = 16 };

static unsigned menu_group(NSString *role) {
    if (!role) return 0;
    static NSDictionary *groups;
    if (!groups) groups = @{
        @"about":@(MenuApp), @"hide":@(MenuApp), @"hideOthers":@(MenuApp), @"showAll":@(MenuApp),
        @"quit":@(MenuQuit), @"undo":@(MenuEdit), @"redo":@(MenuEdit), @"cut":@(MenuEdit),
        @"copy":@(MenuEdit), @"paste":@(MenuEdit), @"selectAll":@(MenuEdit),
        @"close":@(MenuWindow), @"minimize":@(MenuWindow), @"zoom":@(MenuWindow),
        @"toggleFullScreen":@(MenuFullScreen)
    };
    return [groups[role] unsignedIntValue];
}

static unsigned group_mask(NSMenu *menu) {
    unsigned mask = 0;
    for (NSMenuItem *item in menu.itemArray)
        mask |= item.submenu ? group_mask(item.submenu) : menu_group(item.representedObject[@"role"]);
    return mask;
}

// Remove displaced roles without renumbering the app's callback tags.
static void move_app_roles(NSMenu *menu, BOOL top) {
    BOOL separated = YES;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) move_app_roles(item.submenu, NO);
        if ((menu_group(item.representedObject[@"role"]) & (MenuApp | MenuQuit)) ||
            (separated && item.isSeparatorItem) || (top && item.submenu && !item.submenu.numberOfItems))
            [menu removeItem:item];
        else separated = item.isSeparatorItem;
    }
    if (menu.itemArray.lastObject.isSeparatorItem) [menu removeItemAtIndex:menu.numberOfItems - 1];
}

static NSMenu *add_services(NSMenu *app) {
    NSString *title = [[NSBundle bundleForClass:NSMenu.class] localizedStringForKey:@"Services"
        value:@"Services" table:@"Services"];
    for (NSMenuItem *item in app.itemArray)
        if (item.submenu && [item.title isEqual:title]) return item.submenu;
    NSInteger at = [app indexOfItemWithTarget:nil andAction:@selector(hide:)];
    if (at < 0) at = [app indexOfItemWithTarget:nil andAction:@selector(terminate:)];
    if (at < 0) at = app.numberOfItems;
    if (at && ![app itemAtIndex:at-1].isSeparatorItem)
        [app insertItem:NSMenuItem.separatorItem atIndex:at++];
    NSMenu *services = [[NSMenu alloc] initWithTitle:title];
    [app insertItemWithTitle:title action:NULL keyEquivalent:@"" atIndex:at].submenu = services;
    if (++at < app.numberOfItems) [app insertItem:NSMenuItem.separatorItem atIndex:at];
    return services;
}

static BOOL edit_title(NSString *title) {
    static NSMutableSet *titles;
    if (!titles) {
        titles = [NSMutableSet set];
        for (NSDictionary *texts in menu_catalog().allValues) {
            [titles addObject:[texts[@"Edit"] lowercaseString]];
            if (texts[@"Windows Edit"]) [titles addObject:[texts[@"Windows Edit"] lowercaseString]];
        }
    }
    NSString *plain = [[title stringByReplacingOccurrencesOfString:@"&" withString:@""]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [titles containsObject:plain.lowercaseString];
}

static void complete_bar(NSMenu *bar, NSDictionary *texts, NSMenu **windows, NSMenu **services) {
    NSMenu *app = bar.itemArray.firstObject.submenu;
    if (!(group_mask(app) & MenuApp)) {
        move_app_roles(bar, YES);
        app = insert_group(bar, 0, nil, texts,
            @[@"about", @"", @"hide", @"hideOthers", @"showAll", @"", @"quit"]);
    }
    *services = add_services(app);
    BOOL edit = NO;
    NSMenu *fullScreen = nil;
    for (NSMenuItem *top in bar.itemArray) {
        unsigned mask = top.submenu ? group_mask(top.submenu) : menu_group(top.representedObject[@"role"]);
        if ((mask & MenuEdit) || (top.submenu && edit_title(top.title))) edit = YES;
        if (!*windows && (mask & MenuWindow)) *windows = top.submenu;
        if (!fullScreen && (mask & MenuFullScreen)) fullScreen = top.submenu;
    }
    if (!edit) insert_group(bar, MIN(2,bar.numberOfItems), @"Edit", texts,
        @[@"undo", @"redo", @"", @"cut", @"copy", @"paste", @"selectAll"]);
    if (!*windows) *windows = fullScreen ?: insert_group(bar, bar.numberOfItems, @"Window", texts,
        @[@"minimize", @"zoom", @"toggleFullScreen", @"", @"close"]);
}

static NSMenu *standard_bar(BOOL offscreen, NSDictionary *texts) {
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];
    bar.autoenablesItems = !offscreen;
    NSMenu *windows = nil, *services = nil;
    complete_bar(bar, texts, &windows, &services);
    if (!offscreen) {
        standalone_bar = bar;
        NSApp.mainMenu = bar;
        NSApp.windowsMenu = windows;
        NSApp.servicesMenu = services;
    }
    return bar;
}

static void install_standard_menus(void) {
    if (!NSApp.mainMenu) standard_bar(NO,default_texts());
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
    if (session.standard) relabel_menu(session.standard,default_texts());
}

void macos_set_menu(void **owner, NshMacSurface *s, uint8_t kind, const uint8_t *bytes, size_t len, const NshMacRequest *ctx, const void *batch) {
    NshMenus *session = (__bridge NshMenus *)*owner;
    if (!session) {
        session = [NshMenus new];
        session.offscreen = s->offscreen;
        session.texts = default_texts();
        if (!s->offscreen && !s->childClose) session.standard = standalone_bar;
        s->menus = session;
        *owner = (__bridge_retained void *)session;
    }
    if (kind == 3) {
        NSDictionary *texts = menu_texts([[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding]);
        if (texts != session.texts) {
            session.texts = texts;
            relabel_menu(session.bar,texts);
            relabel_menu(session.popup,texts);
            relabel_menu(session.standard,texts);
            relabel_tray(s->shell,texts);
        }
        return;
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
    target.texts = session.texts;
    target.live = YES;
    target.window = s->window;
    if (kind == 1) {
        present_popup(session,s,[rows isKindOfClass:NSDictionary.class] ? rows : nil,target,batch);
        return;
    }
    NSMenu *bar = build_menu(rows, @"", target, s->offscreen, 0, batch);
    if (!bar) return;
    NSMenu *windows = nil, *services = nil;
    if (bar.numberOfItems) complete_bar(bar,session.texts,&windows,&services);
    if (!s->offscreen && !session.bar) {
        session.original = NSApp.mainMenu;
        session.windows = NSApp.windowsMenu;
        session.services = NSApp.servicesMenu;
    }
    session.target.live = NO;
    session.target = target;
    session.bar = bar;
    if (s->offscreen) return;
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
    if (![path isKindOfClass:NSArray.class]) return false;
    if (!path.count) return menu && !choose && test[@"count"] && [test[@"count"] integerValue] == menu.numberOfItems;
    NSMenuItem *item = nil;
    for (id component in path) {
        if ([component isKindOfClass:NSString.class]) item = [menu itemWithTitle:component];
        else if ([component isKindOfClass:NSNumber.class] && [component unsignedIntegerValue] < menu.numberOfItems)
            item = [menu itemAtIndex:[component integerValue]];
        else return false;
        if (!item || (choose && !item.enabled)) return false;
        menu = item.submenu;
    }
    if (test[@"count"] && (!menu || [test[@"count"] integerValue] != menu.numberOfItems)) return false;
    if (test[@"disabled"] && [test[@"disabled"] boolValue] == item.enabled) return false;
    if (test[@"subtitle"]) {
        if (@available(macOS 14.4, *)) {
            if (![test[@"subtitle"] isEqual:item.subtitle]) return false;
        }
    }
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
    if (session && !session.offscreen) return false;
    NSDictionary *test = alert_json(bytes,len);
    if ([test[@"standard"] isEqual:@YES]) return !choose && !session.bar && test_menu_item(standard_bar(YES,session.texts ?: default_texts()),test,NO);
    if (!session) return false;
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
