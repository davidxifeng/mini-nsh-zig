// Loaded on first use. Network events arrive in batches on the engine thread.
((forms, sockets, events) => function(transport, assetFetch, parse, uuid, trace) {
  "use strict";
  const internal = Symbol();
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();
  const {URL, URLSearchParams, FormData, multipart, parseForm, percentBytes, urlBlobs} = forms(parse,uuid,encoder,decoder);

  // Internal cancellation runs independently of synthetic abort events
  // and of listeners that call stopImmediatePropagation().
  const abortSteps = new WeakMap();
  // Private VM counters. No retained signals or work on the response-data path.
  const fetchStats = trace ? {started:0, finished:0, aborted:0, listeners:0} : null;
  function onAbort(signal,fn,fetchListener = false) {
    if (!(signal instanceof AbortSignal)) throw TypeError("Expected AbortSignal");
    let steps = abortSteps.get(signal);
    if (!steps) abortSteps.set(signal,steps = new Set());
    steps.add(fn);
    if (!fetchStats || !fetchListener) return () => steps.delete(fn);
    fetchStats.listeners++;
    return () => {
      if (steps.delete(fn)) fetchStats.listeners--;
    };
  }
  const {Event,CustomEvent,EventTarget,DOMException,emit,handlers} = events(onAbort);
  class AbortSignal extends EventTarget {
    #reason;
    constructor(key) {
      super();
      if (key !== internal) throw TypeError("Illegal constructor");
    }
    get aborted() { return this.#reason !== undefined; }
    get reason() { return this.#reason; }
    throwIfAborted() { if (this.aborted) throw this.reason; }
    [internal](reason = new DOMException("The operation was aborted", "AbortError")) {
      if (this.aborted) return;
      this.#reason = reason;
      const steps = abortSteps.get(this);
      if (steps) {
        abortSteps.delete(this);
        for (const step of steps) step();
        steps.clear();
      }
      emit(this,"abort");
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
          for (const remove of subscriptions.values()) remove();
          merged[internal](signal.reason);
        });
      }
      for (const [s, fn] of subscriptions) subscriptions.set(s,onAbort(s,fn));
      return merged;
    }
  }
  handlers(AbortSignal,["abort"]);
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
    #cookies = [];
    getSetCookie() { return this.#cookies.slice(); }
    constructor(init = {}) {
      for (const pair of init[Symbol.iterator] ? init : Object.entries(init)) {
        if (pair.length !== 2) throw TypeError("invalid headers");
        this.append(pair[0],pair[1]);
      }
    }
    get(key) { return this.#values.get(token(key).toLowerCase()) ?? null; }
    has(key) { return this.get(key) !== null; }
    delete(key) {
      key = token(key).toLowerCase();
      if (key === "set-cookie") this.#cookies = [];
      this.#values.delete(key);
    }
    set(key, value) {
      key = token(key).toLowerCase();
      value = headerValue(value);
      if (key === "set-cookie") this.#cookies = [value];
      this.#values.set(key,value);
    }
    append(key, value) {
      key = token(key).toLowerCase();
      value = headerValue(value);
      if (key === "set-cookie") this.#cookies.push(value);
      const old = this.#values.get(key);
      this.#values.set(key,old === undefined ? value : old+", "+value);
    }
    *keys() { yield* [...this.#values.keys()].sort(); }
    *values() { for (const key of this.keys()) yield this.get(key); }
    *entries() {
      for (const key of this.keys()) {
        if (key === "set-cookie") { for (const value of this.#cookies) yield [key,value]; }
        else yield [key,this.get(key)];
      }
    }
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
    if (fetchStats) fetchStats.finished++;
    entry.unsubscribe();
    if (entry.upload) {
      const reader = entry.upload;
      entry.upload = null;
      reader.cancel(error).catch(() => {});
      reader.releaseLock();
    }
    // A caller may explicitly abort with null. Only a missing reason on
    // a headerless completion needs a synthesized transport error.
    if (entry.reject) entry.reject(error === undefined ? TypeError("No HTTP response") : error);
    for (const handle of entry.streams) handle.ref.deref()?.finish(error);
    entry.streams.clear();
  }
  let socketAPI;
  function startSocket(options, onEvent) {
    const id = nextID++;
    const meta = JSON.stringify({...options, socket:true, method:"GET"});
    const error = transport(id, meta, null, receive);
    if (!error) pending.set(id, {socket:onEvent});
    return {id,error};
  }
  function dropSocket(id) {
    if (pending.delete(id)) transport(id);
  }
  function socketApi() {
    return socketAPI ??= sockets(startSocket, dropSocket, transport, URL, DOMException, encoder, EventTarget, emit, handlers);
  }
  async function sendChunk(entry) {
    const reader = entry.upload;
    if (!reader) return;
    try {
      const {done,value} = await reader.read();
      if (entry.upload !== reader) return;
      if (done) {
        entry.upload = null;
        reader.releaseLock();
      } else if (!(value instanceof Uint8Array)) {
        throw TypeError("A request body chunk must be a Uint8Array");
      }
      transport(entry.id, null, done ? null : value);
    } catch (error) {
      if (pending.get(entry.id) !== entry) return;
      transport(entry.id);
      finish(entry,error);
    }
  }
  function receive(id, kind, payload, size) {
    const entry = pending.get(id);
    if (!entry) return;
    if (kind === 12) { sendChunk(entry); return; }
    if (entry.socket) {
      if (kind === 9 || kind === 10) pending.delete(id);
      entry.socket(kind, payload, size);
      return;
    }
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
    #pulling = false;
    #pullAgain = false;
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
      if (this.#done) throw TypeError("stream closed");
      if (this.#reads.length) {
        this.#reads.shift().resolve(this.#take(part));
        if (this.#reads.length) this.#requestPull();
      }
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
      if (this.#done) return;
      this.pull = this.oncancel = this.started = undefined;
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
    #requestPull() {
      if (!this.pull || this.#done || !this.#reads.length) return;
      if (this.#pulling) { this.#pullAgain = true; return; }
      this.#pulling = true;
      // Wait for start and serialize pulls even if enqueue resolves a read
      // before an async producer has finished handling it.
      this.started.then(() => {
        if (!this.#done && this.#reads.length) return this.pull();
      }).then(() => {
        this.#pulling = false;
        if (this.#pullAgain) {
          this.#pullAgain = false;
          this.#requestPull();
        }
      }, error => { if (!this.#done) this.finish(error); });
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
      if (this.#handle) this.#handle.waiting = this;
      return new Promise((resolve,reject) => {
        this.#reads.push({resolve,reject});
        this.#requestPull();
      });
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
    async #cancel(reader,reason) {
      if (reader !== this.#reader) throw TypeError("stream locked or reader released");
      this.used = true;
      if (this.#error !== undefined) throw this.#error;
      const cancel = !this.#done && this.oncancel;
      this.#queue = [];
      this.#blob = undefined;
      const entry = this.#entry;
      if (entry) detach({id:entry.id, handle:this.#handle});
      this.finish();
      if (cancel) return cancel(reason);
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

  class ReadableStream extends ByteStream {
    constructor(source = {}) {
      super();
      this.oncancel = source.cancel?.bind(source);
      const controller = {
        enqueue: value => this.push({bytes:value}),
        close: () => this.finish(),
        error: e => this.finish(e),
      };
      if (source.pull) this.pull = () => source.pull(controller);
      const started = Promise.resolve(source.start?.(controller)).catch(controller.error);
      if (this.pull) this.started = started;
    }
  }
  // A JS producer has only one pull algorithm. Both cloned bodies share
  // the in-flight read but own their bytes and cancellation independently.
  function forkBody(owner) {
    const source = owner.body;
    if (!(source instanceof ReadableStream)) return source?.fork() ?? null;
    if (source.used || source.locked) throw TypeError("body already consumed");
    const reader = source.getReader();
    const outputs = [], reasons = [];
    let pending;
    function branch(i) {
      return new ReadableStream({
        start(controller) { outputs[i] = controller; },
        pull() {
          return pending ??= reader.read().then(({done,value}) => {
            pending = null;
            if (done) {
              reader.releaseLock();
              for (const output of outputs) output?.close();
            } else {
              outputs[0]?.enqueue(outputs[1] && value instanceof Uint8Array ? value.slice() : value);
              outputs[1]?.enqueue(value);
            }
          }, error => {
            reader.releaseLock();
            for (const output of outputs) output?.error(error);
          });
        },
        cancel(reason) {
          reasons[i] = reason;
          outputs[i] = null;
          if (!outputs[1-i]) return reader.cancel(reasons).finally(() => reader.releaseLock());
        }
      });
    }
    owner.body = branch(0);
    return branch(1);
  }
  function bodyFor(input, headers) {
    if (input == null || input instanceof ByteStream) return input ?? null;
    if (input instanceof FormData) {
      const {blob,type} = multipart(input);
      headers.set("content-type",type);
      return new ByteStream(null,blob);
    }
    if (input instanceof URLSearchParams) {
      if (!headers.has("content-type")) headers.set("content-type","application/x-www-form-urlencoded;charset=UTF-8");
      input = input.toString();
    }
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

  async function readBytes(owner,progress) {
    if (owner.bodyUsed) throw TypeError("body already consumed");
    if (!owner.body) return new Uint8Array();
    const blob = owner.body.takeBlob();
    if (blob) return blob.bytes();
    let size = 0;
    const parts = [];
    for await (const bytes of owner.body) {
      parts.push(bytes);
      size += bytes.length;
      if (progress) progress(size);
    }
    if (parts.length === 1) return parts[0];
    const out = new Uint8Array(size);
    let offset = 0;
    for (const part of parts) { out.set(part,offset); offset += part.length; }
    return out;
  }

  class Body {
    get bodyUsed() { return !!this.body?.used; }
    bytes() { return readBytes(this); }
    async arrayBuffer() { return (await this.bytes()).buffer; }
    async text() { return decoder.decode(await this.bytes()); }
    async json() { return JSON.parse(await this.text()); }
    async formData() { return parseForm(this.headers.get("content-type") ?? "",await this.bytes()); }
    async blob() {
      return this.body?.takeBlob() ?? new Blob([await this.bytes()],{type:this.headers.get("content-type") ?? ""});
    }
  }

  class Request extends Body {
    constructor(input, init = {}) {
      super();
      const prev = input instanceof Request ? input : undefined;
      this.url = prev?.url ?? String(input);
      if (!/^(https?:\/\/|asset:\/|data:|blob:)/i.test(this.url) || /[\x00-\x1f\\]/.test(this.url))
        throw TypeError("invalid URL");
      this.method = token(init.method ?? prev?.method ?? "GET").toUpperCase();
      if (["CONNECT","TRACE","TRACK"].includes(this.method)) throw TypeError("unsupported HTTP method");
      this.headers = new Headers(init.headers ?? prev?.headers);
      this.signal = init.signal ?? prev?.signal ?? new AbortSignal(internal);
      if (!(this.signal instanceof AbortSignal)) throw TypeError("invalid signal");
      this.redirect = init.redirect ?? prev?.redirect ?? "follow";
      if (!["follow","error","manual"].includes(this.redirect)) throw TypeError("invalid redirect mode");
      if (init.duplex !== undefined && init.duplex !== "half") throw TypeError("Invalid duplex mode");
      if (init.body instanceof ByteStream && init.duplex !== "half")
        throw TypeError('A ReadableStream body needs duplex: "half"');
      this[internal] = init.body != null ? init.body instanceof ByteStream : !!prev?.[internal];
      this.body = init.body != null ? bodyFor(init.body,this.headers) : prev ? forkBody(prev) : null;
      if (this.body && ["GET","HEAD"].includes(this.method)) throw TypeError("unexpected request body");
    }
    get duplex() { return "half"; }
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
      this.type = key === internal ? init.type ?? "basic" : "default";
      this.status = Number(init.status ?? 200);
      if (!Number.isInteger(this.status) || (this.status < 200 && this.type !== "error") || this.status > 599) throw RangeError("invalid status");
      if (body != null && [204,205,304].includes(this.status)) throw TypeError("unexpected response body");
      this.statusText = init.statusText ?? (key === internal ? statusText[this.status] ?? "" : "");
      this.headers = new Headers(init.headers);
      this.body = bodyFor(body,this.headers);
      this.url = key === internal ? init.url : "";
      this.redirected = key === internal && !!init.redirected;
    }
    get ok() { return this.status >= 200 && this.status < 300; }
    clone() { return new Response(forkBody(this),this,internal); }
    static error() { return new Response(null,{type:"error",status:0,url:""},internal); }
    static redirect(url,status=302) {
      if (![301,302,303,307,308].includes(status)) throw RangeError("invalid redirect status");
      return new Response(null,{status,headers:{location:new URL(url).href}});
    }
    static json(value, init = {}) {
      const headers = new Headers(init.headers);
      if (!headers.has("content-type")) headers.set("content-type","application/json");
      return new Response(JSON.stringify(value),{...init,headers});
    }
  }

  async function fetch(input, init) {
    const req = input instanceof Request && !init ? input : new Request(input,init);
    const {method, signal, redirect} = req;
    const url = req.url.split("#",1)[0];
    signal.throwIfAborted();
    if (/^asset:/i.test(url)) {
      const asset = await assetFetch(url,req);
      signal.throwIfAborted();
      return new Response(asset.blob,asset,internal);
    }
    if (/^blob:/i.test(url)) {
      const blob = urlBlobs.get(url);
      if (!blob || method !== "GET") throw TypeError("unknown blob");
      return new Response(blob,{url,headers:{"content-length":String(blob.size)}},internal);
    }
    if (/^data:/i.test(url)) {
      const comma = url.indexOf(",");
      if (comma < 0) throw TypeError("invalid data URL");
      const meta = url.slice(5,comma), raw = url.slice(comma+1);
      const bytes = /;base64$/i.test(meta) ? Uint8Array.fromBase64(decodeURIComponent(raw)) : percentBytes(raw).slice();
      const type = meta.replace(/;base64$/i,"") || "text/plain;charset=US-ASCII";
      return new Response(method === "HEAD" ? null : bytes,{url,headers:{"content-type":type}},internal);
    }
    const upload = req[internal];
    if (upload && (req.bodyUsed || req.body.locked)) throw TypeError("body already consumed");
    const body = req.body && !upload ? await req.bytes() : null;
    signal.throwIfAborted();
    return new Promise((resolve,reject) => {
      const id = nextID++;
      const entry = {id,resolve,reject,signal,method,streams:new Set()};
      const meta = JSON.stringify({url,method,redirect,upload,headers:[...req.headers]});
      const error = transport(id,meta,body,receive);
      if (error) throw error === 4 ? denied(url) : TypeError("invalid HTTP request");
      if (upload) {
        entry.upload = req.body.getReader();
        req.body.used = true;
      }
      pending.set(id,entry);
      if (fetchStats) fetchStats.started++;
      entry.unsubscribe = onAbort(signal, () => {
        if (fetchStats) fetchStats.aborted++;
        transport(id);
        finish(entry,signal.reason);
      }, true);
    });
  }
  return {fetchStats, readBytes, URL, URLSearchParams, FormData, ReadableStream, fetch,Headers,Request,Response,AbortController,AbortSignal,DOMException,Event,CustomEvent,EventTarget,
    get WebSocket() { return socketApi().WebSocket; },
    get socketModule() { return socketApi(); }
  };
})
