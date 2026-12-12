// Compiled into the project graph only when an app imports nsh/desktop.
// The main window exists implicitly for mount(() => <View .../>).
import { computed, effect, signal, untracked } from "nsh";
import { displaySnapshot, configureWindow, titleBarInset } from "nsh:rt";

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
