// Installed once per VM, on first use of the global or standard module.
(function (sha256, randomUUID, randomInt, fill, allocate) {
  "use strict";
  const Buffer = globalThis.Buffer;
  function createHash(algorithm) {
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

  return { createHash, randomUUID, randomInt, randomBytes, randomFill, randomFillSync, getRandomValues };
})
