//! Ownership boundary for syntect. Zig owns the incremental line index and
//! classifies scopes. No parser ever borrows text from a previous call.
use std::{cell::RefCell, collections::HashMap, ffi::c_void, sync::OnceLock};
use syntect::parsing::{ParseState, Scope, ScopeStack, SyntaxSet};

static GRAMMARS: OnceLock<SyntaxSet> = OnceLock::new();

thread_local! {
    static KINDS: RefCell<HashMap<Scope, u8>> = RefCell::default();
}

#[derive(Clone, PartialEq, Eq)]
struct State(ParseState, ScopeStack);

type Classify = extern "C" fn(*const u8, usize) -> u8;
type Emit = extern "C" fn(*mut c_void, usize, usize, u8);

#[unsafe(no_mangle)]
unsafe extern "C" fn nsh_grammar_open(name: *const u8, len: usize) -> *mut State {
    let set = GRAMMARS.get_or_init(two_face::syntax::extra_newlines);
    let Ok(language) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(name, len) }) else {
        return std::ptr::null_mut();
    };
    let Some(syntax) = set
        .find_syntax_by_token(language)
        .or_else(|| {
            language
                .rsplit_once('.')
                .and_then(|(_, ext)| set.find_syntax_by_extension(ext))
        })
        .filter(|s| s.name != "Plain Text")
    else {
        return std::ptr::null_mut();
    };
    Box::into_raw(Box::new(State(ParseState::new(syntax), ScopeStack::new())))
}

#[unsafe(no_mangle)]
unsafe extern "C" fn nsh_grammar_free(state: *mut State) {
    drop(unsafe { Box::from_raw(state) });
}

#[unsafe(no_mangle)]
extern "C" fn nsh_grammar_equal(a: &State, b: &State) -> bool {
    a == b
}

// The caller serializes access to a document. Input includes a final LF,
// synthesized for an unterminated last line. Do not style the LF itself.
#[unsafe(no_mangle)]
unsafe extern "C" fn nsh_grammar_line(
    before: &State,
    bytes: *const u8,
    len: usize,
    ctx: *mut c_void,
    classify: Classify,
    emit: Emit,
) -> *mut State {
    let mut next = before.clone();
    let Ok(text) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(bytes, len) }) else {
        return Box::into_raw(Box::new(next));
    };
    let set = GRAMMARS.get().unwrap();
    let Ok(ops) = next.0.parse_line(text, set) else {
        return Box::into_raw(Box::new(before.clone()));
    };
    KINDS.with_borrow_mut(|cache| {
        let mut from = 0;
        let mut span = |end: usize, scopes: &ScopeStack| {
            let to = end.min(len.saturating_sub(1));
            if from >= to {
                return;
            }
            for scope in scopes.as_slice().iter().rev() {
                let kind = *cache.entry(*scope).or_insert_with(|| {
                    let key = scope.build_string();
                    classify(key.as_ptr(), key.len())
                });
                if kind != 0 {
                    emit(ctx, from, to, kind);
                    break;
                }
            }
            from = to;
        };
        for (at, op) in ops {
            span(at, &next.1);
            let _ = next.1.apply(&op);
        }
        span(len, &next.1);
    });
    Box::into_raw(Box::new(next))
}
