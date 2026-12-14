// One bank per runtime. Only the engine thread touches handles or controls
// players. The serial queue owns PCM buffers, mixer, voices and all decoding.
// Silent tests decode through the same path without creating an output device.
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import "audio.h"

static const NSUInteger maxVoices = 32, maxClips = 64, maxPCM = 16 << 20;

@interface MiniClip : NSObject
@property AVAudioPCMBuffer *buffer;
@property NSData *key;
@property NSUInteger size, refs;
@end
@implementation MiniClip
@end

@interface MiniRecording : NSObject
@property MiniClip *clip;
@property AVAudioPlayer *player;
@property BOOL pending, sound;
@property (atomic) BOOL cancelled;
@property (atomic) double duration; // published last, zero while decoding
@end
@implementation MiniRecording
@end

@interface MiniVoice : NSObject
@property AVAudioPlayerNode *node;
@property AVAudioUnitVarispeed *speed;
@property MiniClip *clip;
@property NSUInteger generation;
@end
@implementation MiniVoice
@end

@interface MiniSpeaker : NSObject
@property BOOL silent;
@property void *user;
@property AudioWake wake;
@property uint64_t wakeID;
@property NSMutableArray<NSNumber *> *ready;
@property NSUInteger pending, queuedBytes;
@property NSMutableDictionary<NSNumber *, MiniRecording *> *handles;
@property dispatch_queue_t queue;
@property NSMutableDictionary<NSData *, MiniClip *> *clips;
@property NSUInteger decoded, generation;
@property AVAudioEngine *engine;
@property NSMutableArray<MiniVoice *> *voices;
@end

static OSStatus readAudio(void *opaque, SInt64 pos, UInt32 count, void *dst, UInt32 *actual) {
    NSData *data = (__bridge NSData *)opaque;
    if (pos < 0) return kAudioFilePositionError;
    *actual = pos < data.length ? (UInt32)MIN(count, data.length - pos) : 0;
    if (*actual) memcpy(dst, (const uint8_t *)data.bytes + pos, *actual);
    return noErr;
}
static SInt64 audioSize(void *opaque) { return [(__bridge NSData *)opaque length]; }

// Decode directly from the granted bytes, never reopen an untrusted path.
static double decode(ExtAudioFileRef file, MiniClip *clip, NSUInteger budget) {
    AudioStreamBasicDescription source;
    UInt32 size = sizeof(source);
    if (ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &source) ||
        !(source.mSampleRate > 0 && source.mSampleRate <= 384000) ||
        !source.mChannelsPerFrame || source.mChannelsPerFrame > 8) return AudioDecodeError;
    SInt64 frames = 0;
    size = sizeof(frames);
    if (ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &frames) ||
        frames <= 0) return AudioDecodeError;
    double duration = frames / source.mSampleRate;
    if (!clip) return duration;
    if (duration > 5 || frames > budget / sizeof(float) / source.mChannelsPerFrame) return AudioQuotaError;
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:source.mSampleRate
                                                                          channels:source.mChannelsPerFrame];
    if (!format || ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                           sizeof(source), format.streamDescription)) return AudioDecodeError;
    UInt32 count = (UInt32)frames;
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:count];
    if (!pcm) return AudioDecodeError;
    pcm.frameLength = count;
    if (ExtAudioFileRead(file, &count, pcm.mutableAudioBufferList) || !count) return AudioDecodeError;
    pcm.frameLength = count;
    clip.buffer = pcm;
    clip.size = frames * sizeof(float) * source.mChannelsPerFrame;
    return count / source.mSampleRate;
}

static double readBytes(NSData *data, MiniClip *clip, NSUInteger budget) {
    AudioFileID file;
    if (AudioFileOpenWithCallbacks((__bridge void *)data, readAudio, NULL, audioSize, NULL, 0, &file))
        return AudioDecodeError;
    ExtAudioFileRef reader;
    double result = AudioDecodeError;
    if (!ExtAudioFileWrapAudioFileID(file, false, &reader)) {
        result = decode(reader, clip, budget);
        ExtAudioFileDispose(reader);
    }
    AudioFileClose(file);
    return result;
}

