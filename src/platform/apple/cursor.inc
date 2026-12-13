// Match nsh-platform-macos input::cursor and frame_resize. Register a
// cursor on the owning view only. No global hide count or cursor stack.
static NSCursor *style_cursor(NshCursor kind) {
    if (@available(macOS 15,*)) {
        NSCursorFrameResizePosition pos;
        NSCursorFrameResizeDirections dirs=NSCursorFrameResizeDirectionsOutward;
        switch (kind) {
            case NshCursorZoomIn: return NSCursor.zoomInCursor;
            case NshCursorZoomOut: return NSCursor.zoomOutCursor;
            case NshCursorColResize: return NSCursor.columnResizeCursor;
            case NshCursorRowResize: return NSCursor.rowResizeCursor;
            case NshCursorNwseResize: dirs=NSCursorFrameResizeDirectionsAll; pos=NSCursorFrameResizePositionTopLeft; break;
            case NshCursorNeswResize: dirs=NSCursorFrameResizeDirectionsAll; pos=NSCursorFrameResizePositionTopRight; break;
            case NshCursorEwResize: dirs=NSCursorFrameResizeDirectionsAll; pos=NSCursorFrameResizePositionRight; break;
            case NshCursorNsResize: dirs=NSCursorFrameResizeDirectionsAll; pos=NSCursorFrameResizePositionTop; break;
            case NshCursorNwResize: pos=NSCursorFrameResizePositionTopLeft; break;
            case NshCursorNeResize: pos=NSCursorFrameResizePositionTopRight; break;
            case NshCursorSeResize: pos=NSCursorFrameResizePositionBottomRight; break;
            case NshCursorSwResize: pos=NSCursorFrameResizePositionBottomLeft; break;
            case NshCursorNResize: pos=NSCursorFrameResizePositionTop; break;
            case NshCursorEResize: pos=NSCursorFrameResizePositionRight; break;
            case NshCursorSResize: pos=NSCursorFrameResizePositionBottom; break;
            case NshCursorWResize: pos=NSCursorFrameResizePositionLeft; break;
            default: goto basic;
        }
        return [NSCursor frameResizeCursorFromPosition:pos inDirections:dirs];
    }
basic:
    switch (kind) {
        case NshCursorPointer: return NSCursor.pointingHandCursor;
        case NshCursorText: return NSCursor.IBeamCursor;
        case NshCursorCrosshair: return NSCursor.crosshairCursor;
        case NshCursorNwseResize: case NshCursorNeswResize:
        case NshCursorNeResize: case NshCursorNwResize: case NshCursorSeResize: case NshCursorSwResize:
        case NshCursorMove: case NshCursorGrab: return NSCursor.openHandCursor;
        case NshCursorGrabbing: return NSCursor.closedHandCursor;
        case NshCursorNotAllowed: return NSCursor.operationNotAllowedCursor;
        case NshCursorColResize: case NshCursorEwResize: return NSCursor.resizeLeftRightCursor;
        case NshCursorRowResize: case NshCursorNsResize: return NSCursor.resizeUpDownCursor;
        case NshCursorNResize: return NSCursor.resizeUpCursor;
        case NshCursorEResize: return NSCursor.resizeRightCursor;
        case NshCursorSResize: return NSCursor.resizeDownCursor;
        case NshCursorWResize: return NSCursor.resizeLeftCursor;
        case NshCursorNone: {
            static NSCursor *empty;
            if (!empty) {
                NSImage *clear=[NSImage imageWithSize:NSMakeSize(1,1) flipped:NO drawingHandler:^BOOL(NSRect r) { return YES; }];
                empty=[[NSCursor alloc] initWithImage:clear hotSpot:NSZeroPoint];
            }
            return empty;
        }
        default: return NSCursor.arrowCursor;
    }
}
