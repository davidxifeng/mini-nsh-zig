import { carouselLayout } from "nsh:rt";

const carousels = context(null);
const carouselNear = (a,b) => Math.abs(a-b)<=0.5;

function carouselFirst(snaps,i) {
  while (i>0 && carouselNear(snaps[i-1],snaps[i])) --i;
  return i;
}

export function Carousel(props) {
  const horizontal = props.axis!=="vertical", looping = !!props.looping;
  const host = Object.getOwnPropertyDescriptors(props);
  for (const key of ["onFocus","onBlur","onFocusIn","onFocusOut"]) delete host[key];
  const node = root(Object.defineProperties({},host));
  prop(node,"role","region");
  prop(node,"focusable",true);
  prop(node,"onFocusIn",()=>props.onFocus?.());
  prop(node,"onFocusOut",()=>props.onBlur?.());

  const parts = new Map(), count = signal(0), layout = signal(0), focused = signal(0);
  const own = signal(props.defaultIndex??0), track = signal(null);
  const shown = computed(()=>Math.max(0,Math.min(count()-1,props.index??own())));
  const offset = looping && createAnimatedValue(0);
  const period = looping && createAnimatedValue(1e7);
  let wrap = 0;
  function changed() { layout.update(n=>n+1); }
  function register(id) {
    const shift = looping && createAnimatedValue(1e6);
    parts.set(id,shift);
    count.set(parts.size);
    cleanup(()=>{
      parts.delete(id);
      count.set(parts.size);
    });
    prop(id,"__choice",37);
    prop(id,"onLayout",changed);
    if (!looping) return;
    // The native timeline evaluates this graph on each scroll. The same
    // slide and its accessibility subtree cross both seams.
    const y = offset.add(shift);
    return y.sub(y.mod(period));
  }
  function go(index,direction=0) {
    if (index==null || index<0 || index>=count() || index===shown()) return;
    wrap = direction;
    if (props.index==null) own.set(index);
    props.onChange?.({index});
  }
  function step(direction) {
    const n = count(), from = shown();
    const snaps = track()?.snaps;
    for (let distance=1;distance<n;distance++) {
      let i = from+direction*distance;
      if (!looping && (i<0 || i>=n)) return;
      i = (i+n)%n;
      if (snaps?.length!==n) return i;
      if (!carouselNear(snaps[i],snaps[from])) return carouselFirst(snaps,i);
    }
  }
  function move(dir) {
    if (horizontal && track()?.reverse) dir = -dir;
    go(step(dir),dir);
  }
  function keepFocus(id,disabled) {
    const enter = ()=>focused.set(id);
    const leave = ()=>{ if (focused.peek()===id) focused.set(0); };
    prop(id,"onFocus",enter);
    prop(id,"onBlur",leave);
    cleanup(leave);
    if (disabled) effect(()=>{
      if (disabled() && focused.peek()===id) prop(node,"__focus",true);
    });
  }
  keepFocus(node);
  cond(node,focused,()=>{
    const previous = ()=>move(-1), next = ()=>move(1);
    keymap.bind(horizontal?{left:previous,right:next}:{up:previous,down:next},{repeat:true});
    keymap.bind({home:()=>go(0),end:()=>go(carouselFirst(track()?.snaps??[],count()-1))});
  },null,true);
  const value = {horizontal,looping,parts,count,layout,changed,shown,track,offset,period,
    register,go,step,keepFocus,props,takeWrap(){ const d=wrap; wrap=0; return d; }};
  content(node,carousels.Provider({value,get children(){return props.children;}}));
  return node;
}

