// AppKit does not expose a typed property for the AXInvalid attribute.
// Native input accessibility belongs to the field rather than its host.
static BOOL ax_offers(NshHostView *, NSString *);
static BOOL ax_send(NshHostView *, NSString *);
@interface NshInputField : NSTextField
@property(nonatomic) BOOL invalid;
@end
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
@implementation NshInputField
NSH_FIELD_FOCUS
#undef NSH_FIELD_FOCUS
NSH_CONFIRM_ACTIONS
#undef NSH_CONFIRM_ACTIONS
+ (Class)cellClass { return NshInputCell.class; }
- (void)mouseDown:(NSEvent *)event {
    [super mouseDown:event];
    // A click opens the list. Merely focusing the editable field does not.
    if (![self.superview isKindOfClass:NshHostView.class]) return;
    NshHostView *host = (NshHostView *)self.superview;
    NshMacSurface *surface = host.surfacePtr;
    if (surface && !surface->offscreen && host.access.role == NshAxCombobox && host.listenPress &&
        self.enabled && self.window.isKeyWindow && surface->on_press)
        surface->on_press(surface->userdata,&(NshPress){.id=host.nodeId});
}
- (NshHostView *)spinHost {
    if (![self.superview isKindOfClass:NshHostView.class]) return nil;
    NshHostView *v = (NshHostView *)self.superview;
    return v.access.role == NshAxSpinbutton ? v : nil;
}
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
    if (selector == @selector(accessibilityPerformConfirm)) return input_confirm(self, NO);
    if (selector == @selector(accessibilityPerformIncrement)) return ax_offers(self.spinHost,@"increment");
    if (selector == @selector(accessibilityPerformDecrement)) return ax_offers(self.spinHost,@"decrement");
    return [super isAccessibilitySelectorAllowed:selector];
}
- (BOOL)accessibilityPerformIncrement { return ax_send(self.spinHost,@"increment"); }
- (BOOL)accessibilityPerformDecrement { return ax_send(self.spinHost,@"decrement"); }
- (NSArray *)accessibilityAttributeNames {
    NSArray *names = [super accessibilityAttributeNames];
    return self.invalid ? [names arrayByAddingObject:@"AXInvalid"] : names;
}
- (id)accessibilityAttributeValue:(NSString *)name {
    if ([name isEqual:@"AXInvalid"]) return self.invalid ? @"true" : @"false";
    return [super accessibilityAttributeValue:name];
}
@end
#pragma clang diagnostic pop

static NSString *ax_role(uint8_t role) {
    switch (role) {
        case NshAxButton: return NSAccessibilityButtonRole;
        // Match nsh's AX name without dereferencing a macOS 26 weak import.
        case NshAxHeader: return @"AXHeading";
        case NshAxTab: case NshAxRadio: return NSAccessibilityRadioButtonRole;
        case NshAxImage: return NSAccessibilityImageRole;
        case NshAxText: return NSAccessibilityStaticTextRole;
        case NshAxLink: return NSAccessibilityLinkRole;
        case NshAxCheckbox: case NshAxSwitch: return NSAccessibilityCheckBoxRole;
        case NshAxListbox: case NshAxTree: return NSAccessibilityListRole;
        case NshAxTreeitem: case NshAxOption: return NSAccessibilityStaticTextRole;
        case NshAxMenuitem: case NshAxMenuitemcheckbox: case NshAxMenuitemradio: return NSAccessibilityMenuItemRole;
        case NshAxMenu: return NSAccessibilityMenuRole;
        case NshAxTextbox: return NSAccessibilityTextFieldRole;
        case NshAxToolbar: return NSAccessibilityToolbarRole;
        case NshAxRadiogroup: return NSAccessibilityRadioGroupRole;
        case NshAxTablist: return NSAccessibilityTabGroupRole;
        case NshAxSlider: case NshAxAdjustable: return NSAccessibilitySliderRole;
        case NshAxCombobox: return NSAccessibilityComboBoxRole;
        case NshAxSpinbutton: return NSAccessibilityIncrementorRole;
        case NshAxProgressbar: return NSAccessibilityProgressIndicatorRole;
        case NshAxTable: case NshAxGrid: return NSAccessibilityTableRole;
        case NshAxRow: return NSAccessibilityRowRole;
        case NshAxColumnheader: case NshAxCell: return NSAccessibilityCellRole;
        case NshAxNavigation: case NshAxRegion: case NshAxDialog: case NshAxAlertdialog:
        case NshAxTabpanel: case NshAxStatus: case NshAxAlert: case NshAxRowgroup: case NshAxGroup: return NSAccessibilityGroupRole;
        default: return nil;
    }
}

