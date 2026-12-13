// The engine emits the allowed travel only when the cell or geometry
// changes. During a gesture the native thread visits mounted headers only.
@interface NshPin : NSObject {
@public
    NshSticky range;
}
@property(nonatomic,weak) NshHostView *cell;
@property(nonatomic,weak) NshScrollContainerView *container;
@end
@implementation NshPin
@end

extern float nsh_sticky_shift(void *,const NshSticky *,float);
static void move_pin(NshMacSurface *s,NshPin *pin) {
    NshHostView *cell = pin.cell, *owner = pin.container.scrollOwner;
    if (!cell || !owner) return;
    NSPoint origin = cell.frame.origin;
    BOOL horizontal = pin->range.horizontal;
    CGFloat offset = horizontal ? owner.scrollContainer->zoom.x : owner.scrollOffsetY;
    CGFloat at = pin->range.base + nsh_sticky_shift(s->userdata,&pin->range,offset);
    CGFloat *axis = horizontal ? &origin.x : &origin.y;
    if (*axis != at && isfinite(at)) {
        *axis = at;
        [cell setFrameOrigin:origin];
    }
}

static void pin_sticky(NshMacSurface *s,NshScrollContainerView *container) {
    for (NshPin *pin in container->pins) move_pin(s,pin);
}

void macos_update_pins(NshMacSurface *s,bool after_mount) {
    if (!s || !s->pins) return;
    if (after_mount) {
        // Frame changes and clipping can reset a cell's natural origin.
        for (NSNumber *key in s->pins) move_pin(s,s->pins[key]);
    } else {
        for (NshPin *pin in s->animatedPins) move_pin(s,pin);
    }
}

void macos_sticky(NshMacSurface *s,uint32_t id,const NshSticky *range) {
    if (!s) return;
    NshPin *pin = s->pins[@(id)];
    if (pin) {
        [s->animatedPins removeObject:pin];
        NshScrollContainerView *c = pin.container;
        if (c) [c->pins removeObjectIdenticalTo:pin];
        if (!range) {
            NshHostView *cell = pin.cell;
            cell.layer.zPosition = 0;
            NSPoint origin = cell.frame.origin;
            if (pin->range.horizontal) origin.x = pin->range.base;
            else origin.y = pin->range.base;
            [cell setFrameOrigin:origin];
            [s->pins removeObjectForKey:@(id)];
            if (!s->pins.count) s->pins = nil;
            return;
        }
    }
    if (!range) return;
    NshScrollContainerView *c = s->views[@(range->owner)].scrollContainer;
    NshHostView *cell = s->views[@(id)];
    if (!cell || !c) return;
    if (!pin) pin = [NshPin new];
    pin->range = *range;
    pin.cell = cell;
    pin.container = c;
    // Sticky views already use the ordinary z-index mount order. Only
    // recycled rows need a temporary layer rank independent of insertion.
    cell.layer.zPosition = range->stacked ? 0 : 1;
    if (!c->pins) c->pins = [NSMutableArray array];
    [c->pins addObject:pin];
    if (!s->pins) s->pins = [NSMutableDictionary dictionary];
    s->pins[@(id)] = pin;
    if (range->binding) {
        if (!s->animatedPins) s->animatedPins = [NSMutableSet set];
        [s->animatedPins addObject:pin];
    }
}
