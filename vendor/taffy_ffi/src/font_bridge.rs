//! Borrow TrueType/OpenType in place. Decoded WOFF data and the family
//! name are valid only until the synchronous registration callback returns.
use skrifa::raw::{TableProvider, types::NameId};
use std::borrow::Cow;

const LIMIT: usize = 128 * 1024 * 1024;
type Install = extern "C" fn(*const u8, usize) -> bool;

fn sfnt(data: &[u8]) -> Option<Cow<'_, [u8]>> {
    let bytes = match data.get(..4)? {
        b"wOFF" => {
            // Bound both each allocation and the expanded table directory,
            // including entries that reference the same compressed data.
            let n = u16::from_be_bytes(data.get(12..14)?.try_into().ok()?) as usize;
            let mut left = LIMIT;
            for row in data.get(44..44 + n * 20)?.chunks_exact(20) {
                let compressed = u32::from_be_bytes(row[8..12].try_into().ok()?);
                let size = u32::from_be_bytes(row[12..16].try_into().ok()?);
                if compressed > size {
                    return None;
                }
                left = left.checked_sub(size as usize)?;
            }
            wuff::decompress_woff1(data).ok()?
        }
        b"wOF2" => wuff::decompress_woff2(data).ok()?,
        _ => return Some(Cow::Borrowed(data)),
    };
    (bytes.len() <= LIMIT).then_some(Cow::Owned(bytes))
}

fn register(input: &[u8], install: Option<Install>, out: &mut [u8]) -> Option<usize> {
    let data = sfnt(input)?;
    let font = skrifa::FontRef::from_index(&data, 0).ok()?;
    font.head().ok()?;
    let table = font.name().ok()?;
    for kind in [NameId::TYPOGRAPHIC_FAMILY_NAME, NameId::FAMILY_NAME] {
        for row in table.name_record() {
            if row.name_id() != kind
                || !matches!((row.platform_id(), row.encoding_id()), (0, _) | (3, 0 | 1))
            {
                continue;
            }
            let Ok(name) = row.string(table.string_data()) else {
                continue;
            };
            let family: String = name.chars().collect();
            if !family.is_empty() && family.len() <= 1024 && !family.contains('\0') {
                if install.is_some_and(|register| !register(data.as_ptr(), data.len())) {
                    return None;
                }
                out[..family.len()].copy_from_slice(family.as_bytes());
                return Some(family.len());
            }
        }
    }
    None
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_decode_font(
    ptr: *const u8,
    len: usize,
    install: Option<Install>,
    out: *mut u8,
) -> usize {
    if ptr.is_null() || !(12..=LIMIT).contains(&len) {
        return 0;
    }
    let bytes = unsafe { std::slice::from_raw_parts(ptr, len) };
    std::panic::catch_unwind(|| {
        register(bytes, install, unsafe {
            std::slice::from_raw_parts_mut(out, 1024)
        })
    })
    .ok()
    .flatten()
    .unwrap_or_default()
}