static NSString *ax_subrole(uint8_t role) {
    switch (role) {
        case NshAxTab: return NSAccessibilityTabButtonSubrole;
        case NshAxSwitch: return NSAccessibilitySwitchSubrole;
        case NshAxRegion: return @"AXLandmarkRegion";
        case NshAxNavigation: return @"AXLandmarkNavigation";
        case NshAxDialog: return @"AXApplicationDialog";
        case NshAxAlertdialog: return @"AXApplicationAlertDialog";
        case NshAxTabpanel: return @"AXTabPanel";
        case NshAxAlert: return @"AXApplicationAlert";
        case NshAxStatus: return @"AXApplicationStatus";
        default: return nil;
    }
}

static BOOL ax_offers(NshHostView *v, NSString *name) {
    if (!v.surfacePtr || v.disabled || v.access.state & NshAxDisabled || v.access.hidden) return NO;
    for (NSDictionary *item in v.axActions) if ([item[@"name"] isEqual:name]) return YES;
    return NO;
}

static BOOL ax_send(NshHostView *v, NSString *name) {
    if (!ax_offers(v,name)) return NO;
    send_input_event(v,NshAxAction,@{@"actionName":name});
    return YES;
}

static void ax_apply_value(NshHostView *v) {
    NSDictionary *value = v.axValue;
    v.accessibilityMinValue = value[@"min"];
    v.accessibilityMaxValue = value[@"max"];
    v.accessibilityValue = value[@"now"] ?: value[@"text"];
    v.accessibilityValueDescription = value[@"text"];
    if (v.textField && (v.access.role == NshAxCombobox || v.access.role == NshAxSpinbutton)) {
        v.textField.accessibilityValueDescription = value[@"text"];
        if (v.access.role == NshAxSpinbutton) {
            v.textField.accessibilityMinValue = value[@"min"];
            v.textField.accessibilityMaxValue = value[@"max"];
        }
    }
}

// Variable-size values travel only when declared. Keep the action handler
// on the UI side weak and recheck the current declaration on invocation.
void macos_accessibility_data(NshMacSurface *s,uint32_t node,bool actions,const uint8_t *bytes,size_t len) {
    NshHostView *v = s->views[@(node)];
    if (!v) return;
    id raw = len ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:len] options:0 error:nil] : nil;
    if (!actions) {
        NSMutableDictionary *value = nil;
        if ([raw isKindOfClass:NSDictionary.class]) {
            value = [NSMutableDictionary dictionary];
            for (NSString *key in @[@"min",@"max",@"now"]) if ([raw[key] isKindOfClass:NSNumber.class]) value[key] = raw[key];
            if ([raw[@"text"] isKindOfClass:NSString.class]) value[@"text"] = raw[@"text"];
        }
        v.axValue = value;
        ax_apply_value(v);
        return;
    }
    NSMutableArray *items = [NSMutableArray array], *custom = [NSMutableArray array];
    if ([raw isKindOfClass:NSArray.class]) for (id item in raw) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *name = item[@"name"];
        if (![name isKindOfClass:NSString.class] || !name.length) continue;
        NSString *label = [item[@"label"] isKindOfClass:NSString.class] ? item[@"label"] : @"";
        [items addObject:@{@"name":name,@"label":label}];
        if ([name isEqual:@"activate"] || [name isEqual:@"increment"] || [name isEqual:@"decrement"]) continue;
        __weak NshHostView *weak = v;
        [custom addObject:[[NSAccessibilityCustomAction alloc] initWithName:label.length ? label : name
            handler:^BOOL { return ax_send(weak,name); }]];
    }
    v.axActions = items.count ? items : nil;
    v.accessibilityCustomActions = custom.count ? custom : nil;
}

static BOOL ax_folds(NshHostView *host) {
    if (host.tagKind == 1) return NO;
    switch (host.axRole) {
        case NshAxButton: case NshAxLink: case NshAxTab: case NshAxRadio: case NshAxCheckbox: case NshAxSwitch: return YES;
        default: return host.access.accessible == 1;
    }
}

// Query AppKit lazily. Setting accessibilityChildren explicitly would freeze
// the array across changes to the group, and across list cell reuse.
static void ax_controls(NSArray *children, NSMutableArray *result) {
    for (id child in children) {
        if ([child isKindOfClass:NshHostView.class]) {
            NshHostView *host = child;
            if (host.access.hidden || host.hidden) continue;
            if (host.axRole == NshAxText || host.axRole == NshAxImage || host.axRole == NshAxHeader) continue;
            if (host.axRole == NshAxGroup || (host.axRole == NshAxAuto && !host.isAccessibilityElement)) {
                ax_controls(host.accessibilityChildren, result);
                continue;
            }
        }
        [result addObject:child];
    }
}

