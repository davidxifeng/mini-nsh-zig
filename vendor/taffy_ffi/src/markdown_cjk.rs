//! Supply word boundaries missing from markdown-rs before it resolves delimiters.
//! Keep the original byte offsets consumed by Zig's incremental parser.
use markdown::{ParseOptions, mdast::Node};
use regex::Regex;
use std::sync::OnceLock;

// Unicode 18 CJK-friendly width ranges from nsh-base/text_view/markdown/cjk.rs
// (Native Shell, Apache-2.0). Omits emoji, includes Hangul and halfwidth kana.
fn wide(c: char) -> bool {
    matches!(c as u32,
        0x1100..=0x11ff | 0x20a9 | 0x2329..=0x232a | 0x2630..=0x2637 |
        0x268a..=0x268f | 0x2e80..=0x2e99 | 0x2e9b..=0x2ef3 | 0x2f00..=0x2fd5 |
        0x2ff0..=0x303e | 0x3041..=0x3096 | 0x3099..=0x30ff | 0x3105..=0x312f |
        0x3131..=0x318e | 0x3190..=0x31e5 | 0x31ef..=0x321e | 0x3220..=0x3247 |
        0x3250..=0xa48c | 0xa490..=0xa4c6 | 0xa960..=0xa97c | 0xac00..=0xd7a3 |
        0xd7b0..=0xd7c6 | 0xd7cb..=0xd7fb | 0xf900..=0xfaff | 0xfe10..=0xfe19 |
        0xfe30..=0xfe52 | 0xfe54..=0xfe66 | 0xfe68..=0xfe6b | 0xff01..=0xffbe |
        0xffc2..=0xffc7 | 0xffca..=0xffcf | 0xffd2..=0xffd7 | 0xffda..=0xffdc |
        0xffe0..=0xffe6 | 0xffe8..=0xffee | 0x16fe0..=0x16fe4 | 0x16ff0..=0x16ff6 |
        0x17000..=0x18cda | 0x18cff..=0x18d20 | 0x18d80..=0x18df2 | 0x18e00..=0x19191 |
        0x191a0..=0x191d2 | 0x1aff0..=0x1aff3 | 0x1aff5..=0x1affb | 0x1affd..=0x1affe |
        0x1b000..=0x1b128 | 0x1b132 | 0x1b150..=0x1b152 | 0x1b155 |
        0x1b164..=0x1b168 | 0x1b170..=0x1b2fb | 0x1d300..=0x1d356 | 0x1d360..=0x1d376 |
        0x1f1ae | 0x1f200 | 0x1f202 | 0x1f210..=0x1f219 |
        0x1f21b..=0x1f22e | 0x1f230..=0x1f231 | 0x1f237 | 0x1f23b |
        0x1f240..=0x1f248 | 0x1f260..=0x1f265 | 0x1f7da | 0x20000..=0x3fffd)
}

fn punct(c: char) -> bool {
    if c.is_ascii() {
        return c.is_ascii_punctuation();
    }
    static SET: OnceLock<Regex> = OnceLock::new();
    SET.get_or_init(|| Regex::new(r"[\p{P}\p{S}]").unwrap())
        .is_match(c.encode_utf8(&mut [0; 4]))
}

fn flank(s: &str, start: usize, end: usize) -> Option<usize> {
    let prefix = &s[..start];
    let mut prev = prefix.chars().rev();
    let left = prev.next()?;
    let right = s[end..].chars().next()?;
    if [left, right]
        .iter()
        .any(|c| c.is_whitespace() || matches!(c, '*' | '~' | '_'))
        || prefix.bytes().rev().take_while(|b| *b == b'\\').count() % 2 == 1
    {
        return None;
    }
    let l = punct(left);
    if l == punct(right) {
        return None;
    }
    let variation = matches!(left, '\u{e0100}'..='\u{e01ef}')
        || (matches!(left, '\u{fe00}'..='\u{fe0e}') && prev.next().is_some_and(wide));
    if !wide(left) && !wide(right) && (l || !variation) {
        return None;
    }
    if l && left == '>'
        && prefix
            .trim_end_matches([' ', '\t', '>'])
            .ends_with(['\n', '\r'])
    {
        return None;
    }
    if l && left == '>' && prefix.trim_end_matches([' ', '\t', '>']).is_empty() {
        return None;
    }
    Some(if l { start } else { end })
}

