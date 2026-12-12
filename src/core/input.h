#pragma once
// Structured payloads on the input callback, mirrored by ops.InputAction.
enum {
    NshFileEnter = 10, NshFileLeave, NshFileDrop,
    NshInputEventEnd,
    NshInputEventCount = NshInputEventEnd - NshFileEnter,
};
