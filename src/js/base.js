// Behavior lives here. Applications supply labels, colors and dimensions.
// Bind only host properties a control actually uses. Never spread children
// into the view or read their getters twice.
import { createView, createText, effect } from "nsh";
import { bindProp, element, prop, insert, slider } from "nsh:rt";

function forward(node, props, key) {
  const d = Object.getOwnPropertyDescriptor(props, key);
  if (!d) return;
  if (d.get && key !== "ref") bindProp(node, key, () => props[key]);
  else prop(node, key, props[key]);
}

// Keep the legacy core Input string callback intact. nsh/base uses NSH's
// event objects. Forward only supplied properties, without a wrapping view.
export function Input(props) {
  const node = element("input");
  for (const key of ["testID", "accessibilityLabel", "ref", "disabled", "style", "placeholder", "maxLength",
                     "hoverStyle", "activeStyle", "focusStyle", "disabledStyle",
                     "submitBehavior", "autoFocus", "onFocus", "onBlur"])
    forward(node, props, key);
  forward(node, props, "class" in props ? "class" : "className");
  if ("value" in props) forward(node, props, "value");
  else if (props.defaultValue != null) prop(node, "value", props.defaultValue);
  if ("onChange" in props) prop(node, "onChange", value => props.onChange?.({value}));
  if ("onSubmit" in props) prop(node, "onSubmit", text => props.onSubmit?.({text}));
  return node;
}

function root(props, classes, style) {
  const node = createView();
  for (const key of ["testID", "accessibilityLabel", "disabled", "hoverStyle", "activeStyle", "focusStyle", "disabledStyle", "ref"])
    forward(node, props, key);
  if (classes) bindProp(node, "class", classes);
  else forward(node, props, "class" in props ? "class" : "className");
  if (style) bindProp(node, "style", style);
  else forward(node, props, "style");
  return node;
}

function content(node, children, classes) {
  if (Array.isArray(children)) {
    for (const child of children) content(node, child, classes);
  } else if (typeof children === "string") {
    const text = createText(children);
    if (classes) bindProp(text, "class", () => classes().split(/\s+/).filter(t => /^(text-|font-)/.test(t)).join(" "));
    insert(node, text);
  } else insert(node, children);
}

function project(value, prefix, enabled) {
  if (!value || !value.includes(prefix)) return value ?? "";
  const active = [];
  const base = [];
  for (const part of value.split(/\s+/)) {
    if (!part.startsWith(prefix)) base.push(part);
    else if (enabled) active.push(part.slice(prefix.length));
  }
  return base.concat(active).join(" ");
}

export function Button(props) {
  const selected = () => !props.disabled && !!props.selected;
  const classes = () => project(props.class ?? props.className, "selected:", selected());
  const override = "selectedStyle" in props ? () => selected()
    ? {...props.style, ...props.selectedStyle} : props.style : null;
  const node = root(props, "selected" in props ? classes : null, override);
  forward(node, props, "onPress");
  content(node, props.children, classes);
  return node;
}

function part(parent, classes, style) {
  const node = createView();
  if (classes) bindProp(node, "class", classes);
  if (style) bindProp(node, "style", style);
  insert(parent, node);
  return node;
}

export function Switch(props) {
  const checked = () => !props.disabled && !!props.checked;
  const classes = key => () => project(props[key], "checked:", checked());
  const node = root(props, classes("class"), "checkedStyle" in props ?
    () => checked() ? {...props.style, ...props.checkedStyle} : props.style : null);
  prop(node, "onPress", () => {
    if (!props.disabled) props.onChange?.({checked: !props.checked});
  });
  const track = part(node, classes("trackClass"), "trackStyle" in props ? () => props.trackStyle : null);
  const thumb = part(track, classes("thumbClass"), "thumbStyle" in props ? () => props.thumbStyle : null);
  content(thumb, props.thumb);
  content(node, props.children);
  return node;
}

export function Progress(props) {
  const node = root(props);
  const track = part(node, () => props.trackClass, "trackStyle" in props ? () => props.trackStyle : null);
  part(track, () => props.indicatorClass, () => {
    const width = props.indeterminate ? undefined : Math.min(100, Math.max(0, props.value ?? 0)) + "%";
    return {width, ...props.indicatorStyle};
  });
  content(node, props.children);
  return node;
}

