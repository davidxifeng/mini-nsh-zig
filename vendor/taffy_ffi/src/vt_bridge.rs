//! Streaming parser only. Screen state, modes and the event queue live in Zig.
use std::ffi::c_void;
use unicode_width::UnicodeWidthChar;

type Step = extern "C" fn(*mut c_void, u32, *const u8, usize);
struct Sink(*mut c_void, Step);
impl Sink {
    fn command(&self, kind: u32, payload: &[u8]) {
        (self.1)(self.0, kind, payload.as_ptr(), payload.len())
    }
}
impl vte::Perform for Sink {
    fn print(&mut self, c: char) {
        let width = if c.is_ascii() {
            1
        } else {
            c.width().unwrap_or(0)
        };
        self.command(c as u32 | ((width as u32) << 21), &[]);
    }
    fn execute(&mut self, c: u8) {
        self.command(0x1000000 | c as u32, &[]);
    }
    fn esc_dispatch(&mut self, inter: &[u8], ignore: bool, c: u8) {
        if !ignore && inter.is_empty() {
            self.command(0x2000000 | c as u32, &[]);
        }
    }
    fn csi_dispatch(&mut self, args: &vte::Params, inter: &[u8], ignore: bool, action: char) {
        if ignore || !(inter.is_empty() || inter == b"?") {
            return;
        }
        // vte limits a sequence to 32 parameters including subparameters.
        // The high bit in each u32 marks a continuation after a colon.
        let mut packed = [0u32; 32];
        let mut n = 0;
        for group in args {
            for (index, &value) in group.iter().enumerate() {
                if n == packed.len() {
                    return;
                }
                packed[n] = value as u32 | if index == 0 { 0 } else { 1 << 31 };
                n += 1;
            }
        }
        let kind = 0x3000000 | action as u32 | if inter == b"?" { 0x100 } else { 0 };
        (self.1)(self.0, kind, packed.as_ptr().cast(), n * 4);
    }
    fn osc_dispatch(&mut self, parts: &[&[u8]], _: bool) {
        if let [b"0" | b"2", title, ..] = parts {
            self.command(0x4000000, String::from_utf8_lossy(title).as_bytes());
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn nsh_vt_create() -> *mut vte::Parser {
    Box::into_raw(Box::new(vte::Parser::new()))
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_vt_destroy(parser: *mut vte::Parser) {
    unsafe { drop(Box::from_raw(parser)) };
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nsh_vt_feed(
    parser: *mut vte::Parser,
    state: *mut c_void,
    step: Step,
    bytes: *const u8,
    len: usize,
) {
    unsafe {
        (*parser).advance(
            &mut Sink(state, step),
            std::slice::from_raw_parts(bytes, len),
        );
    }
}
