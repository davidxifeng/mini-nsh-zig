// Use the same Unicode tables as nsh-core TextTransform for non-ASCII
// spans, including contextual lowercase (Greek sigma) and expansions.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_unicode_case(
    src: *const u8,
    len: usize,
    mode: u8,
    out: *mut u8,
    capacity: usize,
) -> usize {
    let Ok(text) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(src, len) }) else {
        return 0;
    };
    let mapped = match mode {
        2 => text.to_uppercase(),
        3 => text.to_lowercase(),
        4 => {
            let mut result = String::with_capacity(len);
            let mut start = true;
            for ch in text.chars() {
                if start && ch.is_alphanumeric() {
                    result.extend(ch.to_uppercase());
                    start = false;
                } else {
                    result.push(ch);
                    start |= ch.is_whitespace();
                }
            }
            result
        }
        _ => return 0,
    };
    if mapped.len() <= capacity {
        unsafe { std::ptr::copy_nonoverlapping(mapped.as_ptr(), out, mapped.len()) };
    }
    mapped.len()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_unicode_words(src: *const u8, n: usize) -> usize {
    use unicode_segmentation::UnicodeSegmentation;
    std::str::from_utf8(unsafe { std::slice::from_raw_parts(src, n) })
        .map(|s| s.unicode_words().count())
        .unwrap_or(0)
}
