// One in-flight parse per editor. The worker owns the Zig document until
// it hands back the result. TextKit, including snapshot reads, stays on main.
typedef struct NshSyntaxDocument NshSyntaxDocument;
typedef struct { NSUInteger start, end; uint8_t kind; } NshSyntaxSpan;
typedef struct { NSUInteger start, end, lines, count; const NshSyntaxSpan *spans; } NshSyntaxResult;
typedef struct { NSUInteger start, oldLength, newLength; } NshSyntaxEdit;
extern NshSyntaxDocument *nsh_syntax_new(const char *, size_t);
extern void nsh_syntax_free(NshSyntaxDocument *);
extern void nsh_syntax_edit(NshSyntaxDocument *, size_t, size_t, size_t);
extern void nsh_syntax_replay(NshSyntaxDocument *, NshSyntaxResult *, const NshSyntaxEdit *, size_t);
extern size_t nsh_syntax_through(NshSyntaxDocument *);
extern size_t nsh_syntax_context(const unichar *, size_t);
extern size_t nsh_syntax_next(NshSyntaxDocument *);
extern bool nsh_syntax_parse(NshSyntaxDocument *, const void *, size_t, uint64_t, NshSyntaxResult *);
extern uint32_t nsh_syntax_color(uint8_t, bool);

static NSArray<NSString *> *syntax_names(void) {
    static NSArray *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @[@"",@"comment",@"keyword",@"string",@"number",@"title",@"attr",@"built",@"deletion",@"bold",@"italic"];
    });
    return names;
}

static NSColor *syntax_color(NSUInteger kind, BOOL dark) {
    static NSColor *palette[2][9];
    if (!kind || kind >= 9) return nil;
    unsigned mode = dark ? 1 : 0;
    if (!palette[mode][kind]) {
        uint32_t c = nsh_syntax_color(kind,dark);
        palette[mode][kind] = [NSColor colorWithSRGBRed:(c>>16)/255. green:((c>>8)&255)/255. blue:(c&255)/255. alpha:1];
    }
    return palette[mode][kind];
}

@class NshSyntaxSession;
@protocol NshSyntaxClient <NSLayoutManagerDelegate>
@property(nonatomic,weak) NshHostView *host;
@property(nonatomic,strong) NshSyntaxSession *syntax;
@property(nonatomic,readonly) BOOL syntaxSuspended, syntaxDark;
@end

static NSDictionary *syntax_attributes(NSTextView<NshSyntaxClient> *view, NSDictionary *attrs, NSUInteger at, NSRangePointer range) {
    NSUInteger kind = [attrs[@"NshSyntax"] unsignedIntegerValue];
    if (!kind || at >= view.string.length) return attrs;
    NSRange span;
    NSDictionary *base = [view.textStorage attributesAtIndex:at effectiveRange:&span];
    if (range) *range = NSIntersectionRange(*range,span);
    if (base[@"NshInk"] || base[@"NshBadge"]) return attrs;
    NSMutableDictionary *result = [attrs mutableCopy];
    NSColor *ink = syntax_color(kind,view.syntaxDark);
    if (ink) result[NSForegroundColorAttributeName] = ink;
    if (kind == 1 || kind == 10) result[NSObliquenessAttributeName] = @0.2;
    if (kind == 9) result[NSStrokeWidthAttributeName] = @(-3);
    return result;
}

@interface NshSyntaxSession : NSObject {
    NshSyntaxDocument *_document;
    BOOL _running, _hold;
    NSString *_language;
    NSRange _preview;
    dispatch_block_t _delivery;
    NSMutableData *_pending;
}
@property(nonatomic,readonly) NSUInteger parsed;
- (void)holdDelivery:(BOOL)hold editor:(NSTextView<NshSyntaxClient> *)editor;
- (instancetype)initWithLanguage:(NSString *)language;
- (void)edit:(NSRange)range delta:(NSInteger)delta;
- (void)update:(NSTextView<NshSyntaxClient> *)editor;
@end

