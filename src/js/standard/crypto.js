import { sha256, randomUUID } from "nsh:rt";
import { Buffer } from "buffer";

export { randomUUID };
export function createHash(algorithm) {
  if (!/^sha-?256$/i.test(algorithm)) throw new TypeError("unsupported hash algorithm");
  const state = sha256();
  return {
    update(data, encoding) {
      if (typeof data === "string") data = Buffer.from(data, encoding);
      else if (ArrayBuffer.isView(data)) data = new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
      else throw new TypeError("expected string or view");
      sha256(state, data);
      return this;
    },
    digest(encoding) {
      const result = Buffer.from(sha256(state).buffer);
      return encoding == null ? result : result.toString(encoding);
    }
  };
}
export default { createHash, randomUUID };
