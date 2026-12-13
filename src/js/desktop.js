// Compiled into the project graph only when an app imports nsh/desktop.
// The main window exists implicitly for mount(() => <View .../>).
import { cleanup, computed, context, effect, signal, untracked } from "nsh";
import { loginStatus, setLoginItem, fileOp, requestSavePath, registerShortcut, menuStroke, publishMenu, displaySnapshot, configureWindow, titleBarInset, withPrimaryWindow, mountWindow, resizeWindow, applicationAllowed, windowAllowed, hasWindowOwner, renderingWindow, primarySize } from "nsh:rt";

export const isAvailable = true;
// Match the operation numbers of the filesystem worker in files.zig.
export async function openPath(path) { return fileOp(11, path, undefined, 0); }
export async function revealPath(path) { return fileOp(12, path, undefined, 0); }
export async function moveToTrash(path) { return fileOp(13, path, undefined, 0); }

function exactOptions(value, keys) {
  if (!value || typeof value !== "object" || Array.isArray(value))
    throw TypeError("Expected an options object");
  for (const key of Object.keys(value))
    if (!keys.includes(key)) throw TypeError("Unknown option " + key);
}

export async function pickSavePath(options = {}) {
  const keys = ["fileName", "title", "buttonLabel", "directory"];
  exactOptions(options, [...keys, "filters"]);
  const dialog = {};
  for (const key of keys) {
    const value = options[key];
    if (value === undefined) continue;
    if (typeof value !== "string" || value.includes("\0")) throw TypeError("Invalid " + key);
    dialog[key] = value;
  }
  if (dialog.directory !== undefined && !dialog.directory.startsWith("/"))
    throw TypeError("directory must be absolute");
  const {filters = []} = options;
  if (!Array.isArray(filters)) throw TypeError("Expected an array of filters");
  const types = new Set();
  for (const filter of filters) {
    exactOptions(filter, ["name", "extensions"]);
    const {name, extensions} = filter;
    if (typeof name !== "string" || !Array.isArray(extensions)) throw TypeError("Invalid file filter");
    let valid = false;
    for (const ext of extensions) {
      if (typeof ext !== "string") throw TypeError("Invalid file extension");
      const normalized = ext.trim().replace(/^\**\.*/, "").toLowerCase();
      if (normalized) { types.add(normalized); valid = true; }
    }
    if (!valid) throw RangeError("Each filter must name at least one extension");
  }
  return requestSavePath(JSON.stringify({...dialog, extensions: [...types]}));
}

// Share the same display objects until the platform reports a change.
export const displays = computed(() => JSON.parse(displaySnapshot()));
let attributes = {};
// Mirror native permission checks before mutating local window state or
// retaining callbacks for controls that cannot be installed.
const canControlApp = applicationAllowed();
let declared = false;
let id = "main";
const bar = signal({height: 0, left: 0, right: 0});

function dimension(value, fallback) {
  if (value === undefined) return fallback;
  if (!Number.isFinite(value) || value <= 0 || value > 65535)
    throw new RangeError("Window dimensions must be positive and finite");
  return value;
}

function apply(patch, initial, declarative = false) {
  if (!canControlApp) return;
  const next = {...attributes, ...patch};
  const hidden = next.titleBar?.style === "hidden";
  const height = hidden ? dimension(next.titleBar.height, 28) : 0;
  const size = initial ? next.defaultSize : undefined;
  const reportsGeometry = configureWindow(next.title ?? null,
      dimension(size?.width, 0), dimension(size?.height, 0),
      dimension(next.minSize?.width, 0), dimension(next.minSize?.height, 0),
      height, next.activate !== false, next.restoreBounds ? id : "");
  if (next.closeOnPress !== attributes.closeOnPress) {
    shell("window",{root:1,action:"set",attrs:{closeOnPress:next.closeOnPress !== false}});
    observingMain = true;
  }
  attributes = next;
  // A declarative bar reserves layout space immediately. A WindowRef
  // request alone cannot synthesize an inset in a headless app.
  if ((reportsGeometry || declarative || !height) && height !== bar.peek().height)
    bar.set({height, left: hidden ? untracked(titleBarInset) : 0, right: 0});
}

