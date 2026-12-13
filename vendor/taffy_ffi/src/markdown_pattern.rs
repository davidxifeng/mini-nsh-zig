//! Same dialect and bounded, thread-local pattern cache as nsh-base.
//! A document owns a handle (including capture scratch), never the source.
use super::Span;
use regex::{CaptureLocations, Regex};
use std::{cell::RefCell, collections::HashMap, ffi::c_void};

thread_local! {static CACHE: RefCell<HashMap<String,Option<Regex>>> = RefCell::new(HashMap::new());}
pub struct Pattern {
    regex: Regex,
    slots: CaptureLocations,
}

impl Span {
    unsafe fn string<'a>(&self) -> Option<&'a str> {
        std::str::from_utf8(unsafe { std::slice::from_raw_parts(self.ptr, self.len) }).ok()
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_pattern(s: Span) -> *mut Pattern {
    std::panic::catch_unwind(|| {
        let query = unsafe { s.string() }?;
        let regex = CACHE.with(|cache| {
            let mut cache = cache.borrow_mut();
            if let Some(compiled) = cache.get(query) {
                return compiled.clone();
            }
            if cache.len() >= 256 {
                cache.clear();
            }
            let value = Regex::new(query).ok();
            cache.insert(query.to_owned(), value.clone());
            value
        })?;
        Some(Box::into_raw(Box::new(Pattern {
            slots: regex.capture_locations(),
            regex,
        })))
    })
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_drop_pattern(p: *mut Pattern) {
    drop(unsafe { Box::from_raw(p) });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_find(
    p: &mut Pattern,
    s: Span,
    mut pos: usize,
    end: &mut usize,
) -> usize {
    // Parsed markdown-rs / html5ever text. Avoid validating the whole
    // paragraph for every match of a pattern in the same string.
    let text = unsafe { std::str::from_utf8_unchecked(std::slice::from_raw_parts(s.ptr, s.len)) };
    while let Some(m) = p.regex.captures_read_at(&mut p.slots, text, pos) {
        if !m.is_empty() {
            *end = m.end();
            return m.start();
        }
        let Some(c) = text[m.start()..].chars().next() else {
            break;
        };
        pos = m.start() + c.len_utf8();
    }
    s.len
}

type Attribute = extern "C" fn(*mut c_void, usize, Span, usize, usize) -> bool;
#[unsafe(no_mangle)]
pub extern "C" fn nsh_md_groups(p: &Pattern, user: *mut c_void, emit: Attribute) -> bool {
    for (i, name) in p.regex.capture_names().enumerate().skip(1) {
        if let Some((a, b)) = p.slots.get(i) {
            if !emit(user, i, name.unwrap_or_default().into(), a, b) {
                return false;
            }
        }
    }
    true
}
