function toastMs(ms, fallback) {
  return Number.isFinite(ms) && ms>=0 && ms<18446744073709551616*1000 ? ms : fallback;
}
function toastEntry(entry) {
  return {id:entry.id,value:JSON.parse(entry.json),status:entry.status};
}

// Snapshot JSON only on API boundaries. The app owns the timer. An
// advance never decodes live values or starts a per-notification task.
export class ToastManager {
  #items = new Map();
  #duration;
  #exit;
  #active = 0;
  constructor(motion) {
    this.#duration = toastMs(motion?.duration,400);
    this.#exit = toastMs(motion?.exitDuration,200);
  }
  dispose() { this.#items.clear(); }
  push(id,value,options) {
    if (typeof id!=="string") throw TypeError("expected toast id");
    const json = JSON.stringify(value);
    if (json===undefined) throw TypeError("expected toast JSON value");
    const old = this.#items.get(id);
    const timeout = toastMs(options?.timeout,Infinity);
    if (old) this.#items.delete(id);
    if (!old || old.status==="ending") ++this.#active;
    this.#items.set(id,{id,json,status:"starting",timeout,at:performance.now()});
    return old ? JSON.parse(old.json) : null;
  }
  #end(entry,now) {
    if (!entry || entry.status==="ending") return false;
    entry.at = now;
    entry.status = "ending";
    --this.#active;
    return true;
  }
  dismiss(id) { return this.#end(this.#items.get(id),performance.now()); }
  dismissAll() {
    const now = performance.now(), result = [];
    for (const e of this.#items.values()) if (this.#end(e,now)) result.push(e.id);
    return result;
  }
  advance(paused) {
    const presented = [], ending = [], removed = [];
    const now = performance.now();
    for (const e of this.#items.values()) {
      const elapsed = Math.max(0,now-e.at);
      if (e.status==="starting") {
        if (elapsed<this.#duration) continue;
        e.at = now;
        e.status = "present";
        presented.push(e.id);
      } else if (e.status==="present") {
        e.at = now;
        if (paused || (e.timeout-=elapsed)>0) continue;
        this.#end(e,now);
        ending.push(e.id);
      }
      if (e.status==="ending" && now-e.at>=this.#exit) {
        removed.push(toastEntry(e));
        this.#items.delete(e.id);
      }
    }
    return {changed:!!(presented.length || ending.length || removed.length),presented,ending,removed};
  }
  entries() { return Array.from(this.#items.values(),toastEntry); }
  visible(limit) {
    if (!Number.isInteger(limit) || limit<0) throw RangeError("expected a nonnegative toast limit");
    const result = [];
    let skip = this.#active-limit;
    for (const entry of this.#items.values()) {
      if (entry.status!=="ending" && skip-- > 0) continue;
      result.push(toastEntry(entry));
    }
    return result;
  }
  get(id) {
    const e = this.#items.get(id);
    return e ? JSON.parse(e.json) : null;
  }
  len() { return this.#items.size; }
  isEmpty() { return !this.#items.size; }
}

import { announce } from "nsh";
import { toastLayout } from "nsh:rt";

// Pair removals with arrivals during one render, including a move into
// another modal. Two genuinely new toasts may have the same label.
let toastMoves;
function toastBatch() {
  if (!toastMoves) {
    toastMoves = {mounted:new Map(),gone:new Map()};
    queueMicrotask(()=>{
      const {mounted,gone} = toastMoves;
      toastMoves = undefined;
      for (const label of mounted.values()) {
        const count = gone.get(label) || 0;
        if (count) gone.set(label,count-1);
        else announce(label);
      }
    });
  }
  return toastMoves;
}
function toastLabel(node,label) {
  if (!label) return;
  toastBatch().mounted.set(node,label);
  cleanup(()=>{
    const {mounted,gone} = toastBatch();
    if (!mounted.delete(node)) gone.set(label,(gone.get(label)||0)+1);
  });
}

export function Toast(props) {
  const entered = signal(untracked(reduceMotion)), swiping = signal(false);
  if (!entered.peek()) {
    const show = ()=>entered.set(true);
    const frame = requestAnimationFrame(show), timer = setTimeout(show,50);
    cleanup(()=>{cancelAnimationFrame(frame);clearTimeout(timer);});
  }
  const phase = ()=>props.transitionStatus ?? "starting";
  const state = computed(()=>phase()==="ending" ? props.endingClass :
    swiping() ? props.swipingClass : phase()==="starting" && !entered() ? props.startingClass : "");
  const x = createAnimatedValue(0), y = createAnimatedValue(0);
  const node = root(props,()=>__nsh_classes(props)+" "+(state()??""),()=>{
    const style = {...flattenStyle(props.style)};
    style.transform = [...(style.transform??[]),{translateX:x},{translateY:y}];
    return style;
  });
  bindProp(node,"role",()=>props.role??"alert");
  toastLabel(node,untracked(()=>props.accessibilityLabel));
  let width=0, height=0, startX=0, startY=0, last=0, lastTime=0, speed=0;
  const direction = ()=>props.swipeDirection===undefined ? "right" : props.swipeDirection;
  const horizontal = ()=>direction()==="left" || direction()==="right";
  const sign = ()=>direction()==="left" || direction()==="up" ? -1 : 1;
  const distance = e=>sign()*(horizontal() ? e.pageX-startX : e.pageY-startY);
  function settle(d) {
    const config = {duration:200,easing:"easeOut"};
    x.timing(horizontal() ? sign()*d : 0,config);
    y.timing(horizontal() ? 0 : sign()*d,config);
  }
  prop(node,"onLayout",e=>{
    ({width,height}=e.bounds.size);
    props.onLayout?.(e);
  });
  prop(node,"onTouchStart",e=>{
    startX = e.pageX; startY = e.pageY;
    speed = last = 0;
    lastTime = e.timestamp;
  });
  prop(node,"onMoveShouldSetResponder",(e,g)=>{
    if (direction()==null || phase()==="ending") return false;
    const d = distance(e);
    if (d<10 || d<=Math.abs(horizontal() ? g.dy : g.dx)) return false;
    // Carry the velocity from the moves before the claim.
    speed = sign()*(horizontal() ? g.vx : g.vy);
    lastTime = e.timestamp;
    last = d;
    return true;
  });
  prop(node,"onResponderGrant",()=>swiping.set(true));
  prop(node,"onResponderTerminationRequest",()=>false);
  prop(node,"onResponderMove",e=>{
    const d = distance(e);
    if (lastTime!==e.timestamp) {
      speed = speed*.3+(d-last)*700/Math.max(1,e.timestamp-lastTime);
      last = d; lastTime = e.timestamp;
    }
    (horizontal() ? x : y).set(sign()*Math.max(0,d));
  });
  prop(node,"onResponderTerminate",()=>{swiping.set(false);settle(0);});
  prop(node,"onResponderRelease",e=>{
    swiping.set(false);
    const d = distance(e);
    if (direction()!=null && (d>=(props.swipeThreshold??50) || speed>=500)) {
      settle(Math.max(d,horizontal() ? width : height)+16);
      props.onDismissRequest?.();
    } else settle(0);
  });
  content(node,props.children);
  return node;
}

export function ToastStack(props) {
  const items = new Set(), revision = signal(0);
  const changed = ()=>revision.update(n=>n+1);
  const hover = signal(false), touch = signal(false);
  const expanded = computed(()=>hover() || touch());
  let was = false;
  effect(()=>{
    const next = expanded();
    if (was===next) return;
    was = next;
    untracked(()=>props.onExpandedChange?.({expanded:next}));
  });
  const bottom = ()=>props.placement?.startsWith("bottom") ?? false;
  let table = new Float64Array(0);
  const layout = computed(()=>{
    revision();
    const n = items.size, m = props.motion ?? {};
    if (table.length!==4*n) table = new Float64Array(4*n);
    for (const item of items) table[4*item.index()] = item.height;
    const height = n ? toastLayout(table.buffer,m.collapsedPeek??14,m.expandedGap??14,
      m.collapsedScaleStep??0.05,m.collapsedVisible??3,expanded(),bottom()) : 0;
    const omega = 2000*Math.PI/Math.max(10,toastMs(m.duration,400));
    return {height,table,spring:{stiffness:omega*omega,damping:2*omega}};
  });
  const node = root(props,null,()=>({position:"relative",...flattenStyle(props.style),height:layout().height}));
  prop(node,"__hint",action=>{
    if (action==="enter") hover.set(true);
    if (action==="leave") hover.set(false);
  });
  prop(node,"onTouchStart",()=>touch.set(true));
  prop(node,"onTouchEnd",()=>touch.set(false));
  prop(node,"onTouchCancel",()=>touch.set(false));
  projectChildren(node,props,(child,index)=>{
    const item = {height:0,index};
    items.add(item);
    changed();
    cleanup(()=>{items.delete(item);changed();});
    const box = createView(), visible = signal(true);
    const y = createAnimatedValue(0), sx = createAnimatedValue(1), alpha = createAnimatedValue(1);
    const transform = [{translateY:y},{scaleX:sx}];
    bindProp(box,"style",()=>({
      position:"absolute",left:0,right:0,...(bottom()?{bottom:0}:{top:0}),
      pointerEvents:visible()?"box-none":"none",transform,opacity:alpha
    }));
    prop(box,"onLayout",e=>{
      const h = e.bounds.size.height;
      if (h!==item.height) { item.height=h; changed(); }
    });
    let first = true, lastY, lastScale, lastAlpha;
    effect(()=>{
      const {table,spring} = layout();
      const i = index()*4;
      if (i>=table.length) return;
      const direct = first || reduceMotion();
      function set(channel,target,previous) {
        if (target===previous) return;
        if (direct) channel.set(target);
        else channel.spring(target,spring);
      }
      visible.set(!!table[i+3]);
      set(y,table[i+1],lastY);
      set(sx,table[i+2],lastScale);
      set(alpha,table[i+3],lastAlpha);
      lastY=table[i+1]; lastScale=table[i+2]; lastAlpha=table[i+3];
      first = false;
    });
    content(box,child);
    return box;
  });
  cond(node,()=>{revision(); return items.size>0 && props.closeOnEscape!==false;},()=>{
    keymap.bind("escape",()=>props.onCancel?.(),{when:"always",overFocused:true});
  },null,true);
  return node;
}
