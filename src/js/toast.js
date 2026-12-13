function toastMs(ms, fallback) {
  return Number.isFinite(ms) && ms>=0 && ms<18446744073709551616*1000 ? ms : fallback;
}
function toastEntry(entry) {
  return {id:entry.id,value:JSON.parse(entry.json),status:entry.status};
}

// Snapshot JSON only on API boundaries. The app owns the timer. An
// advance never decodes live values or starts a per-notification task.
export class ToastManager {
  #items = new Map();
  #duration;
  #exit;
  #active = 0;
  constructor(motion) {
    this.#duration = toastMs(motion?.duration,400);
    this.#exit = toastMs(motion?.exitDuration,200);
  }
  push(id,value,options) {
    if (typeof id!=="string") throw TypeError("expected toast id");
    const json = JSON.stringify(value);
    if (json===undefined) throw TypeError("expected toast JSON value");
    const old = this.#items.get(id);
    const timeout = toastMs(options?.timeout,Infinity);
    if (old) this.#items.delete(id);
    if (!old || old.status==="ending") ++this.#active;
    this.#items.set(id,{id,json,status:"starting",timeout,at:performance.now()});
    return old ? JSON.parse(old.json) : null;
  }
  #end(entry,now) {
    if (!entry || entry.status==="ending") return false;
    entry.at = now;
    entry.status = "ending";
    --this.#active;
    return true;
  }
  dismiss(id) { return this.#end(this.#items.get(id),performance.now()); }
  dismissAll() {
    const now = performance.now(), result = [];
    for (const e of this.#items.values()) if (this.#end(e,now)) result.push(e.id);
    return result;
  }
  advance(paused) {
    const presented = [], ending = [], removed = [];
    const now = performance.now();
    for (const e of this.#items.values()) {
      const elapsed = Math.max(0,now-e.at);
      if (e.status==="starting") {
        if (elapsed<this.#duration) continue;
        e.at = now;
        e.status = "present";
        presented.push(e.id);
      } else if (e.status==="present") {
        e.at = now;
        if (paused || (e.timeout-=elapsed)>0) continue;
        this.#end(e,now);
        ending.push(e.id);
      }
      if (e.status==="ending" && now-e.at>=this.#exit) {
        removed.push(toastEntry(e));
        this.#items.delete(e.id);
      }
    }
    return {changed:!!(presented.length || ending.length || removed.length),presented,ending,removed};
  }
  entries() { return Array.from(this.#items.values(),toastEntry); }
  visible(limit) {
    if (!Number.isInteger(limit) || limit<0) throw RangeError("expected a nonnegative toast limit");
    const result = [];
    let skip = this.#active-limit;
    for (const entry of this.#items.values()) {
      if (entry.status!=="ending" && skip-- > 0) continue;
      result.push(toastEntry(entry));
    }
    return result;
  }
  get(id) {
    const e = this.#items.get(id);
    return e ? JSON.parse(e.json) : null;
  }
  len() { return this.#items.size; }
  isEmpty() { return !this.#items.size; }
}
