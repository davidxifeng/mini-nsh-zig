#pragma once
#include <stdint.h>

// The recorder and Quartz replay share a fixed layout. A zero slot means
// literal, otherwise the argument reads samples[slot - 1].
#define NSH_CANVAS_METHODS(X) \
    X(save,0) X(restore,0) X(beginPath,0) X(closePath,0) \
    X(moveTo,2) X(lineTo,2) X(quadraticCurveTo,4) X(bezierCurveTo,6) \
    X(rect,4) X(arc,6) X(arcTo,5) X(fill,1) X(stroke,0) X(clip,1) \
    X(fillRect,4) X(strokeRect,4) X(clearRect,4) \
    X(translate,2) X(scale,2) X(rotate,1) X(transform,6) X(setTransform,6) X(resetTransform,0) \
    X(alpha,1) X(lineWidth,1) X(lineCap,1) X(lineJoin,1) X(miterLimit,1) \
    X(fillColor,4) X(strokeColor,4) X(stop,5) X(linear,4) X(radial,6) X(gradient,1) \
    X(pathStart,0) X(pathEnd,0) X(roundRect,4) X(radii,4) \
    X(setLineDash,1) X(dash,1) X(lineDashOffset,1) \
    X(font,0) X(textAlign,1) X(textBaseline,1) X(fillText,3) X(strokeText,3) X(utf8,0) \
    X(ellipse,5) X(angles,3) X(conic,3) X(bitmap,2) X(drawImage,6) X(crop,4)

#define NSH_ENUM(name, arity) Canvas_##name,
typedef enum { NSH_CANVAS_METHODS(NSH_ENUM) } NshCanvasCode;
#undef NSH_ENUM

typedef struct {
    NshCanvasCode code;
    uint32_t slots[6];
    float args[6];
} NshCanvasOp;

// Text and bitmap operations carry the byte length in slots[5], followed
// by inline byte blocks. Static coordinates never enter the JS descriptor.
#define NSH_CANVAS_BYTES (sizeof(NshCanvasOp)-sizeof(NshCanvasCode))
typedef struct { float size; uint32_t family_at; uint16_t weight; uint8_t italic; } NshCanvasFont;