let observingMain = false;
function observeMain() {
  if (observingMain) return;
  observingMain = true;
  shell("window",{root:1,action:"observe"});
}
const mainState = signal(null);
const mainEvents = {listeners:new Map()};
const main = Object.freeze({
  get id() { return id; },
  main: true,
  parent: null,
  titleBar: () => bar(),
  state() { observeMain(); return mainState(); },
  ...requests((action,data) => shell("window",{root:1,action,...data})),
  on(name,fn) { observeMain(); return listen(mainEvents,name,fn); },
  setBounds(patch) {
    const bounds = mainState.peek()?.bounds ?? {size:primarySize(),origin:{x:0,y:0}};
    shell("window",{root:1,action:"bounds",bounds:{
      origin:point({...bounds.origin,...patch.origin}),size:size(patch.size,bounds.size)
    },animated:!!patch.animated});
  },
  set(patch) { apply(patch, false); },
  show() { shell("show"); },
  hide() { shell("hide"); },
  center() { shell("center"); },
  focus() { shell("focus"); },
  close() {
    if (!canControlApp) return;
    closeChildren(main);
    shell("close");
  },
});

const scope = context(main);
const byID = new Map();
const byRoot = new Map();
const revision = signal(0);
const changed = () => revision.update(n => n + 1);
export function titleBar() { return scope().titleBar(); }
export function currentWindow() {
  if (!renderingWindow()) throw TypeError("Read currentWindow() during render and keep its WindowRef");
  return scope();
}
export function windows() { revision(); return [main, ...Array.from(byID.values(), w => w.handle)]; }
export function windowState() { return scope().state(); }
export function focusedWindow() { return windows().find(w => w.state()?.focused) ?? null; }

