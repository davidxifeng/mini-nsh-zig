// NSH stream algorithms and the HTTP transport share one read queue.
// Native payloads repay credit only as a reader drains the original or a clone.
(function(transport, forgotten, detach, onAbort) {
  "use strict";
  const native = Symbol();
  function deferred() {
    const p = Promise.withResolvers();
    // closed and ready may reject even when the caller only observes read/write.
    p.promise.catch(() => {});
    return p;
  }
  function water(strategy, fallback) {
    const n = strategy.highWaterMark === undefined ? fallback : Number(strategy.highWaterMark);
    if (!(n >= 0)) throw RangeError("invalid highWaterMark");
    return n;
  }
  function weight(fn, value) {
    const size = fn ? Number(fn(value)) : 1;
    if (!Number.isFinite(size) || size < 0) throw RangeError("invalid chunk size");
    return size;
  }
  class CountQueuingStrategy {
    constructor({highWaterMark}) { this.highWaterMark = Number(highWaterMark); }
    size() { return 1; }
  }
  class ByteLengthQueuingStrategy {
    constructor({highWaterMark}) { this.highWaterMark = Number(highWaterMark); }
    size(chunk) { return chunk.byteLength; }
  }

  const slots = new WeakMap();
  function slot(obj) {
    const state = slots.get(obj);
    if (!state) throw TypeError("invalid stream receiver");
    return state;
  }
  class ReadableStreamDefaultController {
    constructor(token, s) {
      if (token !== native) throw TypeError("Illegal constructor");
      slots.set(this, s);
    }
    get desiredSize() { return slot(this).desired; }
    enqueue(value) { slot(this).enqueue(value); }
    close() { slot(this).close(true); }
    error(reason) { slot(this).fail(reason); }
  }
  class ReadableByteStreamController extends ReadableStreamDefaultController {
    get byobRequest() {
      const state = slot(this), read = state.released ?? state.reads[0];
      if (!read?.view) return null;
      return state.request ??= new ReadableStreamBYOBRequest(native, state, read);
    }
  }
  class ReadableStreamBYOBRequest {
    constructor(token, state, read) {
      if (token !== native) throw TypeError("Illegal constructor");
      // Offsets on the live view become zero if the producer transfers
      // its storage and later returns it through respondWithNewView.
      const {byteOffset,byteLength,buffer} = read.view;
      slots.set(this,{state,view:read.view.subarray(read.filled),byteOffset,byteLength,
        capacity:buffer.byteLength,filled:read.filled});
    }
    get view() { return slots.get(this)?.view ?? null; }
    respondWithNewView(view) {
      const request = slot(this);
      const {state,byteOffset,byteLength,capacity,filled} = request;
      if (!ArrayBuffer.isView(view) || view.buffer.detached) throw TypeError("invalid response view");
      if (state.done !== (view.byteLength === 0)) throw TypeError("invalid response length");
      if (view.byteOffset !== byteOffset+filled || view.buffer.byteLength !== capacity ||
          view.byteLength > byteLength-filled) throw RangeError("invalid response view");
      state.respond(request,view.buffer,view.byteLength);
    }
    respond(n) {
      n = Math.trunc(+n || 0);
      if (!Number.isSafeInteger(n) || n < 0) throw RangeError("invalid response size");
      const request = slot(this), {state,view} = request;
      if (view.buffer.detached || state.done !== (n === 0)) throw TypeError("invalid response size");
      if (n > view.byteLength) throw RangeError("invalid response size");
      state.respond(request,view.buffer,n);
    }
  }

  function descriptor(view, min) {
    if (!ArrayBuffer.isView(view) || !view.byteLength) throw TypeError("expected a nonempty view");
    const {constructor, byteLength} = view;
    const unit = view.BYTES_PER_ELEMENT ?? 1;
    if (min === 0) throw TypeError("empty minimum");
    if (!Number.isInteger(min) || min < 0 || min > byteLength/unit) throw RangeError("invalid minimum");
    return {view, unit, min:min*unit,
      filled:0, ctor:constructor};
  }
  function result(read) {
    const {view, ctor, filled, unit} = read;
    return new ctor(view.buffer, view.byteOffset, filled / unit);
  }
  class ReadableStreamDefaultReader {
    constructor(stream) {
      const s = slot(stream);
      if (s.reader) throw TypeError("stream locked");
      if (new.target === ReadableStreamBYOBReader && !s.bytes) throw TypeError("not a byte stream");
      s.reader = this;
      const closed = deferred();
      slots.set(this, {s, closed});
      if (s.failed) closed.reject(s.error);
      else if (s.done && !s.queued) closed.resolve();
    }
    get closed() { return slot(this).closed.promise; }
    async read() { return read(this); }
    async cancel(reason) {
      const {s} = slot(this);
      if (!s) throw TypeError("reader released");
      return s.cancel(reason);
    }
    releaseLock() {
      const data = slot(this), s = data.s;
      if (!s) return;
      const err = TypeError("reader released");
      if (s.done && !s.queued) data.closed = deferred();
      data.closed.reject(err);
      data.s = null;
      s.reader = null;
      if (s.handle) s.handle.waiting = null;
      // The producer can still be filling the first buffer. Keep only its
      // descriptor, never the released reader's promise or later requests.
      const first = s.reads[0];
      if (!s.released && first?.view)
        s.released = {view:first.view,filled:first.filled,unit:first.unit};
      for (const read of s.reads) read.reject(err);
      s.reads.length = 0;
    }
  }
  class ReadableStreamBYOBReader extends ReadableStreamDefaultReader {
    async read(view, options) {
      return read(this, descriptor(view, options?.min ?? 1));
    }
  }
  function read(reader, into) {
    const {s} = slot(reader);
    if (!s) return Promise.reject(TypeError("reader released"));
    s.used = true;
    if (s.failed) return Promise.reject(s.error);
    // Validate ownership and stream state before detaching a caller's buffer.
    if (into) {
      const {buffer,byteOffset,byteLength} = into.view;
      into.view = new Uint8Array(buffer.transfer(),byteOffset,byteLength);
    }
    if (!s.queued && s.done) return Promise.resolve({value:into && result(into), done:true});
    if (!into && s.queued) {
      const value = s.take();
      s.drain();
      return Promise.resolve({value,done:false});
    }
    const task = Promise.withResolvers();
    s.waitForRead(task,into);
    return task.promise;
  }

  class ReadState {
    queue = [];
    offset = 0;
    size = 0;
    reads = [];
    done = false;
    failed = false;
    used = false;
    hwm = 0;
    constructor(stream) { this.stream = stream; slots.set(stream,this); }
    get queued() { return this.offset < this.queue.length; }
    get desired() { return this.failed ? null : this.done ? 0 : this.hwm - this.size; }
    get closed() { return this.reader && slot(this.reader).closed; }

    waitForRead(task,into) {
      if (!into && this.auto) {
        // Pipes reuse the same steps. Allocate a fresh descriptor per buffer.
        into = {view:new Uint8Array(this.auto), unit:1, min:1, filled:0, ctor:Uint8Array, auto:true};
      }
      this.reads.push(into ? Object.assign(into,task) : task);
      if (this.handle) this.handle.waiting = this.stream;
      this.drain();
    }
    requestPull() {
      if (!this.pull || !this.started || this.done || (!this.reads.length && this.desired <= 0)) return;
      if (this.pulling) { this.again = true; return; }
      this.pulling = true;
      let result;
      try { result = this.pull(); }
      catch (e) { this.fail(e); return; }
      Promise.resolve(result).then(() => {
        this.pulling = false;
        if (this.again) { this.again = false; this.requestPull(); }
      }, e => this.fail(e));
    }
    enqueue(value) {
      if (this.done) throw TypeError("stream closed");
      try {
        if (this.bytes) {
          if (!ArrayBuffer.isView(value) || !value.byteLength) throw TypeError("expected bytes");
          const {buffer, byteOffset, byteLength} = value;
          value = new Uint8Array(buffer.transfer(), byteOffset, byteLength);
        }
        const cost = this.bytes ? value.byteLength : this.reads.length ? 0 : weight(this.measure, value);
        this.push({bytes:value, cost});
      } catch (e) { this.fail(e); throw e; }
    }
    invalidate() {
      if (this.request) slots.delete(this.request);
      this.request = null;
    }
    queueReleased() {
      const {view,filled} = this.released;
      this.released = null;
      if (filled) {
        this.queue.push({bytes:view.slice(0,filled),cost:filled});
        this.size += filled;
      }
    }
    respond({byteOffset,byteLength},buffer,n) {
      const r = this.released ?? this.reads[0];
      const moved = buffer.transfer();
      this.invalidate();
      if (r) {
        r.view = new Uint8Array(moved,byteOffset,byteLength);
        r.filled += n;
      }
      if (this.done) {
        this.released = null;
        this.awaitingResponse = false;
      } else if (this.released) this.queueReleased();
      this.drain(this.done);
    }
    push(part) {
      if (this.done) throw TypeError("stream closed");
      if (this.request) {
        const r = this.released ?? this.reads[0];
        const {byteOffset,byteLength,buffer} = r.view;
        r.view = new Uint8Array(buffer.transfer(),byteOffset,byteLength);
        this.invalidate();
      }
      if (this.released) this.queueReleased();
      part.cost ??= part.bytes.byteLength;
      this.size += part.cost;
      this.queue.push(part);
      this.drain();
    }
    take(count) {
      const part = this.queue[this.offset];
      if (count !== undefined && count < part.bytes.byteLength) {
        const prefix = part.bytes.subarray(0, count);
        part.bytes = part.bytes.subarray(count);
        part.cost -= count;
        this.size -= count;
        return prefix;
      }
      this.size = Math.max(0,this.size - part.cost);
      this.queue[this.offset++] = null;
      if (!this.queued) { this.queue.length = 0; this.offset = 0; }
      else if (this.offset >= 256 && this.offset * 2 > this.queue.length) {
        this.queue = this.queue.slice(this.offset);
        this.offset = 0;
      }
      if (part.credit?.id) {
        transport(part.credit.id,part.credit.length);
        part.credit.id = 0;
      }
      return part.bytes;
    }
    drain(closedReply = false) {
      while (this.reads.length && !this.awaitingResponse) {
        const r = this.reads[0];
        let value, done = false;
        if (r.view && !(r.auto && !r.filled && this.queued)) {
          while (this.queued && r.filled < r.view.length) {
            const available = Math.min(r.view.length - r.filled, this.queue[this.offset].bytes.length);
            const aligned = Math.floor((r.filled + available) / r.unit) * r.unit;
            const chunk = this.take(aligned >= r.min ? aligned - r.filled : available);
            r.view.set(chunk, r.filled);
            r.filled += chunk.length;
            if (r.filled >= r.min) break;
          }
          if (r.filled < r.min && !this.done) break;
          if (r.filled % r.unit) {
            if (this.done) { this.fail(TypeError("incomplete element")); return; }
            const end = r.filled - r.filled % r.unit;
            const tail = r.view.slice(end,r.filled);
            this.queue.splice(this.offset, 0, {bytes:tail,cost:tail.length});
            this.size += tail.length;
            r.filled = end;
          }
          value = r.auto && !r.filled ? undefined : result(r);
          done = closedReply || !r.filled;
        } else if (this.queued) value = this.take();
        else if (this.done) done = true;
        else break;
        // A pipe can synchronously invoke sink code from a read step.
        this.reads.shift();
        r.resolve({value,done});
      }
      if (this.handle && !this.reads.length) this.handle.waiting = null;
      if (this.done && !this.queued) {
        this.oncancel = undefined;
        this.closed?.resolve();
      }
      this.requestPull();
    }
    end() {
      this.done = true;
      this.pull = this.measure = undefined;
      // A requested close still allows cancellation until the queue drains.
      if (!this.queued || this.failed) this.oncancel = undefined;
      if (this.handle) {
        this.handle.waiting = null;
        forgotten.unregister(this.handle);
      }
      this.entry = null;
    }
    close(fromController = false) {
      if (this.done) throw TypeError("stream closed");
      if (fromController && this.bytes && !this.queued) {
        const r = this.released ?? this.reads[0];
        if (r?.view && r.filled % r.unit) {
          const error = TypeError("incomplete element");
          this.fail(error);
          throw error;
        }
        // An explicit byte source closes the reader first. Its respond(0)
        // returns the outstanding buffers, which may still be in use.
        this.awaitingResponse = !!(this.reads[0]?.view && !this.reads[0].auto);
      }
      this.end();
      this.drain();
    }
    fail(error) {
      if (this.failed || (this.done && !this.queued && !this.reads.length)) return;
      this.failed = true;
      this.error = error;
      this.end();
      this.offset = this.size = this.queue.length = 0;
      this.released = null;
      this.invalidate();
      this.closed?.reject(error);
      for (const r of this.reads) r.reject(error);
      this.reads.length = 0;
    }
    async cancel(reason) {
      this.used = true;
      if (this.failed) throw this.error;
      if (this.done && !this.queued) return;
      const cancel = this.oncancel;
      this.offset = this.size = this.queue.length = 0;
      this.blob = this.released = null;
      this.invalidate();
      if (this.entry) detach({id:this.entry.id, handle:this.handle});
      this.end();
      // Cancellation closes pending reads without flushing a partially
      // filled BYOB descriptor. The source cleanup settles independently.
      this.closed?.resolve();
      for (const r of this.reads) r.resolve({value:undefined, done:true});
      this.reads.length = 0;
      await cancel?.(reason);
    }
  }

  class ReadableStream {
    constructor(source = {}, strategy = {}) {
      const s = new ReadState(this);
      if (source === native) { s.bytes = true; return; }
      if (source.type !== undefined && source.type !== "bytes") throw TypeError("unknown stream type");
      s.bytes = source.type === "bytes";
      s.hwm = water(strategy, s.bytes ? 0 : 1);
      if (s.bytes && strategy.size !== undefined) throw RangeError("invalid byte stream strategy");
      s.measure = strategy.size;
      if (s.bytes && source.autoAllocateChunkSize !== undefined) {
        s.auto = source.autoAllocateChunkSize;
        if (!Number.isSafeInteger(s.auto) || s.auto < 1) throw TypeError("invalid chunk size");
      }
      const ctl = s.bytes ? new ReadableByteStreamController(native,s) : new ReadableStreamDefaultController(native,s);
      if (source.cancel) s.oncancel = source.cancel.bind(source);
      if (source.pull) s.pull = source.pull.bind(source,ctl);
      Promise.resolve(source.start?.(ctl)).then(() => { s.started = true; s.requestPull(); }, e => s.fail(e));
    }
    static from(input) {
      const asyncMethod = input[Symbol.asyncIterator];
      const method = asyncMethod ?? input[Symbol.iterator];
      function object(value) {
        if (value === null || (typeof value !== "object" && typeof value !== "function"))
          throw TypeError("invalid iterator result");
        return value;
      }
      const it = object(Reflect.apply(method,input,[])), next = it.next;
      return new ReadableStream({
        async pull(ctl) {
          const item = object(await Reflect.apply(next,it,[]));
          if (item.done) ctl.close();
          else ctl.enqueue(asyncMethod == null ? await item.value : item.value);
        },
        async cancel(reason) {
          const close = it.return;
          if (close != null) object(await Reflect.apply(close,it,[reason]));
        }
      }, {highWaterMark:0});
    }
    get used() { return slot(this).used; }
    set used(value) { slot(this).used = value; }
    get locked() { return !!slot(this).reader; }
    getReader(options) {
      if (options?.mode === "byob") return new ReadableStreamBYOBReader(this);
      if (options?.mode !== undefined) throw TypeError("invalid reader mode");
      return new ReadableStreamDefaultReader(this);
    }
    async cancel(reason) {
      if (this.locked) throw TypeError("stream locked");
      return slot(this).cancel(reason);
    }
    values(options) {
      const preventCancel = !!options?.preventCancel;
      let reader = this.getReader(), ongoing, count = 0;
      function release() {
        reader.releaseLock();
        reader = null;
      }
      // Serialize only overlapping calls. In particular return() must not
      // cancel a read which an earlier next() still owns.
      async function step(previous, closing, value) {
        if (previous) {
          try { await previous; } catch { /* only the first next rejects */ }
        }
        try {
          if (!reader) return {value,done:true};
          if (closing) {
            const cleanup = !preventCancel && reader.cancel(value);
            release();
            await cleanup;
            return {value,done:true};
          }
          try {
            const part = await read(reader);
            if (part.done) release();
            return part;
          } catch (e) { release(); throw e; }
        } finally {
          if (--count === 0) ongoing = undefined;
        }
      }
      function queue(closing,value) {
        if (!reader && !ongoing) return Promise.resolve({value,done:true});
        ++count;
        return ongoing = step(ongoing,closing,value);
      }
      return {
        [Symbol.asyncIterator]() { return this; },
        next() { return queue(false); },
        return(value) { return queue(true,value); },
      };
    }
    [Symbol.asyncIterator]() { return this.values(); }
    tee() { return split(this, slot(this).bytes); }
    async pipeTo(destination, options = {}) { return pipe(this,destination,options); }
    pipeThrough(transform, options = {}) {
      if (!(transform.readable instanceof ReadableStream)) throw TypeError("invalid transform");
      pipe(this,transform.writable,options).catch(() => {});
      return transform.readable;
    }
  }

  // Host streams use the same reader and BYOB algorithms but obtain their
  // chunks from the transport callback or a bounded slice of a Blob.
  class ByteStream extends ReadableStream {
    constructor(entry, blob) {
      super(native);
      const s = slot(this);
      if (entry) {
        s.entry = entry;
        const handle = s.handle = {ref:new WeakRef(this)};
        entry.streams.add(handle);
        forgotten.register(this,{id:entry.id,handle},handle);
      }
      if (blob) {
        s.blob = blob;
        let at = 0;
        s.started = true;
        s.pull = async () => {
          const next = Math.min(at + 65536, blob.size);
          if (at < next) {
            const bytes = await blob.slice(at,next).bytes();
            if (s.done) return;
            at = next;
            s.push({bytes});
          }
          if (at === blob.size) s.close();
        };
      }
    }
    takeBlob() {
      const s = slot(this);
      if (s.used || this.locked) throw TypeError("body already consumed");
      if (s.blob) {
        s.used = true;
        const blob = s.blob;
        s.blob = null;
        s.end();
        return blob;
      }
    }
    push(part) { slot(this).push(part); }
    finish(error) {
      const s = slot(this);
      if (!s.done) error === undefined ? s.close() : s.fail(error);
    }
    fork() {
      const s = slot(this);
      if (s.used || this.locked) throw TypeError("body already consumed");
      const copy = new ByteStream(s.entry, s.blob);
      for (let i=s.offset; i<s.queue.length; i++) {
        const part = s.queue[i];
        copy.push({bytes:part.bytes.slice(),credit:part.credit});
      }
      if (s.done) copy.finish(s.error);
      return copy;
    }
  }

  // Only a single pull may run against the underlying producer. Cancellation
  // reaches it once, with both reasons, after both consumers are finished.
  function split(stream, cloneBytes) {
    const reader = stream.getReader(), outputs = [], reasons = [];
    const bytes = slot(stream).bytes;
    let pending, ended = false;
    const canceled = deferred();
    function finish(error, failed) {
      if (ended) return;
      ended = true;
      reader.releaseLock();
      for (const ctl of outputs) if (ctl) {
        if (failed) ctl.error(error);
        else {
          ctl.close();
          if (bytes) ctl.byobRequest?.respond(0);
        }
      }
      canceled.resolve();
    }
    function branch(i) {
      return new ReadableStream({
        type:bytes ? "bytes" : undefined,
        start(ctl) { outputs[i] = ctl; },
        pull() {
          if (ended) return;
          return pending ??= reader.read().then(({done,value}) => {
            pending = null;
            if (done) return finish();
            const copy = cloneBytes && outputs[1] && value instanceof Uint8Array;
            outputs[0]?.enqueue(copy ? new Uint8Array(value) : value);
            outputs[1]?.enqueue(value);
          }, e => finish(e,true));
        },
        cancel(reason) {
          outputs[i] = null;
          reasons[i] = reason;
          if (!outputs[1-i]) {
            ended = true;
            canceled.resolve(reader.cancel(reasons).finally(() => reader.releaseLock()));
          }
          return canceled.promise;
        },
      });
    }
    return [branch(0),branch(1)];
  }
  function forkBody(owner) {
    const source = owner.body;
    if (!source || source instanceof ByteStream) return source?.fork() ?? null;
    if (source.used || source.locked) throw TypeError("body already consumed");
    const [a,b] = split(source, true);
    owner.body = a;
    return b;
  }
  class WritableStreamDefaultController {
    constructor(token,s) {
      if (token !== native) throw TypeError("Illegal constructor");
      slots.set(this,s);
    }
    get signal() { return slot(this).signal.signal; }
    error(reason) { slot(this).fail(reason); }
  }
  class WritableStreamDefaultWriter {
    constructor(stream) {
      const s = slot(stream);
      if (!(stream instanceof WritableStream) || s.writer) throw TypeError("invalid or locked stream");
      const data = {s, ready:deferred(), closed:deferred()};
      slots.set(this,data);
      s.writer = this;
      if (s.failed || s.erroring) {
        data.ready.reject(s.error);
        if (s.failed) data.closed.reject(s.error);
      }
      else {
        if (s.done || s.closing || !s.pressure) data.ready.resolve();
        if (s.done) data.closed.resolve();
      }
    }
    get closed() { return slot(this).closed.promise; }
    get ready() { return slot(this).ready.promise; }
    get desiredSize() {
      const {s} = slot(this);
      if (!s) throw TypeError("writer released");
      return s.failed || s.erroring ? null : s.done ? 0 : s.hwm - s.size;
    }
    // The public methods adopt each operation promise, as in NSH's
    // promise_of. Repeated aborts share work but have distinct promises.
    async write(chunk) {
      const {s} = slot(this);
      if (!s) throw TypeError("writer released");
      return s.enqueue(false,chunk,this);
    }
    async close() {
      const {s} = slot(this);
      if (!s) throw TypeError("writer released");
      return s.enqueue(true);
    }
    async abort(reason) {
      const {s} = slot(this);
      if (!s) throw TypeError("writer released");
      return s.abort(reason);
    }
    releaseLock() {
      const data = slot(this), s = data.s;
      if (!s) return;
      const error = TypeError("writer released");
      if (!s.pressure || s.failed || s.erroring || s.closing) data.ready = deferred();
      if (s.done || s.failed && !s.cleaning) data.closed = deferred();
      data.ready.reject(error);
      data.closed.reject(error);
      data.s = s.writer = null;
    }
  }

  // Include the in-flight chunk in desiredSize. Only advance the queue when
  // the sink promise settles, even if the writer has since released its lock.
  class WriteState {
    queue = [];
    offset = 0;
    size = 0;
    signal = new AbortController();
    constructor(stream,sink,strategy) {
      if (sink.type !== undefined) throw RangeError("invalid sink type");
      slots.set(stream,this);
      this.hwm = water(strategy,1);
      this.pressure = !this.hwm;
      this.measure = strategy.size;
      this.sink = sink;
      this.controller = new WritableStreamDefaultController(native,this);
      Promise.resolve(sink.start?.(this.controller)).then(() => {
        this.started = true;
        this.advance();
      }, e => { this.started = true; this.fail(e); this.advance(); });
    }
    get owner() { return this.writer && slot(this.writer); }
    update() {
      const pressure = !this.closing && this.size >= this.hwm;
      if (this.pressure === pressure) return;
      this.pressure = pressure;
      const owner = this.owner;
      if (!owner) return;
      if (pressure) owner.ready = deferred();
      else owner.ready.resolve();
    }
    enqueue(close,chunk,writer) {
      let cost;
      try { cost = close ? 0 : weight(this.measure,chunk); }
      catch (error) { this.fail(error); return Promise.reject(error); }
      // A user strategy can release or replace the writer during size().
      if (!close && writer !== this.writer) return Promise.reject(TypeError("writer released"));
      if (this.failed && !close) return Promise.reject(this.error);
      if (this.done || this.closing || this.failed) return Promise.reject(TypeError("stream closed"));
      if (this.erroring && !close) return Promise.reject(this.error);
      const p = Promise.withResolvers();
      this.queue.push({chunk, close, cost, p});
      this.size += cost;
      this.closing = close;
      if (!this.erroring) this.update();
      this.advance();
      return p.promise;
    }
    advance() {
      if (!this.started || this.busy || this.done || this.failed) return;
      if (this.erroring) return this.finishError();
      if (this.offset === this.queue.length) return;
      this.busy = true;
      const {chunk,close,cost,p} = this.queue[this.offset];
      this.queue[this.offset++] = null;
      if (this.offset === this.queue.length) { this.offset = 0; this.queue.length = 0; }
      else if (this.offset >= 256 && this.offset*2 >= this.queue.length) {
        this.queue = this.queue.slice(this.offset);
        this.offset = 0;
      }
      let result;
      try { result = close ? this.sink.close?.() : this.sink.write?.(chunk,this.controller); }
      catch (e) { result = Promise.reject(e); }
      Promise.resolve(result).then(() => {
        this.busy = false;
        p.resolve();
        this.size = Math.max(0,this.size-cost);
        if (close) {
          // A close already handed to the sink wins over a later abort.
          this.done = true;
          this.sink = this.measure = null;
          this.erroring = false;
          this.error = undefined;
          this.aborting?.resolve();
          this.aborting = null;
          this.owner?.closed.resolve();
        } else {
          if (!this.erroring) this.update();
          this.advance();
        }
      }, e => {
        this.busy = false;
        p.reject(e);
        if (close && this.aborting) {
          this.aborting.reject(e);
          this.aborting = null;
        }
        this.fail(e);
        this.advance();
      });
    }
    fail(error) {
      if (this.done || this.failed || this.erroring) return;
      this.erroring = true;
      this.error = error;
      const owner = this.owner;
      if (owner) {
        if (!this.pressure) owner.ready = deferred();
        owner.ready.reject(error);
      }
      this.advance();
    }
    finishError() {
      this.erroring = false;
      this.failed = true;
      const sink = this.sink, abort = this.aborting;
      this.sink = this.measure = this.aborting = null;
      let close;
      for (let i=this.offset; i<this.queue.length; ++i) {
        const request = this.queue[i];
        if (request.close) close = request.p;
        else request.p.reject(this.error);
      }
      this.offset = this.queue.length = this.size = 0;
      const finish = () => {
        this.cleaning = false;
        close?.reject(this.error);
        this.owner?.closed.reject(this.error);
      };
      if (!abort || abort.alreadyFailing) {
        abort?.reject(this.error);
        return finish();
      }
      this.cleaning = true;
      let result;
      try { result = sink.abort?.(this.error); }
      catch (e) { result = Promise.reject(e); }
      Promise.resolve(result).then(() => { abort.resolve(); finish(); },
        e => { abort.reject(e); finish(); });
    }
    abort(reason) {
      if (this.done || this.failed) return Promise.resolve();
      this.signal.abort(reason);
      if (this.done || this.failed) return Promise.resolve();
      if (this.aborting) return this.aborting.promise;
      const p = this.aborting = Promise.withResolvers();
      p.alreadyFailing = !!this.erroring;
      if (!this.erroring) this.fail(reason);
      return p.promise;
    }
  }
  class WritableStream {
    constructor(sink={}, strategy={}) { new WriteState(this,sink,strategy); }
    get locked() { return !!slot(this).writer; }
    getWriter() { return new WritableStreamDefaultWriter(this); }
    abort(reason) {
      if (this.locked) return Promise.reject(TypeError("stream locked"));
      return slot(this).abort(reason);
    }
    close() {
      if (this.locked) return Promise.reject(TypeError("stream locked"));
      return slot(this).enqueue(true);
    }
  }


  function pipe(source, destination, options) {
    if (options != null && typeof options !== "object" && typeof options !== "function")
      throw TypeError("invalid pipe options");
    const {preventAbort, preventCancel, preventClose, signal} = options ?? {};
    if (signal !== undefined && !(signal instanceof AbortSignal)) throw TypeError("invalid signal");
    const input = slot(source), output = slot(destination);
    if (!(source instanceof ReadableStream) || !(destination instanceof WritableStream) || input.reader || output.writer)
      throw TypeError("streams must be unlocked");
    const reader = new ReadableStreamDefaultReader(source), writer = new WritableStreamDefaultWriter(destination);
    input.used = true;
    const completion = Promise.withResolvers();
    let stopping = false, remove, currentWrite;
    const ignore = () => {};

    // NSH waits for the last accepted write, not for each chunk. The sink
    // serializes the queue and writer.ready accounts for its high water mark.
    async function finish(kind, reason) {
      if (stopping) return;
      stopping = true;
      let failed = kind !== "close";
      if (!output.failed && !output.erroring && !output.done && !output.closing) {
        try { await currentWrite; } catch { /* the shutdown action observes the sink state */ }
      }
      try {
        if (kind === "close") {
          if (!preventClose && !output.done && !output.closing) {
            if (output.failed) throw output.error;
            await output.enqueue(true);
          }
        } else if (kind === "abort") {
          const actions = [];
          if (!preventAbort && !output.failed && !output.erroring && !output.done) actions.push(output.abort(reason));
          if (!preventCancel && (!input.done || input.queued)) actions.push(input.cancel(reason));
          await Promise.all(actions);
        } else if (kind === "sink") {
          if (!preventCancel) await input.cancel(reason);
        } else if (!preventAbort) await output.abort(reason);
      } catch (e) { failed = true; reason = e; }
      writer.releaseLock();
      reader.releaseLock();
      remove?.();
      if (failed) completion.reject(reason);
      else completion.resolve();
    }

    // A single reusable request avoids a new read promise per chunk. Terminal
    // state comes from the two closed promises even while ready is blocked.
    const steps = {
      resolve({value,done}) { if (!done) write(value); },
      reject:ignore,
    };
    function write(value) {
      if (stopping) return;
      currentWrite = output.enqueue(false,value,writer);
      currentWrite.catch(ignore);
      if (!stopping) writer.ready.then(pump,ignore);
    }
    function pump() {
      if (stopping || input.failed) return;
      if (input.queued) {
        const value = input.take();
        input.drain();
        write(value);
      } else if (!input.done) input.waitForRead(steps);
    }
    if (signal?.aborted) finish("abort",signal.reason);
    else {
      if (signal) remove = onAbort(signal,() => finish("abort",signal.reason));
      reader.closed.then(() => finish("close"),e => finish("source",e));
      writer.closed.catch(e => finish("sink",e));
      if (input.failed) finish("source",input.error);
      else if (output.failed) finish("sink",output.error);
      else if (input.done && !input.queued) finish("close");
      else if (output.done || output.closing) finish("sink",TypeError("destination closed"));
      else writer.ready.then(pump,ignore);
    }
    return completion.promise;
  }

  class TransformStreamDefaultController {
    constructor(token,state) {
      if (token !== native) throw TypeError("Illegal constructor");
      slots.set(this,state);
    }
    get desiredSize() { return slot(this).out.desiredSize; }
    enqueue(chunk) {
      const state = slot(this);
      try { state.out.enqueue(chunk); }
      catch (e) { this.error(e); throw e; }
      if (state.out.desiredSize <= 0) state.block();
    }
    error(reason) { slot(this).fail(reason); }
    terminate() {
      const state = slot(this);
      if (!state.ended) {
        state.out.close();
        state.fail(TypeError("transform terminated"),true);
      }
    }
  }
  class TransformStream {
    constructor(transformer={}, writableStrategy={}, readableStrategy={}) {
      if (transformer.readableType !== undefined || transformer.writableType !== undefined)
        throw RangeError("invalid transform type");
      const state = {
        gate:deferred(),
        block() {
          if (this.gate || this.ended) return;
          this.gate = deferred();
          this.demand?.resolve();
        },
        unblock() {
          this.gate?.resolve();
          this.gate = null;
        },
        fail(reason,closed=false) {
          if (this.ended) return;
          this.ended = true;
          this.reason = reason;
          if (!closed) this.out.error(reason);
          this.input.error(reason);
          this.unblock();
          this.demand?.resolve();
        },
        cancel(reason) {
          if (this.ended) return;
          this.fail(reason);
          return transformer.cancel?.(reason);
        }
      };
      const ctl = new TransformStreamDefaultController(native,state);
      const start = Promise.withResolvers();
      this.readable = new ReadableStream({
        start(controller) { state.out = controller; return start.promise; },
        pull() {
          state.demand = deferred();
          state.unblock();
          return state.demand.promise;
        },
        cancel: reason => state.cancel(reason)
      }, {highWaterMark:water(readableStrategy,0),size:readableStrategy.size});
      this.writable = new WritableStream({
        start(controller) {
          state.input = controller;
          onAbort(controller.signal, () => {
            state.reason = controller.signal.reason;
            state.unblock();
          });
          return start.promise;
        },
        async write(chunk) {
          if (state.gate) await state.gate.promise;
          if (state.ended || state.input.signal.aborted) throw state.reason;
          try {
            if (transformer.transform) await transformer.transform(chunk,ctl);
            else ctl.enqueue(chunk);
          } catch (e) { state.fail(e); throw e; }
        },
        async close() {
          try {
            await transformer.flush?.(ctl);
            if (!state.ended) {
              state.out.close();
              state.ended = true;
              state.demand?.resolve();
            }
          } catch (e) { state.fail(e); throw e; }
        },
        abort: reason => state.cancel(reason)
      }, writableStrategy);
      start.resolve(transformer.start?.(ctl));
    }
  }

  class TextEncoderStream {
    constructor() {
      const encoder = new TextEncoder();
      let lead = "";
      this.encoding = encoder.encoding;
      const stream = new TransformStream({
        transform(value,ctl) {
          let chunk = String(value);
          if (!chunk) return;
          chunk = lead + chunk;
          const last = chunk.charCodeAt(chunk.length-1);
          lead = last >= 0xd800 && last <= 0xdbff ? chunk.slice(-1) : "";
          if (lead) chunk = chunk.slice(0,-1);
          if (chunk) ctl.enqueue(encoder.encode(chunk));
        },
        flush(ctl) { if (lead) ctl.enqueue(encoder.encode(lead)); }
      });
      this.readable = stream.readable;
      this.writable = stream.writable;
    }
  }
  class TextDecoderStream {
    constructor(label, options) {
      const decoder = new TextDecoder(label,options);
      this.encoding = decoder.encoding;
      this.fatal = decoder.fatal;
      this.ignoreBOM = decoder.ignoreBOM;
      const stream = new TransformStream({
        transform(value,ctl) {
          const chunk = decoder.decode(value,{stream:true});
          if (chunk) ctl.enqueue(chunk);
        },
        flush(ctl) {
          const chunk = decoder.decode();
          if (chunk) ctl.enqueue(chunk);
        }
      });
      this.readable = stream.readable;
      this.writable = stream.writable;
    }
  }

  return {TransformStream, TransformStreamDefaultController, TextEncoderStream, TextDecoderStream,
    WritableStream, WritableStreamDefaultController, WritableStreamDefaultWriter,
    ByteStream, forkBody, ReadableStream, ReadableStreamDefaultReader, ReadableStreamDefaultController,
    ReadableStreamBYOBReader, ReadableStreamBYOBRequest, ReadableByteStreamController,
    CountQueuingStrategy, ByteLengthQueuingStrategy};
})
