// Installed once per VM, on first use of the global or standard module.
(function (digest, randomUUID, randomInt, fill, allocate) {
  "use strict";
  const Buffer = globalThis.Buffer;
  function bytes(data, encoding) {
    if (typeof data === "string") return Buffer.from(data, encoding);
    if (data instanceof Uint8Array) return data;
    if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    if (data instanceof ArrayBuffer) return new Uint8Array(data);
    throw new TypeError("expected string or bytes");
  }
  function algorithm(name) {
    switch (String(name).toUpperCase()) {
      case "SHA256": case "SHA-256": return 0;
      case "MD5": case "MD-5": return 1;
      case "SHA1": case "SHA-1": return 2;
      case "SHA384": case "SHA-384": return 3;
      case "SHA512": case "SHA-512": return 4;
      default: throw new TypeError("unsupported hash algorithm");
    }
  }
  class Hash {
    #state;
    constructor(id, secret) {
      this.#state = secret === undefined ? digest(id) : digest(id + 5, bytes(secret));
    }
    update(data, encoding) {
      digest(this.#state, bytes(data, encoding));
      return this;
    }
    digest(encoding) {
      const result = digest(this.#state);
      if (typeof result === "number") return result;
      const value = Buffer.from(result.buffer);
      return encoding == null ? value : value.toString(encoding);
    }
  }
  function createHash(name) { return new Hash(algorithm(name)); }
  function createHmac(name, key) {
    if (key === undefined) throw new TypeError("missing HMAC key");
    return new Hash(algorithm(name), key);
  }
  class Sha256 extends Hash { constructor(key) { super(0, key); } }
  class Md5 extends Hash { constructor(key) { super(1, key); } }
  class Sha1 extends Hash { constructor(key) { super(2, key); } }
  class Sha384 extends Hash { constructor(key) { super(3, key); } }
  class Sha512 extends Hash { constructor(key) { super(4, key); } }
  class Crc32 extends Hash { constructor() { super(10); } }
  class Crc32c extends Hash { constructor() { super(11); } }

  function randomBytes(size) {
    const result = allocate(size, "crypto.randomBytes");
    fill(result);
    return result;
  }

  function randomFillSync(target, offset = 0, size) {
    const raw = target instanceof ArrayBuffer;
    if (!raw && !ArrayBuffer.isView(target)) throw new TypeError("expected a buffer or view");
    const length = target.byteLength;
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > length)
      throw new RangeError("The value of offset is out of range");
    if (size === undefined) size = length - offset;
    if (!Number.isSafeInteger(size) || size < 0 || size > length - offset)
      throw new RangeError("The value of size + offset is out of range");
    if (target instanceof Uint8Array && size === length) fill(target);
    else fill(new Uint8Array(raw ? target : target.buffer, raw ? offset : target.byteOffset + offset, size));
    return target;
  }

  function randomFill(target, offset, size, callback) {
    // LLRT parses numeric arguments from the callback backwards. One is a count.
    if (arguments.length === 2) {
      callback = offset;
      offset = 0;
    } else if (arguments.length === 3) {
      callback = size;
      size = offset;
      offset = 0;
    }
    if (typeof callback !== "function") throw new TypeError("Callback required");
    queueMicrotask(() => {
      try { randomFillSync(target, offset, size); }
      catch (error) { callback(error); return; }
      callback(null, target);
    });
  }

  function getRandomValues(target) {
    if (!(target instanceof Uint8Array || target instanceof Uint8ClampedArray ||
          target instanceof Int8Array || target instanceof Uint16Array || target instanceof Int16Array ||
          target instanceof Uint32Array || target instanceof Int32Array ||
          target instanceof BigUint64Array || target instanceof BigInt64Array))
      throw new DOMException("getRandomValues requires an integer TypedArray", "TypeMismatchError");
    if (target.byteLength > 65536)
      throw new DOMException("The requested length exceeds 65,536 bytes", "QuotaExceededError");
    return randomFillSync(target);
  }

  const crypto = { createHash, createHmac, randomUUID, randomInt, randomBytes, randomFill, randomFillSync, getRandomValues };
  return { ...crypto, crypto, Sha256, Sha1, Sha384, Sha512, Md5, Crc32, Crc32c };
})
