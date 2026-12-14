//! LLRT one-shot codecs. Read at most one byte past the VM's output ceiling.
//! No native object or QuickJS pointer survives the call.
use flate2::{Compression, read::*};
use std::{
    ffi::c_void,
    io::{self, Read},
    slice,
};

fn convert(op: u32, src: &[u8], level: i32, limit: usize) -> io::Result<Option<Vec<u8>>> {
    let compression = Compression::new(level.clamp(0, 9) as u32);
    let mut out = Vec::with_capacity(src.len().min(limit).min(128 * 1024));
    fn read(mut stream: impl Read, limit: usize, out: &mut Vec<u8>) -> io::Result<bool> {
        stream.by_ref().take(limit as u64).read_to_end(out)?;
        Ok(out.len() < limit || stream.read(&mut [0])? == 0)
    }
    let complete = match op {
        0 => read(ZlibEncoder::new(src, compression), limit, &mut out)?,
        1 => read(ZlibDecoder::new(src), limit, &mut out)?,
        2 => read(DeflateEncoder::new(src, compression), limit, &mut out)?,
        3 => read(DeflateDecoder::new(src), limit, &mut out)?,
        4 => read(GzEncoder::new(src, compression), limit, &mut out)?,
        5 => read(GzDecoder::new(src), limit, &mut out)?,
        6 => read(
            brotli::CompressorReader::new(src, 8096, 11, 22),
            limit,
            &mut out,
        )?,
        7 => read(brotli::Decompressor::new(src, 8096), limit, &mut out)?,
        8 => read(
            zstd::stream::read::Encoder::with_buffer(src, level)?,
            limit,
            &mut out,
        )?,
        9 => {
            let mut decoder = zstd::Decoder::with_buffer(src)?;
            decoder.window_log_max(26)?;
            read(decoder, limit, &mut out)?
        }
        _ => return Err(io::ErrorKind::InvalidInput.into()),
    };
    Ok(complete.then_some(out))
}

#[unsafe(no_mangle)]
unsafe extern "C" fn nsh_compress(
    op: u32,
    data: *const u8,
    len: usize,
    level: i32,
    limit: usize,
    output: *mut c_void,
    copy: extern "C" fn(*mut c_void, *const u8, usize),
) -> u32 {
    let input = unsafe { slice::from_raw_parts(data, len) };
    match std::panic::catch_unwind(|| convert(op, input, level, limit)) {
        Ok(Ok(Some(result))) => {
            copy(output, result.as_ptr(), result.len());
            0
        }
        Ok(Ok(None)) => 1,
        _ => 2,
    }
}