@implementation MiniSpeaker
- (void)load:(MiniRecording *)record from:(NSData *)data sound:(BOOL)sound {
    if (!sound) {
        if (_silent) {
            record.duration = readBytes(data, nil, 0);
        } else {
            AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithData:data error:nil];
            player.enableRate = YES;
            record.player = player;
            record.duration = player.duration > 0 ? player.duration : AudioDecodeError;
        }
        return;
    }
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSData *key = [NSData dataWithBytes:hash length:sizeof(hash)];
    MiniClip *clip = _clips[key];
    if (!clip) {
        if (_clips.count >= maxClips) { record.duration = AudioQuotaError; return; }
        clip = [MiniClip new];
        double result = readBytes(data, clip, maxPCM - _decoded);
        if (result <= 0) { record.duration = result; return; }
        clip.key = key;
        _clips[key] = clip;
        _decoded += clip.size;
    }
    clip.refs++;
    record.clip = clip;
    record.duration = clip.buffer.frameLength / clip.buffer.format.sampleRate;
}

- (void)idleIfNeeded {
    for (MiniVoice *voice in _voices) if (voice.clip) return;
    NSUInteger generation = _generation;
    __weak MiniSpeaker *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), _queue, ^{
        MiniSpeaker *bank = weak;
        if (bank && bank.generation == generation) [bank.engine pause];
    });
}

- (void)stop:(MiniClip *)clip {
    for (MiniVoice *voice in _voices) {
        if (voice.clip == clip) {
            voice.generation = 0;
            [voice.node stop];
            voice.clip = nil;
        }
    }
    [self idleIfNeeded];
}

- (void)play:(MiniClip *)clip volume:(float)volume rate:(float)rate {
    if (_silent || !clip) return;
    @try {
        if (!_engine) _engine = [AVAudioEngine new];
        MiniVoice *voice;
        for (MiniVoice *v in _voices) if (!v.clip) { voice = v; break; }
        if (!voice && _voices.count == maxVoices) voice = _voices.firstObject;
        if (voice) {
            [_voices removeObject:voice];
            [voice.node stop];
        } else {
            voice = [MiniVoice new];
            voice.node = [AVAudioPlayerNode new];
            voice.speed = [AVAudioUnitVarispeed new];
            [_engine attachNode:voice.node];
            [_engine attachNode:voice.speed];
        }
        [_voices addObject:voice];
        AVAudioFormat *format = clip.buffer.format;
        if (![format isEqual:[voice.node outputFormatForBus:0]] || !voice.generation) {
            [_engine connect:voice.node to:voice.speed format:format];
            [_engine connect:voice.speed to:_engine.mainMixerNode format:format];
        }
        if (!_engine.running && ![_engine startAndReturnError:NULL]) { voice.clip = nil; return; }
        voice.node.volume = volume;
        voice.speed.rate = rate;
        voice.clip = clip;
        NSUInteger ticket = ++_generation;
        voice.generation = ticket;
        __weak MiniSpeaker *weak = self;
        __weak MiniVoice *slot = voice;
        dispatch_queue_t queue = _queue;
        [voice.node scheduleBuffer:clip.buffer completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack
            completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) {
                dispatch_async(queue, ^{
                    MiniVoice *finished = slot;
                    if (finished.generation != ticket) return;
                    finished.clip = nil;
                    [weak idleIfNeeded];
                });
            }];
        [voice.node play];
    } @catch (NSException *exception) {
        // A disappearing device must not take down the script or the app.
        [_engine stop];
        _engine = nil;
        [_voices removeAllObjects];
    }
}
@end

void *nsh_audio_create(bool silent, void *user, AudioWake wake, uint64_t wakeID) {
    @autoreleasepool {
        MiniSpeaker *bank = [MiniSpeaker new];
        bank.queue = dispatch_queue_create("mini-nsh.audio", dispatch_queue_attr_make_with_autorelease_frequency(
                    DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM));
        bank.silent = silent;
        bank.user = user;
        bank.wake = wake;
        bank.wakeID = wakeID;
        bank.ready = [NSMutableArray new];
        bank.handles = [NSMutableDictionary new];
        bank.clips = [NSMutableDictionary new];
        bank.voices = [NSMutableArray new];
        return (__bridge_retained void *)bank;
    }
}

void nsh_audio_destroy(void *context) {
    @autoreleasepool {
        MiniSpeaker *bank = (__bridge_transfer MiniSpeaker *)context;
        // Disconnect before the VM goes away. Never join a slow decoder on
        // reload. A running job can only retain its own bank and immutable bytes.
        @synchronized (bank) { bank.user = NULL; }
        for (MiniRecording *record in bank.handles.allValues) {
            record.cancelled = YES;
            if (!record.pending) [record.player stop];
        }
        [bank.handles removeAllObjects];
        dispatch_async(bank.queue, ^{ [bank.engine stop]; });
    }
}

