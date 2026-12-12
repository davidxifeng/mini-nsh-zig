// Compiled into the project graph only when an app imports nsh/desktop.
// The main window exists implicitly for mount(() => <View .../>).
import { computed, effect, signal, untracked } from "nsh";
import { registerShortcut, menuStroke, publishMenu, displaySnapshot, configureWindow, titleBarInset } from "nsh:rt";

export const isAvailable = true;
// Share the same display objects until the platform reports a change.
export const displays = computed(() => JSON.parse(displaySnapshot()));
let attributes = {};
let declared = false;
let id = "main";
const bar = signal({height: 0, left: 0, right: 0});

function dimension(value, fallback) {
  if (value === undefined) return fallback;
  if (!Number.isFinite(value) || value <= 0 || value > 65535)
    throw new RangeError("Window dimensions must be positive and finite");
  return value;
}

function apply(patch, initial) {
  const next = {...attributes, ...patch};
  const hidden = next.titleBar?.style === "hidden";
  const height = hidden ? dimension(next.titleBar.height, 28) : 0;
  const size = initial ? next.defaultSize : undefined;
  configureWindow(next.title ?? null,
      dimension(size?.width, 0), dimension(size?.height, 0),
      dimension(next.minSize?.width, 0), dimension(next.minSize?.height, 0),
      height, next.activate !== false, next.restoreBounds ? id : "");
  attributes = next;
  if (height !== bar.peek().height)
    bar.set({height, left: hidden ? untracked(titleBarInset) : 0, right: 0});
}

const main = Object.freeze({
  get id() { return id; },
  main: true,
  parent: null,
  titleBar: () => bar(),
  set(patch) { apply(patch, false); },
  show() { shell("show"); },
  hide() { shell("hide"); },
  center() { shell("center"); },
  focus() { shell("focus"); },
  close() { shell("close"); },
});

export function titleBar() { return bar(); }
export function currentWindow() { return main; }
export function windows() { return [main]; }

export function Window(props) {
  if (declared) throw new Error("Additional desktop windows are not supported yet");
  if (typeof props.id !== "string" || !props.id) throw new TypeError("Window requires an id");
  id = props.id;
  declared = true;
  let first = true;
  effect(() => {
    const patch = {title: props.title, titleBar: props.titleBar, minSize: props.minSize};
    if (first) {
      patch.defaultSize = props.defaultSize;
      patch.activate = props.activate;
      patch.restoreBounds = props.restoreBounds;
    }
    apply(patch, first);
    first = false;
  });
  if (typeof props.ref === "function") props.ref(main);
  const children = props.children;
  return typeof children === "function" ? children() : children;
}
Window.get = key => key === id ? main : null;

// The application owns one listener set, independent of the currently
// mounted window. Snapshot the listeners so a callback can unsubscribe.
const events = new Map();
function shell(op, options) {
  publishMenu(JSON.stringify({op,...options}),dispatchShell,3);
}
function dispatchShell(json) {
  const message = JSON.parse(json);
  const name = message.event;
  if (name === "shortcut") {
    const entry = globalKeys.get(message.stroke);
    if (entry && entry.version === message.version) {
      const fn = entry.fn;
      fn();
    }
    return;
  }
  if (name === "tray") {
    if (tray && tray.version === message.version) {
      const fn = tray.actions[message.tag];
      if (fn) {
        if (message.tag === 0) fn({bounds:message.bounds});
        else fn();
      }
    }
    return;
  }
  try {
    for (const fn of [...(events.get(name) ?? [])]) {
      if (name === "openFiles") fn({paths:message.paths});
      else fn();
    }
  } finally {
    if (name === "quit") shell("finishQuit");
  }
}
export const Application = Object.freeze({
  on(name,fn) {
    if (!["reopen","lastWindowClosed","quitRequest","quit","openFiles"].includes(name) || typeof fn !== "function")
      throw TypeError("invalid application listener");
    if (!events.has(name)) events.set(name,new Set());
    const set = events.get(name);
    const listener = (...args) => fn(...args);
    if (!set.size) shell("listen",{name,enabled:true});
    set.add(listener);
    return () => {
      if (set.delete(listener) && !set.size) shell("listen",{name,enabled:false});
    };
  },
  setQuitMode(mode) {
    if (!["platform","lastWindowClosed","explicit"].includes(mode)) throw TypeError("invalid application quit mode");
    shell("quitMode",{mode});
  },
  quit() { shell("quit"); }
});

