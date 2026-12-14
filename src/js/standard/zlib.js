import {compress} from "nsh:rt";
import {Buffer} from "buffer";

function bytes(input) {
  if (typeof input === "string") return Buffer.from(input);
  if (ArrayBuffer.isView(input)) return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
  if (input instanceof ArrayBuffer) return new Uint8Array(input);
  throw new TypeError("Expected a string or bytes");
}

function codec(op) {
  function prepare(input, options) {
    const source = bytes(input);
    const limit = options?.maxOutputLength;
    if (limit !== undefined) {
      if (typeof limit !== "number") throw new TypeError("options.maxOutputLength must be a number");
      if (!(limit >= 0)) throw new RangeError("options.maxOutputLength must be a non-negative number");
    }
    const level = op === 8 ? (options?.level ?? 3) : op < 6 && !(op & 1) ? (options?.level ?? 6) : 0;
    return [source, level, Math.min(limit ?? Infinity, 0xffffffff)];
  }
  function sync(input, options) {
    return Buffer.from(compress(op, ...prepare(input, options)));
  }
  function run(input, options, callback) {
    if (arguments.length === 2) { callback = options; options = undefined; }
    if (typeof callback !== "function") throw new TypeError("Callback parameter is not a function");
    const args = prepare(input, options);
    // Like LLRT's scheduled converter, retain the view in this VM only.
    queueMicrotask(() => {
      let output;
      try { output = Buffer.from(compress(op, ...args)); }
      catch (error) { callback(error); return; }
      callback(null, output);
    });
  }
  return [run, sync];
}

export const [deflate, deflateSync] = codec(0);
export const [inflate, inflateSync] = codec(1);
export const [deflateRaw, deflateRawSync] = codec(2);
export const [inflateRaw, inflateRawSync] = codec(3);
export const [gzip, gzipSync] = codec(4);
export const [gunzip, gunzipSync] = codec(5);
export const [brotliCompress, brotliCompressSync] = codec(6);
export const [brotliDecompress, brotliDecompressSync] = codec(7);
export const [zstdCompress, zstdCompressSync] = codec(8);
export const [zstdDecompress, zstdDecompressSync] = codec(9);
export default {
  deflate, deflateSync,
  inflate, inflateSync,
  deflateRaw, deflateRawSync,
  inflateRaw, inflateRawSync,
  gzip, gzipSync,
  gunzip, gunzipSync,
  brotliCompress, brotliCompressSync,
  brotliDecompress, brotliDecompressSync,
  zstdCompress, zstdCompressSync,
  zstdDecompress, zstdDecompressSync,
};