function requests(send) {
  return {
    minimize() { send("minimize"); },
    restore() { send("restore"); },
    setMode(mode) {
      if (!["normal","maximized","fullScreen"].includes(mode)) throw TypeError("Invalid window mode");
      send("mode",{mode});
    },
    setPlacement({mode,bounds}) { this.setBounds(bounds); this.setMode(mode); },
    requestAttention(options) { send("attention",{critical:!!options?.critical}); }
  };
}
function point(value) {
  const {x = 0, y = 0} = value ?? {};
  if (!Number.isFinite(x) || !Number.isFinite(y)) throw RangeError("Invalid window position");
  return {x,y};
}
function size(value, fallback) {
  return {width:dimension(value?.width, fallback.width),height:dimension(value?.height, fallback.height)};
}
function normalize(options) {
  const result = {};
  for (const key of ["activate","focusable","movable","resizable","transparent","shadow",
    "closeOnEscape","closeOnBlur","closeOnPress","closable","minimizable","restoreBounds"]) {
    if (options[key] !== undefined) result[key] = !!options[key];
  }
  for (const [key,allowed] of Object.entries({
    level:["normal","floating","aboveDock","desktopIcon","screenSaver"],
    pointerEvents:["none","auto","box-none"], frame:["default","none"], workspaces:["all","current"]
  })) {
    if (options[key] === undefined) continue;
    if (!allowed.includes(options[key])) throw TypeError("Invalid window " + key);
    result[key] = options[key];
  }
  if (options.title != null) result.title = String(options.title);
  if (options.minSize) result.minSize = size(options.minSize,{width:1,height:1});
  if (options.maxSize) result.maxSize = size(options.maxSize,{width:65535,height:65535});
  if (options.titleBar) result.barHeight = options.titleBar.style === "hidden" ? dimension(options.titleBar.height,28) : 0;
  return result;
}
const passes = value => value === "none" || value === "box-none";
function snapshot(bounds, visible, focused, contentBounds = bounds) {
  return {bounds,contentBounds,visible,focused,minimized:false,mode:"normal",
    placement:{bounds,mode:"normal"},display:untracked(displays)[0] ?? null};
}
function emit(w, name, event) {
  for (const fn of [...(w.listeners.get(name) ?? [])]) fn(event);
}
function listen(w, name, fn) {
  if (typeof fn !== "function") throw TypeError("Expected a window listener");
  let set = w.listeners.get(name);
  if (!set) w.listeners.set(name,set = new Set());
  set.add(fn);
  const remove = () => set.delete(fn);
  if (hasWindowOwner()) cleanup(remove);
  return remove;
}
function command(w, action, data) {
  if (!w.closed) shell("window",{root:w.root,action,...data});
}
function update(w, next) {
  if (w.closed) return;
  const prev = w.state.peek();
  const bounds = next.bounds, content = next.contentBounds;
  const old = prev.contentBounds.size;
  if (old.width !== content.size.width || old.height !== content.size.height || prev.visible !== next.visible) {
    resizeWindow(w.root,content.size.width,content.size.height,next.visible);
    if (old.width !== content.size.width || old.height !== content.size.height) w.size.set(content.size);
  }
  w.state.set(next);
  if (w.reported.peek()) notifyState(w,prev,next);
}
function notifyState(w,prev,next) {
  const bounds = next.bounds;
  const moved = prev.bounds.origin.x !== bounds.origin.x || prev.bounds.origin.y !== bounds.origin.y;
  const resized = prev.bounds.size.width !== bounds.size.width || prev.bounds.size.height !== bounds.size.height;
  if (moved || resized) emit(w,"boundsChange",{bounds});
  if (prev.focused !== next.focused) emit(w,"focusChange",{focused:next.focused});
  if (prev.mode !== next.mode || prev.minimized !== next.minimized) emit(w,"modeChange",{mode:next.mode,minimized:next.minimized});
  if (prev.display?.id !== next.display?.id) emit(w,"displayChange",{display:next.display});
}
function closeChildren(parent) {
  for (const child of [...byID.values()])
    if (child.handle.parent === parent) closeWindow(child,"parentClose");
}
function closeWindow(w, reason = "close") {
  if (w.closed) return;
  if (!w.dispose) { w.deferredClose = reason; return; }
  w.closed = true;
  byRoot.delete(w.root);
  byID.delete(w.handle.id);
  closeChildren(w.handle);
  shell("window",{root:w.root,action:"close"});
  w.dispose();
  w.state.set(null);
  changed();
  try { emit(w,"close"); w.onClosed?.(reason); }
  finally { w.listeners.clear(); }
}
function showWindow(w, action) {
  if (w.closed) return;
  const visible = action !== "hide";
  const current = w.state.peek();
  if (visible !== current.visible) update(w,{...current,visible,focused:false});
  command(w,action);
}
function setBounds(w, patch) {
  if (w.closed) return;
  const prev = w.state.peek();
  const origin = point({...prev.bounds.origin,...patch.origin});
  const bounds = {origin, size:size(patch.size,prev.bounds.size)};
  command(w,"bounds",{bounds,animated:!!patch.animated});
  update(w,{...prev,bounds,contentBounds:bounds,placement:{bounds,mode:"normal"}});
}
function setAttributes(w, patch) {
  if (w.closed) return;
  const attrs = normalize(patch);
  if (attrs.level && attrs.level !== "normal" && !windowAllowed("",attrs.level,false)) delete attrs.level;
  if (passes(attrs.pointerEvents) && !windowAllowed("","",true)) delete attrs.pointerEvents;
  Object.assign(w.attrs,attrs);
  if (attrs.barHeight !== undefined) w.bar.set({height:attrs.barHeight,left:attrs.barHeight ? untracked(titleBarInset) : 0,right:0});
  command(w,"set",{attrs});
}