function carouselScroll(node,c) {
  const {horizontal,looping,track,parts,props} = c;
  const axis = horizontal?"x":"y";
  let ref, placed, dragging = false, flight, table;
  const superseded = new Set();
  const released = signal(0);
  prop(node,"ref",value=>{ref=value;},"scroll");
  prop(node,"__choice",38);
  prop(node,"onLayout",c.changed);
  prop(node,"disableIntervalMomentum",true);
  if (looping) prop(node,"scrollValue",c.offset);
  // All onLayout callbacks in a publication share one reactive batch.
  // Read the finished tree once, including reordered keyed children.
  effect(()=>{
    c.layout();
    const n = c.count();
    if (!n) {
      track.set(null);
      placed = undefined;
      prop(node,"snapToOffsets",[]);
      return;
    }
    if (table?.length!==(n+1)*3) table = new Float64Array((n+1)*3);
    if (!carouselLayout(node,looping,table.buffer)) return;
    const [first,period,runway] = table;
    if (looping && +c.period!==(period||1e7)) c.period.set(period||1e7);
    const snaps = [];
    for (let i=3;i<table.length;i+=3) {
      const shift = parts.get(table[i]);
      if (shift && +shift!==table[i+2]) shift.set(table[i+2]);
      snaps.push(table[i+1]);
    }
    const ready = first+0.5>=period, last = track.peek();
    // A move can change the shifts above while leaving all stops intact.
    if (last?.period!==period || snaps.length!==last.snaps.length ||
        snaps.some((s,i)=>s!==last.snaps[i])) {
      const offsets = [];
      for (let k=0;k<(period?3:1);k++) for (const s of snaps) offsets.push(s+k*period);
      offsets.sort((a,b)=>a-b);
      prop(node,"snapToOffsets",offsets.filter((s,i)=>!i || !carouselNear(s,offsets[i-1])));
    } else if (last.ready===ready && last.runway===runway) return;
    track.set({snaps,period,runway,ready,reverse:snaps[0]>snaps[n-1]});
  });
  function send(target,animated) {
    if (flight!=null && !carouselNear(flight,target)) superseded.add(flight);
    flight = target;
    ref.scrollTo({[axis]:target,animated});
  }
  effect(()=>{
    const t = track(), i = c.shown();
    released();
    if (dragging || !ref || !t?.ready || i>=t.snaps.length) return;
    const {snaps,period,reverse} = t;
    const from = placed, dir = c.takeWrap();
    placed = i;
    const animate = from!=null && from!==i && !untracked(reduceMotion);
    let target = snaps[i]+period;
    if (period && animate) {
      const last = carouselFirst(snaps,snaps.length-1);
      const sign = reverse?-1:1;
      if (from===0 && i===last && (snaps.length>2 || dir<0)) target -= sign*period;
      if (from===last && i===0 && (snaps.length>2 || dir>0)) target += sign*period;
    }
    send(target,animate);
  });
  prop(node,"onScrollDragStart",()=>{
    flight = undefined;
    superseded.clear();
    if (dragging) return;
    dragging = true;
    props.onDragStart?.();
  });
  prop(node,"onScrollEnd",({offset})=>{
    const x = offset[axis];
    const sent = flight!=null && carouselNear(flight,x);
    if (!sent) for (const prior of superseded) if (carouselNear(prior,x)) return;
    flight = undefined;
    superseded.clear();
    if (dragging) {
      dragging = false;
      props.onDragEnd?.();
    }
    const t = track();
    if (!t?.ready) return;
    const {snaps,period} = t;
    let index = 0, nearest = Infinity;
    for (let k=0;k<(period?3:1);k++) {
      for (let i=0;i<snaps.length;i++) {
        const at = snaps[i]+k*period;
        if (Math.abs(at-x)<Math.abs(nearest-x)) {
          index = i;
          nearest = at;
        }
      }
    }
    index = carouselFirst(snaps,index);
    const middle = snaps[index]+period;
    if (!carouselNear(x,nearest)) send(nearest,!reduceMotion());
    else if (!carouselNear(nearest,middle)) send(middle,false);
    // A programmatic rest can belong to several slides at the last
    // stop. Keep the one requested by the app.
    if (sent) return;
    placed = index;
    if (index!==c.shown()) batch(()=>{
      c.go(index);
      // JS handlers answer synchronously. Re-read their index even
      // when they kept it unchanged, to spring back to the kept slide.
      released.update(n=>n+1);
    });
  });
  cleanup(()=>track.set(null));
}

export function CarouselContent(props) {
  const c = carousels(), node = element("scroll");
  forwardClasses(node,props);
  for (const k of ["style","testID"]) forward(node,props,k);
  prop(node,"horizontal",c?.horizontal??true);
  prop(node,"scrollbar",false);
  if (c) carouselScroll(node,c);
  function runway() {
    if (!c?.looping) return;
    const box = createView();
    prop(box,"accessibilityElementsHidden",true);
    bindProp(box,"style",()=>{
      const len = c.track()?.runway;
      return len ? {pointerEvents:"none",flexShrink:0,[c.horizontal?"width":"height"]:len} : {display:"none"};
    });
    insert(node,box);
  }
  runway();
  const getter = Object.getOwnPropertyDescriptor(props,"children")?.get;
  const slides = getter ? getter.call(props,node) : props.children;
  if (slides!==node) content(node,slides);
  runway();
  return node;
}

export function CarouselItem(props) {
  const c = carousels();
  const host = Object.getOwnPropertyDescriptors(props);
  if (c?.looping) delete host.style;
  const node = root(Object.defineProperties({},host));
  prop(node,"role","group");
  if (c) {
    const translation = c.register(node);
    if (translation) {
      const transform = [{[c.horizontal?"translateX":"translateY"]:translation}];
      bindProp(node,"style",()=>({...flattenStyle(props.style),transform}));
    }
  }
  content(node,props.children);
  return node;
}

function carouselButton(props,dir) {
  const c = carousels(), dot = !dir;
  const target = ()=>dot?props.index:c?.step(dir);
  const disabled = computed(()=>{
    const i = target();
    return !c || i==null || i<0 || i>=c.count();
  });
  const selected = ()=>!!c && props.index===c.shown();
  const node = root(props,null,null,dot?()=>({selected:selected()}):null);
  if (dot) prop(node,"__choice",40);
  prop(node,"role","button");
  prop(node,"focusable",true);
  bindProp(node,"disabled",disabled);
  if (c) {
    c.keepFocus(node,disabled);
    prop(node,"onPress",()=>{ if (!disabled()) c.go(target(),dir); });
  }
  content(node,props.children);
  return node;
}
export function CarouselNext(props) { return carouselButton(props,1); }
export function CarouselPrevious(props) { return carouselButton(props,-1); }
export function CarouselPaginationItem(props) { return carouselButton(props,0); }
export function CarouselPagination(props) {
  const node = root(props);
  prop(node,"role","group");
  prop(node,"__choice",39);
  if ("indicatorClass" in props || "indicatorStyle" in props) {
    const indicator = createView();
    prop(indicator,"__choice",6);
    prop(indicator,"accessibilityElementsHidden",true);
    if ("indicatorClass" in props) bindProp(indicator,"class",()=>props.indicatorClass);
    bindProp(indicator,"style",()=>({...flattenStyle(props.indicatorStyle),pointerEvents:"none"}));
    insert(node,indicator);
  }
  content(node,props.children);
  return node;
}
