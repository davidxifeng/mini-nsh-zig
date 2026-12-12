#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum AudioOperation { SoundOpen, PlayerOpen, AudioDuration, AudioPlay, AudioPause,
                      AudioSeek, AudioSettings, AudioPosition, AudioRelease };
enum { AudioDecodeError = -1, AudioQuotaError = -2, AudioEnded = -3 };

void *nsh_audio_create(bool silent);
void nsh_audio_destroy(void *context);
void nsh_audio_open(void *context, uint32_t handle, bool sound, const uint8_t *bytes, size_t length);
double nsh_audio_command(void *context, uint32_t handle, enum AudioOperation op,
                         double value, double rate, bool loop);
