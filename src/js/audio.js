(function(audio, cleanup, asset) {
  "use strict";
  // Keep operation numbers in sync with platform/apple/audio.h.
  const SOUND = 0, PLAYER = 1, PLAY = 3, PAUSE = 4, SEEK = 5, SETTINGS = 6, POSITION = 7, RELEASE = 8;
  // A paused player may be dropped without an explicit dispose (e.g.
  // VoxLoom switching tracks). Owner cleanup remains deterministic.
  const handles = new FinalizationRegistry(ref => close(ref));
  const loads = new Map();
  const maxSound = 8 << 20;
  let next = 1;

  function failure(code, message, details) {
    return Object.assign(new Error(message), {code}, details);
  }
  function quota() {
    return failure("ERR_NSH_QUOTA_EXCEEDED", "Audio quota exceeded");
  }
  function check(src) {
    if (audio() < 0) throw failure("ERR_ACCESS_DENIED", "Audio access denied", {permission:"audio", resource:src});
  }
  function range(n, min, max) {
    if (!Number.isFinite(n) || n < min || n > max) throw new RangeError("Audio value out of range");
    return n;
  }
  function reason(error) {
    switch (error.code) {
      case "ERR_NSH_QUOTA_EXCEEDED": return "quota-exceeded";
      case "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM": return "unavailable";
      case "ERR_ACCESS_DENIED": return "not-allowed";
      case "ERR_AUDIO_DECODE": return "decode";
      case "ERR_NOT_SUPPORTED": return "not-supported";
      default: return "failed";
    }
  }

  function bytes(src, limit) {
    if (src instanceof Uint8Array) return src;
    if (src.startsWith("asset:/")) {
      const length = asset(src);
      if (length > limit) throw quota();
      return new Uint8Array(asset(src, 0, length));
    }
    if (src.startsWith("file:/")) {
      const match = /^file:(?:\/\/(?:localhost)?)?(\/[^?#]*)/.exec(src);
      if (match && !match[1].startsWith("//"))
        return decodeURIComponent(match[1]);
    }
    if (src.startsWith("data:")) {
      const i = src.indexOf(",");
      if (i < 0) throw failure("ERR_AUDIO_DECODE", "Invalid data URI");
      const text = src.slice(i+1);
      if (text.length > limit * 3) throw quota();
      if (/;base64$/i.test(src.slice(0,i))) return Uint8Array.fromBase64(text);
      const out = new Uint8Array(text.length);
      let length = 0;
      for (let j = 0; j < text.length; j++) {
        if (text[j] !== "%") out[length++] = text.charCodeAt(j);
        else {
          const hex = text.slice(j+1,j+3);
          if (!/^[\da-f]{2}$/i.test(hex)) throw failure("ERR_AUDIO_DECODE", "Invalid audio data");
          out[length++] = parseInt(hex,16);
          j += 2;
        }
      }
      return out.subarray(0,length);
    }
    throw failure("ERR_NOT_SUPPORTED", "Unsupported audio source");
  }

  // Register before any asynchronous file read, while the creating owner
  // is still current. Owner cleanup need not retain the player or its source.
  function lease() {
    const ref = {id:0, dead:false, timer:undefined};
    cleanup(() => close(ref));
    return ref;
  }
  function close(ref) {
    if (ref.dead) return;
    ref.dead = true;
    ref.listeners?.deref()?.clear();
    clearInterval(ref.timer);
    if (ref.id) {
      audio(RELEASE, ref.id);
      ready(ref.id, 0);
      ref.id = 0;
    }
  }
  function live(ref) {
    if (ref.dead) throw failure("ERR_INVALID_STATE", "Audio disposed");
  }
  // Native completion runs on the engine. Cancellation settles waiters
  // immediately, even if the file worker has not returned yet.
  function ready(id, duration, error) {
    const pending = loads.get(id);
    if (!pending) return;
    loads.delete(id);
    if (duration > 0) return pending.resolve(duration);
    if (!pending.ref.dead) {
      audio(RELEASE, id);
      pending.ref.id = 0;
    }
    pending.reject(error ?? (pending.ref.dead ? failure("ERR_INVALID_STATE", "Audio disposed") :
      duration === -2 ? quota() : failure("ERR_AUDIO_DECODE", "Cannot decode audio")));
  }
  async function open(ref, type, src) {
    live(ref);
    if (!audio()) throw failure("ERR_FEATURE_UNAVAILABLE_ON_PLATFORM", "Audio unavailable");
    const limit = type === SOUND ? maxSound : 64 << 20;
    const data = bytes(src, limit);
    if (data.byteLength > limit) throw quota();
    const id = ref.id = next++;
    return new Promise((resolve,reject) => {
      loads.set(id, {ref,resolve,reject});
      try {
        // File sources go directly from the granted read to the decoder.
        audio(type, id, data)?.catch(error => ready(id, 0, error));
      } catch (error) { ready(id, 0, error); }
    });
  }

  class Sound {
    #ref; #duration;
    static async available() { return audio() > 0; }
    static async load(src) {
      check(src);
      if (typeof src !== "string" && !(src instanceof Uint8Array)) throw new TypeError("Expected audio URL or Uint8Array");
      const ref = lease();
      const duration = await open(ref, SOUND, src);
      live(ref);
      return new Sound(lease, ref, duration);
    }
    constructor(key = null, ref, duration) {
      if (key !== lease) throw new TypeError("Use Sound.load()");
      this.#ref = ref;
      this.#duration = duration;
      handles.register(this, ref, this);
    }
    get duration() { return this.#ref.dead ? 0 : this.#duration; }
    play({volume=1,rate=1}={}) {
      if (this.#ref.id) audio(PLAY, this.#ref.id, range(volume,0,1), range(rate,0.5,2));
    }
    stop() { if (this.#ref.id) audio(PAUSE, this.#ref.id); }
    dispose() { handles.unregister(this); close(this.#ref); }
  }

  class AudioPlayer {
    #ref; #src; #volume; #rate; #loop; #pending;
    #state = "idle"; #time = 0; #duration = 0; #at = 0;
    #listeners = new Map(); #nextListener = 0; #wanted = false;
    static async available() { return audio() > 0; }
    constructor(src, {volume=1,rate=1,loop=false}={}) {
      if (typeof src !== "string") throw new TypeError("Expected audio URL");
      check(src);
      this.#volume = range(volume,0,1);
      this.#rate = range(rate,0.5,2);
      this.#loop = !!loop;
      this.#src = src;
      this.#ref = lease();
      this.#ref.listeners = new WeakRef(this.#listeners);
      handles.register(this, this.#ref, this);
    }
    get currentTime() { return this.#time; }
    get duration() { return this.#duration || NaN; }
    get state() { return this.#ref.dead ? "idle" : this.#state; }
    get volume() { return this.#volume; }
    set volume(v) { this.#volume = range(v,0,1); this.#settings(); }
    get rate() { return this.#rate; }
    set rate(v) {
      range(v,0.5,2);
      this.#sample();
      this.#rate = v;
      this.#settings();
    }
    get loop() { return this.#loop; }
    set loop(v) { this.#loop = !!v; this.#settings(); }
    #settings() {
      if (this.#duration && this.#ref.id) audio(SETTINGS, this.#ref.id, this.#volume, this.#rate, this.#loop);
    }
    on(event, fn) {
      if (typeof fn !== "function") throw new TypeError("Expected event listener");
      if (this.#ref.dead) return () => {};
      if (!["load","buffer","progress","end","error"].includes(event)) throw new TypeError("Unknown audio event");
      let list = this.#listeners.get(event);
      if (!list) this.#listeners.set(event, list = new Map());
      if (list.size >= 64) throw quota();
      // Each registration belongs to its caller, even for a shared player
      // and repeated registrations of the very same function.
      const id = ++this.#nextListener;
      list.set(id, fn);
      const weak = new WeakRef(list);
      const stop = () => { weak.deref()?.delete(id); };
      cleanup(stop);
      return stop;
    }
    #emit(event, value) {
      const list = this.#listeners.get(event);
      if (!list || this.#ref.dead) return;
      const last = this.#nextListener;
      for (const [id,fn] of list) {
        if (id > last || this.#ref.dead) break;
        try { fn(value); } catch (err) { queueMicrotask(() => { throw err; }); }
      }
    }
    #progress() { this.#emit("progress", {currentTime:this.#time, duration:this.#duration}); }
    #sample() {
      if (this.state !== "playing") return;
      const now = performance.now();
      let t = audio() === 2 ? this.#time + (now-this.#at)*this.#rate/1000 : audio(POSITION, this.#ref.id);
      this.#at = now;
      if (t >= this.#duration && this.#loop) t %= this.#duration;
      if (t >= 0 && t < this.#duration) {
        this.#time = t;
        return;
      }
      clearInterval(this.#ref.timer);
      this.#wanted = false;
      this.#time = this.#duration;
      this.#state = "ended";
      this.#progress();
      this.#emit("end");
    }
    #report(err) {
      if (this.#ref.dead) return;
      this.#state = "idle";
      this.#wanted = false;
      this.#emit("error", {code:reason(err), message:err.message});
    }
    #load() {
      if (this.#pending) return this.#pending;
      if (this.#duration) return Promise.resolve();
      this.#state = "loading";
      this.#pending = open(this.#ref, PLAYER, this.#src).then(duration => {
        live(this.#ref);
        this.#pending = undefined;
        this.#duration = duration;
        this.#state = "paused";
        this.#settings();
        this.#emit("buffer", {buffering:false});
        this.#emit("load", {duration});
        if (this.#time) this.seek(this.#time);
      }, err => {
        this.#pending = undefined;
        this.#emit("buffer", {buffering:false});
        this.#report(err);
        throw err;
      });
      this.#emit("buffer", {buffering:true});
      return this.#pending;
    }
    preload() { if (!this.#ref.dead) this.#load().catch(() => {}); }
    async play() {
      live(this.#ref);
      this.#wanted = true;
      if (this.state === "playing") return;
      await this.#load();
      live(this.#ref);
      if (!this.#wanted || this.state === "playing") return;
      if (this.#time >= this.#duration) {
        this.seek(0);
        live(this.#ref);
        if (!this.#wanted) return;
      }
      if (audio(PLAY, this.#ref.id, this.#volume, this.#rate, this.#loop) < 0) {
        const err = failure("ERR_AUDIO_PLAY", "Audio output unavailable");
        this.#report(err);
        throw err;
      }
      this.#at = performance.now();
      this.#state = "playing";
      this.#ref.timer = setInterval(() => {
        this.#sample();
        if (this.state === "playing") this.#progress();
      }, 250);
    }
    pause() {
      this.#wanted = false;
      this.#sample();
      if (this.state !== "playing") return;
      clearInterval(this.#ref.timer);
      audio(PAUSE, this.#ref.id);
      this.#state = "paused";
    }
    seek(seconds) {
      range(seconds,0,Infinity);
      if (this.#ref.dead) return;
      this.#time = this.#duration ? Math.min(seconds,this.#duration) : seconds;
      this.#at = performance.now();
      if (!this.#duration) return;
      if (this.state === "ended") this.#state = "paused";
      audio(SEEK, this.#ref.id, this.#time);
      this.#progress();
    }
    dispose() {
      close(this.#ref);
      handles.unregister(this);
      this.#src = "";
    }
  }
  return {Sound,AudioPlayer,ready};
})
