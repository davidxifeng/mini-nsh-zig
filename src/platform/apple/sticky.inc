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
    CGFloat y = pin->range.base + nsh_sticky_shift(s->userdata,&pin->range,owner.scrollOffsetY);
    if (origin.y != y && isfinite(y)) [cell setFrameOrigin:NSMakePoint(origin.x,y)];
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
            [cell setFrameOrigin:NSMakePoint(cell.frame.origin.x,pin->range.base)];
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
    cell.layer.zPosition = 1;
    if (!c->pins) c->pins = [NSMutableArray array];
    [c->pins addObject:pin];
    if (!s->pins) s->pins = [NSMutableDictionary dictionary];
    s->pins[@(id)] = pin;
    if (range->binding) {
        if (!s->animatedPins) s->animatedPins = [NSMutableSet set];
        [s->animatedPins addObject:pin];
    }
}