// NSH WindowAttributes::for_kind. Apply only the differences from normal
// after checking explicit grants: each kind already grants its default level.
const kindDefaults = {
  normal: {},
  dialog: {minimizable:false,closeOnEscape:true},
  panel: {minimizable:false,level:"floating",activate:false},
  popup: {frame:"none",resizable:false,minimizable:false,closeOnEscape:true,
    closeOnBlur:true,level:"floating",workspaces:"all"},
  overlay: {frame:"none",resizable:false,movable:false,minimizable:false,closable:false,
    focusable:false,activate:false,level:"aboveDock",workspaces:"all",
    pointerEvents:"none",transparent:true,shadow:false},
};
function openWindow(render, options) {
  if (typeof render !== "function" || typeof options?.id !== "string" || !options.id)
    throw TypeError("Window.open requires a component and id");
  const key = options.id;
  const existing = key === id ? main : byID.get(key)?.handle;
  if (existing) { existing.focus(); return existing; }
  const kind = options.kind ?? "normal";
  if (!["normal","dialog","popup","panel","overlay"].includes(kind)) throw TypeError("Invalid window kind");
  const explicit = normalize(options);
  if (!windowAllowed(kind, explicit.level ?? "", passes(explicit.pointerEvents)))
    throw Object.assign(Error("Window access denied"),{code:"ERR_ACCESS_DENIED",permission:"windows",resource:key});
  const attrs = {...kindDefaults[kind], ...explicit};
  const parentID = typeof options.parent === "string" ? options.parent : options.parent?.id;
  const parent = byID.get(parentID);
  if (parentID === id) observeMain();
  if (parentID && parentID !== id && !parent) throw TypeError("Unknown parent window");
  const initial = size(options.defaultSize,{width:640,height:480});
  const position = options.defaultPosition;
  const origin = point(typeof position === "object" ? position : {});
  const height = attrs.barHeight ?? 0;
  const w = {listeners:new Map(),attrs,closed:false,bar:signal({height,left:height ? untracked(titleBarInset) : 0,right:0}),
    reported:signal(false),size:signal(initial),state:signal(snapshot({origin,size:initial},true,false))};
  const handle = w.handle = Object.freeze({
    id:key, main:false, parent:parent?.handle ?? (parentID === id ? main : null),
    ...requests((action,data) => command(w,action,data)),
    titleBar:() => w.reported() ? w.bar() : {height:0,left:0,right:0}, state:() => w.reported() ? w.state() : null,
    on:(name,fn) => listen(w,name,fn),
    set:patch => setAttributes(w,patch),
    show:() => showWindow(w,"show"), hide:() => showWindow(w,"hide"), focus:() => showWindow(w,"focus"),
    center:() => command(w,"center"), close:() => closeWindow(w),
    setBounds:patch => setBounds(w,patch),
  });
  byID.set(key,w);
  try {
    w.dispose = mountWindow(root => {
      w.root = root;
      byRoot.set(root,w);
      command(w,"open",{key,kind,attrs,bounds:w.state.peek().bounds,
        center:typeof position !== "object",modal:!!options.modal,parent:parent?.root ?? (parentID === id ? 1 : 0)});
      return scope.Provider({value:handle,get children() { return render(); }});
    },() => w.size(),initial.width,initial.height);
  } catch (err) {
    w.closed = true;
    closeChildren(handle);
    byID.delete(key);
    byRoot.delete(w.root);
    throw err;
  }
  if (w.deferredClose) closeWindow(w,w.deferredClose);
  else changed();
  return handle;
}
function windowMessage(msg) {
  if (msg.root === 1 && msg.action === "closePress") {
    try {
      emit(mainEvents,"closePress",{reason:msg.reason});
    } finally {
      try { if (msg.close) closeChildren(main); }
      finally { shell("finishClose",{serial:msg.serial}); }
    }
    return;
  }
  if (msg.root === 1 && msg.action === "state") {
    const next = snapshot(msg.bounds,msg.visible,msg.focused,msg.contentBounds);
    next.display = untracked(displays).find(d => d.id === msg.display) ?? next.display;
    next.mode = next.placement.mode = msg.mode;
    next.minimized = msg.minimized;
    const prev = mainState.peek();
    mainState.set(next);
    if (prev) notifyState(mainEvents,prev,next);
    return;
  }
  const w = byRoot.get(msg.root);
  if (!w) return;
  if (msg.action === "state") {
    const next = snapshot(msg.bounds,msg.visible,msg.focused,msg.contentBounds);
    next.display = untracked(displays).find(d => d.id === msg.display) ?? next.display;
    next.mode = next.placement.mode = msg.mode;
    next.minimized = msg.minimized;
    update(w,next);
    w.reported.set(true);
  } else if (msg.action === "closePress") {
    try { emit(w,"closePress",{reason:msg.reason}); }
    finally { if (msg.close) closeWindow(w,"closePress"); }
  } else if (msg.action === "dismiss") closeWindow(w,msg.reason);
}

function bindWindowEvents(handle, props) {
  for (const name of ["ClosePress","FocusChange","ModeChange","BoundsChange","DisplayChange"]) {
    const prop = "on"+name;
    if (prop in props) handle.on(name[0].toLowerCase()+name.slice(1), event => props[prop]?.(event));
  }
}

