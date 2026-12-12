// Both interfaces share one transport and per-VM quota. Keep one native
// send outstanding so a Blob cannot be overtaken by a later text frame.
(function(start, drop, transport, URL, DOMException, encoder) {
  "use strict";
  const limit = 8 * 1024 * 1024;
  const token = /^[!#$%&'*+.^_\x60|~0-9A-Za-z-]+$/;
  const closed = () => failure("ERR_SOCKET_CLOSED", "WebSocket is closed");
  const failure = (code, message) => Object.assign(Error(message), {code});
  const range = message => Object.assign(RangeError(message), {code:"ERR_OUT_OF_RANGE"});
  const quota = () => failure("ERR_NSH_QUOTA_EXCEEDED", "WebSocket quota exceeded");
  const validCode = n => n === 1000 || (Number.isInteger(n) && n >= 3000 && n <= 4999);
  const forgotten = new FinalizationRegistry(drop);
  function address(input, invalid) {
    let url;
    try { url = new URL(input); } catch {}
    if (!url || !["ws:", "wss:"].includes(url.protocol) || !url.hostname ||
        url.username || url.password || url.href.includes("#"))
      throw invalid("Expected a ws/wss URL without credentials or fragment");
    return url.href;
  }
  function deferred() {
    const d = {};
    d.promise = new Promise((resolve,reject) => Object.assign(d,{resolve,reject}));
    return d;
  }
  class Channel {
    state = 0;
    protocol = "";
    buffered = 0;
    writes = [];
    messages = [];
    code = null;
    reason = null;
    constructor(options, dispatch) {
      this.dispatch = dispatch;
      if (!dispatch) this.open = deferred();
      const {id,error} = start(options, (...args) => this.receive(...args));
      this.id = id;
      if (error === 11 && dispatch) throw quota();
      if (error) {
        const e = error === 4 ? Object.assign(failure("ERR_ACCESS_DENIED", "Network access denied"),
          {permission:"network",resource:options.url}) : error === 11 ? quota() : failure("EPROTO","Connection failed");
        queueMicrotask(() => this.finish(e));
      }
    }
    receive(kind, payload, size) {
      if (this.state === 3) return;
      switch (kind) {
        case 5:
          if (this.state !== 0) return;
          this.state = 1;
          this.protocol = payload ?? "";
          this.open?.resolve();
          this.open = null;
          this.dispatch?.("open");
          break;
        case 6: case 7: {
          const data = payload ?? "";
          if (this.state !== 1) return;
          if (this.dispatch) {
            this.dispatch("message", {data});
            transport(this.id, size);
          } else if (this.reader) {
            this.reader.resolve(data);
            this.reader = null;
            transport(this.id, size);
          } else this.messages.push({data,size});
          break;
        }
        case 8: {
          const write = this.writes.shift();
          this.buffered -= write.size;
          write.done?.resolve();
          this.pump();
          break;
        }
        case 9: this.finish(null, JSON.parse(payload)); break;
        case 10: {
          let info;
          try { info = JSON.parse(payload); } catch {}
          this.finish(failure(info?.code ?? "EPROTO", info?.message ?? payload));
          break;
        }
      }
    }
    finish(error, {code=1006,reason=""} = {}) {
      if (this.state === 3) return;
      this.state = 3;
      this.code = code;
      this.reason = reason;
      this.error = error;
      this.open?.reject(error ?? closed());
      this.open = null;
      for (const item of this.writes) item.done?.reject(error ?? closed());
      this.writes.length = this.buffered = 0;
      if (error) {
        this.reader?.reject(error);
        this.closing?.reject?.(error);
        this.dispatch?.("error", {message:error.message});
      } else {
        this.reader?.resolve(null);
        this.closing?.resolve?.();
      }
      this.reader = null;
      this.dispatch?.("close", {code,reason,wasClean:!error});
      this.dispatch = null;
    }
    write(data) {
      if (this.state !== 1) throw closed();
      const size = typeof data === "string" ? encoder.encode(data).length :
        data instanceof Blob ? data.size : data.byteLength;
      if (size > limit) throw range("WebSocket message exceeds 8 MiB");
      if (this.buffered + size > limit || this.writes.length >= 1024) throw quota();
      // The first write is copied by URLSession before send returns.
      if (this.writes.length && data instanceof Uint8Array) data = data.slice();
      const done = this.dispatch ? null : deferred();
      this.buffered += size;
      if (this.writes.push({data,size,done}) === 1) this.pump();
      return done?.promise;
    }
    pump() {
      const item = this.writes[0];
      if (!item) {
        if (this.closing) transport(this.id, this.closing.code, this.closing.reason);
        return;
      }
      if (item.data instanceof Blob) {
        item.data.arrayBuffer().then(buf => {
          if (item !== this.writes[0]) return;
          item.data = new Uint8Array(buf);
          this.pump();
        }, error => { drop(this.id); this.finish(error); });
      } else {
        // A racing disconnect already has a terminal event queued.
        transport(this.id, typeof item.data === "string" ? 0 : 1, item.data);
        item.data = null;
      }
    }
    read() {
      if (this.messages.length) {
        const {data,size} = this.messages.shift();
        transport(this.id, size);
        return data;
      }
      if (this.error) throw this.error;
      if (this.state === 3) return null;
      if (this.reader) throw TypeError("WebSocketConnection.read() already has an outstanding read");
      this.reader = deferred();
      return this.reader.promise;
    }
    close(code, reason) {
      if (this.state === 3) return;
      if (this.closing) return this.closing.promise;
      this.state = 2;
      this.messages.length = 0;
      this.closing = Object.assign(this.dispatch ? {} : deferred(),{code,reason});
      if (!this.writes.length) this.pump();
      return this.closing.promise;
    }
  }

  class WebSocket {
    #channel;
    #url;
    #listeners = new Map();
    #binary = "blob";
    onopen = null;
    onmessage = null;
    onclose = null;
    onerror = null;
    constructor(url, protocols = []) {
      this.#url = address(url, SyntaxError);
      if (typeof protocols === "string") protocols = [protocols];
      protocols = Array.from(protocols, String);
      if (protocols.some(p => !token.test(p)) || new Set(protocols).size !== protocols.length)
        throw SyntaxError("Invalid or duplicate WebSocket protocol");
      this.#channel = new Channel({url:this.#url, protocols}, (type,fields) => {
        if (fields?.data instanceof Uint8Array)
          fields.data = this.#binary === "blob" ? new Blob([fields.data]) : fields.data.buffer;
        this.dispatchEvent({type, isTrusted:true, ...fields});
      });
    }
    get url() { return this.#url; }
    get binaryType() { return this.#binary; }
    set binaryType(type) { if (type === "blob" || type === "arraybuffer") this.#binary = type; }
    get protocol() { return this.#channel.protocol; }
    get extensions() { return ""; }
    get readyState() { return this.#channel.state; }
    get bufferedAmount() { return this.#channel.buffered; }
    addEventListener(type, fn, options) {
      if (!fn) return;
      let listeners = this.#listeners.get(type);
      if (!listeners) this.#listeners.set(type,listeners = new Map());
      if (!listeners.has(fn)) listeners.set(fn, !!options?.once);
    }
    removeEventListener(type, fn) { this.#listeners.get(type)?.delete(fn); }
    dispatchEvent(event) {
      const {type} = event;
      const listeners = this.#listeners.get(type);
      event.target = event.currentTarget = this;
      const invoke = fn => {
        try {
          if (typeof fn === "function") fn.call(this,event);
          else fn?.handleEvent?.(event);
        } catch (err) { queueMicrotask(() => { throw err; }); }
      };
      const snapshot = Array.from(listeners ?? []);
      invoke(this["on"+type]);
      for (const [fn,once] of snapshot) {
        if (!listeners.has(fn)) continue;
        if (once) listeners.delete(fn);
        invoke(fn);
      }
      event.currentTarget = null;
      return true;
    }
    send(data) {
      if (this.readyState === 0) throw new DOMException("WebSocket is connecting","InvalidStateError");
      if (this.readyState !== 1) return;
      if (ArrayBuffer.isView(data)) data = new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
      else if (data instanceof ArrayBuffer) data = new Uint8Array(data);
      else if (!(data instanceof Blob) && typeof data !== "string") throw TypeError("Expected text, Blob, ArrayBuffer or a typed array");
      this.#channel.write(data);
    }
    close(code=1000, reason="") {
      code = Number(code);
      reason = String(reason);
      if (!validCode(code)) throw new DOMException("Invalid close code","InvalidAccessError");
      if (encoder.encode(reason).length > 123) throw SyntaxError("Close reason exceeds 123 bytes");
      this.#channel.close(code, reason);
    }
  }
  for (const [name,value] of Object.entries({CONNECTING:0,OPEN:1,CLOSING:2,CLOSED:3})) {
    for (const obj of [WebSocket, WebSocket.prototype]) Object.defineProperty(obj,name,{value,enumerable:true});
  }

  class WebSocketConnection {
    #channel;
    constructor(channel) {
      if (!(channel instanceof Channel)) throw TypeError("Use websocket.connect()");
      this.#channel = channel;
      forgotten.register(this,channel.id,this);
    }
    get closeCode() { return this.#channel.code; }
    get closeReason() { return this.#channel.reason; }
    async write(data) {
      if (!(data instanceof Uint8Array) && typeof data !== "string")
        throw TypeError("Expected string or Uint8Array");
      return await this.#channel.write(data);
    }
    async read() { return await this.#channel.read(); }
    async close(code,reason) {
      code ??= 1000;
      reason ??= "";
      if (!validCode(code) || encoder.encode(reason).length > 123) throw range("Invalid close code or reason");
      return await this.#channel.close(code,reason);
    }
    dispose() {
      const c = this.#channel;
      if (!c) return;
      forgotten.unregister(this);
      this.#channel = null;
      drop(c.id);
      c.finish(closed());
    }
    [Symbol.dispose]() { this.dispose(); }
  }

  async function connect(url, options) {
    if (typeof url !== "string") throw TypeError("Expected a WebSocket URL");
    url = address(url,TypeError);
    for (const obj of [options, options?.headers]) {
      if (obj != null && (typeof obj !== "object" || Array.isArray(obj))) throw TypeError("Invalid options");
    }
    const headers = Object.entries(options?.headers ?? {});
    for (const [name,value] of headers) {
      if (!token.test(name) || /^(host|connection|upgrade|proxy-authorization|proxy-connection|content-length|transfer-encoding)$|^sec-websocket-/i.test(name)
          || typeof value !== "string" || /[\x00-\x08\x0a-\x1f\x7f]/.test(value))
        throw TypeError("Invalid WebSocket header");
    }
    const channel = new Channel({url,headers,pull:true});
    await channel.open.promise;
    return new WebSocketConnection(channel);
  }
  return {WebSocket,connect,WebSocketConnection};
})
