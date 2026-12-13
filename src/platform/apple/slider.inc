// A track owns one slider. The two thumbs and fill only hold weak links.
// Pointer motion updates the three native frames before the engine answers.
extern void nsh_slider_event(void *, uint32_t, const NshSliderInput *);
extern void nsh_slider_preview(NshSliderSpec *, NshSliderDrag *, const NshSliderInput *, double *);

@implementation NshSlider
- (void)paint:(const NshSliderInput *)input {
    double f[2];
    nsh_slider_preview(&spec, &drag, input, f);
    const NSSize size = self.rail.bounds.size;
    const BOOL vertical = (spec.flags & 2) != 0;
    const BOOL pair = (spec.flags & 1) != 0;
    NSRect fill = vertical ? NSMakeRect(0, (1 - f[1]) * size.height, size.width, (f[1] - f[0]) * size.height)
                           : NSMakeRect(f[0] * size.width, 0, (f[1] - f[0]) * size.width, size.height);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    apply_frame_immediate(self.fill, fill);
    for (int i = pair ? 0 : 1; i < 2; ++i) {
        NshHostView *thumb = i ? self.high : self.low;
        NSRect r = thumb.frame;
        r.origin.x = (vertical ? 0.5 : f[i]) * size.width - NSWidth(r) / 2;
        r.origin.y = (vertical ? 1 - f[i] : 0.5) * size.height - NSHeight(r) / 2;
        apply_frame_immediate(thumb, r);
        if (!drag.active || (self.root.surfacePtr && (self.root.surfacePtr->accessibility & 2))) {
            NSNumber *now = @(i ? spec.end : spec.start);
            thumb.accessibilityValue = now;
            thumb.accessibilityValueDescription = now.stringValue;
            thumb.accessibilityMinValue = @(pair && i ? spec.start : spec.min);
            thumb.accessibilityMaxValue = @(pair && !i ? spec.end : spec.max);
        }
    }
    [CATransaction commit];
}
- (void)send:(NshSliderInput)input {
    NshHostView *root = self.root;
    if (!root.surfacePtr || root.disabled) return;
    [self paint:&input];
    if (!root.surfacePtr->offscreen)
        nsh_slider_event(root.surfacePtr->userdata, root.nodeId, &input);
}
- (void)pointer:(NSEvent*)event phase:(uint8_t)phase {
    if (!self.root.surfacePtr || self.root.surfacePtr->offscreen || self.root.disabled) return;
    if (phase == 4) {
        if (drag.active) [self send:(NshSliderInput){.phase = 4}];
        return;
    }
    NSPoint p = [self.rail convertPoint:event.locationInWindow fromView:nil];
    BOOL vertical = (spec.flags & 2) != 0;
    CGFloat length = vertical ? NSHeight(self.rail.bounds) : NSWidth(self.rail.bounds);
    if (length <= 0) return;
    if (phase == 0) {
        if (NSPointInRect(p, self.high.frame)) phase = 2;
        else if ((spec.flags & 1) && NSPointInRect(p, self.low.frame)) phase = 1;
    }
    [self send:(NshSliderInput){.phase = phase, .position = vertical ? 1 - p.y / length : p.x / length}];
    if (phase != 3) [self.rail.window makeFirstResponder:drag.low ? self.low : self.high];
}
- (BOOL)key:(uint8_t)key thumb:(NshHostView*)thumb {
    if (key < 134 || key > 141 || !thumb.isSliderThumb || !self.root.surfacePtr ||
        self.root.surfacePtr->offscreen || self.root.disabled) return NO;
    [self send:(NshSliderInput){.phase = thumb == self.low ? 5 : 6, .key = key}];
    return YES;
}
@end

static NshHostView *sliderChild(NshHostView *view, NSUInteger index) {
    NSArray<NSView *> *children = view.subviews;
    if (index >= children.count || ![children[index] isKindOfClass:NshHostView.class]) return nil;
    return (NshHostView *)children[index];
}

void macos_set_slider(NshMacSurface *surface, uint32_t id, const NshSliderSpec *value) {
    NshHostView *root = surface->views[@(id)];
    NshHostView *track = sliderChild(root, 0);
    NshSlider *s = track.slider;
    if (!s) {
        NshHostView *rail = sliderChild(track, 0);
        if (!rail || !sliderChild(rail, 0) || !sliderChild(rail, 1) || !sliderChild(rail, 2)) return;
        track.slider = s = [NshSlider new];
        s.root = root;
        s.rail = rail;
        rail.sliderRail = YES;
        rail.layer.masksToBounds = NO;
        if (@available(macOS 14.0, *)) rail.clipsToBounds = NO;
        s.fill = sliderChild(rail, 0);
        s.low = sliderChild(rail, 1);
        s.high = sliderChild(rail, 2);
        s.low.sliderPart = s.high.sliderPart = s.fill.sliderPart = s;
    }
    // The engine may still be committing an earlier point in this drag.
    if (s->drag.active && !root.disabled && !((value->flags ^ s->spec.flags) & 3)) return;
    s->drag = (NshSliderDrag){0};
    s->spec = *value;
    s.low.hidden = !(value->flags & 1);
    for (NshHostView *thumb in @[s.low, s.high]) {
        thumb.accessibilityElement = !thumb.hidden;
        thumb.accessibilityRole = NSAccessibilitySliderRole;
        thumb.accessibilityEnabled = !root.disabled;
        thumb.accessibilityOrientation = (value->flags & 2) ? NSAccessibilityOrientationVertical : NSAccessibilityOrientationHorizontal;
    }
    [s paint:NULL];
}

// Exercise the same early paint, measure the actual native fill and leave
// event delivery and simulated focus to the synchronous test stepper.
uint8_t macos_test_slide(NshMacSurface *surface, uint32_t id, const NshSliderInput *input, double *fractions) {
    if (!surface || !surface->offscreen) return 0;
    NshSlider *s = sliderChild(surface->views[@(id)], 0).slider;
    if (!s || s.root.disabled) return 0;
    [s send:*input];
    NSRect fill = s.fill.frame;
    if (s->spec.flags & 2) {
        CGFloat h = NSHeight(s.rail.bounds);
        if (h <= 0) return 0;
        fractions[0] = 1 - NSMaxY(fill) / h;
        fractions[1] = 1 - NSMinY(fill) / h;
    } else {
        CGFloat w = NSWidth(s.rail.bounds);
        if (w <= 0) return 0;
        fractions[0] = NSMinX(fill) / w;
        fractions[1] = NSMaxX(fill) / w;
    }
    return 1;
}
