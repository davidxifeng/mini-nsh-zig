//! Use the same regex dialect and Unicode folding as NSH. Never retain
//! document bytes. A thread keeps only its most recently compiled query.
use regex::{Regex, RegexBuilder};
use std::{cell::RefCell, ffi::c_void};

struct Pattern {
    query: String,
    flags: u32,
    compiled: Result<Regex, regex::Error>,
}
thread_local! {static LAST: RefCell<Option<Pattern>> = const { RefCell::new(None) };}

type Report = extern "C" fn(*mut c_void, u32, u32, *const u8, usize) -> bool;

fn is_word(c: char) -> bool {
    c == '_' || c.is_alphanumeric()
}
fn whole(text: &str, m: regex::Match<'_>) -> bool {
    !(m.as_str().chars().next().is_some_and(is_word)
        && text[..m.start()].chars().next_back().is_some_and(is_word)
        || m.as_str().chars().next_back().is_some_and(is_word)
            && text[m.end()..].chars().next().is_some_and(is_word))
}

fn scan(
    re: &Regex,
    text: &str,
    flags: u32,
    with: Option<&str>,
    ctx: *mut c_void,
    report: Report,
) -> bool {
    let (mut pos, mut units, mut count) = (0, 0, 0);
    let mut failed = false;
    let mut emit = |m: regex::Match<'_>, replacement: &str| {
        if flags & 4 != 0 && !whole(text, m) {
            return true;
        }
        // UTF-8 byte offsets -> UTF-16 in a single forward scan.
        units += text[pos..m.start()].encode_utf16().count() as u32;
        let start = units;
        units += m.as_str().encode_utf16().count() as u32;
        pos = m.end();
        if !report(ctx, start, units, replacement.as_ptr(), replacement.len()) {
            failed = true;
            return false;
        }
        count += 1;
        count < 10_000
    };
    if let Some(template) = with {
        let mut value = String::new();
        for caps in re.captures_iter(text) {
            value.clear();
            caps.expand(template, &mut value);
            if !emit(caps.get(0).unwrap(), &value) {
                break;
            }
        }
    } else {
        for m in re.find_iter(text) {
            if !emit(m, "") {
                break;
            }
        }
    }
    !failed
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_editor_matches(
    ctx: *mut c_void,
    report: Report,
    src: *const u8,
    n: usize,
    q: *const u8,
    qn: usize,
    flags: u32,
    r: *const u8,
    rn: usize,
) -> bool {
    std::panic::catch_unwind(|| {
        let read = |p, len| std::str::from_utf8(unsafe { std::slice::from_raw_parts(p, len) }).ok();
        let Some(text) = read(src, n) else {
            return false;
        };
        let Some(query) = read(q, qn) else {
            return false;
        };
        if query.is_empty() {
            return true;
        }
        let with = if r.is_null() { None } else { read(r, rn) };
        LAST.with_borrow_mut(|slot| {
            if slot
                .as_ref()
                .is_none_or(|p| p.query != query || p.flags != flags & 3)
            {
                let pattern = if flags & 1 != 0 {
                    query.to_owned()
                } else {
                    regex::escape(query)
                };
                *slot = Some(Pattern {
                    query: query.to_owned(),
                    flags: flags & 3,
                    compiled: RegexBuilder::new(&pattern)
                        .multi_line(true)
                        .case_insensitive(flags & 2 == 0)
                        .build(),
                });
            }
            match &slot.as_ref().unwrap().compiled {
                Ok(re) => scan(re, text, flags, with, ctx, report),
                Err(error) => {
                    let message = error.to_string();
                    report(ctx, u32::MAX, 0, message.as_ptr(), message.len())
                }
            }
        })
    })
    .unwrap_or(false)
}