// The numeric roles match ops.Choice. The app owns selection in both groups.
function group(props, tabs) {
  const node = root(props);
  const axis = tabs ? "orientation" : "axis";
  const role = () => (tabs ? 1 : 7) + (props[axis] === "horizontal" ? 1 : props[axis] === "vertical" ? 2 : 0);
  if (axis in props) bindProp(node, "__choice", role);
  else prop(node, "__choice", role());
  if (tabs && ("indicatorClass" in props || "indicatorStyle" in props)) {
    const indicator = createView();
    prop(indicator, "__choice", 6);
    if ("indicatorClass" in props) bindProp(indicator, "class", () =>
      (props.indicatorClass ?? "").replace(/\binset-([xy])-|\binset-/g, (_, axis) => "m" + (axis ?? "") + "-"));
    if ("indicatorStyle" in props) bindProp(indicator, "style", () => props.indicatorStyle);
    insert(node, indicator);
  }
  // Let a sole Each or If bind directly to the group's flex container.
  const getter = Object.getOwnPropertyDescriptor(props, "children")?.get;
  const children = getter ? getter.call(props, node) : props.children;
  if (children !== node) content(node, children);
  return node;
}

function option(props, tab) {
  const key = tab ? "selected" : "checked";
  const state = key + "Style";
  const active = () => !props.disabled && !!props[key];
  const classes = () => project(props.class ?? props.className, key + ":", active());
  const node = root(props, classes, state in props ? () =>
    active() ? {...props.style, ...props[state]} : props.style : null);
  bindProp(node, "__choice", () => (tab ? 4 : 10) + (props[key] ? 1 : 0));
  prop(node, "onPress", () => {
    if (props.disabled) return;
    if (tab) props.onPress?.();
    else if (!props.checked) props.onChange?.({checked: true});
  });
  content(node, props.children, classes);
  return node;
}

export function Tabs(props) { return group(props, true); }
export function Tab(props) { return option(props, true); }
export function RadioGroup(props) { return group(props, false); }
export function Radio(props) { return option(props, false); }

export function Slider(props) {
  const node = root(props);
  const make = (parent, name, role) => {
    const child = createView();
    if (role) prop(child, "__sliderPart", role);
    forward(child, props, "disabled");
    const classes = name + "Class", style = name + "Style";
    if (classes in props) bindProp(child, "class", () => props[classes]);
    if (style in props) bindProp(child, "style", () => props[style]);
    insert(parent, child);
    return child;
  };
  const track = make(node, "track");
  const rail = make(track, "indicator");
  make(rail, "range", 1);
  const start = make(rail, "thumb", 2);
  const end = make(rail, "thumb", 3);
  if ("accessibilityLabel" in props || "startAccessibilityLabel" in props) {
    bindProp(start, "accessibilityLabel", () => props.startAccessibilityLabel ?? props.accessibilityLabel);
    forward(end, props, "accessibilityLabel");
  }
  const initial = props.defaultValue ?? 0;
  const axis = props.axis === "vertical" ? 2 : 0;
  effect(() => {
    const supplied = props.value;
    const value = supplied ?? initial;
    const pair = Array.isArray(value);
    if (pair ? value.length !== 2 || typeof value[0] !== "number" || typeof value[1] !== "number"
             : typeof value !== "number") throw TypeError("Slider expects a number or [start, end]");
    slider(node, props.min ?? 0, props.max ?? 100, props.step ?? 1,
      pair ? value[0] : 0, pair ? value[1] : value,
      axis | (pair ? 1 : 0) | (props.scale === "logarithmic" ? 4 : 0) | (supplied == null ? 0 : 8));
  });
  if ("onChange" in props || "onChangeEnd" in props) {
    prop(node, "__onSlider", (end, start, changed, ended) => {
      if (changed) props.onChange?.({value: start === undefined ? end : [start, end]});
      if (ended) props.onChangeEnd?.({value: start === undefined ? end : [start, end]});
    });
  }
  content(node, props.children);
  return node;
}
