//! Return one borrowed UTF-8 slice for the duration of the VM copy.
use std::{ffi::c_void, slice, str};
use url::{Url, quirks};

#[unsafe(no_mangle)]
unsafe extern "C" fn nsh_url_convert(
    op: u32,
    data: *const u8,
    len: usize,
    output: *mut c_void,
    copy: extern "C" fn(*mut c_void, *const u8, usize),
) -> bool {
    let Ok(input) = str::from_utf8(unsafe { slice::from_raw_parts(data, len) }) else {
        return false;
    };
    let result = match op {
        0 => quirks::domain_to_ascii(input),
        1 => quirks::domain_to_unicode(input),
        2 => match Url::from_file_path(input) {
            Ok(url) => String::from(url),
            Err(_) => return false,
        },
        _ => return false,
    };
    copy(output, result.as_ptr(), result.len());
    true
}