@implementation NshSyntaxSession
- (instancetype)initWithLanguage:(NSString *)language {
    if ((self = [super init])) {
        _language = [language copy];
        const char *name = language.UTF8String;
        if (!name || !(_document = nsh_syntax_new(name,strlen(name)))) return nil;
    }
    return self;
}
- (void)dealloc {
    if (_document) nsh_syntax_free(_document);
}
- (void)edit:(NSRange)range delta:(NSInteger)delta {
    _preview = NSMakeRange(0,0);
    NshSyntaxEdit edit = {range.location, range.length - delta, range.length};
    if (!_running) {
        nsh_syntax_edit(_document,edit.start,edit.oldLength,edit.newLength);
        return;
    }
    if (!_pending) _pending = [NSMutableData data];
    [_pending appendBytes:&edit length:sizeof(edit)];
}
- (void)holdDelivery:(BOOL)hold editor:(NSTextView<NshSyntaxClient> *)editor {
    if (!editor.host.surfacePtr || !editor.host.surfacePtr->offscreen) return;
    _hold = hold;
    if (!hold && _delivery) {
        dispatch_block_t deliver = _delivery;
        _delivery = nil;
        deliver();
        [self update:editor];
    }
}
- (void)accept:(NshSyntaxResult)result editor:(NSTextView<NshSyntaxClient> *)editor {
    _running = NO;
    if (editor.syntax != self || !editor.host) return;
    if (_pending.length) {
        nsh_syntax_replay(_document,&result,_pending.bytes,_pending.length/sizeof(NshSyntaxEdit));
        _pending.length = 0;
    }
    if (result.end <= result.start || result.end > editor.string.length) return;
    _parsed += result.lines;
    [self paint:result editor:editor base:0];
}
- (void)paint:(NshSyntaxResult)result editor:(NSTextView<NshSyntaxClient> *)editor base:(NSUInteger)base {
    NSLayoutManager *layout = editor.layoutManager;
    NSRange range = NSMakeRange(base+result.start,result.end-result.start);
    [layout removeTemporaryAttribute:@"NshSyntax" forCharacterRange:range];
    for (NSUInteger i=0; i<result.count; ++i) {
        NshSyntaxSpan span = result.spans[i];
        [layout addTemporaryAttribute:@"NshSyntax" value:@(span.kind)
                   forCharacterRange:NSMakeRange(base+span.start,span.end-span.start)];
    }
    [layout invalidateDisplayForCharacterRange:range];
}

// A distant scroll gets a small independent parse before the next normal
// slice. Never advance the document's authoritative checkpoints with it.
- (NSRange)previewRange:(NSRange)visible text:(NSString *)text {
    NSUInteger through = nsh_syntax_through(_document);
    if (!visible.length || visible.location <= through || visible.location-through < 500 ||
        NSMaxRange(visible) > text.length || (NSLocationInRange(visible.location,_preview) && NSMaxRange(visible) <= NSMaxRange(_preview)))
        return NSMakeRange(0,0);
    NSUInteger count = MIN(65536,visible.location-through);
    NSMutableData *prefix = [NSMutableData dataWithLength:count*sizeof(unichar)];
    [text getCharacters:prefix.mutableBytes range:NSMakeRange(visible.location-count,count)];
    NSUInteger offset = nsh_syntax_context(prefix.bytes,count);
    if (offset >= count) return NSMakeRange(0,0);
    NSUInteger start = visible.location-count+offset;
    NSUInteger end = NSMaxRange(visible);
    if (end-start > 65536) return NSMakeRange(0,0);
    if (end < text.length && [text characterAtIndex:end-1] != '\n') {
        NSUInteger stop = MIN(text.length,start+65536);
        NSRange lf = [text rangeOfString:@"\n" options:NSLiteralSearch range:NSMakeRange(end,stop-end)];
        if (lf.location == NSNotFound && stop != text.length) return NSMakeRange(0,0);
        end = lf.location == NSNotFound ? stop : NSMaxRange(lf);
    }
    return NSMakeRange(start,end-start);
}

