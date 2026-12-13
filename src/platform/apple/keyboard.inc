// Focused key notifications share the application shortcut monitor. Do
// not touch the Engine on a window with no raw keyboard subscription.
extern void nsh_macos_key_transition(void *,const NshKeyTransition *);

void macos_key_listeners(NshMacSurface *s,uint32_t node,uint8_t mask) {
    NshHostView *v = s->views[@(node)];
    if (!v || v.keyEvents == mask) return;
    if (!v.keyEvents && !v.keyCapture) s->keyObservers++;
    if (!mask && !v.keyCapture) s->keyObservers--;
    v.keyEvents = mask;
    macos_set_key_handler(s,s->on_key);
}

extern bool nsh_macos_key_matches(uint8_t,uint8_t,const uint16_t *,size_t);

void macos_capture_keys(NshMacSurface *s,uint32_t node,uint8_t mode,const uint16_t *keys,size_t count) {
    NshHostView *v = s->views[@(node)];
    if (!v || (!mode && !v.keyCapture)) return;
    if (!v.keyEvents && !v.keyCapture) s->keyObservers++;
    if (!mode && !v.keyEvents) s->keyObservers--;
    v.keyCapture=mode;
    v.capturedStrokes=count ? [NSData dataWithBytes:keys length:count*sizeof(*keys)] : nil;
    macos_set_key_handler(s,s->on_key);
}

static NshHostView *first_key_input(NSView *parent) {
    for (NSView *child in parent.subviews) {
        if (child.hidden) continue;
        if ([child isKindOfClass:NshHostView.class]) {
            NshHostView *v=(NshHostView *)child;
            if (v.disabled) continue;
            if (v.textField || v.inputArea) return v;
        }
        NshHostView *field=first_key_input(child);
        if (field) return field;
    }
    return nil;
}

static const char *special_key_code(uint16_t c) {
    switch (c) {
        case 10: return "IntlBackslash";
        case 24: return "Equal";
        case 27: return "Minus";
        case 30: return "BracketRight";
        case 33: return "BracketLeft";
        case 39: return "Quote";
        case 41: return "Semicolon";
        case 42: return "Backslash";
        case 43: return "Comma";
        case 44: return "Slash";
        case 47: return "Period";
        case 49: return "Space";
        case 50: return "Backquote";
        case 54: return "MetaRight";
        case 55: return "MetaLeft";
        case 56: return "ShiftLeft";
        case 57: return "CapsLock";
        case 58: return "AltLeft";
        case 59: return "ControlLeft";
        case 60: return "ShiftRight";
        case 61: return "AltRight";
        case 62: return "ControlRight";
        case 63: return "Fn";
        case 65: return "NumpadDecimal";
        case 67: return "NumpadMultiply";
        case 69: return "NumpadAdd";
        case 71: return "NumLock";
        case 75: return "NumpadDivide";
        case 76: return "NumpadEnter";
        case 78: return "NumpadSubtract";
        case 81: return "NumpadEqual";
        case 93: return "IntlYen";
        case 94: return "IntlRo";
        case 95: return "NumpadComma";
        case 102: return "Lang2";
        case 104: return "Lang1";
        case 114: return "Help";
        default: return "";
    }
}

static const char *modifier_key(uint16_t code, NSEventModifierFlags *flag) {
    switch (code) {
        case 54: case 55: *flag=NSEventModifierFlagCommand; return "Meta";
        case 56: case 60: *flag=NSEventModifierFlagShift; return "Shift";
        case 57: *flag=NSEventModifierFlagCapsLock; return "CapsLock";
        case 58: case 61: *flag=NSEventModifierFlagOption; return "Alt";
        case 59: case 62: *flag=NSEventModifierFlagControl; return "Control";
        case 63: *flag=NSEventModifierFlagFunction; return "Fn";
        default: return NULL;
    }
}

static BOOL key_names(NSEvent *event,NshKeyTransition *out) {
    static const char *const names[] = {"Enter","Escape","Tab","Backspace","Delete","Insert",
        "ArrowUp","ArrowDown","ArrowLeft","ArrowRight","Home","End","PageUp","PageDown"};
    uint16_t code = event.keyCode;
    const char *key = NULL;
    NSEventModifierFlags flag = 0;
    if (event.type==NSEventTypeFlagsChanged) {
        key=modifier_key(code,&flag);
        if (!key) return NO;
        out->up = !(event.modifierFlags & flag);
    } else {
        out->up = event.type==NSEventTypeKeyUp;
        out->repeat = !out->up && event.isARepeat;
    }
    strlcpy(out->code,special_key_code(code),sizeof(out->code));
    for (size_t i=0;i<sizeof(namedCodes)/sizeof(*namedCodes);++i) {
        if (code!=namedCodes[i]) continue;
        key=names[i];
        if (!out->code[0]) strlcpy(out->code,key,sizeof(out->code));
        break;
    }
    for (size_t i=0;i<sizeof(functionCodes)/sizeof(*functionCodes);++i) {
        if (code!=functionCodes[i]) continue;
        snprintf(out->code,sizeof(out->code),"F%zu",i+1);
        key=out->code;
        break;
    }
    if (code < sizeof(usKeys)) {
        char ch=usKeys[code];
        if (ch>='a' && ch<='z') snprintf(out->code,sizeof(out->code),"Key%c",ch-'a'+'A');
        if (ch>='0' && ch<='9') snprintf(out->code,sizeof(out->code),"Digit%c",ch);
    }
    if (code>=82 && code<=92 && code!=90)
        snprintf(out->code,sizeof(out->code),"Numpad%d",code-82-(code>90));
    if (code==76) key="Enter";
    if (code==49) key=" ";
    if (key) strlcpy(out->key,key,sizeof(out->key));
    else {
        NSString *text=event.characters;
        if (!text.length || [text characterAtIndex:0]<32) text=event.charactersIgnoringModifiers;
        unichar first=text.length ? [text characterAtIndex:0] : 0;
        if (first>=32 && first!=127 && !(first>=0xf700 && first<=0xf8ff))
            if (![text getCString:out->key maxLength:sizeof(out->key) encoding:NSUTF8StringEncoding])
                out->key[0]=0;
    }
    return YES;
}

