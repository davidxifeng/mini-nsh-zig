// Evaluated on first use in each VM. QuickJS handles the bulk byte conversions.
(function (encode, decode, asset) {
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
  function mime(s) {
    s = String(s ?? "");
    return /[^\x20-\x7e]/.test(s) ? "" : s.toLowerCase();
  }
  const native = Symbol();
  class Blob {
    #parts = [];
    #size = 0;
    #type;
    constructor(parts = [], options = {}) {
      this.#type = mime(options.type);
      for (const part of parts) {
        if (part instanceof Blob) {
          for (const chunk of part.#parts) this.#parts.push(chunk);
          this.#size += part.#size;
        } else {
          const bytes = part instanceof ArrayBuffer || ArrayBuffer.isView(part)
            ? new Uint8Array(view(part))
            : encode((options.endings === "native" ? String(part).replace(/\r\n?/g, "\n") : String(part)).toWellFormed());
          this.#parts.push({bytes, offset: 0, length: bytes.length});
          this.#size += bytes.length;
        }
      }
      if (options[native]) {
        this.#size = options.size;
        this.#parts = [{read: options[native], offset: 0, length: this.#size}];
      }
    }
    get [Symbol.toStringTag]() { return "Blob"; }
    get size() { return this.#size; }
    get type() { return this.#type; }
    slice(start = 0, end = this.#size, type = "") {
      const index = x => {
        const n = Math.trunc(Number(x)) || 0;
        return n < 0 ? Math.max(0, this.#size + n) : Math.min(n, this.#size);
      };
      const a = index(start), b = index(end), result = new Blob([], {type});
      let at = 0;
      for (const part of this.#parts) {
        if (at >= b) break;
        const offset = Math.max(0, a - at);
        const length = Math.min(b - at, part.length) - offset;
        if (length > 0) {
          result.#parts.push({...part, offset: part.offset + offset, length});
          result.#size += length;
        }
        at += part.length;
      }
      return result;
    }
    async arrayBuffer() {
      // A native file remains outside the JS heap. A slice references the
      // same storage and copies only its requested bytes on read.
      if (this.#parts.length === 1 && this.#parts[0].read) {
        const p = this.#parts[0];
        return p.read(p.offset, p.length);
      }
      const result = new Uint8Array(this.#size);
      let at = 0;
      for (const p of this.#parts) {
        result.set(p.read ? new Uint8Array(p.read(p.offset, p.length))
                         : p.bytes.subarray(p.offset, p.offset + p.length), at);
        at += p.length;
      }
      return result.buffer;
    }
    async bytes() { return new Uint8Array(await this.arrayBuffer()); }
    async text() { return new TextDecoder().decode(await this.bytes()); }
  }
  class File extends Blob {
    #name;
    #modified;
    constructor(parts, name, options = {}) {
      if (arguments.length < 2) throw new TypeError("File needs parts and a name");
      super(parts, options);
      this.#name = String(name).toWellFormed();
      this.#modified = options.lastModified === undefined ? Date.now() : Math.trunc(Number(options.lastModified)) || 0;
    }
    get name() { return this.#name; }
    get lastModified() { return this.#modified; }
    get webkitRelativePath() { return ""; }
    get [Symbol.toStringTag]() { return "File"; }
  }
  function nativeFile(name, type, size, lastModified, read) {
    return new File([], name, {type, size, lastModified, [native]: read});
  }
  const types = {
    html: "text/html; charset=utf-8", js: "text/javascript; charset=utf-8", mjs: "text/javascript; charset=utf-8",
    json: "application/json", map: "application/json", webmanifest: "application/manifest+json", wasm: "application/wasm",
    css: "text/css; charset=utf-8", txt: "text/plain; charset=utf-8", png: "image/png", jpg: "image/jpeg",
    jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", avif: "image/avif", svg: "image/svg+xml",
    ico: "image/x-icon", heic: "image/heic", ttf: "font/ttf", otf: "font/otf", woff: "font/woff", woff2: "font/woff2",
    mp4: "video/mp4", m4v: "video/mp4", webm: "video/webm", mov: "video/quicktime", mp3: "audio/mpeg",
    m4a: "audio/mp4", aac: "audio/aac", wav: "audio/wav", ogg: "audio/ogg", oga: "audio/ogg", opus: "audio/ogg",
    flac: "audio/flac", aif: "audio/aiff", aiff: "audio/aiff", caf: "audio/x-caf",
  };
  class AssetHeaders {
    #values;
    constructor(type, size) {
      this.#values = new Map([["content-length", String(size)], ["content-type", type]]);
    }
    get(key) { return this.#values.get(String(key).toLowerCase()) ?? null; }
    has(key) { return this.get(key) !== null; }
    entries() { return this.#values.entries(); }
    [Symbol.iterator]() { return this.entries(); }
  }
  class AssetResponse {
    #used = false;
    #blob;
    constructor(url, headers, blob) {
      this.url = url;
      this.headers = headers;
      this.#blob = blob;
      Object.freeze(this);
    }
    get status() { return 200; }
    get statusText() { return "OK"; }
    get ok() { return true; }
    get redirected() { return false; }
    get bodyUsed() { return this.#used; }
    clone() {
      if (this.#used) throw TypeError("body already consumed");
      return new AssetResponse(this.url, this.headers, this.#blob);
    }
    async blob() {
      if (this.#used) throw TypeError("body already consumed");
      if (!this.#blob) return new Blob([]);
      this.#used = true;
      return this.#blob;
    }
    async bytes() { return (await this.blob()).bytes(); }
    async arrayBuffer() { return (await this.blob()).arrayBuffer(); }
    async text() { return (await this.blob()).text(); }
    async json() { return JSON.parse(await this.text()); }
  }
  async function fetch(input, init = {}) {
    const url = String(input).split("#", 1)[0].replace(/^asset:/i, "asset:");
    if (!url.startsWith("asset:/")) throw TypeError("fetch only supports bundled asset:/ URLs");
    const method = String(init.method ?? "GET").toUpperCase();
    if ((method !== "GET" && method !== "HEAD") || init.body != null)
      throw TypeError("bundled files require GET or HEAD without a body");
    const path = url.split("?", 1)[0];
    for (const segment of path.slice(7).split("/")) {
      if (!segment || /^(?:\.|%2e){1,2}$/i.test(segment) || /[\\:\0]|%(?:2f|5c|00|3a)/i.test(segment))
        throw TypeError("invalid bundled path");
    }
    const size = asset(path);
    const ext = path.match(/\.([^./]+)$/)?.[1].toLowerCase();
    const type = Object.hasOwn(types, ext) ? types[ext] : "application/octet-stream";
    const blob = method === "HEAD" ? null : new Blob([], {size, type, [native]: (at, n) => asset(path, at, n)});
    return new AssetResponse(url, new AssetHeaders(type, size), blob);
  }
  return {Buffer, TextEncoder, TextDecoder, Blob, File, nativeFile, fetch};
})
