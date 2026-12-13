// The scroll container owns the pull. AppKit sends no per-pixel JS events
// for a custom indicator. Only the AnimatedValue on this surface is fed.
enum { NshRefreshMask = 1 << 5 };
extern float nsh_pull_drag(NshPull *pull,const NshScrollConfig *config,float delta);
extern bool nsh_pull_release(NshPull *pull,const NshScrollConfig *config);
extern void nsh_drive_scroll(void *userdata,uint32_t id,float value);

static void drive_scroll(NshHostView *v) {
    NshScrollContainerView *c = v.scrollContainer;
    if (!c->config.scrollValue) return;
    float offset = c->horizontal ? c->zoom.x : v.scrollOffsetY-c->pull.visible;
    if (c->drivenOffset == offset) return;
    c->drivenOffset = offset;
    nsh_drive_scroll(v.surfacePtr->userdata,c->config.scrollValue,offset);
}

static void paint_pull(NshHostView *v) {
    NshScrollContainerView *c = v.scrollContainer;
    float amount = c->pull.visible;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    c.layer.transform = CATransform3DMakeTranslation(0,amount,0);
    if (amount <= 0 || c->config.indicator > 0) {
        [c->spinner removeFromSuperlayer];
        c->spinner = nil;
    } else {
        if (!c->spinner) {
            CAShapeLayer *ring = [CAShapeLayer layer];
            ring.bounds = CGRectMake(0,0,16,16);
            CGPathRef path = CGPathCreateWithEllipseInRect(CGRectMake(1,1,14,14),NULL);
            ring.path = path;
            CGPathRelease(path);
            ring.fillColor = nil;
            ring.strokeColor = NSColor.secondaryLabelColor.CGColor;
            ring.lineCap = kCALineCapRound;
            ring.lineWidth = 2;
            [v.layer addSublayer:ring];
            c->spinner = ring;
        }
        c->spinner.position = CGPointMake(NSMidX(v.bounds),amount/2);
        c->spinner.strokeEnd = c->pull.active ? 0.8 : MIN(1,amount/64);
        if (c->pull.active && !v.surfacePtr->offscreen && ![c->spinner animationForKey:@"spin"]) {
            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation"];
            spin.toValue = @(2*M_PI);
            spin.duration = 0.85;
            spin.repeatCount = HUGE_VALF;
            [c->spinner addAnimation:spin forKey:@"spin"];
        }
    }
    [CATransaction commit];
    if (c->config.pullValue) nsh_drive_scroll(v.surfacePtr->userdata,c->config.pullValue,amount);
    drive_scroll(v);
}

static void configure_pull(NshHostView *v,const NshScrollConfig *next) {
    NshScrollContainerView *c = v.scrollContainer;
    NshScrollConfig old = c->config;
    c->config = *next;
    if (old.scrollValue != next->scrollValue) c->drivenOffset = c->horizontal ? c->zoom.x : v.scrollOffsetY;
    if (c->horizontal || (!next->refreshing && !(c->phaseMask & NshRefreshMask))) {
        if (c->pull.visible || c->pull.active) {
            c->pull = (NshPull){0};
            paint_pull(v);
        }
        return;
    }
    if (next->refreshing != old.refreshing) {
        c->pull = (NshPull){.active = next->refreshing};
        if (next->refreshing && v.scrollOffsetY <= 0.5) nsh_pull_release(&c->pull,next);
        paint_pull(v);
    } else if (c->pull.visible && (next->indicator != old.indicator || next->pullValue != old.pullValue)) {
        if (c->pull.active) nsh_pull_release(&c->pull,next);
        else nsh_pull_drag(&c->pull,next,0);
        paint_pull(v);
    }
}