export function Window(props) {
  if (declared || props.open !== undefined || props.defaultOpen !== undefined) {
    let ref = null;
    effect(() => {
      if (!(props.open ?? props.defaultOpen ?? true)) {
        if (ref) { const old = ref; ref = null; old.close(); }
        return;
      }
      const attrs = normalize(props);
      if (ref) { ref.set(props); return; }
      const options = {...attrs,id:props.id,kind:props.kind,parent:props.parent,modal:props.modal,
        titleBar:props.titleBar,defaultPosition:props.defaultPosition,defaultSize:props.defaultSize};
      ref = untracked(() => openWindow(() => {
        const children = props.children;
        return typeof children === "function" ? children() : children;
      },options));
      const entry = byID.get(props.id);
      if (!entry) return;
      entry.onClosed = reason => {
        if (ref) { ref = null; props.onOpenChange?.({open:false,reason}); }
      };
      bindWindowEvents(ref, props);
      if (typeof props.ref === "function") props.ref(ref);
    });
    cleanup(() => { if (ref) { const old = ref; ref = null; old.close(); } });
    return null;
  }
  if (typeof props.id !== "string" || !props.id) throw new TypeError("Window requires an id");
  id = props.id;
  declared = true;
  shell("declareMain");
  let first = true;
  effect(() => {
    const patch = {title: props.title, titleBar: props.titleBar, minSize: props.minSize};
    if ("closeOnPress" in props) patch.closeOnPress = props.closeOnPress;
    if (first) {
      patch.defaultSize = props.defaultSize;
      patch.activate = props.activate;
      patch.restoreBounds = props.restoreBounds;
    }
    apply(patch, first, true);
    first = false;
  });
  bindWindowEvents(main, props);
  if (typeof props.ref === "function") props.ref(main);
  return withPrimaryWindow(() => {
    const children = props.children;
    return typeof children === "function" ? children() : children;
  });
}
Window.get = key => { revision(); return key === id ? main : byID.get(key)?.handle ?? null; };
Window.open = openWindow;

// The application owns one listener set, independent of the currently
// mounted window. Snapshot the listeners so a callback can unsubscribe.
const events = new Map();
function shell(op, options) {
  // Tray snapshots are replaceable until another desktop command intervenes.
  publishMenu(JSON.stringify({op,...options}),dispatchShell,op === "tray" ? 5 : 3);
}
function dispatchShell(json) {
  const message = JSON.parse(json);
  const name = message.event;
  if (name === "window") return windowMessage(message);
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
  const listeners = [...(events.get(name) ?? [])];
  if (name === "quit") return dispatchQuit(listeners);
  for (const fn of listeners) {
    if (name === "openFiles") fn({paths:message.paths});
    else fn();
  }
}

// All cleanup listeners share NSH's 200 ms budget. Start every listener
// before waiting, including those following a synchronous failure.
function dispatchQuit(listeners) {
  const pending = [];
  const failed = error => console.warn("quit listener failed",error);
  for (const fn of listeners) {
    try {
      const result = fn();
      if (typeof result?.then === "function") pending.push(Promise.resolve(result).catch(failed));
    } catch (error) { failed(error); }
  }
  if (!pending.length) return shell("finishQuit");
  let timer = setTimeout(finish,200);
  function finish() {
    if (timer === undefined) return;
    clearTimeout(timer);
    timer = undefined;
    shell("finishQuit");
  }
  Promise.allSettled(pending).then(finish);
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
  setQuitRequestOptions({mainWindowClose = false, system = false}) {
    if (typeof mainWindowClose !== "boolean" || typeof system !== "boolean")
      throw TypeError("invalid quit request options");
    shell("quitRequestOptions",{mainWindowClose,system});
  },
  cancelQuitRequest() { shell("cancelQuitRequest"); },
  launchAtLogin() { return loginStatus(); },
  async setLaunchAtLogin(enabled) {
    if (typeof enabled !== "boolean") throw TypeError("Expected a boolean");
    return setLoginItem(enabled ? "1" : "0");
  },
  restart() { shell("restart"); },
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
  if (!canControlApp) return;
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
    if (!canControlApp) return;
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
