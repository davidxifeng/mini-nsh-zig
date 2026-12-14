// Behavior lives here. Applications supply labels, colors and dimensions.
// Bind only host properties a control actually uses. Never spread children
// into the view or read their getters twice.
import { keyboardFrame, safeArea, shadersAvailable, token as themeToken, computed, untracked, windowSize, ROOT_ID, createView, createText, effect, context, signal, cleanup, batch, keymap, createAnimatedValue, reduceMotion } from "nsh";
import { insetsContext, menuStroke, titleArea, titleRow, navigationShader, publishRef, flattenStyle, bindProp, element, prop, insert, slider, each, cond, popup, popupInfo, menuMove, menuTypeahead, resizePanels, splitter, showAlert, scrollbars } from "nsh:rt";

function componentHost(node,props,owned) {
  hostAttributes(node,props,owned);
  if ("tooltip" in props) __tooltip(node,() => props.tooltip,props);
}

// Keep the legacy core Input string callback intact. nsh/base uses NSH's
// event objects. Forward only supplied properties, without a wrapping view.
export function Input(props) {
  const node = element("input");
  if ("multiline" in props || "scrollbar" in props) mountScrollbar(node,props,true);
  if ("tooltip" in props) __tooltip(node,() => props.tooltip,props);
  for (const key of ["onKeyDown","onKeyUp","onFocusIn","onFocusOut","captureKeys", "testID", "role","accessibilityState","accessibilityActions","onAccessibilityAction","importantForAccessibility","accessibilityLevel","accessibilityLiveRegion","accessibilityValue","accessibilityElementsHidden","accessibilityDescription","accessibilityHint","accessibilityDescribedBy","accessibilityLabel", "onWheel","onMouseEnter","onMouseMove","onMouseLeave","onMouseUp","onContextMenu", "onFileDragEnter", "onFileDragLeave", "onFileDrop", "disabled", "style", "placeholder", "maxLength",
                     "hoverStyle", "activeStyle", "focusStyle", "disabledStyle", "selectedStyle", "checkedStyle", "indeterminateStyle", "expandedStyle", "pressedStyle", "focusWithinStyle", "focusVisibleStyle",
                     "masked","caret","selectTextOnFocus","selectedRange","keyboardType","returnKeyType","autoCapitalize","autoComplete","onKeyPress", "onSelectionChange", "onCaretMove", "submitBehavior", "readonly", "autoCorrect", "multiline", "onContentSizeChange", "onCompositionChange", "onPaste", "pasteBehavior", "pasteMaxSize", "autoFocus", "onFocus", "onBlur"])
    forward(node, props, key);
  forwardClasses(node, props);
  if ("value" in props) forward(node, props, "value");
  else if (props.defaultValue != null) prop(node, "value", props.defaultValue);
  if ("ref" in props) prop(node,"ref",props.ref,2);
  if ("onChange" in props) prop(node, "onChange", value => props.onChange?.({value}));
  if ("onSubmit" in props) prop(node, "onSubmit", text => props.onSubmit?.({text}));
  return node;
}

