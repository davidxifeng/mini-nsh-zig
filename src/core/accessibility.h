#pragma once
#include <stdint.h>

// Compact wire format shared by the JS property reader and AppKit.
// A role change and a state change are independent reactive updates.
enum {
    NshAxAuto, NshAxButton, NshAxHeader, NshAxTab, NshAxImage,
    NshAxText, NshAxLink, NshAxCheckbox, NshAxRadio, NshAxGroup, NshAxSwitch,
    NshAxListbox, NshAxOption, NshAxRegion, NshAxNavigation, NshAxTree,
    NshAxTreeitem, NshAxMenuitemcheckbox, NshAxMenuitemradio, NshAxDialog, NshAxAlertdialog,
    NshAxTextbox, NshAxTabpanel, NshAxStatus, NshAxToolbar, NshAxRadiogroup,
    NshAxTablist, NshAxSlider, NshAxMenu, NshAxMenuitem, NshAxCombobox,
    NshAxSpinbutton, NshAxAlert, NshAxProgressbar, NshAxGrid, NshAxRow,
    NshAxCell, NshAxTable, NshAxRowgroup, NshAxColumnheader, NshAxAdjustable,
};
enum {
    NshAxSelected = 1, NshAxExpanded = 2, NshAxDisabled = 4,
    NshAxInvalid = 8, NshAxChecked = 16, NshAxMixed = 32, NshAxCurrent = 64,
};
typedef struct {
    // Optional booleans use 0 (unspecified), 1 (true), 2 (false).
    uint8_t role, state, hidden, accessible, focusable, details, importance, live_region, level;
} NshAccessibility;
