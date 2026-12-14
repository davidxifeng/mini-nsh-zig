
import api, { crypto, randomBytes, randomInt, randomFill, randomFillSync, getRandomValues } from "crypto";
import { mount, signal, Text } from "nsh";

function check(ok: boolean, label: string) {
  if (!ok) throw Error(label);
}
function rejects(fn: () => unknown, test: (e: any) => boolean) {
  try { fn(); } catch (e) { check(test(e), String(e)); return; }
  throw Error("missing error");
}
check(crypto === globalThis.crypto && api.crypto === crypto, "global crypto");
for (const bytes of [randomBytes, api.randomBytes, crypto.randomBytes]) {
  rejects(() => bytes(2 ** 45), e => e instanceof RangeError && (e as any).code === "ERR_OUT_OF_RANGE");
  const b = bytes(32);
  check(Buffer.isBuffer(b) && b.length === 32 && bytes(0).length === 0, "bounded random buffer");
}
check(randomInt(1) === 0 && randomInt(-3, -2) === -3, "exclusive end");
const large = randomInt(2 ** 40, 2 ** 41);
check(Number.isSafeInteger(large) && large >= 2 ** 40 && large < 2 ** 41, "wide range");

const bytes = new Uint8Array(80);
const middle = new Uint32Array(bytes.buffer, 4, 18);
check(randomFillSync(middle, 1, 64) === middle, "view identity");
check(bytes.subarray(0, 5).every(v => !v) && bytes.subarray(69).every(v => !v), "byte boundaries");
check(bytes.subarray(5, 69).some(v => v !== 0), "in-place fill");
rejects(() => randomFillSync(middle, 72, 1), e => e instanceof RangeError);
check(randomFillSync(middle, 72, 0) === middle, "empty end");
const quota = new Uint32Array(16384);
check(getRandomValues(quota) === quota, "integer view at quota");
rejects(() => getRandomValues(new Uint32Array(16385)), e => e instanceof Error);
rejects(() => getRandomValues(new Float32Array(1)), e => e instanceof Error);

const done = signal(0);
let sync = true;
const part = new Uint8Array(80);
randomFill(part, 8, 64, (err, data) => {
  check(!sync && err === null && data === part, "deferred callback");
  check(part.subarray(0, 8).every(v => !v) && part.subarray(72).every(v => !v), "async bounds");
  check(part.subarray(8, 72).some(v => v !== 0), "async fill");
  done.set(done() + 1);
});
randomFill(middle, 73, 0, err => {
  check(!sync && err instanceof RangeError, "deferred error");
  done.set(done() + 1);
});
const prefix = new Uint8Array(96);
randomFill(prefix, 64, (err, data) => {
  check(!err && data === prefix && prefix.subarray(64).every(v => !v) &&
    prefix.subarray(0, 64).some(v => v !== 0), "LLRT single count");
  done.set(done() + 1);
});
sync = false;
mount(() => <Text>{"random checks " + done()}</Text>);
