#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum AudioOperation { SoundOpen, PlayerOpen, AudioDuration, AudioPlay, AudioPause,
                      AudioSeek, AudioSettings, AudioPosition, AudioRelease };
enum { AudioDecodeError = -1, AudioQuotaError = -2, AudioEnded = -3 };

typedef void (*AudioWake)(void *, uint64_t);
typedef void (*AudioReceive)(void *, uint32_t, double);
void *nsh_audio_create(bool silent, void *user, AudioWake wake, uint64_t wake_id);
bool nsh_audio_pending(void *context);
void nsh_audio_drain(void *context, AudioReceive receive, void *user);
void nsh_audio_reserve(void *context, uint32_t handle, bool sound);
void nsh_audio_destroy(void *context);
void nsh_audio_open(void *context, uint32_t handle, const uint8_t *bytes, size_t length);
double nsh_audio_command(void *context, uint32_t handle, enum AudioOperation op,
                         double value, double rate, bool loop);
