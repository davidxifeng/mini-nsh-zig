(function(systemInfo, environment, start, control) {
  const overflow = "ERR_CHILD_PROCESS_STDIO_MAXBUFFER";
  const quota = "ERR_NSH_QUOTA_EXCEEDED";
  const signals = "0 HUP INT QUIT ILL TRAP ABRT EMT FPE KILL BUS SEGV SYS PIPE ALRM TERM URG STOP TSTP CONT CHLD TTIN TTOU IO XCPU XFSZ VTALRM PROF WINCH INFO USR1 USR2".split(" ");
  function status(raw) {
    const sig = raw & 127;
    return {code: sig ? null : (raw >> 8) & 255, signal: sig ? "SIG" + (signals[sig] || sig) : null};
  }
  function message(code) {
    if (code === "ETIMEDOUT") return "process timed out";
    if (code === overflow) return "process output exceeded 8388608 bytes on one stream";
    return code;
  }
  function failure(code, fields) {
    return Object.assign(code === overflow ? new RangeError(message(code)) : new Error(message(code)), {code}, fields);
  }
  function launch(command, args, options, capture, receive) {
    if (typeof command !== "string" || !command || !Array.isArray(args) || !options || typeof options !== "object")
      throw new TypeError("invalid process arguments");
    const {cwd = null, timeoutMs = capture ? 30000 : undefined} = options;
    const stdin = capture ? "null" : options.stdin ?? "null";
    if (timeoutMs !== undefined && (!Number.isFinite(timeoutMs) || timeoutMs <= 0 || timeoutMs > 4294967295))
      throw new TypeError("timeoutMs must be a positive number of milliseconds");
    if (stdin !== "pipe" && stdin !== "null") throw new TypeError("invalid process stdin");
    const handle = start(receive, capture ? 1 : stdin === "pipe" ? 2 : 0, timeoutMs ?? 0, cwd, command, ...args);
    if (typeof handle !== "string") return handle;
    if (handle === "cwd") throw failure("ERR_ACCESS_DENIED", {permission:"fs", resource:cwd});
    if (handle === "directory") throw new TypeError("no app data directory for a default cwd");
    if (handle === "ERR_ACCESS_DENIED") throw failure(handle, {permission:"process", resource:command});
    throw failure(handle, {syscall:"spawn " + command, path:command});
  }

  function run(command, args = [], options = {}) {
    return new Promise((resolve, reject) => {
      const output = ["", ""];
      launch(command, args, options, true, (stream, data, error) => {
        if (stream < 2) output[stream] = data;
        else if (error) reject(failure(error));
        else resolve({...status(data), stdout:output[0], stderr:output[1]});
      });
    });
  }

  class ChildProcess {
    #id; #pid; #open; #exit; #listeners = [[], [], []];
    constructor(command, args, options) {
      const lines = options.lines ?? false;
      if (typeof lines !== "boolean") throw new TypeError("lines must be boolean");
      this.#open = options.stdin === "pipe";
      const decoders = [new TextDecoder("utf-8", {ignoreBOM:true}), new TextDecoder("utf-8", {ignoreBOM:true})];
      const partial = [[], []], sizes = [0, 0];
      let oversized = false;
      const receive = (stream, data, error) => {
        if (stream === 2) {
          for (let i = 0; i < 2; i++) {
            const tail = partial[i].join("") + decoders[i].decode();
            if (!oversized && tail) this.#emit(i, tail);
          }
          this.#open = false;
          const result = status(data);
          if (oversized || error) {
            result.error = oversized ? "a line of output exceeded 8 MiB without a newline" : message(error);
            result.errorCode = oversized ? overflow : error;
          }
          this.#exit = result;
          this.#emit(2, result);
          this.#listeners = null;
          return;
        }
        if (oversized) return;
        if (!lines) {
          const text = decoders[stream].decode(data, {stream:true});
          if (text) this.#emit(stream, text);
          return;
        }
        // Split at LF bytes before decoding. A UTF-8 sequence may straddle
        // native reads but never a newline. Join fragments only once per line.
        let pos = 0;
        while (pos < data.length) {
          const lf = data.indexOf(10, pos), end = lf < 0 ? data.length : lf;
          sizes[stream] += end - pos;
          if (sizes[stream] > 8388608) {
            oversized = true;
            // The reader owns the live task even after the JS handle
            // is disposed. Drop the partial line before signalling it.
            partial[stream].length = 0;
            control(id, 2);
            return;
          }
          const part = decoders[stream].decode(data.subarray(pos, end), {stream: lf < 0});
          if (lf < 0) { partial[stream].push(part); break; }
          let line = part;
          if (partial[stream].length) {
            partial[stream].push(part);
            line = partial[stream].join("");
            partial[stream] = [];
          }
          sizes[stream] = 0;
          this.#emit(stream, line.endsWith("\r") ? line.slice(0,-1) : line);
          pos = lf + 1;
        }
      };
      const [id, pid] = launch(command, args, options, false, receive);
      this.#id = id;
      this.#pid = pid;
    }
    #check() { if (this.#id === null) throw TypeError("ChildProcess is disposed"); }
    // As with nsh's Rc<Child>, the VM task still owns the child and its
    // listeners until exit. Dropping the JS handle is independent of kill().
    dispose() { this.#id = null; }
    get pid() { this.#check(); return this.#pid; }
    on(event, handler) {
      this.#check();
      const index = ["stdout","stderr","exit"].indexOf(event);
      if (index < 0 || typeof handler !== "function") throw new TypeError("invalid process listener");
      if (this.#exit) {
        if (index === 2) handler({...this.#exit});
      } else {
        const list = this.#listeners[index];
        if (list.length >= 64) throw failure(quota);
        list.push(handler);
      }
      return this;
    }
    #emit(i, data) {
      const list = this.#listeners[i];
      for (let j = 0, n = list.length; j < n; ++j) {
        const handler = list[j];
        try { handler(i === 2 ? {...data} : data); }
        catch (error) { Promise.reject(error); }
      }
    }
    write(text) {
      this.#check();
      if (!this.#open || typeof text !== "string") throw new TypeError("write needs stdin pipe and a string");
      const code = control(this.#id, 0, text);
      if (code) throw failure(code);
    }
    end() {
      this.#check();
      if (this.#open) control(this.#id, 1);
      this.#open = false;
    }
    kill() { this.#check(); if (!this.#exit) control(this.#id, 2); }
  }
  Object.defineProperty(ChildProcess.prototype,Symbol.dispose,{value:ChildProcess.prototype.dispose});
  function spawn(command, args = [], options = {}) {
    return new ChildProcess(command, args, options);
  }
  function nextTick(fn, ...args) {
    if (typeof fn !== "function") throw new TypeError("expected a callback");
    Promise.resolve().then(() => fn(...args));
  }
  function exit(code = 0) {
    if (!Number.isInteger(code) || code < -2147483648 || code > 2147483647) throw new TypeError("invalid exit code");
    if (!systemInfo(6)) throw Object.assign(new Error("process.exit is not granted"),
      {code:"ERR_ACCESS_DENIED", permission:"process", resource:"exit"});
    throw Object.assign(new Error("host has no exit request handler"), {code:"ERR_FEATURE_UNAVAILABLE_ON_PLATFORM"});
  }
  return {
    platform: systemInfo(0), arch: systemInfo(1),
    get dataDir() { return systemInfo(2); },
    get cacheDir() { return systemInfo(5); },
    get env() { return environment(); },
    logFile: null, nextTick, exit, run, spawn, ChildProcess
  };
})
