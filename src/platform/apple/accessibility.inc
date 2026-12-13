// AppKit does not expose a typed property for the AXInvalid attribute.
// Native input accessibility belongs to the field rather than its host.
@interface NshInputField : NSTextField
@property(nonatomic) BOOL invalid;
@end
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
@implementation NshInputField
+ (Class)cellClass { return NshInputCell.class; }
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
        case NshAxHeader: return NSAccessibilityHeadingRole;
        case NshAxTab: case NshAxRadio: return NSAccessibilityRadioButtonRole;
        case NshAxImage: return NSAccessibilityImageRole;
        case NshAxText: return NSAccessibilityStaticTextRole;
        case NshAxLink: return NSAccessibilityLinkRole;
        case NshAxCheckbox: case NshAxSwitch: return NSAccessibilityCheckBoxRole;
        case NshAxGroup: return NSAccessibilityGroupRole;
        default: return nil;
    }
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
    if (v.choice || v.slider || v.isSliderThumb || v.splitterAxis || is_dialog(v)) return;
    NSView *element = (NSView *)v.inputArea ?: v.textField ?: (NSView *)v.editor ?: v;
    const BOOL enabled = !v.disabled && !(access.state & NshAxDisabled);
    if (element != v) {
        if (v.textField) {
            NshInputField *field = (NshInputField *)v.textField;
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
        v.accessibilitySubrole = role == NshAxTab ? NSAccessibilityTabButtonSubrole :
            role == NshAxSwitch ? NSAccessibilitySwitchSubrole : nil;
        v.accessibilityElement = role != NshAxAuto && !access.hidden;
    }
    v.accessibilityEnabled = enabled;
    v.accessibilitySelected = (access.state & NshAxSelected) != 0;
    v.accessibilityExpanded = (access.state & NshAxExpanded) != 0;
    if (role == NshAxLink) v.accessibilityValue = access.state & NshAxCurrent ? @"page" : nil;
    else if (role == NshAxTab) v.accessibilityValue = @(v.isAccessibilitySelected);
    else if (role == NshAxCheckbox || role == NshAxSwitch || role == NshAxRadio)
        v.accessibilityValue = access.state & NshAxMixed ? @2 : @((access.state & NshAxChecked) != 0);
    else if (old.role != access.role) v.accessibilityValue = nil;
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
        @"selected":@(element.isAccessibilitySelected), @"expanded":@(element.isAccessibilityExpanded),
        @"invalid":@(((NshInputField *)v.textField).invalid), @"value":element.accessibilityValue ?: NSNull.null
    };
    for (NSString *key in expected) if (![actual[key] isEqual:expected[key]]) {
        fprintf(stderr,"[test] %s expected %s, got %s\n",key.UTF8String,
                [expected[key] description].UTF8String,[actual[key] description].UTF8String);
        return false;
    }
    return true;
}
