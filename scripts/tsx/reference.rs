//! Benchmark-only C ABI to the checked-out NSH compiler, without bundling.
//! The caller keeps the UTF-8 input live for each call and frees each result once.
use std::{slice, str};

unsafe fn source<'a>(data: *const u8, len: usize) -> &'a str {
    str::from_utf8(unsafe { slice::from_raw_parts(data, len) }).expect("UTF-8 module")
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn lower(
    data: *const u8,
    len: usize,
    out: *mut *mut u8,
    size: *mut usize,
) -> bool {
    let result = nsh_bundler::compile_module("App.tsx", unsafe { source(data, len) }, &[]);
    let ok = result.is_ok();
    let bytes = result.unwrap_or_else(|e| e).into_bytes().into_boxed_slice();
    unsafe {
        *size = bytes.len();
        *out = Box::into_raw(bytes).cast::<u8>();
    }
    ok
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn release(data: *mut u8, len: usize) {
    unsafe { drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(data, len))) };
}

// Run in the controller after timing. Reject residual TypeScript and JSX.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn js_error_offset(data: *const u8, len: usize) -> isize {
    let arena = oxc::allocator::Allocator::default();
    let js = unsafe { source(data, len) };
    let parsed = oxc::parser::Parser::new(&arena, js, oxc::span::SourceType::mjs()).parse();
    if !parsed.fatal_error && parsed.diagnostics.is_empty() {
        return -1;
    }
    parsed
        .diagnostics
        .iter()
        .next()
        .and_then(|d| d.labels.first())
        .map_or(0, |label| label.offset() as isize)
}
