// Constructed only for VMs that register a shortcut. The platform holds IDs,
// never these handlers. The ID remains unique after an owner's disposal.
(function (add, remove, capture, cleanup) {
  const handlers = new Map();
  function unbinder(ids) {
    return () => {
      while (ids.length) {
        const id = ids.pop();
        handlers.delete(id);
        remove(id);
      }
    };
  }
  function bind(first, second, options) {
    const single = typeof first === "string";
    if (!single && (!first || typeof first !== "object")) throw TypeError("keymap.bind expects a key or record");
    const pairs = single ? [[first, second]] : Object.entries(first);
    const opts = (single ? options : second) ?? {};
    if (typeof opts !== "object") throw TypeError("invalid keymap options");
    const {when, repeat, passThrough, forFocus, overFocused, scope} = opts;
    if (when !== undefined && when !== "always" && when !== "notEditing") throw TypeError("invalid keymap when");
    if (scope !== undefined && scope !== "app" && scope !== "window") throw TypeError("invalid keymap scope");
    if (typeof overFocused === "string" && overFocused !== "pointer") throw TypeError("invalid keymap overFocused");
    const flags = (when === "always" ? 1 : when === "notEditing" ? 2 : 0)
      | (repeat ? 4 : 0) | (passThrough ? 8 : 0) | (forFocus ? 16 : 0)
      | (overFocused === "pointer" ? 64 : overFocused ? 32 : 0);
    const ids = [];
    const off = unbinder(ids);
    try {
      for (const [keystroke, fn] of pairs) {
        if (typeof fn !== "function") throw TypeError("expected a shortcut handler for " + keystroke);
        const handler = capture(fn);
        const id = add(keystroke, flags, scope === "app" ? 0 : scope === "window" ? 2 : 1);
        ids.push(id);
        handlers.set(id, {keystroke, handler});
      }
      if (ids.length) cleanup(off);
    } catch (e) { off(); throw e; }
    return off;
  }
  function typeahead(fn) {
    const handler = capture(fn);
    const id = add("",128 | 32 | 2,1);
    handlers.set(id,{handler});
    const off = unbinder([id]);
    cleanup(off);
    return off;
  }
  function dispatch(id,key) {
    const entry = handlers.get(id);
    if (entry) {
      const {handler, keystroke} = entry;
      handler(keystroke === undefined ? String.fromCharCode(key) : {keystroke});
    }
  }
  return {bind, typeahead, dispatch};
})
