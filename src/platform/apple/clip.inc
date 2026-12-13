// NSH visual::set_masks composes an inset with an existing corner mask.
// The same presentation path decides both rendering and hit testing.
static void attach_inset_mask(NshHostView *v) {
    CALayer *owner=v.layer;
    if (v.borderLayer && owner.mask && owner.mask==v.borderLayer->clip) owner=owner.mask;
    if (v.insetMask) {
        if (owner.mask!=v.insetMask) owner.mask=v.insetMask;
        owner=v.insetMask;
    }
    if (owner.mask!=v.gradientMask) owner.mask=v.gradientMask;
}

static void inset_geometry(NshHostView *v) {
    NshClipInset c=v.paint.inset;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!c.enabled) {
        if (v.layer.mask==v.insetMask) v.layer.mask=nil;
        else if (v.layer.mask.mask==v.insetMask) v.layer.mask.mask=nil;
        v.insetMask.mask=nil;
        v.insetMask=nil;
        attach_inset_mask(v);
    } else {
        CGSize size=v.layer.bounds.size;
        CGFloat d[4];
        for (int i=0;i<2;i++) {
            CGFloat extent=i ? size.width : size.height;
            d[i]=c.offsets[i]+c.fractions[i]*extent;
            d[i+2]=c.offsets[i+2]+c.fractions[i+2]*extent;
            CGFloat sum=d[i]+d[i+2];
            if (sum>extent && sum>0) {
                d[i]*=extent/sum;
                d[i+2]=extent-d[i];
            }
        }
        CGFloat radii[]={c.radii[0],c.radii[1],c.radii[3],c.radii[2]};
        CGSize box=CGSizeMake(MAX(0,size.width-d[1]-d[3]),MAX(0,size.height-d[0]-d[2]));
        CGPathRef path=border_contour(box,radii,(CGFloat[4]){0});
        CGAffineTransform origin=CGAffineTransformMakeTranslation(d[3],d[0]);
        CGPathRef shifted=CGPathCreateCopyByTransformingPath(path,&origin);
        if (!v.insetMask) v.insetMask=[CAShapeLayer layer];
        v.insetMask.frame=v.layer.bounds;
        v.insetMask.path=shifted;
        attach_inset_mask(v);
        CGPathRelease(shifted);
        CGPathRelease(path);
    }
    if (v.shadows) shadow_clip(v);
    [CATransaction commit];
}
