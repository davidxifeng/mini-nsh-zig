#import "../../../src/platform/apple/component.h"

// A real NSView. Keep an old context deliberately to exercise late callbacks.
static id<MiniNshComponentContext> previous;
static NSUInteger mounts, unmounts;

@interface ProbeBadge : NSView <MiniNshComponent>
@property(nonatomic) id<MiniNshComponentContext> context;
@property(nonatomic) NSString *title;
@property(nonatomic) NSUInteger writes;
@property(nonatomic) double level;
@end

@implementation ProbeBadge
- (instancetype)initWithNshContext:(id<MiniNshComponentContext>)context {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _context = context;
        _title = @"missing";
        mounts++;
        [previous emit:@"inspect" data:@"stale"];
        [previous setContentSize:NSMakeSize(1, 1)];
        [context setContentSize:NSMakeSize(120, 48)];
    }
    return self;
}
- (void)setNshProp:(NSString *)name value:(id)value {
    if ([name isEqualToString:@"title"]) {
        _title = value == NSNull.null ? @"null" : value ?: @"missing";
        [_context setContentSize:NSMakeSize(120, value ? 36 : 48)];
    } else if ([name isEqualToString:@"meta"]) {
        _writes++;
    } else if ([name isEqualToString:@"level"]) {
        _level = [value doubleValue];
    }
    self.needsDisplay = YES;
}
- (void)setNshAnimatedNumber:(double)value forProp:(NSString *)name {
    if ([name isEqualToString:@"level"]) _level = value;
}
- (void)drawRect:(NSRect)rect {
    [[NSColor colorWithSRGBRed:0.2 green:0.4 blue:0.8 alpha:1] setFill];
    NSRectFill(rect);
}
- (void)nshCommand:(NSString *)name args:(id)args {
    if ([name isEqualToString:@"worker"]) {
        id<MiniNshComponentContext> context = _context;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [context setContentSize:NSMakeSize(99, 56)];
            [context emit:@"inspect" data:@"worker done"];
        });
        return;
    }
    if (![name isEqualToString:@"inspect"]) return;
    if (!NSThread.isMainThread || !self.superview || !_context.offscreen ||
        self.window.visible || self.window.keyWindow || NSApp.active) abort();
    NSString *state = [NSString stringWithFormat:@"%@/%@/%.0fx%.0f/%lu/%.0f/%lu-%lu",
        args[@"key"], _title, self.bounds.size.width, self.bounds.size.height,
        (unsigned long)_writes, _level, (unsigned long)mounts, (unsigned long)unmounts];
    [_context emit:@"inspect" data:state];
}
- (void)nshWillUnmount {
    previous = _context;
    unmounts++;
    [_context emit:@"inspect" data:@"late"];
}
@end

NSDictionary<NSString *, Class> *mini_nsh_components_v1(void) {
    return @{@"app.badge": ProbeBadge.class, @"nsh/reserved": ProbeBadge.class};
}