// Only traverse descendants when a client asks for an unnamed control's
// label. Text changes and recycled rows then require no ancestor rebuild.
static void ax_collect_text(NSView *view,NSMutableArray *result) {
    for (NSView *child in view.subviews) {
        if (child.hidden || child.isAccessibilityHidden) continue;
        if ([child isKindOfClass:NshHostView.class]) {
            NshHostView *host = (NshHostView *)child;
            if (host.listenPress || host.textField || host.editor || host.choice || host.slider ||
                host.axRole == NshAxButton || host.axRole == NshAxCheckbox || host.axRole == NshAxSwitch || host.axRole == NshAxRadio ||
                host.axRole == NshAxTab || host.axRole == NshAxLink) continue;
            if (host.axText.length) { [result addObject:host.axText]; continue; }
        }
        ax_collect_text(child,result);
    }
}

static void apply_access(NshHostView *v,NshAccessibility access) {
    const NshAccessibility old = v.access;
    v.access = access;
    if (old.hidden != access.hidden) v.accessibilityHidden = access.hidden;
    // Existing composite controls supply their own roles and values.
    if ((v.choice && v.choice < 30) || v.slider || v.isSliderThumb || v.splitterAxis || is_dialog(v)) return;
    NSView *element = (NSView *)v.inputArea ?: v.textField ?: (NSView *)v.editor ?: v;
    const BOOL enabled = !v.disabled && !(access.state & NshAxDisabled);
    if (element != v) {
        if (v.textField) {
            NshInputField *field = (NshInputField *)v.textField;
            BOOL custom = access.role == NshAxCombobox || access.role == NshAxSpinbutton;
            if (custom || old.role == NshAxCombobox || old.role == NshAxSpinbutton) {
                field.accessibilityRole = custom ? ax_role(access.role) : NSAccessibilityTextFieldRole;
                field.accessibilityExpanded = (access.state & NshAxExpanded) != 0;
                field.accessibilityValueDescription = custom ? v.axValue[@"text"] : nil;
                if (access.role == NshAxSpinbutton || old.role == NshAxSpinbutton) {
                    field.accessibilityMinValue = access.role == NshAxSpinbutton ? v.axValue[@"min"] : nil;
                    field.accessibilityMaxValue = access.role == NshAxSpinbutton ? v.axValue[@"max"] : nil;
                }
            }
            BOOL invalid = (access.state & NshAxInvalid) != 0;
            if (field.invalid != invalid) {
                field.invalid = invalid;
                if (!v.surfacePtr->offscreen) NSAccessibilityPostNotification(field,@"AXInvalidStatusChanged");
            }
        }
        element.accessibilityEnabled = enabled;
        return;
    }
    uint8_t role = access.role;
    if (!role && v.tagKind == 1 && !v.richView) role = NshAxText;
    if (!role && v.tagKind == 4 && v.accessibilityLabel.length) role = NshAxImage;
    if (!role && access.accessible != 2) {
        if (v.listenPress || window_control(v)) role = NshAxButton;
        else if (access.accessible == 1 || v.listenContext) role = NshAxGroup;
    }
    if (!role && !old.role && !old.state && !access.state && !old.hidden && !access.hidden && !v.axRole) return;
    if (v.axRole != role || old.hidden != access.hidden) {
        v.axRole = role;
        v.accessibilityRole = ax_role(role);
        v.accessibilitySubrole = ax_subrole(role);
        v.accessibilityElement = role != NshAxAuto && !access.hidden;
    }
    v.accessibilityEnabled = enabled;
    if ((role == NshAxTreeitem || old.role == NshAxTreeitem) && (old.role != role || old.level != access.level))
        v.accessibilityDisclosureLevel = role == NshAxTreeitem && access.level ? access.level-1 : 0;
    v.accessibilitySelected = (access.state & NshAxSelected) != 0;
    v.accessibilityExpanded = (access.state & NshAxExpanded) != 0;
    if (v.axValue) ax_apply_value(v);
    else if (role == NshAxButton && (access.details & 32)) v.accessibilityValue = @((access.details & 16) != 0);
    else if (role == NshAxLink) v.accessibilityValue = access.state & NshAxCurrent ? @"page" : nil;
    else if (role == NshAxTab) v.accessibilityValue = @(v.isAccessibilitySelected);
    else if (role == NshAxCheckbox || role == NshAxSwitch || role == NshAxRadio)
        v.accessibilityValue = access.state & NshAxMixed ? @2 : @((access.state & NshAxChecked) != 0);
    else if (old.role != access.role) v.accessibilityValue = nil;
}

