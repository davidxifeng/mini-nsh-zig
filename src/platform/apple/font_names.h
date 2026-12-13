#pragma once
#include <CoreText/CoreText.h>
#include <stdint.h>

// Handles are process-local, never serialized or assigned to node ownership.
uint32_t nsh_font_name(const char *utf8, size_t len);
CTFontRef nsh_copy_family_font(uint32_t key, CGFloat size, bool bold) CF_RETURNS_RETAINED;
uint32_t nsh_font_revision(void);
void nsh_font_changed(void);
