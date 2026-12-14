
import { mount, Text } from "nsh";

function expectError(name: string, fn: () => unknown) {
  try { fn(); } catch (e) {
    if (e instanceof Error && e.name === name) return;
    throw e;
  }
  throw Error("expected " + name);
}

const lazy = () => typeof Object.getOwnPropertyDescriptor(globalThis, "crypto")?.get === "function";
if (!lazy()) throw Error("eager crypto");
const bytes = crypto.randomBytes(8);
if (!Buffer.isBuffer(bytes) || lazy() || crypto !== globalThis.crypto) throw Error("crypto installation");
expectError("RangeError", () => crypto.randomInt(1, 1));
expectError("RangeError", () => crypto.randomInt(2 ** 48));
expectError("TypeError", () => crypto.randomInt(NaN));
expectError("TypeMismatchError", () => crypto.getRandomValues(new DataView(bytes.buffer)));
expectError("QuotaExceededError", () => crypto.getRandomValues(new Uint16Array(32769)));
if (crypto.randomInt(1) !== 0) throw Error("integer recovery");
mount(() => <Text>crypto global passed</Text>);
