//! Build-time boundary for NSH's locale file formats and compact CLDR tables.
//! File discovery, watches, size limits and archive ownership stay in Zig.
use std::{collections::BTreeSet, ffi::c_void, path::Path};

fn pack(input: &[u8]) -> Result<Option<String>, String> {
    type Inputs = (String, BTreeSet<String>, Option<Vec<String>>, Vec<String>);
    let (dir, files, locales, zones): Inputs =
        serde_json::from_slice(input).map_err(|e| e.to_string())?;
    let translations = if files.is_empty() {
        nsh_i18n::Translations::new()
    } else {
        let visited = std::cell::Cell::new(0);
        let table = rust_i18n_support::try_load_locales(
            &dir,
            |path| {
                if !files.contains(path) || !Path::new(path).is_file() {
                    return true;
                }
                visited.set(visited.get() + 1);
                false
            },
            true,
        )?;
        if visited.get() != files.len() {
            return Err("unreadable locale file".into());
        }
        table
    };
    Ok(nsh_i18n::bundle_json(
        &translations,
        locales.as_deref(),
        &zones,
        |warning| {
            eprintln!("locales: {warning}");
        },
    ))
}

#[unsafe(no_mangle)]
extern "C" fn nsh_pack_i18n(
    ptr: *const u8,
    size: usize,
    context: *mut c_void,
    emit: extern "C" fn(*mut c_void, bool, *const u8, usize) -> bool,
) -> bool {
    let request = unsafe { std::slice::from_raw_parts(ptr, size) };
    match std::panic::catch_unwind(|| pack(request)) {
        Ok(Ok(Some(bytes))) => emit(context, true, bytes.as_ptr(), bytes.len()),
        Ok(Ok(None)) => true,
        Ok(Err(reason)) => emit(context, false, reason.as_ptr(), reason.len()),
        Err(_) => false,
    }
}

#[unsafe(no_mangle)]
extern "C" fn nsh_i18n_english(size: &mut usize) -> *const u8 {
    *size = nsh_i18n::ENGLISH.len();
    nsh_i18n::ENGLISH.as_ptr()
}
