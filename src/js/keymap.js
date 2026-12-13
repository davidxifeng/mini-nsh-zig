// Constructed only for VMs that register a shortcut. The platform holds IDs,
// never these handlers. The ID remains unique after an owner's disposal.
(function (add, remove, capture, cleanup, canonical) {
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
  // The action table is only needed if the app asks for named actions.
  // The native table holds just the keys with a live root handler.
  let actions, listeners, mounted;
  function initActions() {
    if (actions) return;
    actions = new Map([["shift+cmd+p",{name:"command::Toggle"}]]);
    listeners = new Map();
    mounted = new Map();
  }
  function nameOf(value) {
    if (typeof value !== "string" || !/^[a-zA-Z0-9_]+::[A-Z][a-zA-Z0-9_]*$/.test(value))
      throw TypeError("expected an action name like app::Search");
    return value;
  }
  // NSH's JS action map resolves an empty focus chain. Validate local
  // predicates at load time, but never promote them to root shortcuts.
  function checkContext(text) {
    if (text == null) return;
    if (typeof text !== "string") throw TypeError("expected a keymap context");
    const pattern = /\s*([a-zA-Z0-9_-]+|&&|\|\||!=|==|[!()])/y;
    const input = text.trim();
    let next = "term", depth = 0, compare = false;
    const invalid = () => { throw TypeError("invalid context predicate: " + text); };
    while (pattern.lastIndex < input.length) {
      const match = pattern.exec(input);
      if (!match) invalid();
      const t = match[1];
      if (next === "term" && t === "!") continue;
      if (next === "term" && t === "(") { depth++; continue; }
      if (next !== "operator") {
        if (!/^[a-zA-Z0-9_-]/.test(t)) invalid();
        compare = next === "term";
        next = "operator";
      } else if (t === ")" && depth) {
        depth--; compare = false;
      } else if (compare && (t === "==" || t === "!=")) {
        next = "value";
      } else if (t === "&&" || t === "||") next = "term";
      else invalid();
    }
    if (depth || next !== "operator") invalid();
  }
  function sync(key) {
    const entry = actions.get(key), current = mounted.get(key);
    const needed = entry && listeners.has(entry.name);
    if (!needed && current !== undefined) {
      remove(current);
      handlers.delete(current);
      mounted.delete(key);
    } else if (needed && current === undefined) {
      const id = add(key,0,3);
      mounted.set(key,id);
      handlers.set(id,{actionKey:key});
    }
  }
  function update(name) {
    for (const [key,entry] of actions) if (entry?.name === name) sync(key);
  }
  function onAction(name,fn) {
    nameOf(name);
    if (typeof fn !== "function") throw TypeError("expected an action handler");
    initActions();
    const entry = {fn:capture(fn)};
    const list = listeners.get(name) ?? [];
    list.push(entry);
    listeners.set(name,list);
    if (list.length === 1) update(name);
    const off = () => {
      const i = list.indexOf(entry);
      if (i < 0) return;
      list.splice(i,1);
      entry.fn = null;
      if (!list.length) { listeners.delete(name); update(name); }
    };
    cleanup(off);
    return off;
  }
  function load(table) {
    const sections = JSON.parse(typeof table === "string" ? table : JSON.stringify(table));
    if (!Array.isArray(sections)) throw TypeError("expected a keymap array");
    const pending = new Map();
    for (const section of sections) {
      const bindings = section?.bindings;
      if (!bindings || typeof bindings !== "object" || Array.isArray(bindings)) throw TypeError("expected keymap bindings");
      checkContext(section.context);
      for (const [key,value] of Object.entries(bindings)) {
        const stroke = canonical(key);
        let entry;
        if (value != null) {
          const [name,args] = Array.isArray(value) && value.length === 2 ? value : [value];
          entry = {name:nameOf(name), args:args == null ? undefined : JSON.stringify(args)};
        }
        if (section.context == null) pending.set(stroke,entry);
      }
    }
    initActions();
    for (const [key,entry] of pending) { actions.set(key,entry); sync(key); }
  }
  function keystrokesFor(name) {
    initActions();
    const result = [];
    for (const [key,entry] of actions) if (entry && entry.name === name) result.push(key);
    return result;
  }
  function bind(first, second, options) {
    const single = typeof first === "string";
    if (single && (second === null || typeof second === "string")) {
      const key = canonical(first);
      const entry = second === null ? undefined : {name:nameOf(second)};
      checkContext(options?.context);
      if (options?.context == null) {
        initActions();
        actions.set(key,entry);
        sync(key);
      }
      return;
    }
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
    if (entry?.actionKey) {
      const keystroke = entry.actionKey;
      const action = actions.get(keystroke);
      const list = action && listeners.get(action.name);
      if (list?.length) list[list.length-1].fn({
        action:action.name, args:action.args === undefined ? undefined : JSON.parse(action.args), keystroke
      });
    } else if (entry) {
      const {handler, keystroke} = entry;
      handler(keystroke === undefined ? String.fromCharCode(key) : {keystroke});
    }
  }
  return {bind, typeahead, dispatch, load, onAction, keystrokesFor};
})
