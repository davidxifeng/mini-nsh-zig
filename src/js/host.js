// Lazily created once per VM. The delivery function is private to the host.
(function (native, capture, cleanup) {
  const listeners = new Map();
  const inbox = [];
  function deliver(name, data) {
    const group = listeners.get(name);
    if (!group) {
      if (inbox.length === 256) inbox.shift();
      inbox.push([name, data]);
      return;
    }
    for (const item of [...group]) if (group.has(item)) item.callback(data);
  }
  // A platform event is ephemeral. Only the SDK inbox buffers launches
  // before JS subscribes. Take the listener snapshot before any callback.
  function platform(message) {
    if (!message || message.type!=="event" || typeof message.event!=="string") return false;
    const group=listeners.get(message.event);
    if (!group) return true;
    let failed=false, first;
    for (const item of [...group]) {
      try { item.callback(message.payload); }
      catch (e) { if (!failed) { first=e; failed=true; } }
    }
    if (failed) throw first;
    return true;
  }
  function on(name, listener) {
    if (typeof listener !== "function") throw new TypeError("host.on expects a listener");
    native(2, name);
    let group = listeners.get(name);
    if (!group) {
      group = new Set();
      listeners.set(name, group);
      if (inbox.length) Promise.resolve().then(() => {
        if (!listeners.has(name)) return;
        for (let i = 0; i < inbox.length && listeners.has(name);) {
          if (inbox[i][0] !== name) { i++; continue; }
          const [[event, data]] = inbox.splice(i, 1);
          deliver(event, data);
        }
      });
    }
    const item = {callback: capture(listener)};
    group.add(item);
    function stop() {
      if (group.delete(item) && !group.size) listeners.delete(name);
    }
    cleanup(stop);
    return stop;
  }
  async function call(name, data, options) {
    const timeout = options?.timeout ?? 30000;
    if (!Number.isFinite(timeout) || timeout < 0) throw new RangeError("invalid host timeout");
    return native(3, name, data, timeout);
  }
  return [native(0), () => native(1), on, call, (name, data) => native(4, name, data), deliver, platform];
})
