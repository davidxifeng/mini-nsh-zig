#pragma once
#include <stdint.h>

// Compact wire format shared by the JS property reader and AppKit.
// A role change and a state change are independent reactive updates.
enum {
    NshAxAuto, NshAxButton, NshAxHeader, NshAxTab, NshAxImage,
    NshAxText, NshAxLink, NshAxCheckbox, NshAxRadio, NshAxGroup, NshAxSwitch,
};
enum {
    NshAxSelected = 1, NshAxExpanded = 2, NshAxDisabled = 4,
    NshAxInvalid = 8, NshAxChecked = 16, NshAxMixed = 32, NshAxCurrent = 64,
};
typedef struct {
    // Optional booleans use 0 (unspecified), 1 (true), 2 (false).
    uint8_t role, state, hidden, accessible, focusable, details;
} NshAccessibility;
