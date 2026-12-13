#pragma once
#include <stdint.h>
#include <stddef.h>

// See ops.Backdrop. Glass values 0, 1, 2 denote none, regular, clear.
typedef struct {
    float blur;
    uint8_t tint[4];
    uint8_t glass, interactive, has_tint, specified;
    uint8_t material, blending, state, blend;
} NshBackdrop;

void nsh_backdrop_parse(NshBackdrop *,uint8_t,const char *,size_t);