static BOOL raw_key(NshMacSurface *s, NshHostView *root, NSView *focus, NSEvent *event, BOOL composing, NshKeyTransition *test, uint32_t *typed) {
    if (!s->keyObservers) return NO;
    if (!focus && (!event.window.firstResponder || event.window.firstResponder==event.window)) focus=root;
    if (focus==root) {
        for (NSView *child in root.subviews) {
            if (![child isKindOfClass:NshHostView.class]) continue;
            NshHostView *v=(NshHostView *)child;
            if (v.tagKind==5 || v.tagKind==10 || is_dialog(v)) continue;
            focus=v;
            break;
        }
    }
    while (focus && ![focus isKindOfClass:NshHostView.class]) focus=focus.superview;
    NshHostView *target = (NshHostView *)focus;
    if (!target || target.surfacePtr!=s) return NO;
    if (target.textField || target.inputArea || target.editor) {
        if (composing || event.type==NSEventTypeFlagsChanged) return NO;
        uint8_t key=shortcutKey(event);
        BOOL tab=key==130 && !target.inputArea && !target.editor &&
            !(event.modifierFlags & (NSEventModifierFlagControl|NSEventModifierFlagCommand|NSEventModifierFlagOption));
        // A rich session installs only its explicit bindings on the editor.
        // Do not divert ordinary typing to a capturing ancestor.
        if (!tab && (key<=160 || key>184)) {
            if (!target.editor || !target.keyCapture) return NO;
            NSData *keys=target.capturedStrokes;
            if (!nsh_macos_key_matches(key,modifier_bits(event.modifierFlags),keys.bytes,keys.length/sizeof(uint16_t))) return NO;
        }
    }
    uint8_t mask=0,mods=modifier_bits(event.modifierFlags);
    BOOL captured=NO;
    NshHostView *textRoot=nil;
    uint8_t stroke=event.type==NSEventTypeFlagsChanged ? 0 : shortcutKey(event);
    for (NSView *v=focus;v;) {
        if (![v isKindOfClass:NshHostView.class]) { v=v.superview; continue; }
        NshHostView *view=(NshHostView *)v;
        if (!view.disabled) {
            mask |= view.keyEvents;
            if (view.keyCapture==2) {
                if (!textRoot) textRoot=view;
            } else if (view.keyCapture && !captured) {
                NSData *keys=view.capturedStrokes;
                captured=nsh_macos_key_matches(stroke,mods,keys.bytes,keys.length/sizeof(uint16_t));
            }
        }
        if (view==root) break;
        v=view.tagKind==10 ? view.popupOwner : v.superview;
    }
    if (!mask && !captured && !textRoot) return NO;
    NshKeyTransition t={.id=target.nodeId,.timestamp=event.timestamp*1000,
        .modifiers=modifier_bits(event.modifierFlags),.composing=composing};
    if (!key_names(event,&t)) return NO;
    BOOL moved=NO;
    if (!captured && textRoot && event.type==NSEventTypeKeyDown && !(mods&9) &&
        stroke<128 && stroke!=' ' && (t.key[0] || (!event.characters.length && event.charactersIgnoringModifiers.length))) {
        NshHostView *input=first_key_input(textRoot);
        if (input && test) {
            if (typed) *typed=input.nodeId;
            moved=YES;
        } else if (input && !s->offscreen && input.window==event.window) {
            NSView *field=(NSView *)input.inputArea ?: input.textField;
            moved=[input.window makeFirstResponder:field] && [responder_view(input.window) isDescendantOf:input];
        }
    }
    t.prevented=captured || moved;
    if (test) { *test=t; test->id=0; }
    if (mask & (t.up ? 2 : 1)) {
        if (test) *test=t;
        else nsh_macos_key_transition(s->userdata,&t);
    }
    if (moved && !test) [event.window.firstResponder keyDown:event];
    return t.prevented;
}
