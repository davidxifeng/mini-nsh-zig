#include "media_source.inc"
#import <AVKit/AVKit.h>

// The native component and its player live on the main thread. Each open
// owns its observers and transport. Changing the controls changes only the
// presentation. AVKit is loaded on demand for system playback controls.
@interface NshVideoHost : NSView <MiniNshComponent>
@property(nonatomic) NshComponentContext *context;
@property(nonatomic) NshMediaStore *lease;
@property(nonatomic) NshMediaSource *source, *preview;
@property(nonatomic) NSDictionary *playback;
@property(nonatomic) AVPlayer *player;
@property(nonatomic) AVPlayerLayer *picture;
@property(nonatomic) AVPlayerView *controls;
@property(nonatomic) CALayer *poster;
@property(nonatomic) id tick, end;
@property(nonatomic) NSNumber *seek;
@property(nonatomic) BOOL ended, ready, failed, buffering, scheduled;
@property(nonatomic) uint8_t fit;
@end

static char videoStatusKey;

@implementation NshVideoHost
- (instancetype)initWithNshContext:(id<MiniNshComponentContext>)context {
    if ((self = [super initWithFrame:NSZeroRect])) _context = (NshComponentContext *)context;
    return self;
}
- (NSView *)hitTest:(NSPoint)point {
    return _controls ? [super hitTest:point] : nil;
}
- (void)notify:(NSString *)name data:(id)data {
    [_context emitFields:@[name, data ?: NSNull.null, _playback[@"revision"] ?: @0]];
}
- (void)gravity {
    NSString *mode = _fit == 1 ? AVLayerVideoGravityResizeAspectFill :
        _fit == 2 ? AVLayerVideoGravityResize : AVLayerVideoGravityResizeAspect;
    _picture.videoGravity = mode;
    _controls.videoGravity = mode;
    _poster.contentsGravity = _fit == 1 ? kCAGravityResizeAspectFill :
        _fit == 2 ? kCAGravityResize : kCAGravityResizeAspect;
}
- (void)setFit:(uint8_t)fit {
    _fit = fit;
    [self gravity];
}
- (void)hidePlayer {
    _controls.player = nil;
    [_controls removeFromSuperview];
    _controls = nil;
    _picture.player = nil;
    [_picture removeFromSuperlayer];
    _picture = nil;
}
- (void)showPlayer {
    [self hidePlayer];
    self.wantsLayer = YES;
    if ([_playback[@"controls"] boolValue]) {
        NSBundle *kit = [NSBundle bundleWithPath:@"/System/Library/Frameworks/AVKit.framework"];
        _controls = [[[kit classNamed:@"AVPlayerView"] alloc] initWithFrame:self.bounds];
        _controls.player = _player;
        _controls.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        if (_controls) [self addSubview:_controls];
    }
    if (!_controls) {
        _picture = [AVPlayerLayer playerLayerWithPlayer:_player];
        _picture.frame = self.bounds;
        _picture.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [self.layer insertSublayer:_picture atIndex:0];
    }
    [self gravity];
}
- (void)clearPoster {
    [_preview stop];
    _preview = nil;
    [_poster removeFromSuperlayer];
    _poster = nil;
}
- (void)showPoster {
    [self clearPoster];
    NSString *src = _playback[@"poster"];
    if (_ready || _context.offscreen || ![src isKindOfClass:NSString.class] || !src.length) return;
    _preview = [[NshMediaSource alloc] initWithLease:_lease];
    __weak NshMediaSource *version = _preview;
    __weak NshVideoHost *weak = self;
    [_preview poster:src ready:^(NSImage *image) {
        if (!image) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            NshVideoHost *host = weak;
            if (!host.preview || host.preview != version || host.ready) return;
            CALayer *poster = [CALayer layer];
            poster.contents = image;
            poster.frame = host.bounds;
            poster.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
            poster.masksToBounds = YES;
            poster.zPosition = 1;
            host.poster = poster;
            [host gravity];
            [host.layer addSublayer:poster];
        });
    }];
}
- (void)close {
    [self clearPoster];
    [self hidePlayer];
    if (_player) {
        [_player.currentItem removeObserver:self forKeyPath:@"status" context:&videoStatusKey];
        [_player removeObserver:self forKeyPath:@"timeControlStatus" context:&videoStatusKey];
        if (_end) [NSNotificationCenter.defaultCenter removeObserver:_end];
        if (_tick) [_player removeTimeObserver:_tick];
        _tick = _end = nil;
        [_player pause];
        [_player.currentItem cancelPendingSeeks];
        [_player replaceCurrentItemWithPlayerItem:nil];
        _player = nil;
    }
    [_source stop];
    _source = nil;
    _ready = _failed = _buffering = _ended = NO;
    _seek = nil;
}
- (void)nshWillUnmount {
    [self close];
    _context = nil;
    [_lease invalidate];
    _lease = nil;
}
- (void)fail:(NSString *)message denied:(BOOL)denied {
    if (_failed) return;
    _failed = YES;
    [self clearPoster];
    [self notify:@"error" data:denied ? @{@"message":message,@"code":@"ERR_ACCESS_DENIED"} : @{@"message":message}];
}
- (double)duration {
    double value = CMTimeGetSeconds(_player.currentItem.duration);
    return isfinite(value) ? value : 0;
}
- (void)status {
    AVPlayerItem *item = _player.currentItem;
    if (!item || _failed) return;
    if (item.status == AVPlayerItemStatusFailed) {
        [self fail:item.error.localizedDescription ?: @"Cannot load video" denied:NO];
        return;
    }
    if (item.status == AVPlayerItemStatusReadyToPlay && !_ready) {
        _ready = YES;
        [self clearPoster];
        CGSize size = item.presentationSize;
        [self notify:@"load" data:@{@"duration":@(self.duration),
            @"size":@{@"width":@(size.width),@"height":@(size.height)}}];
    }
    BOOL waiting = _player.timeControlStatus == AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate;
    if (waiting != _buffering) {
        _buffering = waiting;
        [self notify:@"buffer" data:@{@"isBuffering":@(waiting)}];
    }
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != &videoStatusKey) {
        [super observeValueForKeyPath:key ofObject:object change:change context:context];
        return;
    }
    __weak NshVideoHost *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        NshVideoHost *host = weak;
        if (object == host.player || object == host.player.currentItem) [host status];
    });
}
- (void)observeTime {
    if (_tick) [_player removeTimeObserver:_tick];
    _tick = nil;
    if (![_playback[@"progress"] boolValue] || _context.offscreen) return;
    double ms = [_playback[@"progressUpdateInterval"] doubleValue];
    CMTime period = CMTimeMakeWithSeconds(MAX(1,ms)/1000,1000);
    __weak NshVideoHost *weak = self;
    __weak AVPlayer *version = _player;
    _tick = [_player addPeriodicTimeObserverForInterval:period queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
        NshVideoHost *host = weak;
        double seconds = CMTimeGetSeconds(time);
        if (host.ready && host.player == version && isfinite(seconds))
            [host notify:@"progress" data:@{@"currentTime":@(seconds),@"duration":@(host.duration)}];
    }];
}
- (void)seekTo:(double)seconds {
    _ended = NO;
    [_player seekToTime:CMTimeMakeWithSeconds(seconds,600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}
- (void)nshCommand:(NSString *)name args:(id)args {
    if ([name isEqual:@"seek"] && [args isKindOfClass:NSNumber.class] && isfinite([args doubleValue])) {
        _seek = args;
        if (_player) [self seekTo:[args doubleValue]];
    }
}
- (void)apply:(NSDictionary *)old {
    if (!old || ![_playback[@"controls"] isEqual:old[@"controls"]]) [self showPlayer];
    if (!old || (old[@"poster"] != _playback[@"poster"] && ![_playback[@"poster"] isEqual:old[@"poster"]])) [self showPoster];
    if (!old || ![_playback[@"progressUpdateInterval"] isEqual:old[@"progressUpdateInterval"]]) [self observeTime];
    _player.muted = _context.offscreen || [_playback[@"muted"] boolValue];
    _player.volume = MIN(1,MAX(0,[_playback[@"volume"] floatValue]));
    float rate = [_playback[@"rate"] floatValue];
    if (@available(macOS 13.0,*)) {
        if (isfinite(rate) && rate > 0) _player.defaultRate = rate;
    }
    if (_context.offscreen) return;
    BOOL toggled = !old || ![_playback[@"paused"] isEqual:old[@"paused"]];
    if ([_playback[@"paused"] boolValue]) {
        if (toggled) [_player pause];
    } else if (toggled || (_player.rate && ![_playback[@"rate"] isEqual:old[@"rate"]])) {
        if (_ended) [self seekTo:0];
        if (isfinite(rate)) _player.rate = rate;
    }
}
- (void)open {
    NSString *src = _playback[@"src"];
    if (!_context || ![src isKindOfClass:NSString.class] || !src.length) return;
    BOOL asset = [src hasPrefix:@"asset:/"];
    if (!asset) {
        NSURL *url = [NSURL URLWithString:src];
        if (!url || ![_lease allows:[NSURLRequest requestWithURL:url]]) {
            [self fail:@"Video access denied" denied:YES];
            return;
        }
        if (_context.offscreen) return;
    }
    _source = [[NshMediaSource alloc] initWithLease:_lease];
    __weak NshVideoHost *weak = self;
    __weak NshMediaSource *version = _source;
    _source.denied = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weak.source && weak.source == version) [weak fail:@"Video redirect denied" denied:YES];
        });
    };
    AVURLAsset *movie = [_source open:src];
    if (!movie) { [self fail:@"Cannot resolve video" denied:NO]; return; }
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:movie];
    _player = [AVPlayer playerWithPlayerItem:item];
    [self notify:@"loadStart" data:nil];
    _end = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
        object:item queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        NshVideoHost *host = weak;
        if (note.object != host.player.currentItem) return;
        [host notify:@"end" data:nil];
        host.ended = YES;
        if ([host.playback[@"repeat"] boolValue] && !host.context.offscreen) {
            [host seekTo:0];
            [host.player play];
        }
    }];
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionInitial context:&videoStatusKey];
    [_player addObserver:self forKeyPath:@"timeControlStatus" options:0 context:&videoStatusKey];
    [self apply:nil];
    if (_seek) [self seekTo:_seek.doubleValue];
}
- (void)setNshProp:(NSString *)name value:(id)value {
    if (![name isEqual:@"playback"] || ![value isKindOfClass:NSDictionary.class]) return;
    NSDictionary *old = _playback;
    _playback = value;
    if (old && [old[@"revision"] isEqual:_playback[@"revision"]] && [old[@"src"] isEqual:_playback[@"src"]]) {
        if (_player) [self apply:old];
        return;
    }
    [self close];
    if (_context.offscreen) { [self open]; return; }
    if (_scheduled) return;
    _scheduled = YES;
    __weak NshVideoHost *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        weak.scheduled = NO;
        [weak open];
    });
}
- (NSDictionary *)snapshot {
    NSMutableDictionary *state = [_playback mutableCopy];
    state[@"resizeMode"] = @[@"contain",@"cover",@"stretch",@"center",@"scale-down"][_fit];
    if (_seek) state[@"seek"] = _seek;
    state[@"attached"] = @((BOOL)(_player && (_picture.player == _player || _controls.player == _player)));
    state[@"silent"] = @((BOOL)(!_player || (_player.muted && !_player.rate)));
    return state;
}
@end

void macos_video_mount(NshMacSurface *s,uint64_t generation,uint32_t node,bool listen,void *store,const void *rules) {
    NshMediaStore *lease = [NshMediaStore new];
    lease.store = store;
    lease.rules = rules;
    NshHostView *v = s->views[@(node)];
    if (!v) return;
    component_install(s,v,NshVideoHost.class,listen,generation);
    ((NshVideoHost *)v.component.control).lease = lease;
}

void macos_video_fit(NshMacSurface *s,uint32_t node,uint8_t fit) {
    NshHostView *view = s->views[@(node)];
    NshVideoHost *video = (NshVideoHost *)view.component.control;
    if ([video isKindOfClass:NshVideoHost.class]) video.fit = fit;
}
