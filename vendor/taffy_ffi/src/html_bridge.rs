//! html5ever owns all nodes and strings until nsh_html_free. No JS or
//! application callbacks run during parsing. Zig reads an immutable tree.
use crate::markdown_bridge::Span;
use html5ever::{ParseOpts, parse_document, tendril::TendrilSink};
use markup5ever_rcdom::{Node, NodeData, RcDom};

#[derive(Default)]
#[repr(C)]
pub struct View {
    node: *const Node,
    name: Span,
    text: Span,
    children: usize,
    attributes: usize,
}

impl From<&Node> for View {
    fn from(node: &Node) -> Self {
        let mut view = View {
            node,
            children: node.children.borrow().len(),
            ..View::default()
        };
        match &node.data {
            NodeData::Element { name, attrs, .. } => {
                view.name = name.local.as_ref().into();
                view.attributes = attrs.borrow().len();
            }
            NodeData::Text { contents } => view.text = contents.borrow().as_ref().into(),
            _ => {}
        }
        view
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_html_parse(src: *const u8, n: usize, out: *mut View) -> *mut RcDom {
    let bytes = unsafe { std::slice::from_raw_parts(src, n) };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return std::ptr::null_mut();
    };
    // Keep parser failures on this side of the C ABI.
    let Ok(dom) = std::panic::catch_unwind(|| {
        Box::new(parse_document(RcDom::default(), ParseOpts::default()).one(text))
    }) else {
        return std::ptr::null_mut();
    };
    unsafe { *out = View::from(dom.document.as_ref()) };
    Box::into_raw(dom)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_html_child(node: *const Node, i: usize, out: *mut View) {
    let children = unsafe { &*node }.children.borrow();
    unsafe { *out = View::from(children[i].as_ref()) };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_html_attr(
    node: *const Node,
    i: usize,
    key: *mut Span,
    val: *mut Span,
) {
    if let NodeData::Element { attrs, .. } = &unsafe { &*node }.data {
        let attrs = attrs.borrow();
        unsafe {
            *key = attrs[i].name.local.as_ref().into();
            *val = attrs[i].value.as_ref().into();
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_html_free(dom: *mut RcDom) {
    drop(unsafe { Box::from_raw(dom) });
}
