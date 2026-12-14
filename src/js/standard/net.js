// NSH client sockets. Grant and test isolation checks live below this module.
import { tcp } from "nsh:rt";

const live = new Map();
let sequence = 0;
const limit = 1024 * 1024;
const encoder = new TextEncoder();
const error = (code, details) => Object.assign(Error(code), {code}, details);
const closed = () => error("ERR_SOCKET_CLOSED");
const range = () => Object.assign(RangeError("Socket I/O exceeds 1 MiB"), {code:"ERR_OUT_OF_RANGE"});

function finish(s, reason) {
  if (!live.delete(s.id)) return;
  tcp(s.id, 3);
  s.open?.reject(reason);
  for (const op of s.reads) reason ? op.reject(reason) : op.resolve(null);
  for (const op of s.writes) op.reject(reason ?? closed());
  s.reads.length = s.writes.length = 0;
  s.eof = true;
  s.failure = reason;
}
const forgotten = new FinalizationRegistry(s => finish(s));

// Keep one pending native operation per direction. Native events and writes
// are ordered, and buffered replies never outlive a socket's VM.
function start(s, write) {
  const op = (write ? s.writes : s.reads)[0];
  if (op && !tcp(s.id, write ? 2 : 1, op.data)) finish(s, closed());
}
function receive(id, event, value) {
  const s = live.get(id);
  if (!s) return;
  switch (event) {
    case 13: // TcpReady
      s.open.resolve(new Socket(s));
      s.open = null;
      break;
    case 14: // TcpRead
      s.reads.shift().resolve(value);
      start(s, false);
      break;
    case 15: // TcpEnd
      s.eof = true;
      for (const op of s.reads) op.resolve(null);
      s.reads.length = 0;
      break;
    case 16: { // TcpWritten
      const op = s.writes.shift();
      s.bytes -= op.size;
      op.resolve();
      start(s, true);
      break;
    }
    case 17: // TcpFailure
      finish(s, error(value, {syscall:s.open ? "connect" : s.reads.length ? "read" : "write"}));
  }
  // An operation already submitted owns the connection until it settles.
  if (s.released && !s.reads.length && !s.writes.length) finish(s);
}

export class Socket {
  #state;
  constructor(state) {
    if (!state || live.get(state.id) !== state) throw TypeError("Use net.connect()");
    this.#state = state;
    forgotten.register(this, state, this);
  }
  get #live() {
    if (!this.#state) throw TypeError("Socket is disposed");
    return this.#state;
  }
  dispose() {
    const state = this.#state;
    if (!state) return;
    forgotten.unregister(this);
    this.#state = null;
    state.released = true;
    if (!state.reads.length && !state.writes.length) finish(state);
  }
  async read(size = 65536) {
    const s = this.#live;
    if (!Number.isInteger(size) || size < 0 || size > limit) throw range();
    if (s.failure) throw s.failure;
    if (!size || s.eof) return null;
    return new Promise((resolve, reject) => {
      if (s.reads.push({owner:this, data:size, resolve, reject}) === 1) start(s, false);
    });
  }
  async write(data) {
    const s = this.#live;
    if (typeof data !== "string") throw TypeError("Expected a string");
    if (!live.has(s.id)) throw s.failure ?? closed();
    if (data.length > limit) throw range();
    const size = encoder.encode(data).length;
    if (size > limit) throw range();
    if (s.bytes + size > 4 * limit) throw error("ERR_NSH_QUOTA_EXCEEDED");
    s.bytes += size;
    return new Promise((resolve, reject) => {
      if (s.writes.push({owner:this, data, size, resolve, reject}) === 1) start(s, true);
    });
  }
  close() {
    forgotten.unregister(this);
    finish(this.#live);
  }
}

Object.defineProperty(Socket.prototype,Symbol.dispose,{value:Socket.prototype.dispose});

export async function connect({host, port}) {
  if (typeof host !== "string" || !host || !Number.isInteger(port) || port < 1 || port > 65535)
    throw TypeError("Invalid host or port");
  const id = ++sequence;
  const status = tcp(id, 0, host, port, receive);
  if (status === 4) {
    host = host.toLowerCase();
    if (host.includes(":") && !host.startsWith("[")) host = "[" + host + "]";
    throw error("ERR_ACCESS_DENIED", {permission:"network", resource:host + ":" + port});
  }
  if (status) throw error(status === 11 ? "ERR_NSH_QUOTA_EXCEEDED" : "EINVAL");
  return new Promise((resolve, reject) => {
    live.set(id, {id, open:{resolve, reject}, reads:[], writes:[], bytes:0, eof:false});
  });
}
export default {connect};
