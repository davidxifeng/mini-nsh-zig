// A monitor belongs to one window. Only the timer reads process counters,
// computes distributions or lays out the HUD. Never drive a continuous
// display link just to measure its frequency.
#import <mach/mach.h>
#import <sys/resource.h>

typedef struct {
    double fps, refresh, dropped, mean, p95, script, core, hop, items;
    uint32_t commits, count;
    float frames[120];
} NshPerfSnapshot;
extern void nsh_macos_perf_tick(void *, double, double, bool);
extern void nsh_macos_perf_snapshot(void *, NshPerfSnapshot *, uint64_t, bool);

static void perf_tick(NshMacSurface *surface, double start, double period, BOOL changed) {
    nsh_macos_perf_tick(surface->userdata,(CACurrentMediaTime()-start)*1000,
                       period > 0 ? 1/period : 0, changed);
}

void macos_perf_request_tick(NshMacSurface *surface) {
    ensure_display_link_running(surface);
}

static double perf_cpu(void) {
    struct rusage ru;
    if (getrusage(RUSAGE_SELF,&ru)) return 0;
    return ru.ru_utime.tv_sec + ru.ru_stime.tv_sec + (ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1e6;
}

static NSColor *perf_color(double value, double budget) {
    return value <= budget * 0.5 ? NSColor.systemGreenColor :
           value <= budget ? NSColor.systemOrangeColor : NSColor.systemRedColor;
}

@interface NshPerfPanel : NSView {
@public
    NshMacSurface *owner;
    NSTimer *timer;
    NshPerfSnapshot stats;
    double lastCPU, lastTime, lastReport;
    double cpu, megabytes;
}
- (void)place;
- (void)sample:(BOOL)publish;
@end

@implementation NshPerfPanel
- (BOOL)isFlipped { return YES; }
- (void)place {
    self.hidden = owner->perfMode == 3;
    const BOOL pill = owner->perfMode == 2;
    CGFloat width = pill ? 88 : 262;
    self.frame = NSMakeRect(MAX(0,NSWidth(self.superview.bounds)-width-10),10,width,pill ? 26 : 142);
    self.needsDisplay = YES;
}
- (BOOL)accessibilityPerformPress {
    if (!owner || self.hidden) return NO;
    owner->perfMode = owner->perfMode == 2 ? 1 : 2;
    [self place];
    return YES;
}
- (void)mouseDown:(NSEvent *)event { [self accessibilityPerformPress]; }
- (void)update:(NSTimer *)sender {
    if (owner) [self sample:CACurrentMediaTime() - lastReport >= 0.999];
}
- (void)sample:(BOOL)publish {
    const double now = CACurrentMediaTime();
    const double current = perf_cpu();
    cpu = now > lastTime ? MAX(0, 100*(current-lastCPU)/(now-lastTime)) : 0;
    lastCPU = current;
    lastTime = now;
    task_vm_info_data_t info;
    mach_msg_type_number_t length = TASK_VM_INFO_COUNT;
    uint64_t bytes = 0;
    if (task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&length) == KERN_SUCCESS)
        bytes = info.phys_footprint;
    megabytes = bytes / 1048576.0;
    nsh_macos_perf_snapshot(owner->userdata,&stats,bytes,publish);
    if (publish) {
        lastReport = now;
        if (!owner->offscreen) fprintf(stderr,
            "[nsh::fps] fps %.0f/%.0f frame %.2f p95 %.2f over %.0f%% commits %u js %.2f core %.2f hop %.2f items %.0f cpu %.0f%% mem %.1f MB\n",
            stats.fps,stats.refresh,stats.mean,stats.p95,stats.dropped*100,stats.commits,
            stats.script,stats.core,stats.hop,stats.items,cpu,megabytes);
    }
    if (!self.hidden) self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)rect {
    double rate = stats.refresh > 0 ? stats.refresh : 60;
    double budget = 1000 / rate;
    BOOL pill = owner && owner->perfMode == 2;
    [[NSColor colorWithWhite:0.06 alpha:0.92] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:9 yRadius:9] fill];
    NSColor *color = perf_color(stats.p95,budget);
    NSDictionary *style = @{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName:pill ? color : NSColor.whiteColor};
    if (pill) {
        [[NSString stringWithFormat:@"%.0f FPS",stats.fps] drawAtPoint:NSMakePoint(14,5) withAttributes:style];
        return;
    }
    NSString *text = [NSString stringWithFormat:
        @"FPS   %.0f   MAX %.0f   DISPLAY %.0f Hz\nMAIN   %.2f ms   p95 %.2f   drop %.0f%%\nJS   %.2f   CORE %.2f   HOP %.2f ms\nCOMMITS   %u/s    ITEMS %.0f\nCPU   %.0f%%    MEM %.1f MB",
        stats.fps,stats.mean > 0 ? MIN(rate,1000/stats.mean) : 0,stats.refresh,
        stats.mean,stats.p95,stats.dropped*100,stats.script,stats.core,stats.hop,stats.commits,stats.items,cpu,megabytes];
    [text drawAtPoint:NSMakePoint(10,8) withAttributes:style];
    for (uint32_t i=0;i<stats.count;i++) {
        double h = MIN(38,MAX(1,stats.frames[i]/budget * 24));
        [perf_color(stats.frames[i],budget) setFill];
        NSRectFill(NSMakeRect(10+2*(120-stats.count+i),132-h,1.5,h));
    }
    [[NSColor colorWithWhite:1 alpha:0.5] setFill];
    NSRectFillUsingOperation(NSMakeRect(10,108,240,1), NSCompositingOperationSourceOver);
}
@end

void macos_perf_configure(NshMacSurface *s, bool enabled, uint8_t mode) {
    if (mode) s->perfMode = mode;
    if (!s->perfMode) s->perfMode = 1;
    NshPerfPanel *panel = s->perf;
    if (!enabled) {
        if (!panel) return;
        [panel->timer invalidate];
        panel->timer = nil;
        panel->owner = NULL;
        [panel removeFromSuperview];
        s->perf = nil;
        return;
    }
    if (!panel) {
        panel = [[NshPerfPanel alloc] initWithFrame:NSZeroRect];
        panel->owner = s;
        panel->lastCPU = perf_cpu();
        panel->lastTime = panel->lastReport = CACurrentMediaTime();
        s->perf = panel;
        panel.wantsLayer = YES;
        panel.layer.zPosition = 1e10;
        panel.accessibilityElement = YES;
        panel.accessibilityRole = NSAccessibilityButtonRole;
        panel.accessibilityLabel = @"Performance monitor";
        panel.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
        [s->window.contentView addSubview:panel positioned:NSWindowAbove relativeTo:nil];
        if (!s->offscreen) {
            panel->timer = [NSTimer timerWithTimeInterval:0.5 target:panel selector:@selector(update:) userInfo:nil repeats:YES];
            [NSRunLoop.mainRunLoop addTimer:panel->timer forMode:NSRunLoopCommonModes];
        }
    }
    [panel place];
}

bool macos_perf_test(NshMacSurface *s, uint8_t command) {
    if (!s || !s->offscreen || s->window.visible || s->window.keyWindow) return false;
    NshPerfPanel *panel = s->perf;
    if (command == 0 || command == 6) return panel == nil;
    if (!panel || panel->timer || panel.superview != s->window.contentView) return false;
    if (command == 4) { [panel sample:YES]; return true; }
    if (command == 5) return [panel accessibilityPerformPress];
    return s->perfMode == command && panel.hidden == (command == 3) &&
        NSWidth(panel.frame) == (command == 2 ? 88 : 262);
}