bool nsh_audio_pending(void *context) {
    @autoreleasepool {
        return [(__bridge MiniSpeaker *)context pending] != 0;
    }
}

void nsh_audio_reserve(void *context, uint32_t handle, bool sound) {
    @autoreleasepool {
        MiniSpeaker *bank = (__bridge MiniSpeaker *)context;
        MiniRecording *record = [MiniRecording new];
        record.pending = YES;
        record.sound = sound;
        bank.pending++;
        bank.handles[@(handle)] = record;
    }
}

// Only the engine thread looks up handles and enters JS. Worker completions
// carry just ids, batched into one wake until the engine drains them.
void nsh_audio_drain(void *context, AudioReceive receive, void *user) {
    @autoreleasepool {
        MiniSpeaker *bank = (__bridge MiniSpeaker *)context;
        NSArray *ready;
        @synchronized (bank) {
            ready = bank.ready;
            bank.ready = [NSMutableArray new];
        }
        for (NSNumber *handle in ready) {
            MiniRecording *record = bank.handles[handle];
            if (!record.pending) continue;
            record.pending = NO;
            bank.pending--;
            receive(user, handle.unsignedIntValue, record.duration);
        }
    }
}

static void publish(MiniSpeaker *bank, MiniRecording *record, uint32_t handle, size_t length) {
    @synchronized (bank) {
        bank.queuedBytes -= length;
        if (!bank.user || record.cancelled) return;
        [bank.ready addObject:@(handle)];
        if (bank.ready.count == 1) bank.wake(bank.user, bank.wakeID);
    }
}

void nsh_audio_open(void *context, uint32_t handle, const uint8_t *bytes, size_t length) {
    @autoreleasepool {
        MiniSpeaker *bank = (__bridge MiniSpeaker *)context;
        MiniRecording *record = bank.handles[@(handle)];
        if (!record) return; // disposed during a granted file read
        BOOL allowed;
        @synchronized (bank) {
            allowed = (!record.sound || length <= (8 << 20)) && length <= (64 << 20) - bank.queuedBytes;
            if (allowed) bank.queuedBytes += length;
        }
        if (!allowed) {
            record.duration = AudioQuotaError;
            publish(bank, record, handle, 0);
            return;
        }
        NSData *data = [NSData dataWithBytes:bytes length:length];
        dispatch_async(bank.queue, ^{
            @autoreleasepool {
                @try {
                    if (!record.cancelled) [bank load:record from:data sound:record.sound];
                } @catch (NSException *exception) { record.duration = AudioDecodeError; }
                publish(bank, record, handle, length);
            }
        });
    }
}

double nsh_audio_command(void *context, uint32_t handle, enum AudioOperation op,
                         double value, double rate, bool loop) {
    @autoreleasepool {
        MiniSpeaker *bank = (__bridge MiniSpeaker *)context;
        MiniRecording *record = bank.handles[@(handle)];
        if (!record) return AudioDecodeError;
        if (op == AudioDuration) return record.duration;
        if (op == AudioRelease) {
            [bank.handles removeObjectForKey:@(handle)];
            record.cancelled = YES;
            if (record.pending) bank.pending--;
            else [record.player stop];
            dispatch_async(bank.queue, ^{
                MiniClip *clip = record.clip;
                if (clip && !--clip.refs) {
                    if (!bank.silent) [bank stop:clip];
                    bank.decoded -= clip.size;
                    [bank.clips removeObjectForKey:clip.key];
                }
            });
            return 0;
        }
        if (record.pending || bank.silent) return 0;
        if (record.clip) {
            dispatch_async(bank.queue, ^{
                if (op == AudioPlay) [bank play:record.clip volume:value rate:rate];
                if (op == AudioPause) [bank stop:record.clip];
            });
            return 0;
        }
        AVAudioPlayer *player = record.player;
        switch (op) {
            case AudioPlay:
            case AudioSettings:
                player.volume = value;
                player.rate = rate;
                player.numberOfLoops = loop ? -1 : 0;
                if (op == AudioPlay && ![player play]) return AudioDecodeError;
                break;
            case AudioPause: [player pause]; break;
            case AudioSeek: player.currentTime = value; break;
            case AudioPosition: return player.playing ? player.currentTime : AudioEnded;
            default: break;
        }
        return 0;
    }
}
