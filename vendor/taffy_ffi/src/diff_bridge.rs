//! Stateless imara-diff adapter. Inputs live through the call. Return
//! one flat slice of half-open intervals, never per-line VM callbacks.
use imara_diff::{Algorithm, Diff, InternedInput};
use std::{ffi::c_void, ops::Range, slice, str};
use unicode_segmentation::UnicodeSegmentation;

fn lines(input: &str, ignore: bool) -> std::borrow::Cow<'_, [u8]> {
    if ignore {
        return input
            .bytes()
            .filter(|c| *c == b'\n' || !c.is_ascii_whitespace())
            .collect::<Vec<_>>()
            .into();
    }
    input.as_bytes().into()
}

fn line_diff(a: &str, b: &str, mode: u32) -> Vec<u32> {
    // Keep even an unterminated final line consisting entirely of spaces.
    // Normalizing first would silently delete that last line.
    let mut input = InternedInput::default();
    let ignore = mode & 1 != 0;
    input.update_before(a.split_inclusive('\n').map(|s| lines(s, ignore)));
    input.update_after(b.split_inclusive('\n').map(|s| lines(s, ignore)));
    let mut diff = Diff::compute(Algorithm::Histogram, &input);
    diff.postprocess_lines(&input);
    let mut out = Vec::new();
    if mode & 2 != 0 {
        let (mut add, mut delete, mut count) = (0, 0, 0);
        for change in diff.hunks() {
            add += change.after.len() as u32;
            delete += change.before.len() as u32;
            count += 1;
        }
        out.extend([add, delete, count]);
    } else {
        for change in diff.hunks() {
            out.extend([
                change.before.start,
                change.before.end,
                change.after.start,
                change.after.end,
            ]);
        }
    }
    out
}

// Split words by grapheme so a combining sequence or ZWJ emoji stays intact.
fn tokens(s: &str, by_char: bool) -> Vec<usize> {
    let mut starts = Vec::new();
    let mut last = 0;
    for (at, g) in s.grapheme_indices(true) {
        let c = g.chars().next().unwrap();
        let class = if by_char
            || matches!(c as u32,0x3040..=0x30ff | 0x3400..=0x4dbf | 0x4e00..=0x9fff |
            0xac00..=0xd7af | 0xf900..=0xfaff | 0x20000..=0x3ffff)
        {
            0
        } else if c.is_whitespace() {
            1
        } else if c.is_alphanumeric() || c == '_' {
            2
        } else {
            0
        };
        if class == 0 || last != class {
            starts.push(at);
        }
        last = class;
    }
    starts.push(s.len());
    starts
}

fn inline(a: &str, b: &str, mode: u32) -> Vec<u32> {
    if a == b || a.is_empty() || b.is_empty() || a.len().max(b.len()) > 10000 {
        return Vec::new();
    }
    let mut input = InternedInput::default();
    let offsets = [tokens(a, mode == 6), tokens(b, mode == 6)];
    input.update_before(offsets[0].windows(2).map(|w| &a[w[0]..w[1]]));
    input.update_after(offsets[1].windows(2).map(|w| &b[w[0]..w[1]]));
    let mut diff = Diff::compute(Algorithm::Myers, &input);
    diff.postprocess_no_heuristic(&input);
    let mut out = Vec::new();
    for (side, line) in [a, b].into_iter().enumerate() {
        let mut ranges: Vec<Range<usize>> = Vec::new();
        let index = &offsets[side];
        for change in diff.hunks() {
            let run = if side == 0 {
                change.before
            } else {
                change.after
            };
            if run.is_empty() {
                continue;
            }
            let r = index[run.start as usize]..index[run.end as usize];
            if mode == 4
                && let Some(prev) = ranges.last_mut()
                && line[prev.end..r.start].chars().nth(1).is_none()
            {
                prev.end = r.end;
            } else {
                ranges.push(r);
            }
        }
        if ranges.iter().map(|r| r.len()).sum::<usize>() * 10 > line.len() * 7 {
            return Vec::new();
        }
        let (mut at, mut pos) = (0, 0);
        for r in ranges {
            let start = pos + line[at..r.start].encode_utf16().count();
            pos = start + line[r.clone()].encode_utf16().count();
            at = r.end;
            out.extend([side as u32, start as u32, pos as u32]);
        }
    }
    out
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_diff_ranges(
    a: *const u8,
    n: usize,
    b: *const u8,
    m: usize,
    mode: u32,
    target: *mut c_void,
    report: extern "C" fn(*mut c_void, *const u32, usize),
) -> bool {
    let (Ok(old), Ok(new)) = (
        str::from_utf8(unsafe { slice::from_raw_parts(a, n) }),
        str::from_utf8(unsafe { slice::from_raw_parts(b, m) }),
    ) else {
        return false;
    };
    let result = match mode {
        0..=3 => line_diff(old, new, mode),
        4..=6 => inline(old, new, mode),
        _ => return false,
    };
    report(target, result.as_ptr(), result.len());
    true
}

// Only non-ASCII lines need segmentation. The caller owns one reusable
// scratch slot per input byte, an upper bound on the number of clusters.
#[repr(C)]
pub struct Cluster {
    units: u32,
    columns: u32,
    flags: u32,
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_diff_clusters(
    bytes: *const u8,
    len: usize,
    out: *mut Cluster,
) -> usize {
    use unicode_width::UnicodeWidthChar;
    let Ok(s) = str::from_utf8(unsafe { slice::from_raw_parts(bytes, len) }) else {
        return 0;
    };
    let mut breaks = unicode_linebreak::linebreaks(s)
        .map(|(pos, _)| pos)
        .peekable();
    let mut n = 0;
    for (start, cluster) in s.grapheme_indices(true) {
        while breaks.peek().is_some_and(|pos| *pos < start) {
            breaks.next();
        }
        let first = cluster.chars().next().unwrap();
        let flags = (first.is_whitespace() as u32)
            | (((first == '\t') as u32) << 1)
            | (((breaks.peek() == Some(&start)) as u32) << 2);
        let entry = Cluster {
            units: cluster.encode_utf16().count() as u32,
            columns: cluster
                .chars()
                .filter_map(UnicodeWidthChar::width)
                .sum::<usize>() as u32,
            flags,
        };
        unsafe {
            out.add(n).write(entry);
        }
        n += 1;
    }
    n
}
