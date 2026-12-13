// A group asks for factories so avatars beyond its limit start no
// requests, timers or effects. The visible entries own their image nodes.
const avatarFactories = context(false);

function initials(name) {
  const [first, second] = (name ?? "").trim().split(/\s+/,2);
  if (!first) return "";
  const [a,b] = first;
  const suffix = second ? second[Symbol.iterator]().next().value :
    a.toLowerCase() === a.toUpperCase() ? "" : b ?? "";
  return (a + suffix).toUpperCase();
}

export function Avatar(props) {
  return avatarFactories() ? () => untracked(() => pictureAvatar(props)) : pictureAvatar(props);
}

function pictureAvatar(props) {
  const node = root(props);
  const label = () => props.accessibilityLabel ?? props.name;
  prop(node,"role","image");
  bindProp(node,"accessible",() => !!label());
  bindProp(node,"accessibilityLabel",() => label() || undefined);
  bindProp(node,"accessibilityElementsHidden",() => !label());
  const source = computed(() => props.src || null);
  const status = signal("idle"), waited = signal(true);
  function report(next) {
    if (status.peek() === next) return;
    status.set(next);
    props.onStatusChange?.({status:next});
  }
  effect(() => {
    const src = source();
    untracked(() => report(src ? "loading" : "idle"));
  });
  let timer;
  cleanup(() => clearTimeout(timer));
  effect(() => {
    const src = source(), delay = props.fallbackDelay;
    const waiting = !!src && status() === "loading" && delay > 0;
    clearTimeout(timer);
    waited.set(!waiting);
    if (waiting && delay <= 2147483647)
      timer = setTimeout(() => waited.set(true),delay);
  });
  cond(node,() => status() !== "loaded" && waited(),() => {
    const box = createView();
    prop(box,"accessibilityElementsHidden",true);
    bindProp(box,"class",() => props.fallbackClass ?? "");
    bindProp(box,"style",() => ({width:"100%",height:"100%",...flattenStyle(props.fallbackStyle)}));
    const fallback = props.fallback;
    if (fallback == null) {
      const text = createText("");
      bindText(text,() => initials(props.name));
      insert(box,text);
    } else content(box,fallback);
    return box;
  });
  // Replacing the source disposes the previous owner and its handlers.
  // Only the decoder belonging to the new node may publish its phases.
  each(node,() => source() ? [source()] : [],src => src,src => {
    const image = element("image");
    prop(image,"accessibilityElementsHidden",true);
    prop(image,"onLoadStart",() => report("loading"));
    prop(image,"onLoad",() => report("loaded"));
    prop(image,"onError",() => report("error"));
    bindProp(image,"class",() => props.imageClass ?? "");
    bindProp(image,"style",() => ({
      position:"absolute",left:0,top:0,right:0,bottom:0,
      opacity:/(^|\s)opacity-/.test(props.imageClass ?? "") ? undefined : status()==="loaded" ? 1 : 0,
      ...flattenStyle(props.imageStyle)
    }));
    prop(image,"src",src);
    return image;
  });
  content(node,props.children);
  return node;
}

export function AvatarGroup(props) {
  const node = root(props);
  prop(node,"role","group");
  const children = avatarFactories.Provider({value:true,get children(){return props.children;}});
  const entries = [children].flat(Infinity).filter(child => child != null && typeof child !== "boolean");
  const shown = () => Math.min(entries.length,Math.max(0,Math.floor(props.limit ?? 3)));
  each(node,() => entries.slice(0,shown()),entry => entry,
    entry => typeof entry === "function" ? entry() : entry);
  if ("overflow" in props) cond(node,() => (props.total ?? entries.length) > shown(),() => {
    const overflow = props.overflow;
    if (overflow == null) return null;
    const box = createView();
    bindProp(box,"accessible",() => props.overflowAccessibilityLabel != null);
    bindProp(box,"accessibilityLabel",() => props.overflowAccessibilityLabel);
    bindProp(box,"class",() => props.overflowClass ?? "");
    bindProp(box,"style",() => props.overflowStyle);
    content(box,overflow);
    return box;
  });
  return node;
}
