// Listen for registered combinations only. AppKit's ordinary key monitor
// is window-local and never participates in desktop shortcut registration.
#import <Carbon/Carbon.h>

static const OSType NshHotKeySignature = 'NzHK';
static uint32_t next_hotkey;

@interface NshShortcut : NSObject
@property(nonatomic) EventHotKeyRef ref;
@property(nonatomic) uint16_t stroke;
@property(nonatomic) uint32_t serial;
@property(nonatomic,strong) NSNumber *version;
@end
@implementation NshShortcut
- (void)dealloc { if (_ref) UnregisterEventHotKey(_ref); }
@end

@interface NshHotkeys : NSObject
@property(nonatomic) EventHandlerRef handler;
@property(nonatomic) BOOL offscreen;
@property(nonatomic,copy) void (^emit)(NSDictionary *);
@property(nonatomic,strong) NSMutableDictionary<NSNumber *,NshShortcut *> *byStroke, *bySerial;
- (BOOL)fire:(NshShortcut *)entry;
@end

static OSStatus hotkey_pressed(EventHandlerCallRef next, EventRef event, void *data) {
    EventHotKeyID key;
    if (GetEventParameter(event,kEventParamDirectObject,typeEventHotKeyID,NULL,sizeof(key),NULL,&key) != noErr ||
        key.signature != NshHotKeySignature) return eventNotHandledErr;
    NshHotkeys *keys = (__bridge NshHotkeys *)data;
    return [keys fire:keys.bySerial[@(key.id)]] ? noErr : eventNotHandledErr;
}

static uint16_t shortcut_virtual_key(uint8_t key, BOOL offscreen) {
    if (key >= 128 && key < 128 + sizeof(namedCodes)/sizeof(*namedCodes)) return namedCodes[key-128];
    if (key > 160 && key <= 160 + sizeof(functionCodes)/sizeof(*functionCodes)) return functionCodes[key-161];
    if (key == ' ') return 49;
    if (key < 33 || key > 126) return UINT16_MAX;
    // Resolve the unshifted character on the current layout. The private
    // test registry deliberately uses fixed US codes for repeatability.
    if (!offscreen) {
        TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
        CFDataRef data = source ? TISGetInputSourceProperty(source,kTISPropertyUnicodeKeyLayoutData) : NULL;
        const UCKeyboardLayout *layout = data ? (const UCKeyboardLayout *)CFDataGetBytePtr(data) : NULL;
        uint16_t code = UINT16_MAX;
        if (layout) for (uint16_t i = 0; i < 128; i++) {
            UInt32 dead = 0;
            UniChar chars[4];
            UniCharCount len = 0;
            if (UCKeyTranslate(layout,i,kUCKeyActionDown,0,LMGetKbdType(),kUCKeyTranslateNoDeadKeysMask,
                &dead,4,&len,chars) == noErr && len == 1 && chars[0] == key) { code = i; break; }
        }
        if (source) CFRelease(source);
        if (code != UINT16_MAX) return code;
    }
    for (uint16_t i=0; i<sizeof(usKeys); i++) if (usKeys[i] == key) return i;
    return UINT16_MAX;
}

@implementation NshHotkeys
- (instancetype)init {
    if ((self = [super init])) {
        _bySerial = [NSMutableDictionary dictionary];
        _byStroke = [NSMutableDictionary dictionary];
    }
    return self;
}
- (BOOL)fire:(NshShortcut *)entry {
    if (!entry) return NO;
    _emit(@{@"event":@"shortcut",@"stroke":@(entry.stroke),@"version":entry.version});
    return YES;
}
- (void)remove:(uint16_t)stroke {
    NshShortcut *entry = _byStroke[@(stroke)];
    if (!entry) return;
    [_bySerial removeObjectForKey:@(entry.serial)];
    [_byStroke removeObjectForKey:@(stroke)];
    if (entry.ref) {
        UnregisterEventHotKey(entry.ref);
        entry.ref = NULL;
    }
}
- (void)clear {
    for (NSNumber *stroke in _byStroke.allKeys) [self remove:stroke.unsignedShortValue];
    if (_handler) RemoveEventHandler(_handler);
    _handler = NULL;
}
- (BOOL)registerStroke:(uint16_t)stroke version:(NSNumber *)version {
    uint16_t code = shortcut_virtual_key(stroke & 255,_offscreen);
    if (code == UINT16_MAX || ![version isKindOfClass:NSNumber.class]) return NO;
    NshShortcut *existing = _byStroke[@(stroke)];
    if (existing) { existing.version = version; return YES; }
    NshShortcut *entry = [NshShortcut new];
    entry.stroke = stroke;
    entry.version = version;
    entry.serial = ++next_hotkey;
    if (!_offscreen) {
        if (!_handler) {
            const EventTypeSpec spec = {kEventClassKeyboard,kEventHotKeyPressed};
            if (InstallEventHandler(GetApplicationEventTarget(),hotkey_pressed,1,&spec,
                                    (__bridge void *)self,&_handler) != noErr) return NO;
        }
        uint8_t mods = stroke >> 8;
        UInt32 flags = ((mods & 1) ? controlKey : 0) | ((mods & 2) ? optionKey : 0) |
                       ((mods & 4) ? shiftKey : 0) | ((mods & 8) ? cmdKey : 0);
        EventHotKeyID key = {NshHotKeySignature,entry.serial};
        EventHotKeyRef handle = NULL;
        if (RegisterEventHotKey(code,flags,key,GetApplicationEventTarget(),kEventHotKeyExclusive,&handle) != noErr) return NO;
        entry.ref = handle;
    }
    _bySerial[@(entry.serial)] = entry;
    _byStroke[@(stroke)] = entry;
    return YES;
}
@end
