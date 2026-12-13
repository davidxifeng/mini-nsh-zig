#pragma once
#include <stdint.h>
#include <stddef.h>

// These values are copied by value on the mount path. Only an animating view
// owns a track. See transition.zig for the matching layouts.
enum { NSH_TRANSITION_ALL = 255, NSH_SPRING = 1, NSH_LEGACY = 2 };
typedef struct {
    float duration, delay, params[4];
    uint8_t mask, mode, specified;
} NshTransition;
typedef struct {
    float offsets[4], fractions[4], radii[4];
    uint8_t enabled;
} NshClipInset;
typedef struct {
    float bg[4], bc[4], width, radius, opacity;
    uint8_t has_bg, has_bc;
    NshClipInset inset;
    float blur;
} NshPaint;
typedef struct {
    double starts[5];
    NshPaint from, to;
    NshTransition spec;
    uint8_t active;
} NshTransitionTrack;

typedef struct {
    float duration, delay, easing[4];
    uint32_t iterations;
    float rate;
    uint8_t name, fields;
} NshKeyframes;
void nsh_keyframes_parse(NshKeyframes *,uint8_t,const char *,size_t);
void nsh_transition_parse(NshTransition *,uint8_t,const char *,size_t);
void nsh_transition_start(NshTransitionTrack *,const NshTransition *,const NshPaint *,const NshPaint *,double);
void nsh_transition_sample(NshTransitionTrack *,double,NshPaint *);