- (void)update:(NSTextView<NshSyntaxClient> *)editor {
    if (_running || !editor.host || editor.syntaxSuspended) return;
    const NSUInteger length = editor.string.length;
    if (!length || nsh_syntax_next(_document) >= length) return;
    NSPoint origin = editor.textContainerOrigin;
    NSRect visible = NSOffsetRect(editor.visibleRect,-origin.x,-origin.y);
    NSLayoutManager *manager = editor.layoutManager;
    NSRange glyphs = [manager glyphRangeForBoundingRect:visible inTextContainer:editor.textContainer];
    NSRange chars = [manager characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    BOOL scrollable = editor.enclosingScrollView.documentView == editor;
    NSUInteger limit = scrollable ? MIN(length,NSMaxRange(chars)+16384) : length;
    NSRange preview = scrollable ? [self previewRange:chars text:editor.string] : NSMakeRange(0,0);
    if (!editor.host.surfacePtr) return;
    BOOL offscreen = editor.host.surfacePtr->offscreen;
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0);
    while (nsh_syntax_next(_document) < limit) {
        NSRange guess = preview;
        NshSyntaxSession *local = guess.length ? [[NshSyntaxSession alloc] initWithLanguage:_language] : nil;
        preview.length = 0;
        NSUInteger start = local ? guess.location : nsh_syntax_next(_document);
        NSUInteger end = local ? NSMaxRange(guess) : MIN(start+8192,length);
        if (!local && end < length) {
            NSRange lf = [editor.string rangeOfString:@"\n" options:0 range:NSMakeRange(end,length-end)];
            end = lf.location == NSNotFound ? length : NSMaxRange(lf);
        }
        NSString *slice = [editor.string substringWithRange:NSMakeRange(start,end-start)];
        _running = YES;
        __weak NSTextView<NshSyntaxClient> *weak = editor;
        __block NshSyntaxResult output = {0};
        __block BOOL ok = NO;
        dispatch_group_t group = dispatch_group_create();
        dispatch_group_async(group,queue,^{
            @autoreleasepool {
                NSData *data = [slice dataUsingEncoding:NSUTF8StringEncoding];
                NshSyntaxDocument *doc = local ? local->_document : self->_document;
                ok = data && nsh_syntax_parse(doc,data.bytes,data.length,local ? 0 : 25000000,&output);
            }
        });
        if (local) {
            dispatch_block_t publish = ^{
                NSTextView<NshSyntaxClient> *live = weak;
                if (live.syntax != self || !live.host) return;
                self->_running = NO;
                if (self->_pending.length) {
                    [self accept:(NshSyntaxResult){0} editor:live];
                } else {
                    // Remember even a failed guess so the next slice always
                    // advances the full parser (including unknown grammars).
                    self->_preview = guess;
                    if (ok && output.end == guess.length)
                        [local paint:output editor:live base:guess.location];
                }
            };
            if (offscreen) {
                dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
                publish();
                continue;
            }
            dispatch_group_notify(group,dispatch_get_main_queue(),^{
                publish();
                if (weak.syntax == self) [self update:weak];
            });
            return;
        }
        // Hidden renders must be deterministic even when no run loop runs.
        // Only the worker is awaited; it never calls back into AppKit.
        if (offscreen && _hold) {
            // Deterministically exercise the live race without posting input,
            // activating the window or relying on parser timing.
            __weak NshSyntaxSession *session = self;
            _delivery = ^{
                dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
                if (ok) [session accept:output editor:weak];
                else weak.syntax = nil;
            };
            return;
        }
        if (offscreen) {
            dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
            if (!ok) { editor.syntax = nil; return; }
            [self accept:output editor:editor];
            if (output.end <= start) return;
        } else {
            dispatch_group_notify(group,dispatch_get_main_queue(),^{
                NSTextView<NshSyntaxClient> *live = weak;
                if (live.syntax != self || !live.host) return;
                if (!ok) { live.syntax = nil; return; }
                [self accept:output editor:live];
                [self update:live];
            });
            return;
        }
    }
}
@end