fn url_end(s: &str, i: usize, scanned: &mut usize) -> Option<usize> {
    let b = s.as_bytes();
    let before = i.checked_sub(1).map(|j| b[j]);
    if before.is_some_and(|c| c.is_ascii_alphabetic() || c == b'<') {
        return None;
    }
    let mut len = 0;
    for p in ["https://", "http://", "www."] {
        if b[i..]
            .get(..p.len())
            .is_some_and(|v| v.eq_ignore_ascii_case(p.as_bytes()))
        {
            len = p.len();
            break;
        }
    }
    if len == 0 || (len == 4 && before.is_some_and(|c| !b" \t\n(*_[]~".contains(&c))) {
        return None;
    }
    let prior = s[..i].trim_end_matches([' ', '\t']);
    if prior.ends_with("](") || prior.ends_with("]:") {
        return None;
    }
    // Never rescan a long URL containing further protocol prefixes.
    *scanned = s.len();
    let mut path = false;
    for (j, c) in s[i + len..].char_indices() {
        if c == '<' || c.is_whitespace() {
            *scanned = i + len + j;
            return None;
        }
        if !c.is_ascii()
            && ((!path && wide(c))
                || matches!(c as u32,
            0x2018|0x2019|0x201c|0x201d|0x3000..=0x303f|0xfe10..=0xfe1f|0xfe30..=0xfe6f|
            0xff01..=0xff0f|0xff1a..=0xff20|0xff3b..=0xff40|0xff5b..=0xff65))
        {
            *scanned = i + len + j;
            return Some(*scanned);
        }
        path |= c == '/';
    }
    None
}

const WORD: char = '\u{fdd0}';
const SPACE: char = '\u{85}';
pub fn parse(s: &str, opts: &ParseOptions) -> Option<Node> {
    if s.is_ascii() {
        return markdown::to_mdast(s, opts).ok();
    }
    let mut scanned = 0;
    let mut added = Vec::new();
    let mut buf = String::new();
    let (mut i, mut copied, mut url) = (0, 0, None);
    let b = s.as_bytes();
    while i < b.len() {
        let start = i;
        let c = b[i];
        i += 1;
        if start >= scanned && url.is_none() && matches!(c, b'h' | b'H' | b'w' | b'W') {
            url = url_end(s, start, &mut scanned);
        }
        let (at, mark) = if url == Some(start) {
            url = None;
            (start, SPACE)
        } else if c == b'*' || c == b'~' {
            while i < b.len() && b[i] == c {
                i += 1;
            }
            let Some(pos) = flank(s, start, i) else {
                continue;
            };
            (pos, WORD)
        } else {
            continue;
        };
        buf.push_str(&s[copied..at]);
        buf.push(mark);
        added.push((buf.len(), buf.len() - at));
        copied = at;
    }
    if added.is_empty() {
        return markdown::to_mdast(s, opts).ok();
    }
    buf.push_str(&s[copied..]);
    let mut root = markdown::to_mdast(&buf, opts).ok()?;
    let mut pending = vec![&mut root];
    while let Some(n) = pending.pop() {
        if let Some(pos) = n.position_mut() {
            // Only byte positions cross the ABI.
            for p in [&mut pos.start, &mut pos.end] {
                let count = added.partition_point(|(end, _)| *end <= p.offset);
                if count > 0 {
                    p.offset -= added[count - 1].1;
                }
            }
        }
        clean(n);
        if let Some(children) = n.children_mut() {
            pending.extend(children);
        }
    }
    Some(root)
}

fn clean(n: &mut Node) {
    let strip = |v: &mut String| v.retain(|c| c != WORD && c != SPACE);
    let opt = |v: &mut Option<String>| {
        if let Some(v) = v {
            strip(v);
        }
    };
    match n {
        Node::Text(t) => strip(&mut t.value),
        Node::Html(t) => strip(&mut t.value),
        Node::Yaml(t) => strip(&mut t.value),
        Node::InlineCode(t) => strip(&mut t.value),
        Node::InlineMath(t) => strip(&mut t.value),
        Node::Math(t) => strip(&mut t.value),
        Node::Code(t) => {
            strip(&mut t.value);
            opt(&mut t.lang);
            opt(&mut t.meta);
        }
        Node::Link(t) => {
            strip(&mut t.url);
            opt(&mut t.title);
        }
        Node::Image(t) => {
            strip(&mut t.url);
            strip(&mut t.alt);
            opt(&mut t.title);
        }
        Node::LinkReference(t) => strip(&mut t.identifier),
        Node::ImageReference(t) => {
            strip(&mut t.identifier);
            strip(&mut t.alt);
        }
        Node::Definition(t) => {
            strip(&mut t.identifier);
            strip(&mut t.url);
            opt(&mut t.title);
        }
        Node::FootnoteDefinition(t) => {
            strip(&mut t.identifier);
            opt(&mut t.label);
        }
        Node::FootnoteReference(t) => {
            strip(&mut t.identifier);
            opt(&mut t.label);
        }
        _ => {}
    }
}