function root(props, classes, style, state, value, bar, methods) {
  const node = createView();
  if ("tooltip" in props) __tooltip(node,() => props.tooltip,props);
  for (const key of ["onKeyDown","onKeyUp","onFocusIn","onFocusOut","captureKeys", "testID", "hitSlop", "delayLongPress", "onLongPress", "onPressDown", "onPressUp", "desktop", "macos", "selectable", "role","accessible","focusable","onFocus","onBlur","accessibilityState","accessibilityActions","onAccessibilityAction","importantForAccessibility","accessibilityLevel","accessibilityLiveRegion","accessibilityValue","accessibilityElementsHidden","accessibilityDescription","accessibilityHint","accessibilityDescribedBy","accessibilityLabel", "onMouseEnter","onMouseMove","onMouseLeave","onMouseUp","onContextMenu", "onFileDragEnter", "onFileDragLeave", "onFileDrop", "disabled", "hoverStyle", "activeStyle", "focusStyle", "disabledStyle", "selectedStyle", "checkedStyle", "indeterminateStyle", "expandedStyle", "pressedStyle", "focusWithinStyle", "focusVisibleStyle", "ref"])
    if (methods && key === "ref") optionRef(node,props.ref,methods);
    else if ((!bar || key !== "disabled") && (!state || key !== "accessibilityState") && (!value || key !== "accessibilityValue")) forward(node, props, key);
  if (bar) {
    bindProp(node,"disabled",()=>!!(props.disabled||bar.disabled()));
    prop(node,"__choice",35);
  }
  if (value) bindProp(node,"accessibilityValue",()=>props.accessibilityValue??value());
  if (state) bindProp(node, "accessibilityState", state);
  if (classes) bindProp(node, "class", classes);
  else forwardClasses(node, props);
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

// Bar items use the same ordered links as tabs and radios. The engine
// tracks focus without registering key handlers for individual items.
export function TitleBar(props) {
  const area = computed(() => titleArea() ?? {height:0,left:0,right:0});
  const node = root(props,null,() => ({
    flexDirection:"row",alignItems:"center",flexShrink:0,minHeight:area().height,...flattenStyle(props.style)
  }));
  bindProp(node,"desktop",() => ({windowDrag:true,...props.desktop}));
  forward(node,props,"onLayout");
  let ref, previous;
  prop(node,"ref",value => { ref=value; });
  effect(() => {
    const next = area();
    if (previous?.height===next.height && (previous.left!==next.left || previous.right!==next.right) && !reduceMotion())
      ref?.animateLayout({type:"easeOut",duration:180});
    if (next.left || next.right || previous?.left || previous?.right)
      titleRow(node,next.height,next.left,next.right);
    previous = next;
  });
  content(node,props.children);
  return node;
}

const bars=context(null);
function makeBar(props,kind) {
  const outer=kind==="toolbar"?null:bars();
  const axis=outer?outer.axis:kind==="toolbar"?props.axis??"horizontal":null;
  const bar={axis,disabled:()=>!!(props.disabled||outer?.disabled())};
  const horizontal=axis==="horizontal" && kind!=="toggles";
  const node=root(props,null,horizontal?()=>({flexDirection:"row",...flattenStyle(props.style)}):null);
  const group=kind==="group"||outer;
  prop(node,"role",group?"group":"toolbar");
  if (!group) prop(node,"__choice",kind==="toolbar"?(horizontal?33:34):
    props.axis==="vertical"?32:props.axis==="horizontal"?31:30);
  content(node,(group&&!outer)?props.children:bars.Provider({value:bar,get children(){return props.children;}}));
  return node;
}
export function Toolbar(props) {return makeBar(props,"toolbar");}
export function ToolbarGroup(props) {return makeBar(props,"group");}
export function ToolbarSeparator(props) {
  const node=root(props);
  prop(node,"focusable",false);
  return node;
}
export function ToggleGroup(props) {return makeBar(props,"toggles");}
export function Toggle(props) {
  const bar=bars();
  const node=root(props,null,null,()=>({...props.accessibilityState,pressed:!!props.pressed}),null,bar);
  prop(node,"role","button");
  if (bar) bindProp(node,"__choice",()=>props.pressed?36:35);
  prop(node,"onPress",()=>{
    if (!props.disabled&&!bar?.disabled()) props.onChange?.({pressed:!props.pressed});
  });
  content(node,props.children);
  return node;
}

export function Button(props) {
  const selected = () => !props.disabled && !!props.selected;
  const classes = () => project(__nsh_classes(props), "selected:", selected());
  const override = "selectedStyle" in props ? () => selected()
    ? {...flattenStyle(props.style), ...flattenStyle(props.selectedStyle)} : props.style : null;
  const state = "selected" in props || "busy" in props || "expanded" in props || "hasPopup" in props
    ? () => ({selected:props.selected, busy:props.busy, expanded:props.expanded,
               hasPopup:props.hasPopup, ...props.accessibilityState}) : null;
  const node = root(props, "selected" in props ? classes : null, override, state,null,bars());
  if (!("role" in props)) prop(node,"role","button");
  forward(node, props, "onPress");
  content(node, props.children, classes);
  return node;
}

// Keep the destination's scheme and host intact, truncating only the path.
// Build these strings and the popup subtree only while the hint is visible.
function linkDestination(input) {
  let tail = input?.trim() ?? "", head = "";
  const relative = tail.startsWith("//");
  try {
    const url = new URL(relative ? "https:" + tail : tail);
    if (url.protocol !== "file:" && url.protocol.length > 2) {
      if (url.host) {
        let user = url.username + (url.password ? ":" + url.password : "");
        if (user.length > 16) user = user.slice(0,15) + "…";
        head = (relative ? "" : url.protocol) + "//" + (user ? user + "@" : "") + url.host;
        tail = url.pathname + url.search + url.hash;
      } else {
        head = url.protocol;
        tail = url.href.slice(head.length);
      }
    }
  } catch {}
  if (!head) {
    const path = tail.split(/[?#]/,1)[0];
    try { tail = decodeURIComponent(path) + tail.slice(path.length); } catch {}
  }
  tail = tail.replace(/[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g, encodeURIComponent);
  const room = 64 - [...head].length, chars = [...tail];
  const keep = Math.max(12, room - 1);
  if (chars.length > room && chars.length > keep)
    tail = chars.slice(0,Math.ceil(keep/2)).join("") + "…" + chars.slice(-Math.floor(keep/2)).join("");
  return [head,tail];
}

export function Link(props) {
  const node = root(props,null,null,() => ({...props.accessibilityState,disabled:props.disabled,current:props.current ? "page" : undefined}),null,bars());
  prop(node,"role","link");
  prop(node,"onPress",event => {
    if (props.disabled) return;
    const url = props.href;
    if (url != null) {
      props.onOpen?.({href:url});
      if (props.openWith !== "app" && /^[a-z][a-z0-9+.-]+:/i.test(url) && !/^file:/i.test(url))
        openUrl(url).catch(() => {});
    }
    props.onPress?.(event);
  });
  if (!("tooltip" in props)) __tooltip(node,() => Tooltip({
    placement:"bottom", offset:4,
    get disabled() { return !props.href?.trim() && !props.title?.trim(); },
    style:{backgroundColor:"#242427f5",borderRadius:5,paddingVertical:4,paddingHorizontal:7,gap:2},
    get children() {
      const title = createText(), row = createView(), head = createText(), tail = createText();
      bindText(title,() => props.title?.trim() ?? "");
      bindProp(title,"style",() => ({color:"#fff",fontSize:13,maxWidth:480,display:props.title?.trim()?"flex":"none"}));
      bindProp(row,"style",() => ({flexDirection:"row",display:props.href?.trim()?"flex":"none"}));
      prop(head,"style",{color:"#fff",fontSize:12,flexShrink:0});
      prop(tail,"style",{color:"#d1d5db",fontSize:12});
      effect(() => {
        const [origin,path] = linkDestination(props.href);
        setText(head,origin);
        setText(tail,path);
      });
      insert(row,head);
      insert(row,tail);
      return [title,row];
    },
  }),props);
  content(node,props.children,() => __nsh_classes(props));
  return node;
}

function part(parent, classes, style) {
  const node = createView();
  if (classes) bindProp(node, "class", classes);
  if (style) bindProp(node, "style", style);
  insert(parent, node);
  return node;
}

// Static tables are semantic views. Row groups lay out vertically and
// obtain their accessible name independently of caption content.
function tablePart(props, role) {
  const node = root(props, null, role === "row" ? () => ({flexDirection:"row", ...flattenStyle(props.style)}) : null);
  if (role) prop(node,"role",role);
  if ("onPress" in props) forward(node, props, "onPress");
  content(node, props.children);
  return node;
}
export function Table(props) { return tablePart(props,"table"); }
export function TableHeader(props) { return tablePart(props,"rowgroup"); }
export function TableBody(props) { return tablePart(props,"rowgroup"); }
export function TableFooter(props) { return tablePart(props,"rowgroup"); }
export function TableRow(props) { return tablePart(props,"row"); }
export function TableHead(props) { return tablePart(props,"columnheader"); }
export function TableCell(props) { return tablePart(props,"cell"); }
export function TableCaption(props) { return tablePart(props); }

export function Switch(props) {
  const checked = () => !props.disabled && !!props.checked;
  const classes = key => () => {
    const value = project(project(key === "class" ? __nsh_classes(props) : props[key],
      "checked:", checked()), "disabled:", !!props.disabled);
    return key === "class" ? "group " + value : value.replace(/\b(active|hover|focus):/g,"group-$1:");
  };
  // A disabled switch still reports its value, even when checked styles
  // give way to disabled styles.
  const node = root(props, classes("class"), "checkedStyle" in props ?
    () => checked() ? {...flattenStyle(props.style), ...flattenStyle(props.checkedStyle)} : props.style : null,
    () => ({...props.accessibilityState, checked: !!props.checked}));
  if (!("role" in props)) prop(node, "role", "switch");
  prop(node, "onPress", () => {
    if (!props.disabled) props.onChange?.({checked: !props.checked});
  });
  const track = part(node, classes("trackClass"), "trackStyle" in props ? () => props.trackStyle : null);
  const thumb = part(track, classes("thumbClass"), "thumbStyle" in props ? () => props.thumbStyle : null);
  content(thumb, props.thumb);
  content(node, props.children);
  return node;
}

// A slot keeps its logical parent for replacement. Regions add no
// layout box or platform view.
// The keyed owner also owns its wrapper, measurements and animations.
// A move updates its index signal without rebuilding the child.
function projectChildren(node,props,wrap) {
  const getter = Object.getOwnPropertyDescriptor(props,"children")?.get;
  const one = child => child==null || typeof child==="boolean" ? null : wrap(child,()=>0);
  const branch = render => render && (() => {
    const child = render();
    return typeof child==="function" ? value=>one(child(value)) : one(child);
  });
  const children = getter ? getter.call(props,node,{
    each(parent,read,key,render,accessors) {
      each(parent,read,key,(item,index)=>wrap(render(item,index),accessors ? index : ()=>index),accessors);
    },
    cond(parent,read,yes,no) { cond(parent,read,branch(yes),branch(no)); }
  }) : props.children;
  if (children===node) return;
  let i = 0;
  for (const child of [children].flat(Infinity)) {
    if (child==null || typeof child==="boolean") continue;
    const index = i++;
    insert(node,wrap(child,()=>index));
  }
}

function placeSlot(node,child) {
  if (child == null || child === false) return;
  const slot=Array.isArray(child) && child.length>1 ? createView() : element("slot");
  content(slot,child);
  insert(node,slot);
}

export function Checkbox(props) {
  const state=()=>props.indeterminate?"mixed":!!props.checked;
  const node=root(props,null,null,()=>({...props.accessibilityState,checked:state(),invalid:props.invalid}));
  bindProp(node,"role",()=>props.role??"checkbox");
  prop(node,"onPress",()=>{
    if (!props.disabled) props.onChange?.({checked:state()!==true});
  });
  // The mark projects visual state only. The host owns the single AX value.
  const mark=part(node,()=>project(project(project(props.indicatorClass,
    "checked:",state()===true),"indeterminate:",state()==="mixed"),"disabled:",props.disabled),
    "indicatorStyle" in props?()=>props.indicatorStyle:null);
  placeSlot(mark,props.indicator);
  content(node,props.children);
  return node;
}

export function Progress(props) {
  const progress=()=>Math.min(100,Math.max(0,Number(props.value)||0));
  const node=root(props,null,null,null,()=>({min:0,max:100,now:props.indeterminate?undefined:progress()}));
  prop(node,"role","progressbar");
  prop(node,"accessible",true);
  const track = part(node, () => props.trackClass, "trackStyle" in props ? () => props.trackStyle : null);
  part(track, () => props.indicatorClass, () => {
    const width = props.indeterminate ? undefined : progress() + "%";
    return {width, ...props.indicatorStyle};
  });
  content(node, props.children);
  return node;
}

// The numeric roles match ops.Choice. The app owns selection in both groups.
const radioDescriptions = context(null);

function group(props, tabs) {
  const describes = !tabs && "accessibilityDescribedBy" in props;
  let host = props;
  if (describes) {
    const fields = Object.getOwnPropertyDescriptors(props);
    delete fields.accessibilityDescribedBy;
    host = Object.defineProperties({},fields);
  }
  const node = root(host);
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
  const render = () => getter ? getter.call(props, node) : props.children;
  const children = tabs || (!describes && !radioDescriptions()) ? render() : radioDescriptions.Provider({
    value:describes ? props : null,
    get children(){return render();}
  });
  if (children !== node) content(node, children);
  return node;
}

function option(props, tab) {
  const key = tab ? "selected" : "checked";
  const state = key + "Style";
  const active = () => !props.disabled && !!props[key];
  const classes = () => project(__nsh_classes(props), key + ":", active());
  const node = root(props, classes, state in props ? () =>
    active() ? {...flattenStyle(props.style), ...flattenStyle(props[state])} : props.style : null);
  if (!tab && !("accessibilityDescribedBy" in props)) {
    const group = radioDescriptions();
    if (group) forward(node,group,"accessibilityDescribedBy");
  }
  bindProp(node, "__choice", () => (tab ? 4 : 10) + (props[key] ? 1 : 0));
  prop(node, "onPress", event => {
    if (props.disabled) return;
    if (tab) props.onPress?.(event);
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
  const host = Object.getOwnPropertyDescriptors(props);
  delete host.accessibilityLabel;
  delete host.accessibilityDescribedBy;
  const pair = () => Array.isArray(props.value ?? props.defaultValue);
  let live = true;
  if ("ref" in props) {
    host.ref = {value:ref => {
      if (ref) ref.focus = thumb => {
        if (live && !props.disabled) prop(thumb !== "end" && pair() ? start : end,"__focus",true);
      };
      publishRef(props.ref,ref);
    }};
    cleanup(() => {live=false;});
  }
  const node = root(Object.defineProperties({},host));
  const make = (parent, name, role) => {
    const child = createView();
    if (role) prop(child, "__sliderPart", role);
    forward(child, props, "disabled");
    const classes = name + "Class", style = name + "Style";
    if (role >= 2) bindProp(child, "class", () => "group " + (props[classes] ?? ""));
    else if (classes in props) bindProp(child, "class", () => props[classes]);
    if (style in props) bindProp(child, "style", () => props[style]);
    insert(parent, child);
    return child;
  };
  const track = make(node, "track");
  const rail = make(track, "indicator");
  make(rail, "range", 1);
  const start = make(rail, "thumb", 2);
  const end = make(rail, "thumb", 3);
  forward(start,props,"accessibilityDescribedBy");
  forward(end,props,"accessibilityDescribedBy");
  if ("accessibilityLabel" in props || "startAccessibilityLabel" in props) {
    bindProp(start, "accessibilityLabel", () => pair() ? props.startAccessibilityLabel ?? props.accessibilityLabel : null);
    forward(end, props, "accessibilityLabel");
  }
  if (props.renderThumb) {
    const render = (node, start) => {
      const layer = part(node,null,() => ({position:"absolute",left:0,top:0,right:0,bottom:0,pointerEvents:"none"}));
      prop(layer,"accessibilityElementsHidden",true);
      content(layer,props.renderThumb({start}));
    };
    cond(start,pair,() => render(start,true),null,true);
    render(end,false);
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

// Registration follows the group's lazy children. Nested groups shadow
// this context and keep independent layout measurements and drag buffers.
const panels = context(null);

export function ResizablePanel(props) {
  const group = panels();
  if (!group) throw TypeError("ResizablePanel requires a ResizablePanelGroup");
  const style = signal({minWidth:0,minHeight:0});
  const node = root(props, null, () => ({...flattenStyle(props.style),...style()}));
  const entry = {props, style, frame:signal(null)};
  prop(node, "onLayout", e => {
    entry.frame.set(e.bounds);
    props.onLayout?.(e);
  });
  group.add(entry);
  cleanup(() => group.remove(entry));
  content(node, props.children);
  return node;
}

function handleGrip(band,props,vertical,index,state) {
  const line = createView();
  bindProp(line,"class",() => (vertical() ? "h-px w-full " : "w-px h-full ") + (props.handleClass ?? ""));
  bindProp(line,"style",() => ({alignItems:"center",justifyContent:"center",flexShrink:0,...props.handleStyle}));
  if ("handleThumbStyle" in props || "handleThumbClass" in props) {
    const thumb = createView();
    bindProp(thumb,"class",() => props.handleThumbClass ?? "");
    bindProp(thumb,"style",() => ({flexShrink:0,...props.handleThumbStyle,
      ...(vertical() ? {transform:[{rotate:"90deg"}]} : {})}));
    insert(line,thumb);
  }
  if ("renderHandle" in props) {
    // Center freely sized app content independently of the indicator's
    // thickness. The band alone handles pointer and accessibility actions.
    const center = part(line,null,() => ({position:"absolute",alignItems:"center",justifyContent:"center",pointerEvents:"none"}));
    const body = part(center,null,() => ({flexShrink:0}));
    each(body, () => [state()], v => v, current =>
      props.renderHandle?.({index,axis:vertical() ? "vertical" : "horizontal",state:current}));
  }
  insert(band,line);
}

function panelGroup(props) {
  const members = signal([]), visible = signal([]), bounds = signal(null);
  const vertical = () => props.axis === "vertical";
  const extent = () => vertical() ? bounds()?.height : bounds()?.width;
  let drag;

  // Tailwind and inline styles of the contents stay separate from flex
  // constraints. Keep one originally unsized panel flexible after a drag.
  function layout(items, length) {
    let total = 0, allSized = true;
    for (const p of items) {
      total += p.min;
      if ((p.held ?? p.size) == null) allSized = false;
    }
    const room = length == null ? Infinity : Math.max(0, length - (items.length-1));
    const ratio = total > room ? room/total : 1;
    const column = vertical();
    for (const p of items) {
      p.limit = p.min*ratio;
      const wanted = p.held ?? p.size;
      const fixed = p.fixed && wanted != null;
      const basis = wanted == null ? 0 : Math.max(p.limit, Math.min(p.max,wanted));
      const grow = fixed ? 0 : wanted == null ? 1 : allSized ? basis : 0;
      const max = Number.isFinite(p.max) ? p.max : "auto";
      const previous = p.last;
      if (previous && previous.column === column && previous.fixed === fixed && previous.basis === basis &&
          previous.grow === grow && previous.max === max && previous.limit === p.limit) continue;
      p.last = {column,fixed,basis,grow,max,limit:p.limit};
      const next = {flexBasis:basis, flexGrow:grow, flexShrink:fixed ? 0 : 1,
        minWidth:column ? 0 : p.limit, minHeight:column ? p.limit : 0,
        maxWidth:column ? "auto" : max, maxHeight:column ? max : "auto"};
      p.style.set(next);
    }
  }
  function sync() {
    const items = [];
    for (const entry of members()) {
      const p = entry.props;
      if (p.visible === false) {
        entry.last = null;
        entry.style.set({display:"none"});
        continue;
      }
      const size = Number.isFinite(p.size) ? p.size : undefined;
      if (entry.size !== size) entry.held = undefined;
      entry.size = size;
      entry.fixed = !!p.fixed;
      entry.max = Number.isFinite(p.maxSize) ? Math.max(0,p.maxSize) : Infinity;
      entry.min = Math.min(entry.max,Number.isFinite(p.minSize) ? Math.max(0,p.minSize) : 100);
      items.push(entry);
    }
    if (drag && (drag.column !== vertical() || props.disabled || items.length !== drag.items.length || items.some((p,i) => p !== drag.items[i]))) {
      drag.state.set("idle");
      drag = undefined;
    }
    visible.set(items);
    layout(items, extent());
  }
  function begin(index, state, position) {
    const items = visible();
    if (drag || props.disabled || index+1 >= items.length) return;
    const sizes = new Float64Array(items.length*5);
    let flexible = null, count = 0;
    for (let i=0; i<items.length; i++) {
      const p = items[i], frame = p.frame();
      if (!frame) return;
      if ((p.held ?? p.size) == null) { flexible = p; count++; }
      sizes[5*i] = sizes[5*i+4] = vertical() ? frame.size.height : frame.size.width;
      sizes[5*i+1] = p.limit;
      sizes[5*i+2] = p.max;
      sizes[5*i+3] = p.fixed && (p.held ?? p.size) != null ? 1 : 0;
    }
    drag = {items, sizes, state, index, position, column:vertical(), flexible:count===1 ? flexible : null,
      held:items.map(p => p.held), offset:0};
    state.set("pressed");
  }
  function move(position) {
    if (!drag) return;
    const d = drag, delta = position - d.position;
    if (d.offset === delta) return;
    d.offset = delta;
    d.state.set("dragging");
    resizePanels(d.sizes.buffer, d.index, delta);
    let changed = false;
    for (let i=0; i<d.items.length; i++) {
      const p = d.items[i], size = d.sizes[5*i+4];
      if (p === d.flexible) continue;
      const held = size === d.sizes[5*i] ? d.held[i] : size;
      if (held !== p.held) { p.held = held; changed = true; }
    }
    if (changed) layout(d.items, extent());
  }
  function end() {
    if (!drag) return;
    const d = drag;
    drag = undefined;
    d.state.set("idle");
    const sizes = d.items.map((p,i) => d.sizes[5*i+4]);
    let changed = false;
    for (let i=0; i<sizes.length; i++) {
      if (sizes[i] !== d.sizes[5*i]) {
        changed = true;
        d.items[i].props.onResize?.({size:sizes[i]});
      }
    }
    if (changed) props.onResize?.({sizes});
  }
  function handle(index) {
    const band = createView(), state = signal("idle");
    const position = e => vertical() ? e.pageY : e.pageX;
    bindProp(band, "style", () => {
      const list = visible(), before = list[index]?.frame(), after = list[index+1]?.frame();
      if (!before || !after) return {display:"none"};
      const along = vertical() ? "y" : "x";
      const edge = before.origin[along] + (vertical() ? before.size.height : before.size.width);
      const start = (edge+after.origin[along])/2 - 4.5;
      return {position:"absolute",pointerEvents:"box-only",alignItems:"center",justifyContent:"center",
        ...(vertical() ? {left:0,right:0,top:start,height:9} : {top:0,bottom:0,left:start,width:9})};
    });
    effect(() => {
      const p = visible()[index], frame = p?.frame();
      if (frame) splitter(band,vertical(),p.limit,Number.isFinite(p.max) ? p.max : extent(),
        vertical() ? frame.size.height : frame.size.width);
    });
    prop(band,"__onSplitter",action => {
      if (props.disabled || drag) return;
      if (action >= 2) {
        state.set(action === 2 ? "hovered" : "idle");
      } else {
        begin(index,state,0);
        move(action === 0 ? 10 : -10);
        end();
      }
    });
    bindProp(band,"accessibilityLabel",() => props.handleAccessibilityLabel);
    bindProp(band,"disabled",() => !!props.disabled);
    prop(band,"onTouchStart",e => { if (!props.disabled) { e.stopPropagation(); begin(index,state,position(e)); } });
    prop(band,"onTouchMove",e => { if (drag?.state === state) { e.stopPropagation(); move(position(e)); } });
    const finish = e => { if (drag?.state === state) { e.stopPropagation(); end(); } };
    prop(band,"onTouchEnd",finish);
    prop(band,"onTouchCancel",finish);
    handleGrip(band,props,vertical,index,state);
    return band;
  }
  return {
    add: p => members.update(items => items.concat(p)),
    remove: p => members.update(items => items.filter(entry => entry !== p)),
    mount(node) {
      prop(node,"onLayout",e => {
        const size = e.bounds.size, next = vertical() ? size.height : size.width;
        if (next !== extent()) end();
        bounds.set(size);
        props.onLayout?.(e);
      });
      effect(sync);
      each(node, () => visible().slice(1).map((_,i) => i), i => vertical() ? -i-1 : i, handle);
    }
  };
}

export function ResizablePanelGroup(props) {
  const group = panelGroup(props);
  const node = root(props,null,() => ({width:"100%",height:"100%",gap:1,
    flexDirection:props.axis === "vertical" ? "column" : "row",...flattenStyle(props.style)}));
  content(node, panels.Provider({value:group,get children() { return props.children; }}));
  group.mount(node);
  return node;
}

// A page initially reserves its header. A modal inherits the surface
// directly, even if it is created inside a page with reported insets.
function screenInsets(node,page) {
  const reported = signal(null);
  const value = computed(() => reported() ?? (page ? {...safeArea(),top:0} : safeArea()));
  bindProp(node,"__safeInsets",value);
  return {
    onInsets({top,right,bottom,left}) { reported.set({top,right,bottom,left}); },
    render(render) { return insetsContext().Provider({value,get children(){return render();}}); },
  };
}

// The region owns the dialog, while the native layer belongs to the
// window. Closing disposes the entire branch, including its key binding.
export function Dialog(props) {
  const owner = element("region");
  const dismissed = signal(false);
  // The screen marker belongs to the caller. It outlives the dialog
  // subtree so that a close can draw the departing pixels backwards.
  let marker;
  if ("transitionShader" in props) {
    marker = createView();
    prop(marker,"style",{position:"absolute",width:0,height:0});
    prop(marker,"pointerEvents","none");
    insert(owner,marker);
  }
  cond(owner, () => {
    if (props.open !== false) return !dismissed();
    dismissed.set(false);
    return false;
  }, () => {
    const layer = element(props.role === "alertdialog" ? "alertdialog" : "dialog");
    // Mount before evaluating children. A child may itself open a
    // modal and must be above us in both the key stack and AppKit.
    insert(owner, layer);
    prop(layer, "autoFocus", props.autoFocus !== false);
    forward(layer, props, "statusBar");
    forward(layer, props, "accessibilityLabel");
    forward(layer, props, "accessibilityDescription");
    forward(layer, props, "accessibilityHint");
    forward(layer, props, "accessibilityDescribedBy");
    const attempt = (reason, flag) => batch(() => {
      props.onCancel?.();
      if (props[flag] === false || dismissed()) return;
      props.onOpenChange?.({open:false, reason});
      dismissed.set(true);
    });
    keymap.bind("escape", () => attempt("cancel", "closeOnEscape"), {when:"always",overFocused:true});
    if ("backdropClass" in props || "backdropStyle" in props) {
      const shade = createView();
      if ("backdropTestID" in props) prop(shade, "testID", props.backdropTestID);
      if ("backdropClass" in props) bindProp(shade, "class", () => props.backdropClass);
      bindProp(shade, "style", () => ({position:"absolute",inset:0,...props.backdropStyle}));
      prop(shade, "onPress", () => attempt("backdropPress", "closeOnBackdropPress"));
      insert(layer, shade);
    }
    const popup = root(props);
    const shader = marker && navigationShader(marker,props.transitionShader,true,reduceMotion() ? null : false);
    const animation = shader && shadersAvailable() ? "none" : props.animation ?? "slide";
    const backdrop = "backdropClass" in props || "backdropStyle" in props;
    const canSlide = animation==="slide" && backdrop && !reduceMotion();
    const panelStyle = canSlide && flattenStyle(props.style);
    const slidePanel = canSlide && panelStyle?.translate==null && !panelStyle?.transform?.some(t=>"translateY" in t);
    // A presenting host delivers its own lifecycle notifications. Offscreen
    // mounts and desktop layers synthesize them from layout and completion.
    let live = true, opened = false, closed = false, presented = false;
    function appeared() {
      if (live && !opened && !closed) {
        opened = true;
        props.onOpen?.();
      }
    }
    function disappeared() {
      if (closed) return;
      closed = true;
      props.onClose?.();
    }
    const area = screenInsets(popup,false);
    hostControl(popup,{
      get role(){return props.role??"dialog";},
      get animation(){return slidePanel?"fade":animation;},
      get presentation(){return props.presentation??"fullScreen";},
      get closeOnEscape(){return props.closeOnEscape!==false;},
      get closeOnBackdropPress(){return props.closeOnBackdropPress!==false;},
      get closeOnSwipe(){return props.closeOnSwipe!==false;},
      get supportedOrientations(){return props.supportedOrientations?.join(", ");},
      get "ios.supportedOrientations"(){return props.ios?.supportedOrientations?.join(", ");}
    },{
      onInsets:area.onInsets,
      get onOpen(){return props.onOpen && (()=>{presented=true;appeared();});},
      get onClose(){return props.onClose && disappeared;},
      get onDetentChange(){return props.onDetentChange;},
      onCancel({reason}) {
        if (reason==="swipe") attempt(reason,"closeOnSwipe");
        else if (reason==="backdropPress") attempt(reason,"closeOnBackdropPress");
        else attempt("cancel","closeOnEscape");
      }
    });
    area.render(() => content(popup, props.children));
    insert(layer, popup);

    cleanup(() => {
      live = false;
      if (shader && !reduceMotion()) navigationShader(marker,props.transitionShader,true,true);
      if (!presented) disappeared();
    });
    if (animation !== "none" && !reduceMotion()) {
      const slide = animation === "slide";
      const distance=slidePanel?Math.max(1,windowSize().height):24;
      const value = createAnimatedValue(slide ? distance : 0);
      if (slidePanel) {
        prop(layer,"style",{opacity:value.mul(-1/distance).add(1)});
        bindProp(popup,"style",()=>{
          const style=flattenStyle(props.style);
          return {...style,transform:[...(style?.transform??[]),{translateY:value}]};
        });
      } else prop(layer, "style", slide ? {transform:[{translateY:value}]} : {opacity:value});
      value.timing(slide ? 0 : 1, slidePanel ? {duration:320,easing:[0.2,0.8,0.2,1]} : {duration:180, easing:"easeOut"})
        .then(result => { if (result.finished) appeared(); });
    } else if ("onOpen" in props) {
      prop(layer, "onLayout", appeared);
    }
  });
  return owner;
}

// Copy the platform request before crossing threads. Resolve with the
// application id even when AppKit reorders buttons by role.
export const AlertDialog = {
  async show(options) {
    const {title, description, actions, presentation = "alert", input} = options;
    if (!Array.isArray(actions) || !actions.length) throw TypeError("AlertDialog.show: `actions` is empty");
    if (!["alert","actionSheet"].includes(presentation)) throw TypeError("Invalid presentation");
    const sheet = presentation === "actionSheet";
    if (sheet && input != null) throw TypeError("AlertDialog.show: `input` needs `presentation: \"alert\"`");
    const text = value => {
      if (typeof value !== "string") throw TypeError("Expected alert text");
      return value;
    };
    const buttons = Array.from(actions, ({id,label,role = "default"}) => {
      if (!["default","destructive","cancel"].includes(role)) throw TypeError("Invalid alert role");
      return {id:text(id),label:text(label),role};
    });
    return showAlert(JSON.stringify({
      title:title == null ? undefined : text(title),
      description:description == null ? undefined : text(description),
      actions:buttons, sheet,
      input:input == null ? undefined : {
        defaultValue:text(input.defaultValue ?? ""),
        placeholder:input.placeholder == null ? undefined : text(input.placeholder),
        required:!!input.required, selectTextOnFocus:!!input.selectTextOnFocus
      }
    }));
  }
};

// A controlled popup only requests a change. Its owner can decline it.
// Keep the branch (and child state) until the current exit finishes.
function popupState(props) {
  const own = signal(!!props.defaultOpen);
  const open = () => props.open ?? own();
  const state = {open, request, cancel, reset:()=>own.set(false)};
  function request(next, reason) {
    if (open() === next) return;
    batch(() => {
      if (!next) state.beforeClose?.(reason);
      props.onOpenChange?.({open:next,reason});
      if (props.open == null) own.set(next);
    });
  }
  function cancel(reason, permission) {
    if (!open()) return;
    batch(() => {
      props.onCancel?.();
      if (props[permission] !== false) request(false, reason);
    });
  }
  return state;
}

function dismissOnEscape(state) {
  keymap.bind("escape", () => state.cancel("cancel","closeOnEscape"), {when:"always",overFocused:true});
}

// Decode the two transient states once at mount. One native value drives
// every channel. Returning to zero interrupts an exit without a remount.
function popupTransition(props) {
  function look(classes, style) {
    const result = {};
    for (const token of (classes ?? "").split(/\s+/)) {
      const match = /^(-?)(opacity|scale|translate-x|translate-y)-(\d+(?:\.\d+)?)$/.exec(token);
      if (!match) continue;
      const amount = Number(match[3]) * (match[1] ? -1 : 1);
      if (match[2] === "opacity" || match[2] === "scale") result[match[2]] = amount/100;
      else result[match[2] === "translate-x" ? "translateX" : "translateY"] = amount*4;
    }
    if (typeof style?.opacity === "number") result.opacity = style.opacity;
    if (style?.translate) [result.translateX,result.translateY] = style.translate;
    for (const part of style?.transform ?? [])
      for (const key of Object.keys(part)) if (typeof part[key] === "number") result[key] = part[key];
    return result;
  }
  if (!props.popupStartingClass && !props.popupStartingStyle && !props.popupEndingClass && !props.popupEndingStyle) return;
  const start = look(props.popupStartingClass,props.popupStartingStyle);
  const end = look(props.popupEndingClass,props.popupEndingStyle);
  const keys = Object.keys({...start,...end});
  if (!keys.length || reduceMotion()) return;
  const classes = props.popupClass ?? "";
  const time = /(?:^|\s)duration-(\d+)(?:\s|$)/.exec(classes);
  const raw = props.popupStyle?.transitionDuration ?? props.popupStyle?.transitionMs;
  const duration = raw == null ? (time ? Number(time[1]) : /\btransition\b/.test(classes) ? 150 : 0)
    : typeof raw === "number" ? raw : parseFloat(raw) * (/[\d.]s$/.test(raw) ? 1000 : 1);
  if (!Number.isFinite(duration) || duration <= 0) return;
  const entering = Object.keys(start).length > 0;
  const leaving = Object.keys(end).length > 0;
  const value = createAnimatedValue(entering ? -1 : 0);
  const style = {}, transform = [];
  const base = look(null,props.popupStyle);
  for (const key of keys) {
    const rest = base[key] ?? (key === "opacity" || key.startsWith("scale") ? 1 : 0);
    const channel = value.interpolate({inputRange:[-1,0,1],outputRange:[start[key] ?? rest,rest,end[key] ?? rest]});
    if (key === "opacity") style.opacity = channel;
    else transform.push({[key]:channel});
  }
  if (transform.length) style.transform = transform;
  return {value,style,duration,entering,leaving};
}

function popupAppearance(box,props,state,mounted) {
  if ("popupClass" in props) bindProp(box,"class",() => props.popupClass);
  const motion = popupTransition(props);
  if (!motion) {
    if ("popupStyle" in props) bindProp(box,"style",() => props.popupStyle);
    return;
  }
  mounted.set(true);
  let generation = 0;
  cleanup(() => { ++generation; });
  bindProp(box,"style",() => ({
    ...props.popupStyle,...motion.style,...(state.open() ? {} : {pointerEvents:"none"})
  }));
  effect(() => {
    const token = ++generation, open = state.open();
    if (!open && (!motion.leaving || reduceMotion())) { mounted.set(false); return; }
    if (open && !motion.entering && token === 1) return;
    motion.value.timing(open ? 0 : 1,{duration:motion.duration,easing:open ? "easeOut" : "easeIn"})
      .then(() => { if (!open && token === generation) mounted.set(false); });
  });
}

const sides = ["top","bottom","left","right"];
const alignments = ["start","center","end"];

// macOS uses pointer hints only. Do not take keyboard focus or intercept
// Escape intended for a containing menu or dialog.
const hintProps = Symbol();
let hintGraceUntil = -Infinity;
export function Tooltip(props) { return {[hintProps]:props}; }

export function __tooltip(host,read,control) {
  let initial = read();
  if (initial == null || initial === false) return;
  // Sakura uses plain strings for recycled voice diagnostics. Read them
  // when the popup opens, and observe changes only for its lifetime.
  const label = typeof initial === "string";
  const props = initial[hintProps] ?? {
    get children() {
      const value = initial;
      initial = null;
      return value ?? read();
    }
  };
  const state = popupState(props), mounted = signal(false);
  const enabled = () => !control?.disabled && !props.disabled && (!label || !!read());
  const open = () => state.open() && enabled();
  let timer, instant = false, byHover = false;
  function cancel() { clearTimeout(timer); timer = undefined; }
  cleanup(cancel);
  prop(host,"__hint",action => {
    if (action === "press") {
      if (timer === undefined && !byHover) return;
      hintGraceUntil = -Infinity;
    }
    cancel();
    if (action !== "enter") {
      if (action === "leave" && byHover && open()) hintGraceUntil = performance.now() + 300;
      byHover = false;
      state.request(false,"hover");
      return;
    }
    const delay = props.delay ?? 500;
    if (!enabled() || delay === Infinity || state.open()) return;
    instant = performance.now() < hintGraceUntil;
    const show = () => {
      timer = undefined;
      if (enabled() && props.delay !== Infinity) {
        byHover = true;
        state.request(true,"hover");
      }
    };
    if (instant || !(delay > 0)) show();
    else timer = setTimeout(show,delay);
  });
  cond(ROOT_ID,() => open() || mounted(),() => {
    const box = element("popup");
    hostAttributes(box,props);
    popupAppearance(box,{
      get popupClass() { return props.class; },
      get popupStyle() {
        return label ? {backgroundColor:"#242427f5",borderRadius:5,paddingVertical:4,paddingHorizontal:7,
          maxWidth:320,pointerEvents:"none"} : {...flattenStyle(props.style),pointerEvents:"none"};
      },
      popupStartingClass: instant ? undefined : props.startingClass,
      popupStartingStyle: instant ? undefined : props.startingStyle,
      popupEndingClass: props.endingClass,
      popupEndingStyle: props.endingStyle
    },{open},mounted);
    effect(() => popup(box,host,host,sides.indexOf(props.placement ?? "top"),
      alignments.indexOf(props.align ?? "center"),props.offset ?? 4,props.margin));
    if (label) {
      const text = createText();
      prop(text,"style",{color:"#ffffff",fontSize:12});
      bindText(text,() => read() ?? "");
      insert(box,text);
    } else content(box,props.children);
    props.onOpen?.();
    cleanup(() => props.onClose?.());
    return box;
  },null,true);
}

// The trigger stays in normal flow. Only the positioned branch is
// recreated when opened. Geometry follows the anchor in Core.
// A desktop card has a single outstanding deadline. The trigger keeps
// its own press, focus, tooltip and mouse listeners on the inner view.
export function HoverCard(props) {
  const owner = createView(), trigger = element("slot");
  componentHost(owner,props);
  forwardClasses(owner,props);
  forward(owner,props,"style");
  const state = popupState(props);
  let timer, overTrigger = false, overCard = false;
  function stop() {
    if (timer!==undefined) clearTimeout(timer);
    timer = undefined;
  }
  function schedule(next) {
    stop();
    if (state.open()===next) return;
    const delay = next ? (props.openDelay??600) : (props.closeDelay??300);
    if (delay>2147483647) return;
    function fire() {
      timer = undefined;
      if (next || (!overTrigger && !overCard)) state.request(next,"hover");
    }
    if (delay>0) timer = setTimeout(fire,delay);
    else fire();
  }
  cleanup(stop);
  state.beforeClose = stop;
  prop(trigger,"__hint",action => {
    if (action==="enter") {
      overTrigger = true;
      schedule(true);
    } else if (action==="leave") {
      overTrigger = false;
      if (!overCard) schedule(false);
    }
  });
  content(trigger,props.trigger);
  insert(owner,trigger);
  return mountAnchored(owner,trigger,props,state,false,null,box => {
    cleanup(()=>{overCard=false;});
    prop(box,"__hint",action => {
      if (action==="enter") {
        overCard = true;
        if (state.open()) stop();
      } else if (action==="leave") {
        overCard = false;
        if (!overTrigger) schedule(false);
      }
    });
    content(box,bars.Provider({value:null,get children(){return props.children;}}));
  });
}

export function Popover(props) { return anchored(props,false); }
export function Menu(props) { return anchored(props,true); }
// On macOS the application menu belongs to the system bar (nsh-base/menu_bar.rs).
export function MenuBar(props={}) {
  // On macOS the application menu lives in the system bar. Keep a host
  // for explicit attributes without mounting a second set of menu items.
  const bar = root(props);
  forward(bar,props,"onLayout");
  if (!("accessibilityLabel" in props)) prop(bar,"accessibilityLabel","Menu bar");
  return bar;
}

export function MenuButton(props) {
  const bar = bars();
  const node = root(props,null,null,null,null,bar);
  prop(node,"role","button");
  let live = true;
  cleanup(() => { live = false; });
  prop(node,"onPress",() => {
    if (props.disabled || bar?.disabled()) return;
    // Each popup owns the ids it opened with, including after props change.
    const {rows,actions} = decodeMenu(props.items ?? [],true);
    if (!rows.length) return;
    publishMenu(JSON.stringify({rows}),tag => {
      if (live && tag > 0 && tag < actions.length) props.onSelect?.({id:actions[tag]});
    },1);
  });
  content(node,props.children);
  return node;
}
// A nested trigger has first refusal. Observe the same event without
// claiming the responder or overwriting the trigger's own handlers.
const menuHolds = new WeakSet();
function contextHold(owner,state,props) {
  let hold;
  const cancel = () => {
    if (hold) clearTimeout(hold.timer);
    hold = null;
  };
  cleanup(cancel);
  prop(owner,"onTouchStart",event => {
    cancel();
    if (event.pointerType==="mouse" || event.touches.length!==1 ||
        props.disabled || state.open() || menuHolds.has(event)) return;
    menuHolds.add(event);
    const point = {x:event.pageX,y:event.pageY};
    hold = {point,timer:setTimeout(() => {
      hold = null;
      if (state.open() || props.disabled) return;
      state.point = point;
      state.request(true,"longPress");
      if (!state.open()) state.point = null;
    },400)};
  });
  prop(owner,"onTouchMove",event => {
    if (hold && (event.pageX-hold.point.x)**2 + (event.pageY-hold.point.y)**2 > 100) cancel();
  });
  prop(owner,"onTouchEnd",cancel);
  prop(owner,"onTouchCancel",cancel);
}

export function ContextMenu(props) {
  const trigger = props.trigger;
  if (!trigger) return null;
  const owner = root(props), portal = element("region");
  forward(owner,props,"onLayout");
  insert(owner,trigger);
  // The trigger is outside a context menu. Clicking it while open
  // dismisses the menu without opening another one on the same press.
  insert(owner,portal);
  const state = popupState(props);
  state.context = true;
  contextHold(owner,state,props);
  function contextRequest(event) {
    if (props.disabled || state.open()) return;
    state.point = event.pointerType == null ? null : event.pagePosition;
    state.request(true,"contextMenu");
    if (!state.open()) state.point = null;
  }
  if ("disabled" in props) bindProp(trigger,"onContextMenu",() => props.disabled ? null : contextRequest);
  else prop(trigger,"onContextMenu",contextRequest);
  effect(() => { if (!state.open()) state.point = null; });
  mountMenu(portal,trigger,props,state);
  return owner;
}

function anchored(props,menu) {
  // Existing popover selectors identify the popup. Bind the other host
  // attributes to its anchor container, including while closed.
  const owner = menu ? root(props) : createView();
  if (menu) forward(owner,props,"onLayout");
  else {
    componentHost(owner,props,["testID"]);
    forwardClasses(owner,props);
    forward(owner,props,"style");
  }
  const state = popupState(props);
  const trigger = props.trigger;
  if (trigger) {
    bindProp(trigger,"accessibilityState",() => ({ expanded: state.open(), hasPopup: true }));
    prop(trigger,"onPress",() => state.request(!state.open(),"triggerPress"));
    insert(owner,trigger);
  }
  return menu ? mountMenu(owner,trigger,props,state) : mountAnchored(owner,trigger,props,state,false);
}

function mountMenu(owner,trigger,props,state) {
  if (!("presentation" in props)) return mountAnchored(owner,trigger,props,state,true);
  // Keep the trigger and open state across switches. Only the presentation
  // branch owns the transient panel, keyboard bindings and submenu path.
  cond(owner,() => props.presentation==="sheet",
    () => mountSheet(element("region"),props,state,true),
    () => mountAnchored(element("region"),trigger,props,state,true));
  return owner;
}

function mountAnchored(owner,trigger,props,state,menu,select,renderPanel) {
  const mounted = signal(false);
  cond(owner, () => state.open() || mounted(), () => {
    const box = element("popup");
    insert(owner,box);
    if (!menu && !select && !renderPanel) forward(box,props,"testID");
    popupAppearance(box,props,state,mounted);
    if (!menu) dismissOnEscape(state);
    const outside=() => state.cancel("pressOutside","closeOnPressOutside");
    prop(box,"__outside",outside);
    hostControl(box,{}, {onCancel:()=>state.cancel("cancel","closeOnEscape"),onPressOutside:outside});
    effect(() => {
      const point = state.point;
      popup(box,trigger ?? 0,props.anchor?.id ?? trigger ?? 0,
        sides.indexOf(props.placement ?? "bottom"),alignments.indexOf(props.align ?? (menu || select ? "start" : "center")),
        props.offset ?? 0,props.margin,!!select && props.cover !== false && select.value() != null,
        point?.x,point?.y);
    });
    let opened = false, level;
    if (state.context || "onOpen" in props || "onClose" in props || "onPosition" in props) {
      prop(box,"onLayout",({bounds}) => {
        if (!opened) {
          opened = true;
          if (state.context && !state.point) level.move(3);
          props.onOpen?.();
        }
        if (props.onPosition) props.onPosition({bounds,...popupInfo(box)});
      });
      cleanup(() => { if (opened) props.onClose?.(); });
    }
    if (renderPanel) renderPanel(box);
    else if (select) optionPanel(box,props,select);
    else if (menu) level = menuContent(box,props,state);
    else content(box,props.children);
  });
  return owner;
}

// Roles 12..18 match ops.Choice. Core maintains links in display order
// through keyed moves and disabled-state changes.
const menus = context(null);
// A cascade owns one set of key bindings. Pointer-opened levels leave
// navigation on the trigger until the pointer or keyboard enters them.
function menuContent(box,props,state,sheet=false) {
  const tree = {props, state, sheet, current:null, intent:null};
  const root = menuLevel(tree,box,state.open,null);
  tree.current = root;
  function stop() {
    if (tree.intent) clearTimeout(tree.intent.timer);
    tree.intent = null;
  }
  tree.stop = stop;
  cleanup(stop);
  tree.schedule = (node,delay,run) => {
    stop();
    tree.intent = {node,timer:setTimeout(() => {
      tree.intent = null;
      if (state.open()) run();
    },delay)};
  };
  const choose = () => tree.current.choose(false);
  const options = {when:"always",overFocused:true};
  keymap.bind({down:()=>tree.current.move(1),up:()=>tree.current.move(2),
    home:()=>tree.current.move(3),end:()=>tree.current.move(4),
    pageup:()=>tree.current.move(6),pagedown:()=>tree.current.move(7)}, {...options,repeat:true});
  tree.cancel = () => {
    let level = root;
    while (level.child?.open() && level.child.level) level = level.child.level;
    if (level.parent) level.parent.leave();
    else state.cancel("cancel","closeOnEscape");
  };
  keymap.bind({enter:choose,right:()=>tree.current.choose(true),
    left:()=>tree.current.parent?.leave(),escape:tree.cancel},options);
  tree.clear = bindPrefix((prefix,cycle) => tree.current.type(prefix,cycle),choose);
  state.beforeClose = reason => {
    stop();
    root.closeChild(reason);
  };
  cleanup(() => { state.beforeClose = null; });
  effect(() => {
    if (!state.open()) { stop(); tree.clear(); }
  });
  menuItems(root,props);
  return root;
}

function menuItems(level,props) {
  const port = element("scroll");
  if (level.tree.sheet) {
    level.covered = signal(false);
    bindProp(port,"style",() => ({flexShrink:1,minHeight:0,display:level.covered() ? "none" : "flex"}));
  } else prop(port,"style",{flexShrink:1,minHeight:0});
  insert(level.box,port);
  if (level.tree.sheet && level.parent) {
    const back = props.back;
    if (back) {
      prop(back,"__choice",13);
      prop(back,"onPress",level.parent.leave);
      level.actions.set(back,level.parent.leave);
      insert(port,back);
    }
  }
  content(port,menus.Provider({value:level,get children() { return props.children; }}));
}

function menuLevel(tree,box,open,parent) {
  prop(box,"__choice",12);
  let active = 0;
  const actions = new Map(), branches = new Map();
  function focus() {
    tree.stop();
    if (tree.current !== level) {
      tree.clear();
      tree.current = level;
    }
  }
  function closeChild(reason,except) {
    const child = level.child;
    if (child && child !== except && child.open()) child.request(false,reason);
  }
  function move(command,id) {
    if (!open()) return;
    focus();
    active = menuMove(box,active,command,id ?? 0);
    if (command !== 5) closeChild("focus",branches.get(active));
  }
  function type(prefix,cycle) {
    if (!open()) return;
    focus();
    active = menuTypeahead(box,active,prefix,cycle);
    closeChild("focus",branches.get(active));
  }
  function choose(right) {
    if (!open()) return;
    move(0);
    const branch = branches.get(active);
    if (branch) branch.enter(true);
    else if (!right) actions.get(active)?.();
  }
  function hover(node,entered) {
    if (tree.sheet) return;
    if (!entered) {
      if (tree.intent?.node === node) tree.stop();
      return;
    }
    move(5,node);
    const branch = branches.get(node);
    if (branch && !branch.open()) tree.schedule(node,120,() => branch.enter(false,"hover"));
    else if (!branch && level.child?.open()) tree.schedule(null,300,() => closeChild("hover"));
  }
  const level = {tree,box,open,parent,actions,branches,closeChild,move,type,choose,hover,child:null};
  return level;
}

export function Submenu(props) {
  const menu = menus();
  const trigger = props.trigger ?? createView();
  componentHost(trigger,props,["accessibilityState"]);
  forwardClasses(trigger,props);
  forward(trigger,props,"style");
  if (!menu) return trigger;
  const {tree} = menu;
  const own = signal(false), mounted = signal(false);
  const open = () => menu.open() && !props.disabled && (props.open ?? own());
  let focusFirst = false;
  function request(next,reason) {
    if (next === open() || props.disabled) return;
    batch(() => {
      if (!next) branch.level?.closeChild(reason);
      props.onOpenChange?.({open:next,reason});
      if (props.open == null) own.set(next);
    });
  }
  function first() {
    if (!focusFirst || !open() || !branch.level) return;
    focusFirst = false;
    branch.level.move(3);
  }
  function enter(keyboard,reason = "triggerPress") {
    if (props.disabled || !menu.open()) return;
    menu.move(5,trigger);
    menu.closeChild(reason,branch);
    // A newly mounted level acquires its navigation links at commit.
    // A level already shown by hover can be entered immediately.
    const shown = open();
    focusFirst = keyboard;
    if (shown) first();
    else {
      request(true,reason);
      if (!open()) focusFirst = false;
    }
  }
  function leave() {
    request(false,"cancel");
    if (!open()) menu.move(5,trigger);
  }
  const branch = {open,request,enter,leave,level:null};
  menu.branches.set(trigger,branch);
  cleanup(() => {
    if (tree.intent?.node === trigger) tree.stop();
    menu.branches.delete(trigger);
  });
  prop(trigger,"__choice",13);
  forward(trigger,props,"disabled");
  bindProp(trigger,"accessibilityState",() => ({expanded:open(),hasPopup:true}));
  prop(trigger,"onPress",() => enter(false));
  prop(trigger,"__menuHover",entered => menu.hover(trigger,entered));
  cond(menu.box,() => open() || mounted(),() => {
    const box = tree.sheet ? createView() : element("popup");
    insert(menu.box,box);
    if (tree.sheet) {
      menu.covered.set(true);
      prop(box,"style",{flexShrink:1,minHeight:0});
    } else {
      popupAppearance(box,tree.props,{open},mounted);
      effect(() => popup(box,trigger,trigger,3,0,props.offset ?? 0,tree.props.margin,false));
    }
    const child = menuLevel(tree,box,open,branch);
    branch.level = child;
    menu.child = branch;
    if (tree.sheet) tree.current = child;
    prop(box,"onLayout",first);
    cleanup(() => {
      if (tree.current === child) { tree.current = menu; tree.clear(); }
      if (menu.child === branch) {
        menu.child = null;
        if (tree.sheet) menu.covered.set(false);
      }
      branch.level = null;
    });
    menuItems(child,props);
  });
  return trigger;
}

export function MenuItem(props) {
  const menu = menus();
  const classes = value => project(project(project(value,"data-destructive:",props.destructive),
    "checked:",props.checked),"disabled:",props.disabled);
  const node = root(props, () => classes(__nsh_classes(props)),
    "checkedStyle" in props ? () => props.checked ? {...flattenStyle(props.style),...flattenStyle(props.checkedStyle)} : props.style : null);
  bindProp(node,"__choice",() => {
    if (props.role === "menuitemradio") return props.checked ? 17 : 16;
    if (props.checked != null || props.role === "menuitemcheckbox") return props.checked ? 15 : 14;
    return 13;
  });
  const select = () => {
    if (props.disabled || (menu && !menu.open())) return;
    batch(() => {
      props.onSelect?.();
      if (props.closeOnSelect !== false) menu?.tree.state.request(false,"select");
    });
  };
  prop(node,"onPress",select);
  if (menu) {
    menu.actions.set(node,select);
    cleanup(() => menu.actions.delete(node));
    prop(node,"__menuHover",entered => menu.hover(node,entered));
  }
  const indicator = props.indicator;
  if (indicator != null && indicator !== false) {
    const mark = part(node,()=>classes(props.indicatorClass),()=>props.indicatorStyle);
    placeSlot(mark,indicator);
  }
  content(node,props.children);
  return node;
}

export function MenuSeparator(props) {
  const node = root(props);
  prop(node,"__choice",18);
  content(node,props.children);
  return node;
}

// Share one listener per target without taking over the application's onScroll.
const scrollObservers = new Map();
function watchScroll(id, listener) {
  let group = scrollObservers.get(id);
  if (!group) {
    group = {listeners:new Set()};
    scrollObservers.set(id,group);
  }
  group.listeners.add(listener);
  prop(id,"__scrollObserver",(x,y,w,h,cw,ch) => {
    for (const update of group.listeners) update(x,y,w,h,cw,ch);
  });
  cleanup(() => {
    group.listeners.delete(listener);
    if (!group.listeners.size) {
      scrollObservers.delete(id);
      prop(id,"__scrollObserver",undefined);
    }
  });
}

// Mirror nsh-base ViewScrollbar. Only a matching look replaces the
// native indicator. The viewport is fixed while its document scrolls.
const appScrollbars = signal(null);
Scrollbar.setTheme = theme => { appScrollbars.set(theme ?? null); };
function mountScrollbar(node, props = {}, input = false) {
  const config = computed(() => {
    const setting = props.scrollbar;
    if (setting === false || (input && !props.multiline)) return setting === false ? false : null;
    const theme = setting && typeof setting === "object" ? setting : appScrollbars();
    if (!theme) return null;
    const axis = !input && props.horizontal ? "horizontal" : "vertical";
    const look = theme[axis];
    return look ? {axis,look,theme} : null;
  });
  bindProp(node,"scrollbar",() => config() === null);
  each(node,() => config() ? [config()] : [], bar => bar,({axis,look,theme}) => {
    const layer = element("viewport");
    prop(layer,"style",{pointerEvents:"box-none"});
    let scroll;
    prop(node,"ref",ref => { scroll = ref; },"scroll");
    insert(layer,Scrollbar({...look,axis,scroll,mode:theme.mode,motion:theme.motion,
      minThumbLength:theme.minThumbLength}));
    return layer;
  });
}
scrollbars(mountScrollbar);

export function Scrollbar(props) {
  const horizontal = () => props.axis === "horizontal";
  const rail = signal(0), range = signal(0), fraction = signal(1), offset = signal(0);
  const length = () => Math.min(rail(), Math.max(props.minThumbLength ?? 48,rail()*fraction()));
  const travel = () => rail() - length();
  const position = () => range() ? offset() * travel() / range() : 0;
  const active = signal(false), over = signal(false), dragging = signal(false);
  const visible = () => range() > 0 && (props.mode === "always" || active() || over() || dragging());
  const fade = createAnimatedValue(0);
  let timer, deadline, drag;
  function idle() {
    const left = deadline - performance.now();
    if (left > 0) timer = setTimeout(idle,left);
    else { timer = undefined; active.set(false); }
  }
  function show() {
    if (props.mode === "always") return;
    const delay = props.motion?.idle ?? 2000;
    deadline = performance.now() + delay;
    active.set(true);
    if (timer === undefined) timer = setTimeout(idle,delay);
  }
  cleanup(() => clearTimeout(timer));
  effect(() => {
    const target = props.scroll, alongX = horizontal();
    let last;
    range.set(0);
    if (!target) return;
    watchScroll(target.id,(x,y,w,h,cw,ch) => {
      const view = alongX ? w : h, size = alongX ? cw : ch, value = alongX ? x : y;
      batch(() => {
        if (last !== undefined && value !== last) show();
        last = value;
        range.set(Math.max(0,size-view));
        fraction.set(size > 0 ? view/size : 1);
        offset.set(value);
      });
    });
  });
  effect(() => {
    const shown = visible(), to = shown ? 1 : 0;
    const duration = shown ? props.motion?.enter : props.motion?.exit;
    if (duration > 0 && !reduceMotion() && props.mode !== "always")
      fade.timing(to,{duration,easing:shown ? "linear" : "easeIn"});
    else fade.set(to);
  });
  const takes = () => range() > 0 && (props.mode === "hover" || visible());
  const node = root(props,() => "group " + __nsh_classes(props),() => ({overflow:"hidden",...flattenStyle(props.style),
    pointerEvents:takes() ? "auto" : "none"
  }));
  const width = signal(0), overThumb = signal(false);
  prop(node,"onLayout",e => {
    const size = e.bounds.size;
    width.set(horizontal() ? size.height : size.width);
    props.onLayout?.(e);
  });
  prop(node,"__hint",action => {
    if (action === "enter") over.set(true);
    if (action === "leave") { show(); over.set(false); }
  });
  const inner = () => takes() ? "box-none" : "none";
  const track = part(node,null,() => ({flex:1,pointerEvents:inner()}));
  let origin = 0;
  prop(track,"onLayout",e => {
    origin = horizontal() ? e.bounds.origin.x : e.bounds.origin.y;
    rail.set(horizontal() ? e.bounds.size.width : e.bounds.size.height);
  });
  const holder = part(track,null,() => ({position:"absolute",pointerEvents:inner(),
    ...(horizontal() ? {top:0,bottom:0,left:position(),width:length()}
                     : {left:0,right:0,top:position(),height:length()})}));
  const thumb = part(holder,() => props.thumbClass,() => {
    const entrance = props.mode === "hover" && overThumb() ? props.motion?.thumbHoverEntrance : props.motion?.entrance;
    const style = {flex:1,...props.thumbStyle,pointerEvents:takes() ? "auto" : "none",opacity:fade};
    if (entrance === "slideAndFade") {
      const slide = fade.interpolate({inputRange:[0,1],outputRange:[width(),0]});
      style.transform = [horizontal() ? {translateY:slide} : {translateX:slide}];
    }
    return style;
  });
  prop(thumb,"onMouseEnter",() => overThumb.set(true));
  prop(thumb,"onMouseLeave",() => overThumb.set(false));
  function seek(at) {
    if (!(travel() > 0)) return;
    const value = Math.max(0,Math.min(1,at/travel())) * range();
    props.scroll?.scrollTo(horizontal() ? {x:value,animated:false} : {y:value,animated:false});
  }
  const page = e => horizontal() ? e.pageX : e.pageY;
  // A track press centers the thumb. Grabbing the thumb instead keeps
  // its grab offset, including when the pointer starts near an end.
  prop(thumb,"onTouchStart",e => {
    e.stopPropagation();
    if (!takes()) return;
    drag = position() - page(e);
    dragging.set(true);
  });
  prop(node,"onTouchStart",e => {
    if (!takes()) return;
    e.stopPropagation();
    const at = (horizontal() ? e.locationX : e.locationY) - origin;
    const start = Math.max(0,Math.min(travel(),at - length()/2));
    seek(start);
    drag = start - page(e);
    dragging.set(true);
  });
  prop(node,"onTouchMove",e => {
    if (drag !== undefined) { e.stopPropagation(); seek(page(e) + drag); }
  });
  function finish() {
    drag = undefined;
    show();
    dragging.set(false);
  }
  prop(node,"onTouchEnd",finish);
  prop(node,"onTouchCancel",finish);
  return node;
}

// Navigation keeps a distinct identity for every push, even for equal routes.
const navEntries = new WeakMap();
export function createNavStack(routes) {
  if (!Array.isArray(routes)) throw TypeError("createNavStack expects an array");
  let next = 0;
  const fresh = route => ({key:++next,route});
  const entries = signal(routes.map(fresh));
  const state = {
    routes:computed(() => entries().map(item => item.route)),
    push(route) { entries.update(items => items.concat(fresh(route))); },
    pop(count=1) {
      const n = Math.trunc(Math.max(0,Number(count)) || 0);
      entries.update(items => items.length <= 1 || !n ? items : items.slice(0,Math.max(1,items.length-n)));
    },
    popToRoot() { state.pop(Infinity); },
    replace(route) { entries.update(items => items.slice(0,-1).concat(fresh(route))); },
    remove(route) {
      const items = untracked(entries);
      const index = items.findLastIndex(item => item.route === route);
      if (index >= 0) entries.set(items.slice(0,index).concat(items.slice(index+1)));
    },
    setRoutes(routes) {
      const pool = new Map();
      for (const item of untracked(entries)) {
        let matches = pool.get(item.route);
        if (!matches) pool.set(item.route,matches = []);
        matches.push(item);
      }
      entries.set(routes.map(route => pool.get(route)?.shift() ?? fresh(route)));
    }
  };
  navEntries.set(state,entries);
  return state;
}

// Controls with additional platform events use one sparse binding. Resolve
// handler getters only for the event being delivered, in the owning scope.
function hostControl(node, fields, events) {
  prop(node,"__host",function(name, payload) {
    if (Object.hasOwn(events,name)) {
      const fn = events[name];
      if (arguments.length === 1) return typeof fn === "function";
      if (typeof fn !== "function") return false;
      untracked(() => fn(payload));
      return true;
    }
    if (arguments.length === 1 && Object.hasOwn(fields,name)) return fields[name] ?? null;
  });
}

const dismissPage = context(null);
export function NavStack(props) {
  const node = root(props,null,() => {
    const style = flattenStyle(props.style);
    return style?.height != null ? style : {flex:1,...style};
  });
  const entries = () => navEntries.get(props.state)();
  each(node,entries,item => item.key,(item,index) => {
    const page = createView();
    bindProp(page,"style",() => ({flex:1,display:index() === entries().length-1 ? "flex" : "none"}));
    const entry = item();
    const dismiss = () => {
      const state = navEntries.get(props.state);
      state.update(items => items.filter(current => current.key !== entry.key));
    };
    content(page,dismissPage.Provider({value:{dismiss,entry},get children() { return props.children(entry.route,index); }}));
    return page;
  },true);
  let previous;
  effect(() => {
    const current = entries().at(-1);
    const from = previous;
    previous = current;
    if (!current || current === from) return;
    const pop = !!from && from.key > current.key;
    const shader = (pop ? from : current).shader;
    if (shader) untracked(()=>navigationShader(node,shader,false,!from || reduceMotion() ? null : pop));
  });
  if ("onChange" in props) {
    let mounted = false;
    effect(() => {
      const routes = props.state.routes();
      if (mounted) untracked(() => props.onChange?.({routes}));
      mounted = true;
    });
  }
  return node;
}

const pageDefaults = {
  title:"", headerVisible:true,headerLargeTitle:false,headerTransparent:false,headerShadowVisible:true,
  headerTitleAlign:"left",headerBackgroundOnScroll:false,headerBackVisible:true,headerBackTitle:null,
  popOnSwipe:true,popOnBack:true,animation:"default",
};
function headerColors(props) {
  const colors = {};
  for (const cls of (props.headerClass ?? "").split(/\s+/)) {
    const match = /^(bg|text|tint)-\[(#[a-f\d]{6}(?:[a-f\d]{2})?)\]$/i.exec(cls);
    const token = match ?? /^(bg|text|tint)-([a-z][\w-]*)$/i.exec(cls);
    if (!token) continue;
    const value = match ? match[2] : themeToken(token[2]);
    if (typeof value === "string" && value.startsWith("#"))
      colors[{bg:"backgroundColor",text:"color",tint:"tintColor"}[token[1]]] = value;
  }
  Object.assign(colors,props.headerStyle);
  return ["backgroundColor","color","tintColor"].filter(k => colors[k] != null)
    .map(k => k+"="+colors[k].replace(/^(#[0-9a-f]{6})$/i,"$1ff")).join(" ");
}

export function NavPage(props) {
  const slots = ["headerLeft","headerTitle","headerRight"].filter(key => key in props);
  const split = slots.length || "header" in props;
  const node = root(props,null,() => split ? {flex:1} : {flex:1,...flattenStyle(props.style)});
  forward(node, props, "statusBar");
  const page = dismissPage();
  const dismiss = page?.dismiss;
  if (page && "transitionShader" in props) effect(()=>{page.entry.shader = props.transitionShader;});
  const options = computed(() => {
    const result = {};
    for (const name in pageDefaults) result[name] = props[name] ?? pageDefaults[name];
    if (result.animation === "slide") result.animation = "default";
    return result;
  });
  const fields = Object.create(null);
  for (const name in pageDefaults) Object.defineProperty(fields,name,{get:() => options()[name]});
  Object.defineProperty(fields,"headerStyle",{get:() => headerColors(props)});
  const area = screenInsets(node,true);
  hostControl(node,fields,{
    onInsets:area.onInsets,
    get onBackPress() { return props.onBackPress; },
    get onTransitionStart() { return props.onTransitionStart; },
    get onTransitionEnd() { return props.onTransitionEnd; },
    get onGestureCancel() { return props.onGestureCancel; },
    onDismiss(event) {
      const notify = props.onDismiss;
      dismiss?.();
      notify?.(event);
    },
  });
  if ("header" in props) content(node,() => props.header);
  // Slot nodes belong to the page and retain their reactive owners. The
  // desktop header occupies its own row outside the content coordinate space.
  if (slots.length) {
    const bar = part(node,() => props.headerClass,() => ({flexDirection:"row",justifyContent:"space-between",...props.headerStyle}));
    for (const key of slots) content(bar,() => props[key]);
  }
  if (split) {
    const body = createView();
    bindProp(body,"style",() => ({flex:1,...flattenStyle(props.style)}));
    area.render(() => content(body,props.children));
    insert(node,body);
  } else area.render(() => content(node,props.children));
  return node;
}

function columnWidth(width,fallback) {
  const valid = n => Number.isFinite(n) && n > 0;
  const max = valid(width?.max) ? width.max : Infinity;
  const min = Math.min(max,valid(width?.min) ? width.min : 0);
  const ideal = typeof width === "number" ? width : width?.ideal;
  const size = Math.min(max,Math.max(min,valid(ideal) ? ideal : fallback));
  return {size,min:min || Math.min(size,100),max};
}

export function SplitView(props) {
  const compact = () => windowSize().width < 600;
  const columns = "content" in props ? ["sidebar","content","detail"] : ["sidebar","detail"];
  const first = () => props.columnVisibility === "detailOnly" ? "detail" :
    props.columnVisibility === "doubleColumn" && columns.length === 3 ? "content" : "sidebar";
  const group = Object.getOwnPropertyDescriptors(props);
  group.children = {get() {
    return columns.map(key => {
      const bounds = computed(() => key === "detail" || compact() ? {} :
        columnWidth(props[key+"Width"],key === "sidebar" ? 200 : 320));
      return ResizablePanel({
        get visible() { return compact() ? first() === key : columns.indexOf(key) >= columns.indexOf(first()); },
        get size() { return bounds().size; },
        get minSize() { return bounds().min; },
        get maxSize() { return bounds().max; },
        get children() { return props[key]; }
      });
    });
  }};
  return ResizablePanelGroup(Object.defineProperties({},group));
}
