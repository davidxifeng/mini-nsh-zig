// The engine stamps queued changes with the last registration that existed
// at write time. A newly mounted listener never inherits an older event.
(function (watch, capture, cleanup) {
  const listeners = new Map();
  let serial = 0;
  function on(event, fn) {
    if (event !== "change" || typeof fn !== "function")
      throw new TypeError('Storage.on expects "change" and a listener');
    if (serial === 0xffffffff) throw new RangeError("Storage listener IDs exhausted");
    const id = ++serial;
    const callback = capture(fn);
    watch(id);
    listeners.set(id, callback);
    function stop() {
      if (listeners.delete(id) && !listeners.size) watch(0);
    }
    cleanup(stop);
    return stop;
  }
  function deliver(through, key, value) {
    let failed = false, error;
    for (const [id, callback] of listeners) {
      if (id > through) break;
      try { callback({key, value}); }
      catch (e) { if (!failed) error = e; failed = true; }
    }
    if (failed) throw error;
  }
  return [on, deliver];
})
