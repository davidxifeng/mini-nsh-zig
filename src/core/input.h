#pragma once
enum { NshObserveComposition = 1, NshReadOnly = 2 };
// Structured payloads on the input callback, mirrored by ops.InputAction.
enum {
    NshFileEnter = 10, NshFileLeave, NshFileDrop, NshComposition,
    NshInputEventEnd,
    NshInputEventCount = NshInputEventEnd - NshFileEnter,
};
