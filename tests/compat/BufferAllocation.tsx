
import binary, { Buffer, constants, type BufferEncoding } from "buffer";
import { mount, Text } from "nsh";

function check(value: unknown, label: string) {
  if (!value) throw Error(label);
}
check(binary.constants === constants && (constants.MAX_LENGTH >>> 0) === 0xffffffff &&
  constants.MAX_STRING_LENGTH === 0x3fffffff, "limits");
const enc: BufferEncoding = "hex";
check(Buffer.isEncoding(enc) && Buffer.isEncoding(" UTF-8 ") && Buffer.isEncoding("ucs2") &&
  !Buffer.isEncoding("utf/8") && !Buffer.isEncoding(""), "encoding names");
check(Buffer.alloc(7, "ab10", enc).toString(enc) === "ab10ab10ab10ab", "hex fill");
check(Buffer.alloc(3, "é").toString(enc) === "c3a9c3", "truncate UTF-8");
check(Buffer.from("a🌸", "ucs2").toString("utf16le") === "a🌸" &&
  Buffer.from("é", "utf-16be").toString(enc) === "00e9" &&
  Buffer.from([128]).toString("latin1") === "€", "legacy encodings");
const source = new Uint8Array([9, 1, 2, 9]);
const part = source.subarray(1, 3);
const filled = Buffer.alloc(5, part);
check(filled.toString(enc) === "0102010201", "view fill");
const pieces = [Buffer.alloc(0), part, filled];
const joined = Buffer.concat([...pieces, part], 4);
check(Buffer.isBuffer(joined) && joined.toString(enc) === "01020102", "partial concat");
check(Buffer.concat(pieces, 20).length === 7 && Buffer.concat([]).length === 0, "no padding");
source[1] = 8;
check(joined[0] === 1 && filled[0] === 1, "independent storage");
for (const allocate of [Buffer.alloc, Buffer.allocUnsafe, Buffer.allocUnsafeSlow]) {
  const b = allocate(8);
  check(Buffer.isBuffer(b) && b.toString(enc) === "0000000000000000", "zeroed");
  let caught = false;
  try { allocate(2 ** 45); }
  catch (e: any) { caught = e instanceof RangeError && (e as any).code === "ERR_OUT_OF_RANGE"; }
  check(caught && allocate(0).length === 0, "catchable allocation ceiling");
}
mount(() => <Text>Buffer allocation passed</Text>);
