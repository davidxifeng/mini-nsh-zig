#pragma once
#include <CoreText/CoreText.h>
#include <stdint.h>

// Handles are process-local, never serialized or assigned to node ownership.
uint32_t nsh_font_name(const char *utf8, size_t len);
CTFontRef nsh_copy_family_font(uint32_t key, CGFloat size, bool bold) CF_RETURNS_RETAINED;
uint32_t nsh_font_revision(void);
void nsh_font_changed(void);

typedef struct { uint8_t tag[4]; uint32_t value; } NshFontFeature;
// Up to 102 explicit features plus five variants. Explicit tags take priority.
bool nsh_font_no_kern(uint16_t key);
size_t nsh_font_settings(uint16_t key,uint8_t variant,NshFontFeature *out);
CTFontRef nsh_copy_feature_font(CTFontRef font,uint16_t key,uint8_t variant) CF_RETURNS_RETAINED;
