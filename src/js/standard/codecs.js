// Evaluated on first use in each VM. QuickJS handles the bulk byte conversions.
(function (encode, decode) {
  function utf8(value) {
    return /^(utf-?8|unicode-1-1-utf-8)$/i.test(value);
  }
  function view(bytes) {
    if (bytes instanceof ArrayBuffer) return new Uint8Array(bytes);
    if (ArrayBuffer.isView(bytes)) return new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    throw new TypeError("expected a buffer or view");
  }
  class TextEncoder {
    get encoding() { return "utf-8"; }
    encode(input = "") { return encode(String(input).toWellFormed()); }
  }
  class TextDecoder {
    #tail;
    #started = false;
    constructor(label = "utf-8", options = {}) {
      if (!utf8(String(label).trim())) throw new RangeError("expected UTF-8");
      this.fatal = !!options.fatal;
      this.ignoreBOM = !!options.ignoreBOM;
    }
    get encoding() { return "utf-8"; }
    decode(input = new Uint8Array(), {stream = false} = {}) {
      let bytes = view(input);
      if (this.#tail) {
        const joined = new Uint8Array(this.#tail.length + bytes.length);
        joined.set(this.#tail);
        joined.set(bytes, this.#tail.length);
        bytes = joined;
        this.#tail = undefined;
      }
      if (stream && bytes.length) {
        // A UTF-8 character split across chunks needs at most three saved bytes.
        let i = bytes.length - 1;
        while (i > 0 && bytes.length - i < 4 && (bytes[i] & 192) === 128) i--;
        const b = bytes[i];
        const need = b < 194 || b > 244 ? 1 : b < 224 ? 2 : b < 240 ? 3 : 4;
        if (bytes.length - i < need) {
          this.#tail = bytes.slice(i);
          bytes = bytes.subarray(0, i);
        }
      }
      let text;
      try { text = decode(bytes, this.fatal); }
      catch (e) { this.#tail = undefined; this.#started = false; throw e; }
      const strip = !this.#started && !this.ignoreBOM && text.charCodeAt(0) === 0xfeff;
      this.#started = stream && (this.#started || text.length > 0);
      return strip ? text.slice(1) : text;
    }
  }
  class Buffer extends Uint8Array {
    static from(value, encoding, length) {
      if (value instanceof ArrayBuffer) return new Buffer(value, encoding, length);
      if (typeof value === "string") {
        let bytes;
        if (encoding == null || utf8(encoding)) bytes = encode(value.toWellFormed());
        else switch (String(encoding).toLowerCase()) {
          case "base64":
          case "base64url":
            bytes = Uint8Array.fromBase64(value.replace(/-/g, "+").replace(/_/g, "/"));
            break;
          case "hex": bytes = Uint8Array.fromHex(value); break;
          default: throw new TypeError("unsupported Buffer encoding");
        }
        return new Buffer(bytes.buffer, bytes.byteOffset, bytes.byteLength);
      }
      if (value === null || typeof value !== "object") throw new TypeError("expected string or bytes");
      return new Buffer(value);
    }
    static isBuffer(value) { return value instanceof Buffer; }
    static alloc(size, fill = 0) { return new Buffer(size).fill(fill); }
    static byteLength(value, encoding) {
      return typeof value === "string" ? Buffer.from(value, encoding).length : view(value).byteLength;
    }
    slice(start, end) { return this.subarray(start, end); }
    toString(encoding = "utf8", start = 0, end = this.length) {
      const bytes = start === 0 && end === this.length ? this : this.subarray(Math.max(0, start), Math.max(0, end));
      if (utf8(encoding)) return decode(bytes, false);
      switch (String(encoding).toLowerCase()) {
        case "base64": return bytes.toBase64();
        case "base64url": return bytes.toBase64({alphabet:"base64url", omitPadding:true});
        case "hex": return bytes.toHex();
        default: throw new TypeError("unsupported Buffer encoding");
      }
    }
  }
  return {Buffer, TextEncoder, TextDecoder};
})
