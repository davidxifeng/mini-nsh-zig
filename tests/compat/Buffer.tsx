import binary, { Buffer as Bytes, btoa as encode64, atob as decode64 } from "buffer";
import { createText, insert } from "nsh";

function check(value: unknown, label: string) {
  if (!value) throw Error(label);
}
check(Buffer === Bytes, "global identity");
check(encode64 === btoa && decode64 === atob && binary.btoa === btoa, "base64 globals");
const wide = "\0\u0001\xfe\xff".repeat(32769);
check(atob(btoa(wide)) === wide && btoa("\0\x80\xff") === "AID/", "large binary");
check(atob(" aGVs\nbG8 ") === "hello", "whitespace and omitted padding");
for (const bad of [() => btoa("€"), () => atob("a"), () => atob("a*bc"), () => atob("AID_")]) {
  let code = 0;
  try { bad(); } catch (e) { if (e instanceof DOMException) code = e.code; }
  check(code === 5, "invalid data");
}
const text = "A\0さくら🌸";
const bytes = Buffer.from(text);
check(bytes.toString("hex") === "4100e38195e3818fe38289f09f8cb8", "utf8");
check(Buffer.from(bytes.toString("base64"), "base64").toString() === text, "round trip");
const raw = new Uint8Array([1, 0, 128, 255, 1]);
const shared = Bytes.from(raw.buffer, 1, 3);
const copy = Bytes.from(raw.subarray(1, 4));
shared.slice(1, 2)[0] = 7;
check(raw[2] === 7 && copy.toString("base64") === "AID/", "views");
check(Bytes.isBuffer(copy) && !Bytes.isBuffer(raw), "buffer class");
check(Buffer.from("AID_", "base64url").toString("hex") === "0080ff", "url");
check(Buffer.from("").toString() === "", "empty");
check(new TextEncoder().encode("\ud800").join(",") === "239,191,189", "replacement");
const decoder = new TextDecoder("utf-8", {fatal:true});
let result = "";
for (const b of Buffer.from("\ufeff" + text)) result += decoder.decode(new Uint8Array([b]), {stream:true});
check(result + decoder.decode() === text, "split stream");
let rejected = false;
try { decoder.decode(new Uint8Array([255])); } catch { rejected = true; }
check(rejected && decoder.decode(bytes) === text, "fatal recovery");
insert(1, createText("bytes passed"));
