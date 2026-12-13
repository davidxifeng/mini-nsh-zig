//! Borrowed markdown-rs cursor. No Node layout or Rust-owned string crosses the ABI
//! by value. Views are valid until nsh_md_free. Zig builds the public document.
#[path = "markdown_cjk.rs"]
mod cjk;
#[path = "markdown_pattern.rs"]
mod pattern;
use markdown::{
    ParseOptions,
    mdast::{AlignKind, Node},
};

#[repr(C)]
#[derive(Default)]
pub struct Span {
    ptr: *const u8,
    len: usize,
}

impl From<&str> for Span {
    fn from(s: &str) -> Self {
        Self {
            ptr: s.as_ptr(),
            len: s.len(),
        }
    }
}
fn opt(s: &Option<String>) -> Span {
    s.as_deref().unwrap_or_default().into()
}

#[repr(C)]
#[derive(Default)]
pub struct View {
    children: *const Node,
    count: usize,
    offset: usize,
    text: Span,
    extra: Span,
    title: Span,
    kind: u32,
    flags: u32,
    number: u32,
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_parse(p: *const u8, n: usize, flags: u32) -> *mut Node {
    std::panic::catch_unwind(|| {
        let s = std::str::from_utf8(unsafe { std::slice::from_raw_parts(p, n) }).ok()?;
        let mut opts = ParseOptions::gfm();
        opts.gfm_strikethrough_single_tilde = false;
        opts.constructs.math_flow = flags & 1 != 0;
        opts.constructs.math_text = flags & 1 != 0;
        opts.constructs.frontmatter = flags & 2 != 0;
        Some(Box::into_raw(Box::new(cjk::parse(s, &opts)?)))
    })
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_free(root: *mut Node) {
    // Do not recursively drop an arbitrarily deep document, even on conversion errors.
    let mut pending = vec![*unsafe { Box::from_raw(root) }];
    while let Some(mut node) = pending.pop() {
        if let Some(children) = node.children_mut() {
            pending.append(children);
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_read(nodes: *const Node, index: usize, out: &mut View) {
    let node = unsafe { &*nodes.add(index) };
    let children = node.children().map(Vec::as_slice).unwrap_or_default();
    *out = View {
        children: children.as_ptr(),
        count: children.len(),
        offset: node.position().map_or(0, |pos| pos.start.offset),
        ..View::default()
    };
    // Values shared with Kind in src/js/markdown.zig.
    out.kind = match node {
        Node::Root(_) => 1,
        Node::Paragraph(_) => 2,
        Node::Heading(h) => {
            out.number = h.depth.into();
            3
        }
        Node::Blockquote(_) => 4,
        Node::List(l) => {
            out.number = l.start.unwrap_or(1);
            out.flags = l.ordered as u32 | ((l.spread as u32) << 1);
            5
        }
        Node::ListItem(i) => {
            out.flags = i.checked.map_or(0, |v| 1 + v as u32) | ((i.spread as u32) << 2);
            6
        }
        Node::Code(c) => {
            out.text = c.value.as_str().into();
            out.extra = opt(&c.lang);
            out.title = opt(&c.meta);
            7
        }
        Node::Math(m) => {
            out.text = m.value.as_str().into();
            8
        }
        Node::Table(t) => {
            out.number = t.align.len() as u32;
            9
        }
        Node::TableRow(_) => 10,
        Node::TableCell(_) => 11,
        Node::ThematicBreak(_) => 12,
        Node::Definition(d) => {
            out.text = d.identifier.as_str().into();
            out.extra = d.url.as_str().into();
            out.title = opt(&d.title);
            13
        }
        Node::FootnoteDefinition(d) => {
            out.text = d.identifier.as_str().into();
            out.extra = opt(&d.label);
            14
        }
        Node::Text(t) => {
            out.text = t.value.as_str().into();
            15
        }
        Node::Strong(_) => 16,
        Node::Emphasis(_) => 17,
        Node::Delete(_) => 18,
        Node::InlineCode(c) => {
            out.text = c.value.as_str().into();
            19
        }
        Node::InlineMath(m) => {
            out.text = m.value.as_str().into();
            20
        }
        Node::Break(_) => 21,
        Node::Link(l) => {
            out.text = l.url.as_str().into();
            out.title = opt(&l.title);
            22
        }
        Node::Image(i) => {
            out.text = i.url.as_str().into();
            out.extra = i.alt.as_str().into();
            out.title = opt(&i.title);
            23
        }
        Node::LinkReference(l) => {
            out.text = l.identifier.as_str().into();
            24
        }
        Node::ImageReference(i) => {
            out.text = i.identifier.as_str().into();
            out.extra = i.alt.as_str().into();
            25
        }
        Node::FootnoteReference(n) => {
            out.text = n.identifier.as_str().into();
            out.extra = opt(&n.label);
            26
        }
        Node::Html(h) => {
            out.text = h.value.as_str().into();
            27
        }
        Node::Yaml(y) => {
            out.text = y.value.as_str().into();
            28
        }
        _ => 0,
    };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_align(nodes: *const Node, index: usize, col: usize) -> u8 {
    let Node::Table(t) = (unsafe { &*nodes.add(index) }) else {
        return 0;
    };
    match t.align.get(col) {
        Some(AlignKind::Left) => 1,
        Some(AlignKind::Center) => 2,
        Some(AlignKind::Right) => 3,
        _ => 0,
    }
}

// Unicode classification and case conversion for GitHub-style anchors.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_md_slug(p: *const u8, n: usize, dest: *mut u8, cap: usize) -> usize {
    let Ok(s) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(p, n) }) else {
        return 0;
    };
    let bytes = unsafe { std::slice::from_raw_parts_mut(dest, cap) };
    let mut len = 0;
    for c in s
        .trim()
        .chars()
        .filter(|c| c.is_alphanumeric() || matches!(c, '-' | '_' | ' '))
        .flat_map(char::to_lowercase)
    {
        let ch = if c == ' ' { '-' } else { c };
        if len + ch.len_utf8() > cap {
            return 0;
        }
        len += ch.encode_utf8(&mut bytes[len..]).len();
    }
    len
}
