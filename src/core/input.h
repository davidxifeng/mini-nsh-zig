#pragma once
enum { NshObserveComposition = 1, NshReadOnly = 2, NshObservePaste = 4, NshReportPaste = 8, NshMultiline = 16, NshObserveSize = 32, NshNoCorrect = 64, NshBlurSubmit = 128 };
// Structured payloads on the input callback, mirrored by ops.InputAction.
enum {
    NshFileEnter = 10, NshFileLeave, NshFileDrop, NshComposition, NshPaste, NshContentSize,
    NshPressDown, NshPressUp, NshAxAction,
    NshInputEventEnd,
    NshInputEventCount = NshInputEventEnd - NshFileEnter,
};
