// Loaded on first use. Network events arrive in batches on the engine thread.
(function(transport, assetFetch) {
  "use strict";
  const internal = Symbol();
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();

  class DOMException extends Error {
    constructor(message = "", name = "Error") {
      super(message);
      this.name = name;
      this.code = name === "AbortError" ? 20 : name === "TimeoutError" ? 23 : 0;
    }
  }
  class AbortSignal {
    #listeners = new Set();
    #reason;
    onabort = null;
    constructor(key) { if (key !== internal) throw TypeError("Illegal constructor"); }
    get aborted() { return this.#reason !== undefined; }
    get reason() { return this.#reason; }
    throwIfAborted() { if (this.aborted) throw this.reason; }
    addEventListener(type, fn) { if (type === "abort" && fn && !this.aborted) this.#listeners.add(fn); }
    removeEventListener(type, fn) { if (type === "abort") this.#listeners.delete(fn); }
    [internal](reason = new DOMException("The operation was aborted", "AbortError")) {
      if (this.aborted) return;
      this.#reason = reason;
      const event = {type:"abort", target:this, currentTarget:this};
      if (this.onabort) this.#listeners.add(this.onabort);
      for (const fn of this.#listeners) {
        try { typeof fn === "function" ? fn.call(this,event) : fn.handleEvent(event); }
        catch (e) { queueMicrotask(() => { throw e; }); }
      }
      this.#listeners.clear();
    }
    static abort(reason) {
      const signal = new AbortSignal(internal);
      signal[internal](reason);
      return signal;
    }
    static timeout(ms) {
      if (!Number.isFinite(ms) || ms < 0) throw RangeError("invalid timeout");
      const signal = new AbortSignal(internal);
      setTimeout(() => signal[internal](new DOMException("The operation timed out", "TimeoutError")), ms);
      return signal;
    }
    static any(signals) {
      const merged = new AbortSignal(internal), subscriptions = new Map();
      for (const signal of signals) {
        if (!(signal instanceof AbortSignal)) throw TypeError("invalid signal");
        if (signal.aborted) return AbortSignal.abort(signal.reason);
        subscriptions.set(signal, () => {
          for (const [s, fn] of subscriptions) s.removeEventListener("abort",fn);
          merged[internal](signal.reason);
        });
      }
      for (const [s, fn] of subscriptions) s.addEventListener("abort",fn);
      return merged;
    }
  }
  class AbortController {
    #signal = new AbortSignal(internal);
    get signal() { return this.#signal; }
    abort(reason) { this.#signal[internal](reason); }
  }

  function token(name) {
    name = String(name);
    if (!/^[a-z0-9!#$%&'*+.^_|~\x60-]+$/i.test(name)) throw TypeError("invalid HTTP token");
    return name;
  }
  function headerValue(value) {
    const text = String(value).replace(/^[\t ]+|[\t ]+$/g,"");
    if (/[\x00\r\n]/.test(text)) throw TypeError("invalid header");
    return text;
  }
  class Headers {
    #values = new Map();
    constructor(init = {}) {
      for (const pair of init[Symbol.iterator] ? init : Object.entries(init)) {
        if (pair.length !== 2) throw TypeError("invalid headers");
        this.append(pair[0],pair[1]);
      }
    }
    get(key) { return this.#values.get(token(key).toLowerCase()) ?? null; }
    has(key) { return this.get(key) !== null; }
    delete(key) { this.#values.delete(token(key).toLowerCase()); }
    set(key, value) { this.#values.set(token(key).toLowerCase(),headerValue(value)); }
    append(key, value) {
      const old = this.get(key);
      this.set(key, old === null ? value : old + ", " + headerValue(value));
    }
    *keys() { yield* [...this.#values.keys()].sort(); }
    *values() { for (const key of this.keys()) yield this.get(key); }
    *entries() { for (const key of this.keys()) yield [key,this.get(key)]; }
    [Symbol.iterator]() { return this.entries(); }
    forEach(fn, receiver) { for (const [key,value] of this) fn.call(receiver,value,key,this); }
  }

  const pending = new Map();
  // Dropping an unread response must not leave a suspended URLSession
  // task in the VM. A pending read still keeps its stream alive.
  function detach({id,handle}) {
    const entry = pending.get(id);
    if (!entry) return;
    entry.streams.delete(handle);
    if (!entry.streams.size) { transport(id); finish(entry); }
  }
  const forgotten = new FinalizationRegistry(detach);
  let nextID = 1;
  function denied(url) {
    return Object.assign(TypeError("Network access denied"), {code:"ERR_ACCESS_DENIED", permission:"network", resource:url});
  }
  function finish(entry, error) {
    pending.delete(entry.id);
    entry.signal.removeEventListener("abort",entry.abort);
    if (entry.reject) entry.reject(error ?? TypeError("No HTTP response"));
    for (const handle of entry.streams) handle.ref.deref()?.finish(error);
    entry.streams.clear();
  }
  function receive(id, kind, payload) {
    const entry = pending.get(id);
    if (!entry) return;
    try {
      if (kind === 0) {
        const head = JSON.parse(payload);
        const empty = entry.method === "HEAD" || [204,205,304].includes(head.status);
        const response = new Response(empty ? null : new ByteStream(entry), head, internal);
        entry.resolve(response);
        entry.resolve = entry.reject = null;
      } else if (kind === 1) {
        if (!entry.streams.size) { transport(id, payload.length); return; }
        // A clone has independent mutable bytes. Only one branch returns
        // credit, so a slow clone cannot stall a reader using the original.
        const credit = {id};
        let n = entry.streams.size;
        for (const handle of entry.streams) {
          const stream = handle.ref.deref();
          if (stream) stream.push({bytes:--n ? payload.slice() : payload, credit});
          else detach({id,handle});
        }
      } else if (kind === 2) finish(entry);
      else finish(entry, kind === 4 ? denied(payload) : TypeError(payload || "HTTP request failed"));
    } catch (error) {
      transport(id);
      finish(entry,error);
    }
  }

  class ByteStream {
    #entry;
    #handle;
    #blob;
    #position = 0;
    #queue = [];
    #offset = 0;
    #reads = [];
    #reader;
    #done = false;
    #error;
    used = false;
    constructor(entry, blob) {
      this.#blob = blob;
      this.#entry = entry;
      if (entry) {
        const handle = this.#handle = {ref:new WeakRef(this)};
        entry.streams.add(handle);
        forgotten.register(this,{id:entry.id,handle},handle);
      }
    }
    get locked() { return !!this.#reader; }
    takeBlob() {
      if (this.used || this.locked) throw TypeError("body already consumed");
      if (this.#blob) {
        this.used = this.#done = true;
        const blob = this.#blob;
        this.#blob = undefined;
        return blob;
      }
    }
    push(part) {
      if (this.#reads.length) this.#reads.shift().resolve(this.#take(part));
      else this.#queue.push(part);
      if (this.#handle && !this.#reads.length) this.#handle.waiting = null;
    }
    #take(part) {
      if (part.credit?.id) {
        transport(part.credit.id,part.bytes.length);
        part.credit.id = 0;
      }
      return {value:part.bytes, done:false};
    }
    finish(error) {
      if (this.#handle) {
        this.#handle.waiting = null;
        forgotten.unregister(this.#handle);
      }
      this.#entry = null;
      this.#done = true;
      this.#error = error;
      if (error !== undefined) { this.#queue = []; this.#offset = 0; }
      for (const read of this.#reads) error === undefined ? read.resolve({done:true}) : read.reject(error);
      this.#reads = [];
    }
    fork() {
      if (this.used || this.locked) throw TypeError("body already consumed");
      const copy = new ByteStream(this.#entry,this.#blob);
      for (let i = this.#offset; i < this.#queue.length; i++) {
        const part = this.#queue[i];
        copy.push({bytes:part.bytes.slice(),credit:part.credit});
      }
      if (this.#done) copy.finish(this.#error);
      return copy;
    }
    async #read(reader) {
      if (reader !== this.#reader) throw TypeError("reader released");
      this.used = true;
      if (this.#error !== undefined) throw this.#error;
      if (this.#blob) {
        const start = this.#position;
        if (start === this.#blob.size) return {done:true};
        this.#position = Math.min(start + 65536,this.#blob.size);
        return {value:await this.#blob.slice(start,this.#position).bytes(),done:false};
      }
      if (this.#offset < this.#queue.length) {
        const part = this.#queue[this.#offset];
        this.#queue[this.#offset++] = null;
        if (this.#offset === this.#queue.length) { this.#queue = []; this.#offset = 0; }
        return this.#take(part);
      }
      if (this.#done) return {done:true};
      this.#handle.waiting = this;
      return new Promise((resolve,reject) => this.#reads.push({resolve,reject}));
    }
    getReader() {
      if (this.locked) throw TypeError("stream locked");
      const reader = {
        read: () => this.#read(reader),
        cancel: reason => this.#cancel(reader,reason),
        releaseLock: () => {
          if (reader !== this.#reader) return;
          this.#reader = undefined;
          if (this.#handle) this.#handle.waiting = null;
          for (const read of this.#reads) read.reject(TypeError("reader released"));
          this.#reads = [];
        },
      };
      return this.#reader = reader;
    }
    async #cancel(reader) {
      if (reader !== this.#reader) throw TypeError("stream locked or reader released");
      this.used = true;
      this.#queue = [];
      this.#blob = undefined;
      const entry = this.#entry;
      if (entry) detach({id:entry.id, handle:this.#handle});
      this.finish();
    }
    cancel(reason) { return this.#cancel(undefined,reason); }
    async *[Symbol.asyncIterator]() {
      const reader = this.getReader();
      try {
        for (;;) {
          const part = await reader.read();
          if (part.done) return;
          yield part.value;
        }
      } finally {
        if (!this.#done) await reader.cancel();
        reader.releaseLock();
      }
    }
  }

  function bodyFor(input, headers) {
    if (input == null || input instanceof ByteStream) return input ?? null;
    if (input instanceof Blob) {
      if (input.type && !headers.has("content-type")) headers.set("content-type",input.type);
      return new ByteStream(null,input);
    }
    const stream = new ByteStream();
    let bytes;
    if (ArrayBuffer.isView(input)) bytes = new Uint8Array(input.buffer,input.byteOffset,input.byteLength).slice();
    else if (input instanceof ArrayBuffer) bytes = new Uint8Array(input.slice(0));
    else {
      bytes = encoder.encode(String(input));
      if (!headers.has("content-type")) headers.set("content-type","text/plain;charset=UTF-8");
    }
    if (bytes.length) stream.push({bytes});
    stream.finish();
    return stream;
  }

  class Body {
    get bodyUsed() { return !!this.body?.used; }
    async bytes() {
      if (this.bodyUsed) throw TypeError("body already consumed");
      if (!this.body) return new Uint8Array();
      const blob = this.body.takeBlob();
      if (blob) return blob.bytes();
      let size = 0;
      const parts = [];
      for await (const bytes of this.body) {
        parts.push(bytes);
        size += bytes.length;
      }
      if (parts.length === 1) return parts[0];
      const out = new Uint8Array(size);
      let offset = 0;
      for (const part of parts) { out.set(part,offset); offset += part.length; }
      return out;
    }
    async arrayBuffer() { return (await this.bytes()).buffer; }
    async text() { return decoder.decode(await this.bytes()); }
    async json() { return JSON.parse(await this.text()); }
    async blob() {
      return this.body?.takeBlob() ?? new Blob([await this.bytes()],{type:this.headers.get("content-type") ?? ""});
    }
  }

  class Request extends Body {
    constructor(input, init = {}) {
      super();
      const prev = input instanceof Request ? input : undefined;
      this.url = (prev?.url ?? String(input)).split("#",1)[0];
      if (!/^(https?:\/\/|asset:\/|data:)/i.test(this.url) || /[\x00-\x1f\\]/.test(this.url))
        throw TypeError("invalid URL");
      this.method = token(init.method ?? prev?.method ?? "GET").toUpperCase();
      if (["CONNECT","TRACE","TRACK"].includes(this.method)) throw TypeError("unsupported HTTP method");
      this.headers = new Headers(init.headers ?? prev?.headers);
      this.signal = init.signal ?? prev?.signal ?? new AbortSignal(internal);
      if (!(this.signal instanceof AbortSignal)) throw TypeError("invalid signal");
      this.redirect = init.redirect ?? prev?.redirect ?? "follow";
      if (!["follow","error","manual"].includes(this.redirect)) throw TypeError("invalid redirect mode");
      this.body = init.body != null ? bodyFor(init.body,this.headers) : prev?.body?.fork() ?? null;
      if (this.body && ["GET","HEAD"].includes(this.method)) throw TypeError("unexpected request body");
    }
    clone() { return new Request(this); }
  }
  const statusText = {200:"OK",201:"Created",202:"Accepted",204:"No Content",206:"Partial Content",
    301:"Moved Permanently",302:"Found",303:"See Other",304:"Not Modified",307:"Temporary Redirect",
    308:"Permanent Redirect",400:"Bad Request",401:"Unauthorized",403:"Forbidden",404:"Not Found",
    405:"Method Not Allowed",408:"Request Timeout",409:"Conflict",429:"Too Many Requests",
    500:"Internal Server Error",502:"Bad Gateway",503:"Service Unavailable",504:"Gateway Timeout"};
  class Response extends Body {
    constructor(body = null, init = {}, key) {
      super();
      this.status = Number(init.status ?? 200);
      if (!Number.isInteger(this.status) || this.status < 200 || this.status > 599) throw RangeError("invalid status");
      if (body != null && [204,205,304].includes(this.status)) throw TypeError("unexpected response body");
      this.statusText = init.statusText ?? (key === internal ? statusText[this.status] ?? "" : "");
      this.headers = new Headers(init.headers);
      this.body = bodyFor(body,this.headers);
      this.url = key === internal ? init.url : "";
      this.redirected = key === internal && !!init.redirected;
    }
    get ok() { return this.status >= 200 && this.status < 300; }
    clone() { return new Response(this.body?.fork(),this,internal); }
    static json(value, init = {}) {
      const headers = new Headers(init.headers);
      if (!headers.has("content-type")) headers.set("content-type","application/json");
      return new Response(JSON.stringify(value),{...init,headers});
    }
  }

  async function fetch(input, init) {
    const req = input instanceof Request && !init ? input : new Request(input,init);
    const {url, method, signal, redirect} = req;
    signal.throwIfAborted();
    if (/^asset:/i.test(url)) {
      const asset = await assetFetch(url,req);
      signal.throwIfAborted();
      return new Response(asset.blob,asset,internal);
    }
    if (/^data:/i.test(url)) {
      const comma = url.indexOf(",");
      if (comma < 0) throw TypeError("invalid data URL");
      const meta = url.slice(5,comma), raw = url.slice(comma+1);
      const bytes = /;base64$/i.test(meta) ? Uint8Array.fromBase64(decodeURIComponent(raw)) : encoder.encode(decodeURIComponent(raw));
      const type = meta.replace(/;base64$/i,"") || "text/plain;charset=US-ASCII";
      return new Response(method === "HEAD" ? null : bytes,{url,headers:{"content-type":type}},internal);
    }
    const body = req.body ? await req.bytes() : null;
    signal.throwIfAborted();
    return new Promise((resolve,reject) => {
      const id = nextID++;
      const entry = {id,resolve,reject,signal,method,streams:new Set()};
      entry.abort = () => { transport(id); finish(entry,signal.reason); };
      const meta = JSON.stringify({url,method,redirect,headers:[...req.headers]});
      const error = transport(id,meta,body,receive);
      if (error) throw error === 4 ? denied(url) : TypeError("invalid HTTP request");
      pending.set(id,entry);
      signal.addEventListener("abort",entry.abort);
    });
  }
  return {fetch,Headers,Request,Response,AbortController,AbortSignal,DOMException};
})
