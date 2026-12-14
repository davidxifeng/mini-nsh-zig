// Evaluated on first use in each VM. QuickJS handles the bulk byte conversions.
(function (encode, decode, asset, allocationLimit) {
  function utf8(value) {
    return /^(utf-?8|unicode-1-1-utf-8)$/i.test(value);
  }
  function view(bytes) {
    if (bytes instanceof ArrayBuffer) return new Uint8Array(bytes);
    if (ArrayBuffer.isView(bytes)) return new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    throw new TypeError("expected a buffer or view");
  }
  function binaryString(units) {
    // Keep the argument count bounded even for multi-megabyte vault images.
    let value = "";
    for (let i=0; i<units.length; i+=8192)
      value += String.fromCharCode(...units.subarray(i,i+8192));
    return value;
  }
  function btoa(data) {
    if (!arguments.length) throw TypeError("expected a binary string");
    const text = String(data);
    const bytes = new Uint8Array(text.length);
    for (let i=0; i<text.length; ++i) {
      const unit = text.charCodeAt(i);
      if (unit > 255) throw new DOMException("Expected a byte string","InvalidCharacterError");
      bytes[i] = unit;
    }
    return bytes.toBase64();
  }
  function atob(data) {
    if (!arguments.length) throw TypeError("expected a base64 string");
    const text = String(data);
    try { return binaryString(Uint8Array.fromBase64(text)); }
    catch (e) {
      if (!(e instanceof SyntaxError)) throw e;
      throw new DOMException("Invalid base64","InvalidCharacterError");
    }
  }
  class TextEncoder {
    get encoding() { return "utf-8"; }
    encode(input = "") { return encode(String(input).toWellFormed()); }
    encodeInto(input,destination) {
      if (!(destination instanceof Uint8Array)) throw TypeError("expected a Uint8Array");
      const text = String(input);
      let read = 0, written = 0;
      while (read < text.length && written < destination.length) {
        let cp = text.codePointAt(read);
        if (cp < 128) {
          destination[written++] = cp;
          ++read;
          continue;
        }
        if (cp >= 0xd800 && cp <= 0xdfff) cp = 0xfffd;
        const size = cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
        if (written + size > destination.length) break;
        destination[written++] = (size === 2 ? 0xc0 : size === 3 ? 0xe0 : 0xf0) | (cp >> ((size-1)*6));
        for (let shift = (size-2)*6; shift >= 0; shift -= 6)
          destination[written++] = 0x80 | ((cp >> shift) & 63);
        read += size === 4 ? 2 : 1;
      }
      return {read,written};
    }
  }
  const win1252 = "€\x81‚ƒ„…†‡ˆ‰Š‹Œ\x8dŽ\x8f\x90‘’“”•–—˜™š›œ\x9džŸ";
  function textEncoding(name) {
    if (utf8(name)) return "utf-8";
    if (/^(utf-16(le)?|ucs-2|unicode|unicodefeff|csunicode|iso-10646-ucs-2)$/.test(name)) return "utf-16le";
    if (name === "utf-16be" || name === "unicodefffe") return "utf-16be";
    if (/^(windows-1252|cp1252|x-cp1252|latin1|l1|iso-?8859-1|ascii|us-ascii|ansi_x3.4-1968)$/.test(name)) return "windows-1252";
  }
  class TextDecoder {
    #encoding;
    #tail;
    #started = false;
    constructor(label = "utf-8", options = {}) {
      this.#encoding = textEncoding(String(label).trim().toLowerCase());
      if (!this.#encoding) throw new RangeError("Unknown encoding "+label);
      this.fatal = !!options.fatal;
      this.ignoreBOM = !!options.ignoreBOM;
    }
    get encoding() { return this.#encoding; }
    #legacy(bytes,stream) {
      if (this.#encoding === "windows-1252") {
        const units = new Uint16Array(bytes.length);
        for (let i=0; i<bytes.length; i++) {
          const b = bytes[i];
          units[i] = b >= 128 && b < 160 ? win1252.charCodeAt(b-128) : b;
        }
        return binaryString(units);
      }
      const le = this.#encoding === "utf-16le";
      const units = new Uint16Array(bytes.length >> 1);
      for (let i=0; i<units.length; i++) {
        const a = bytes[2*i], b = bytes[2*i+1];
        units[i] = le ? a | b << 8 : a << 8 | b;
      }
      // A trailing lead surrogate and an odd byte can belong to the next chunk.
      const lead = units.at(-1) >= 0xd800 && units.at(-1) <= 0xdbff;
      const end = units.length - (lead ? 1 : 0);
      const trailing = end * 2 < bytes.length;
      if (trailing && stream) this.#tail = bytes.slice(end * 2);
      const text = binaryString(units.subarray(0,end));
      if (this.fatal && ((!stream && trailing) || !text.isWellFormed())) throw TypeError("invalid UTF-16");
      return text.toWellFormed() + (trailing && !stream ? "\ufffd" : "");
    }
    decode(input = new Uint8Array(), {stream = false} = {}) {
      let bytes = view(input);
      if (this.#tail) {
        const joined = new Uint8Array(this.#tail.length + bytes.length);
        joined.set(this.#tail);
        joined.set(bytes, this.#tail.length);
        bytes = joined;
        this.#tail = undefined;
      }
      if (stream && bytes.length && this.#encoding === "utf-8") {
        // A UTF-8 character split across chunks needs at most three saved bytes.
        let i = bytes.length - 1;
        while (i > 0 && bytes.length - i < 4 && (bytes[i] & 192) === 128) i--;
        const b = bytes[i];
        const need = b < 194 || b > 244 ? 1 : b < 224 ? 2 : b < 240 ? 3 : 4;
        const next = bytes[i+1];
        const impossible = (b === 0xe0 && next < 0xa0) || (b === 0xed && next > 0x9f) ||
          (b === 0xf0 && next < 0x90) || (b === 0xf4 && next > 0x8f);
        if (!impossible && bytes.length - i < need) {
          this.#tail = bytes.slice(i);
          bytes = bytes.subarray(0, i);
        }
      }
      let text;
      try { text = this.#encoding === "utf-8" ? decode(bytes, this.fatal) : this.#legacy(bytes,stream); }
      catch (e) { this.#tail = undefined; this.#started = false; throw e; }
      const strip = !this.#started && !this.ignoreBOM && text.charCodeAt(0) === 0xfeff;
      this.#started = stream && (this.#started || text.length > 0);
      return strip ? text.slice(1) : text;
    }
  }
  function bufferEncoding(label) {
    const name = String(label).trim().toLowerCase();
    if (name === "hex" || name === "base64" || name === "base64url") return name;
    if (name === "ucs2" || name === "utf16le") return "utf-16le";
    if (/^(buffer|unicode11utf8|unicode20utf8|x-unicode20utf8)$/.test(name)) return "utf-8";
    if (/^(cp819|csisolatin1|ibm819|iso-ir-100|iso88591|iso_8859-1(:1987)?)$/.test(name)) return "windows-1252";
    return textEncoding(name);
  }
  function allocate(size, name) {
    if (typeof size !== "number" || size < 0) throw new TypeError("expected a nonnegative size");
    if (size > allocationLimit) {
      const err = new RangeError(name + ": the size " + size + " is over the VM's " + allocationLimit + "-byte limit");
      err.code = "ERR_OUT_OF_RANGE";
      throw err;
    }
    // QuickJS zeroes fresh typed arrays, including both unsafe variants.
    return new Buffer(size);
  }
  class Buffer extends Uint8Array {
    static from(value, encoding, length) {
      if (value instanceof ArrayBuffer) return new Buffer(value, encoding, length);
      if (typeof value === "string") {
        let bytes;
        const label = encoding == null || encoding === "utf8" ? "utf-8" : bufferEncoding(encoding);
        switch (label) {
          // LLRT consumes UTF-8 string bytes for the Windows-1252 labels.
          case "windows-1252":
          case "utf-8": bytes = encode(value.toWellFormed()); break;
          case "utf-16le":
          case "utf-16be": {
            const le = label === "utf-16le";
            const out = new Buffer(value.length * 2);
            const data = new DataView(out.buffer);
            for (let i=0; i<value.length; ++i) data.setUint16(i*2, value.charCodeAt(i), le);
            return out;
          }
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
    static isEncoding(value) { return typeof value === "string" && !!bufferEncoding(value); }
    static allocUnsafe(size) { return allocate(size, "Buffer.allocUnsafe"); }
    static allocUnsafeSlow(size) { return allocate(size, "Buffer.allocUnsafeSlow"); }
    static alloc(size, fill = 0, encoding) {
      const out = allocate(size, "Buffer.alloc");
      if (!out.length || !fill) return out;
      if (typeof fill === "number") return out.fill(fill);
      const pattern = typeof fill === "string" ? Buffer.from(fill, encoding) : view(fill);
      if (!pattern.length) return out;
      if (pattern.length === 1) return out.fill(pattern[0]);
      out.set(pattern.length <= out.length ? pattern : pattern.subarray(0, out.length));
      // Double the initialized prefix with bulk copies, including a partial tail.
      for (let n = pattern.length; n < out.length; n *= 2) out.copyWithin(n, 0, n);
      return out;
    }
    static concat(list, totalLength) {
      if (!Array.isArray(list)) throw new TypeError("expected a list of byte arrays");
      if (totalLength !== undefined && (!Number.isSafeInteger(totalLength) || totalLength < 0))
        throw new RangeError("invalid totalLength");
      let length = 0;
      for (const part of list) {
        if (!(part instanceof Uint8Array)) throw new TypeError("expected a Uint8Array");
        length += part.length;
        if (totalLength !== undefined && length >= totalLength) { length = totalLength; break; }
      }
      const out = allocate(length, "Buffer.concat");
      let at = 0;
      for (const part of list) {
        const left = length - at;
        if (!left) break;
        if (part.length > left) {
          out.set(part.subarray(0, left), at);
          break;
        }
        out.set(part, at);
        at += part.length;
      }
      return out;
    }
    static byteLength(value, encoding) {
      return typeof value === "string" ? Buffer.from(value, encoding).length : view(value).byteLength;
    }
    slice(start, end) { return this.subarray(start, end); }
    toString(encoding = "utf8", start = 0, end = this.length) {
      const bytes = start === 0 && end === this.length ? this : this.subarray(Math.max(0, start), Math.max(0, end));
      const label = encoding === "utf8" ? "utf-8" : bufferEncoding(encoding);
      switch (label) {
        case "utf-8": return decode(bytes, false);
        case "windows-1252":
        case "utf-16le":
        case "utf-16be": return new TextDecoder(label, {ignoreBOM:true}).decode(bytes);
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
    stream() { return new Response(this).body; }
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
    return {url, headers:{"content-length":String(size),"content-type":type}, blob};
  }
  return {Buffer, TextEncoder, TextDecoder, Blob, File, nativeFile, fetch, btoa, atob, allocate};
})
