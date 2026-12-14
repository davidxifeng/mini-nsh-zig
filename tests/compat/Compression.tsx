import {mount, signal, Text} from "nsh";
import z, {gzip, gzipSync, gunzipSync, gunzip} from "zlib";
import {Buffer} from "buffer";

function check(ok: boolean, label: string) {
  if (!ok) throw new Error(label);
}
function rejects(fn: () => unknown, kind: typeof Error, label: string) {
  try { fn(); } catch (error) { check(error instanceof kind, label); return; }
  throw new Error("missing " + label);
}
const raw = "abcあ".repeat(100);
const size = Buffer.byteLength(raw);
const options = Object.freeze({maxOutputLength: size});
const codecs = [
  [z.deflateSync, z.inflateSync], [z.deflateRawSync, z.inflateRawSync], [gzipSync, gunzipSync],
  [z.brotliCompressSync, z.brotliDecompressSync], [z.zstdCompressSync, z.zstdDecompressSync],
];
for (const [encode, decode] of codecs) {
  const data = encode(raw);
  check(Buffer.isBuffer(data) && data.length < size, "compressed bytes");
  check(decode(data, options).toString() === raw, "exact limit");
  rejects(() => decode(data, {maxOutputLength: size - 1}), RangeError, "output limit");
}
const view = new Uint8Array([1,2,3,4]).subarray(1,3);
check(gunzipSync(gzipSync(view)).toString("hex") === "0203", "slice");
check(gunzipSync(gzipSync(""), {maxOutputLength:0}).length === 0, "empty");
rejects(() => gunzipSync(view), Error, "invalid stream");
rejects(() => gunzipSync(view, {maxOutputLength:-1}), RangeError, "negative");
rejects(() => gunzipSync(view, {maxOutputLength:NaN}), RangeError, "NaN");
rejects(() => gunzipSync(view, {maxOutputLength:"1" as any}), TypeError, "non-number");
const done = signal(0);
let synchronous = true;
gzip(raw, {level:1}, (err, data) => {
  check(!synchronous && err === null, "async compression");
  gunzip(data, (e, value) => {
    check(e === null && value.toString() === raw, "async decompression");
    done.set(done() + 1);
  });
  gunzip(data, {maxOutputLength:1}, e => {
    check(e instanceof RangeError, "async limit");
    done.set(done() + 1);
  });
});
synchronous = false;
mount(() => <Text>{"compression " + done()}</Text>);