// Decode once per publication. AppKit receives compact key equivalents
// and numeric tags. Closures and their captured state stay on the VM thread.
const shortcuts = {
  about:null, hide:"mod+h", hideOthers:"mod+alt+h", showAll:null, quit:"mod+q",
  undo:"mod+z", redo:"mod+shift+z", cut:"mod+x", copy:"mod+c", paste:"mod+v",
  selectAll:"mod+a", minimize:"mod+m", zoom:null, toggleFullScreen:"mod+ctrl+f", close:"mod+w"
};
function imageURL(icon) {
  if (icon == null) return undefined;
  const url = typeof icon === "string" ? icon : icon.url;
  if (typeof url !== "string") throw TypeError("expected an image URL or asset");
  return url;
}
function decodeMenu(items) {
  const actions = [null];
  let remaining = 65536;
  function walk(list,depth,blocked) {
    if (!Array.isArray(list)) throw TypeError("a menu is an array of items");
    if (depth > 64 || (remaining -= list.length) < 0) throw RangeError("menu too large or nested too deeply");
    const rows = [];
    function separate() {
      if (rows.length && !rows[rows.length-1].separator) rows.push({separator:true});
    }
    for (const item of list) {
      if (!item) continue;
      if (typeof item !== "object") throw TypeError("a menu item is an object");
      if (item.type === "separator") { separate(); continue; }
      const {label,role,submenu,symbol} = item;
      const disabled = blocked || !!item.disabled;
      if (label != null && typeof label !== "string") throw TypeError("invalid menu label");
      const row = {label,disabled,icon:imageURL(item.icon),symbol:typeof symbol === "string" ? symbol : undefined};
      if (submenu != null) {
        if (label == null) throw TypeError("a submenu needs a label");
        row.children = walk(submenu,depth+1,disabled);
        if (item.inline) {
          separate();
          for (const child of row.children) rows.push(child);
          separate();
          continue;
        }
      } else {
        if (role != null && (typeof role !== "string" || !Object.hasOwn(shortcuts,role)))
          throw TypeError("unknown menu role " + role);
        if (role == null && label == null) throw TypeError("a menu item needs a label or role");
        const when = item.when ?? "always";
        if (!["auto","always","notEditing"].includes(when)) throw TypeError("invalid menu shortcut condition");
        const shortcut = item.shortcut ?? (role && shortcuts[role]);
        if (shortcut != null) {
          const bits = menuStroke(shortcut);
          row.stroke = bits & 65535;
          row.skipEditing = when === "notEditing" || (when === "auto" && !!(bits & 65536));
        }
        row.role = role ?? undefined;
        row.checked = !!item.checked;
        const fn = item.onSelect;
        if (!role && !disabled && typeof fn === "function") row.tag = actions.push(fn)-1;
      }
      rows.push(row);
    }
    if (rows[rows.length-1]?.separator) rows.pop();
    return rows;
  }
  return {rows:walk(items,0,false),actions};
}

let installed;
function setApplicationMenu(items) {
  const decoded = items == null ? null : decodeMenu(items);
  const snapshot = JSON.stringify(decoded?.rows ?? null);
  // Re-running an effect may only change the selected action's closure.
  publishMenu(snapshot === installed ? undefined : snapshot, decoded && (tag => {
    const fn = decoded.actions[tag];
    if (fn) fn();
  }));
  installed = snapshot;
}

let closePopup;
function popup(items,at) {
  return new Promise(resolve => {
    const {rows,actions} = decodeMenu(items);
    const point = at == null ? undefined : {x:Number(at.x),y:Number(at.y)};
    if (point && (!Number.isFinite(point.x) || !Number.isFinite(point.y)))
      throw TypeError("expected finite popup coordinates");
    publishMenu(JSON.stringify({rows,point}), tag => {
      closePopup = undefined;
      const fn = actions[tag];
      try { if (fn) fn(); } finally { resolve(); }
    },1);
    closePopup?.();
    closePopup = resolve;
  });
}

function perform(role) {
  if (typeof role !== "string" || !Object.hasOwn(shortcuts,role)) throw TypeError("unknown menu role");
  publishMenu(role,null,2);
}

export const Menu = Object.freeze({
  setApplicationMenu, popup, perform,
  // AppKit manages the system menu bar's visibility on macOS.
  setMenuBar() {}
});

let tray, nextTray = 0;
export const Tray = Object.freeze({
  set(options) {
    if (options == null) {
      shell("tray",{remove:true});
      tray = undefined;
      return;
    }
    if (typeof options !== "object") throw TypeError("expected tray options");
    const {rows,actions} = decodeMenu(options.menu ?? []);
    const title = (options.title ?? []).map(({text,color}) => {
      if (typeof text !== "string" || (color != null && typeof color !== "string")) throw TypeError("invalid tray title");
      return {text,color};
    });
    const version = ++nextTray;
    const click = options.onClick;
    actions[0] = typeof click === "function" ? click : null;
    shell("tray",{rows,version,title,left:options.titlePlacement === "left",
      clicks:!!actions[0],icon:imageURL(options.icon),tooltip:options.tooltip});
    tray = {version,actions};
  }
});

const globalKeys = new Map();
let nextKey = 0;
export const GlobalShortcut = Object.freeze({
  register(key,fn) {
    if (typeof fn !== "function") throw TypeError("GlobalShortcut.register requires a function");
    const stroke = menuStroke(key) & 65535;
    const version = ++nextKey;
    globalKeys.set(stroke,{version,fn});
    return registerShortcut(JSON.stringify({stroke,version}),dispatchShell).then(Boolean,() => false).then(ok => {
      if (globalKeys.get(stroke)?.version !== version) return false;
      if (!ok) globalKeys.delete(stroke);
      return ok;
    });
  },
  unregister(key) {
    const stroke = menuStroke(key) & 65535;
    if (globalKeys.delete(stroke)) shell("unregister",{stroke});
  },
  unregisterAll() {
    globalKeys.clear();
    shell("unregister");
  }
});
