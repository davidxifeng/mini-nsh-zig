// Standalone event targets, shared by sockets and cancellation signals.
// No UI tree traversal is needed for these at-target events.
(function(onAbort) {
  "use strict";
  const codes = {
    IndexSizeError:1, HierarchyRequestError:3, WrongDocumentError:4, InvalidCharacterError:5,
    NoModificationAllowedError:7, NotFoundError:8, NotSupportedError:9, InUseAttributeError:10,
    InvalidStateError:11, SyntaxError:12, InvalidModificationError:13, NamespaceError:14,
    InvalidAccessError:15, TypeMismatchError:17, SecurityError:18, NetworkError:19, AbortError:20,
    URLMismatchError:21, QuotaExceededError:22, TimeoutError:23, InvalidNodeTypeError:24, DataCloneError:25
  };
  class DOMException extends Error {
    constructor(message = "", name = "Error") {
      super(message);
      this.name = String(name);
      this.code = Object.hasOwn(codes,this.name) ? codes[this.name] : 0;
    }
    get [Symbol.toStringTag]() { return "DOMException"; }
  }

  const states = new WeakMap();
  class Event {
    constructor(type, init) {
      if (!arguments.length) throw TypeError("Missing event type");
      states.set(this,{type:String(type), bubbles:!!init?.bubbles, cancelable:!!init?.cancelable,
        composed:!!init?.composed, target:null, current:null, time:performance.now()});
    }
    get [Symbol.toStringTag]() { return "Event"; }
    get type() { return states.get(this).type; }
    get timeStamp() { return states.get(this).time; }
    get isTrusted() { return !!states.get(this).trusted; }
    get target() { return states.get(this).target; }
    get srcElement() { return this.target; }
    get currentTarget() { return states.get(this).current; }
    get eventPhase() { return this.currentTarget ? 2 : 0; }
    get composed() { return states.get(this).composed; }
    get bubbles() { return states.get(this).bubbles; }
    get cancelable() { return states.get(this).cancelable; }
    get defaultPrevented() { return !!states.get(this).prevented; }
    get returnValue() { return !this.defaultPrevented; }
    set returnValue(v) { if (!v) this.preventDefault(); }
    get cancelBubble() { return !!states.get(this).stopped; }
    set cancelBubble(v) { if (v) this.stopPropagation(); }
    composedPath() { return this.currentTarget ? [this.currentTarget] : []; }
    stopPropagation() { states.get(this).stopped = true; }
    stopImmediatePropagation() { this.stopPropagation(); states.get(this).immediate = true; }
    preventDefault() {
      const s = states.get(this);
      if (s.cancelable && !s.passive) s.prevented = true;
    }
    initEvent(type, bubbles, cancelable) {
      const s = states.get(this);
      if (!s.current) Object.assign(s,{type:String(type), bubbles:!!bubbles, cancelable:!!cancelable,
        target:null, stopped:false, immediate:false, prevented:false, trusted:false});
    }
  }
  for (const [name,value] of Object.entries({NONE:0,CAPTURING_PHASE:1,AT_TARGET:2,BUBBLING_PHASE:3})) {
    for (const obj of [Event,Event.prototype]) Object.defineProperty(obj,name,{value,enumerable:true});
  }
  class CustomEvent extends Event {
    constructor(type, init) {
      if (!arguments.length) throw TypeError("Missing event type");
      super(type,init);
      Object.defineProperty(this,"detail",{value:init?.detail ?? null,enumerable:true});
    }
    get [Symbol.toStringTag]() { return "CustomEvent"; }
  }

  const capture = opts => typeof opts === "boolean" ? opts : !!opts?.capture;
  const dispatch = Symbol();
  class EventTarget {
    #listeners = new Map();
    addEventListener(type, fn, options) {
      if (fn == null || options?.signal?.aborted) return;
      if (typeof fn !== "function" && typeof fn !== "object") throw TypeError("Invalid event listener");
      type = String(type);
      let list = this.#listeners.get(type);
      if (!list) this.#listeners.set(type,list = new Set());
      const useCapture = capture(options);
      for (const item of list) if (item.fn === fn && item.capture === useCapture) return;
      const item = {fn, capture:useCapture, once:!!options?.once, passive:!!options?.passive, signal:options?.signal};
      if (item.signal) {
        const ref = new WeakRef(this);
        item.unsubscribe = onAbort(item.signal, () => ref.deref()?.removeEventListener(type,fn,useCapture));
      }
      list.add(item);
    }
    removeEventListener(type, fn, options) {
      type = String(type);
      const list = this.#listeners.get(type);
      if (!list) return;
      const useCapture = capture(options);
      for (const item of list) {
        if (item.fn !== fn || item.capture !== useCapture) continue;
        list.delete(item);
        item.unsubscribe?.();
        if (!list.size) this.#listeners.delete(type);
        break;
      }
    }
    dispatchEvent(event) { return this[dispatch](event,false); }
    [dispatch](event,trusted) {
      const s = states.get(event);
      if (!s) throw TypeError("Expected an Event");
      if (s.current) throw new DOMException("Already dispatching","InvalidStateError");
      s.trusted = trusted;
      s.current = s.target = this;
      const list = this.#listeners.get(s.type);
      try {
        if (list) {
          // Snapshot additions, but honor removals even during dispatch.
          const snapshot = Array.from(list);
          for (const phase of [true,false]) {
            for (const item of snapshot) {
              if (s.immediate) break;
              if (item.capture !== phase || !list.has(item)) continue;
              if (item.once) this.removeEventListener(s.type,item.fn,phase);
              s.passive = item.passive;
              try {
                if (typeof item.fn === "function") item.fn.call(this,event);
                else item.fn.handleEvent(event);
              } catch (err) { queueMicrotask(() => { throw err; }); }
            }
          }
        }
        return !s.prevented;
      } finally {
        s.current = null;
        s.stopped = s.immediate = s.passive = false;
      }
    }
  }
  // Reassignment preserves the handler's original place in listener order.
  function handlers(cls, types) {
    for (const type of types) {
      const slots = new WeakMap();
      Object.defineProperty(cls.prototype,"on"+type,{
        configurable:true, enumerable:true,
        get() { return slots.get(this)?.fn ?? null; },
        set(fn) {
          const old = slots.get(this);
          if (typeof fn !== "function") {
            if (old) this.removeEventListener(type,old);
            slots.delete(this);
          } else if (old) old.fn = fn;
          else {
            const slot = {fn, handleEvent(e) { this.fn.call(e.currentTarget,e); }};
            slots.set(this,slot);
            this.addEventListener(type,slot);
          }
        }
      });
    }
  }
  function emit(target,type,fields) {
    const event = new Event(type);
    if (fields) for (const key in fields) {
      if (Object.hasOwn(fields,key)) Object.defineProperty(event,key,{value:fields[key],enumerable:true});
    }
    return target[dispatch](event,true);
  }
  return {Event, CustomEvent, EventTarget, DOMException, emit, handlers};
})
