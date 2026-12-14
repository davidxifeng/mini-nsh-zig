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

  // Service the digest and secret-key paths entirely inside this VM. Keep
  // key material private and never use mutable public metadata for dispatch.
  const internal = Symbol();
  const ByteArray = Uint8Array;
  function source(value) {
    if (typeof value === "string") throw new TypeError("expected binary data");
    return bytes(value);
  }
  function nameOf(value) {
    const name = typeof value === "string" ? value : value?.name;
    if (typeof name !== "string") throw new TypeError("expected algorithm name");
    return name.toUpperCase();
  }
  function sha(value) {
    const name = nameOf(value);
    if (!/^SHA-(1|256|384|512)$/.test(name))
      throw new DOMException("unsupported digest", "NotSupportedError");
    return name;
  }
  function requireHmac(algo) {
    if (nameOf(algo) !== "HMAC") throw new DOMException("unsupported algorithm", "NotSupportedError");
  }
  let keySlot;
  class CryptoKey {
    #slot;
    constructor(token, slot) {
      if (token !== internal) throw new TypeError("Illegal constructor");
      this.#slot = slot;
    }
    static { keySlot = key => key.#slot; }
    get type() { return "secret"; }
    get extractable() { return this.#slot.extractable; }
    get algorithm() {
      const {hash, raw} = this.#slot;
      return {name:"HMAC", hash:{name:hash}, length:raw.length * 8};
    }
    get usages() { return this.#slot.usages.slice(); }
    get [Symbol.toStringTag]() { return "CryptoKey"; }
  }
  function hmacJwk(jwk, hash, extractable, allowed) {
    if (!jwk || jwk.kty !== "oct" || jwk.alg !== "HS"+hash.slice(4))
      throw new DOMException("HMAC key algorithm mismatch", "DataError");
    const {key_ops:ops, ext, k} = jwk;
    if (extractable && ext === false)
      throw new DOMException("JWK is not extractable", "DataError");
    if (ops !== undefined) {
      if (!Array.isArray(ops) || ops.some(op => typeof op !== "string") ||
          new Set(ops).size !== ops.length || allowed.some(op => !ops.includes(op)))
        throw new DOMException("invalid JWK key operations", "DataError");
    }
    // LLRT's URL-safe decoder accepts no padding or nonzero trailing bits.
    if (typeof k !== "string" || !k.length || k.length%4 === 1 || /[^A-Za-z0-9_-]/.test(k))
      throw new DOMException("invalid JWK key material", "DataError");
    try {
      const padded = k + "=".repeat((4-k.length%4)%4);
      return ByteArray.fromBase64(padded,{alphabet:"base64url",lastChunkHandling:"strict"});
    } catch {
      throw new DOMException("invalid JWK key material", "DataError");
    }
  }
  function hmacKey(algo, extractable, usages, data, jwk=false) {
    requireHmac(algo);
    const hash = sha(algo.hash);
    const requested = new Set(usages);
    const allowed = ["sign","verify"].filter(u => requested.has(u));
    if (!allowed.length || allowed.length !== requested.size)
      throw new DOMException("invalid HMAC usages", "SyntaxError");
    if (jwk) data = hmacJwk(data, hash, extractable, allowed);
    const length = algo.length ?? (data ? data.byteLength * 8 : algorithm(hash) >= 3 ? 1024 : 512);
    if (!Number.isSafeInteger(length) || length <= 0 || length % 8 ||
        (data ? length !== data.byteLength * 8 : length > 1024))
      throw new DOMException("invalid HMAC key length", data ? "DataError" : "OperationError");
    // Decoding allocated fresh storage. Caller-owned binary views need a copy.
    const raw = jwk ? data : data ? new ByteArray(data) : randomBytes(length / 8);
    return new CryptoKey(internal, {raw, hash, extractable:!!extractable, usages:allowed,
      sign:allowed.includes("sign"), verify:allowed.includes("verify")});
  }
  function authenticate(algo, key, data, verify, signature) {
    requireHmac(algo);
    const slot = keySlot(key);
    if (!(verify ? slot.verify : slot.sign)) throw new DOMException("key usage denied", "InvalidAccessError");
    const state = digest(algorithm(slot.hash) + 5, slot.raw);
    digest(state, source(data));
    return verify ? digest(state, null, source(signature)) : digest(state).buffer;
  }
  class SubtleCrypto {
    constructor(token) { if (token !== internal) throw new TypeError("Illegal constructor"); }
    get [Symbol.toStringTag]() { return "SubtleCrypto"; }
    async digest(algo, data) {
      const state = digest(algorithm(sha(algo)));
      digest(state, source(data));
      return digest(state).buffer;
    }
    async importKey(format, data, algo, extractable, usages) {
      if (format === "jwk") return hmacKey(algo,extractable,usages,data,true);
      if (format !== "raw" && format !== "raw-secret") throw new DOMException("unsupported key format", "NotSupportedError");
      return hmacKey(algo, extractable, usages, source(data));
    }
    async generateKey(algo, extractable, usages) { return hmacKey(algo, extractable, usages); }
    async exportKey(format, key) {
      const slot = keySlot(key);
      if (!slot.extractable) throw new DOMException("key is not extractable", "InvalidAccessError");
      if (format === "jwk") return {
        key_ops:slot.usages.slice(), ext:true, kty:"oct", alg:"HS"+slot.hash.slice(4),
        k:slot.raw.toBase64({alphabet:"base64url",omitPadding:true}),
      };
      if (format !== "raw" && format !== "raw-secret") throw new DOMException("unsupported key format", "NotSupportedError");
      return new ByteArray(slot.raw).buffer;
    }
    async sign(algo, key, data) { return authenticate(algo, key, data, false); }
    async verify(algo, key, signature, data) { return authenticate(algo, key, data, true, signature); }
  }
  class Crypto {
    constructor(token) { if (token !== internal) throw new TypeError("Illegal constructor"); }
    get [Symbol.toStringTag]() { return "Crypto"; }
  }
  const methods = {createHash, createHmac, randomUUID, randomInt, randomBytes, randomFill, randomFillSync, getRandomValues};
  const crypto = Object.assign(new Crypto(internal), methods, {subtle:new SubtleCrypto(internal)});
  const api = {...methods, crypto, webcrypto:crypto, Sha256, Sha1, Sha384, Sha512, Md5, Crc32, Crc32c};
  return {api, crypto, Crypto, CryptoKey, SubtleCrypto};
})
