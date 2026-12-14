#pragma once
#include "../../core/canvas.h"
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>

// One geometry implementation for Quartz painting and retained-context
// queries on the VM thread. The latter never touch an AppKit object.
static void canvas_path_add(CGMutablePathRef path,CGAffineTransform m,NshCanvasCode code,
                            const float *a,const float *radii) {
    switch (code) {
    case Canvas_closePath: CGPathCloseSubpath(path); break;
    case Canvas_moveTo: CGPathMoveToPoint(path,&m,a[0],a[1]); break;
    case Canvas_lineTo:
            if (CGPathIsEmpty(path)) CGPathMoveToPoint(path,&m,a[0],a[1]);
            else CGPathAddLineToPoint(path,&m,a[0],a[1]);
            break;
    case Canvas_quadraticCurveTo: CGPathAddQuadCurveToPoint(path,&m,a[0],a[1],a[2],a[3]); break;
    case Canvas_bezierCurveTo: CGPathAddCurveToPoint(path,&m,a[0],a[1],a[2],a[3],a[4],a[5]); break;
    case Canvas_rect: CGPathAddRect(path,&m,CGRectMake(a[0],a[1],a[2],a[3])); break;
    case Canvas_arc:
            if (a[2] >= 0) CGPathAddArc(path,&m,a[0],a[1],a[2],a[3],a[4],a[5]!=0);
            break;
    case Canvas_ellipse: {
        if (!radii || a[2]<0 || a[3]<0) break;
        CGAffineTransform unit = CGAffineTransformTranslate(m,a[0],a[1]);
        unit = CGAffineTransformRotate(unit,a[4]);
        unit = CGAffineTransformScale(unit,fmax(1e-9,a[2]),fmax(1e-9,a[3]));
        const double turn = 2*M_PI;
        double sweep = (double)radii[1]-radii[0];
        bool ccw = radii[2]!=0;
        if (ccw) sweep = -sweep;
        if (sweep >= turn) sweep = turn;
        else if (sweep < 0) { sweep = fmod(sweep,turn); if (sweep < 0) sweep += turn; }
        CGPathAddRelativeArc(path,&unit,0,0,1,radii[0],ccw ? -sweep : sweep);
        break;
    }
    case Canvas_arcTo:
            if (a[4] >= 0) CGPathAddArcToPoint(path,&m,a[0],a[1],a[2],a[3],a[4]);
            break;
    case Canvas_roundRect: {
        if (!radii) break;
        CGFloat w = fabs(a[2]), h = fabs(a[3]);
        CGFloat r[4], scale = 1;
        for (int i = 0; i < 4; ++i) r[i] = fmax(0,radii[i]);
        for (int i = 0; i < 4; ++i) {
            CGFloat sum = r[i]+r[(i+1)%4];
            if (sum > 0) scale = fmin(scale,(i%2 ? h : w)/sum);
        }
        for (int i = 0; i < 4; ++i) r[i] *= scale;
        m = CGAffineTransformTranslate(m,a[0],a[1]);
        m = CGAffineTransformScale(m,a[2]<0 ? -1 : 1,a[3]<0 ? -1 : 1);
        CGPathMoveToPoint(path,&m,r[0],0);
        CGPathAddArcToPoint(path,&m,w,0,w,h,r[1]);
        CGPathAddArcToPoint(path,&m,w,h,0,h,r[2]);
        CGPathAddArcToPoint(path,&m,0,h,0,0,r[3]);
        CGPathAddArcToPoint(path,&m,0,0,w,0,r[0]);
        CGPathCloseSubpath(path);
        break;
    }
    default: break;
    }
}

static CGAffineTransform canvas_transform(CGAffineTransform m,NshCanvasCode code,const float *a) {
    switch (code) {
    case Canvas_translate: return CGAffineTransformTranslate(m,a[0],a[1]);
    case Canvas_scale: return CGAffineTransformScale(m,a[0],a[1]);
    case Canvas_rotate: return CGAffineTransformRotate(m,a[0]);
    case Canvas_transform: case Canvas_setTransform: {
        CGAffineTransform t = CGAffineTransformMake(a[0],a[1],a[2],a[3],a[4],a[5]);
        return code == Canvas_setTransform ? t : CGAffineTransformConcat(t,m);
    }
    case Canvas_resetTransform: return CGAffineTransformIdentity;
    default: return m;
    }
}
