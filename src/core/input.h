#pragma once
enum { NshObserveComposition = 1, NshReadOnly = 2, NshObservePaste = 4, NshReportPaste = 8 };
// Structured payloads on the input callback, mirrored by ops.InputAction.
enum {
    NshFileEnter = 10, NshFileLeave, NshFileDrop, NshComposition, NshPaste,
    NshInputEventEnd,
    NshInputEventCount = NshInputEventEnd - NshFileEnter,
};