bool macos_test_accessibility_action(NshMacSurface *s,uint32_t node,const uint8_t *bytes,size_t len) {
    if (!s || !s->offscreen) return false;
    NshHostView *v = s->views[@(node)];
    NSString *name = alert_json(bytes,len)[@"actionName"];
    if (!v || !v.window || v.window.visible || v.window.keyWindow || ![name isKindOfClass:NSString.class]) return false;
    if ([name isEqual:@"activate"]) return [v accessibilityPerformPress];
    NSView *control = v.access.role == NshAxSpinbutton && v.textField ? (NSView *)v.textField : v;
    if ([name isEqual:@"increment"]) return [control accessibilityPerformIncrement];
    if ([name isEqual:@"decrement"]) return [control accessibilityPerformDecrement];
    return ax_send(v,name);
}

size_t macos_test_accessibility_data(NshMacSurface *s,uint32_t node,bool actions,uint8_t *buf,size_t len) {
    if (!s || !s->offscreen) return SIZE_MAX;
    NshHostView *v = s->views[@(node)];
    if (!v || !v.window || v.window.visible || v.window.keyWindow) return SIZE_MAX;
    NSMutableArray *parts = [NSMutableArray array];
    if (actions) {
        for (NSDictionary *action in v.axActions) {
            NSString *label = action[@"label"], *name = action[@"name"];
            [parts addObject:label.length ? [NSString stringWithFormat:@"%@:%@",name,label] : name];
        }
    } else if ((v.choice == 19 || v.choice == 20) && [v.accessibilityValue isKindOfClass:NSString.class]) {
        [parts addObject:[NSString stringWithFormat:@"text=%@",v.accessibilityValue]];
    } else if (v.isSliderThumb) {
        [parts addObject:[NSString stringWithFormat:@"min=%@ max=%@ now=%@ text=%@",
            v.accessibilityMinValue,v.accessibilityMaxValue,v.accessibilityValue,v.accessibilityValueDescription]];
    } else {
        for (NSString *key in @[@"min",@"max",@"now",@"text"]) {
            if (v.axValue[key]) [parts addObject:[NSString stringWithFormat:@"%@=%@",key,v.axValue[key]]];
        }
    }
    NSData *bytes = [[parts componentsJoinedByString:actions ? @", " : @" "] dataUsingEncoding:NSUTF8StringEncoding];
    if (bytes.length <= len && bytes.length) memcpy(buf,bytes.bytes,bytes.length);
    return bytes.length;
}

bool macos_test_show_menu(NshMacSurface *s, uint32_t id) {
    if (!s || !s->offscreen) return false;
    NshHostView *v = s->views[@(id)];
    if (!v.window || v.window.visible || v.window.keyWindow || NSApp.active || NSApp.keyWindow) return false;
    return [v accessibilityPerformShowMenu];
}

bool macos_test_accessibility(NshMacSurface *s,uint32_t id,const uint8_t *bytes,size_t len) {
    if (!s || !s->offscreen) return false;
    NshHostView *v = s->views[@(id)];
    if (!v || !v.window || v.window.visible || v.window.keyWindow) return false;
    NSDictionary *expected = alert_json(bytes,len);
    if (!expected.count) return false;
    NSView *element = (NSView *)v.inputArea ?: v.textField ?: (NSView *)v.editor ?: v;
    BOOL hidden = NO;
    for (NSView *p = element; p; p = p.superview) if (p.isAccessibilityHidden) { hidden = YES; break; }
    NSArray *children = expected[@"children"] ? element.accessibilityChildren : nil;
    NSDictionary *actual = @{
        @"showMenu":@([v isAccessibilitySelectorAllowed:@selector(accessibilityPerformShowMenu)]),
        @"children":@(children.count), @"focusable":@(element.acceptsFirstResponder),
        @"role":element.accessibilityRole ?: @"", @"subrole":element.accessibilitySubrole ?: @"",
        @"label":element.accessibilityLabel ?: @"", @"description":element.accessibilityHelp ?: @"",
        @"element":@(element.isAccessibilityElement), @"hidden":@(hidden), @"enabled":@(element.isAccessibilityEnabled),
        @"disclosureLevel":@(element.accessibilityDisclosureLevel),
        @"selected":@(element.isAccessibilitySelected), @"expanded":@(element.isAccessibilityExpanded),
        @"min":element.accessibilityMinValue ?: NSNull.null, @"max":element.accessibilityMaxValue ?: NSNull.null,
        @"invalid":@(((NshInputField *)v.textField).invalid), @"value":element.accessibilityValue ?: NSNull.null
    };
    for (NSString *key in expected) if (![actual[key] isEqual:expected[key]]) {
        fprintf(stderr,"[test] %s expected %s, got %s\n",key.UTF8String,
                [expected[key] description].UTF8String,[actual[key] description].UTF8String);
        return false;
    }
    return true;
}
