import { Animated } from "nsh";
import { numberText, numberDelta, otpEdit, pageSlots } from "nsh:rt";

function bindFieldText(text,props,prefix) {
  const cls = prefix+"Class", style = prefix+"Style";
  if (cls in props) bindProp(text,"class",() => (props[cls]??"").split(/\s+/).filter(t=>/^(text-|font-|leading-|tracking-)/.test(t)).join(" "));
  if (style in props) bindProp(text,"style",() => {
    const src = flattenStyle(props[style])??{}, out = {};
    for (const k of ["color","fontSize","fontFamily","fontWeight","fontStyle","letterSpacing","lineHeight","textAlign"])
      if (k in src) out[k] = src[k];
    return out;
  });
}

// While typing, the text may be incomplete, outside the bounds, or more
// precise than the app's echo. Only stepping and committing apply bounds.
export function NumberInput(props) {
  const node = createView();
  for (const key of ["testID","disabled","disabledStyle","style","focusWithinStyle"]) forward(node,props,key);
  forwardClasses(node,props);
  const finite = n => Number.isFinite(n) ? n : null;
  const shown = n => n===null ? "" : numberText(n);
  const parse = s => s ? finite(Number(s)) : null;
  const external = () => finite(props.value);
  let held = untracked(external), controlled = held!==null, pending, input;
  if (!controlled) held = untracked(() => finite(props.defaultValue));
  const text = signal(shown(held)), focused = signal(false);
  const current = computed(() => parse(text()));
  const locked = () => !!(props.disabled || props.readonly);
  const min = () => finite(props.min) ?? -Infinity;
  const max = () => Math.max(min(),finite(props.max) ?? Infinity);
  const clamp = n => Math.min(max(),Math.max(min(),n));
  const step = computed(() => {
    const size = finite(props.step);
    return size>0 ? size : 1;
  });
  const unit = computed(() => numberDelta(step(),1));
  function report(value) {
    if (value===held) return;
    held = value;
    props.onChange?.({value});
  }
  effect(() => {
    const value = external();
    if (value!==null) controlled = true;
    if (!controlled || held===value) return;
    held = value;
    text.set(pending?.value===value ? pending.text : shown(value));
    pending = undefined;
  });
  function edit({value}) {
    const before = text.peek();
    const next = locked() ? null : numberText(value);
    if (next===null || (next===before && next!==value)) {
      prop(field,"value",value);
      prop(field,"value",before);
    }
    if (next===null) return;
    pending = undefined;
    text.set(next);
    report(parse(next));
  }
  // Disabled states only need the numeric comparison, never a string.
  function move(count,apply) {
    if (locked()) return false;
    const n = current();
    const amount = Math.abs(count)===1 ? unit() : numberDelta(step(),Math.abs(count));
    const raw = (n??0)+(count>0 ? amount : -amount);
    const bounded = clamp(raw);
    if (!Number.isFinite(bounded) || (n!==null && (count>0 ? bounded<=n : bounded>=n))) return false;
    if (!apply) return true;
    const next = numberText(bounded,text(),amount,raw!==bounded);
    const value = parse(next);
    if (controlled) {
      pending = {value,text:next};
      props.onChange?.({value});
    } else {
      text.set(next);
      report(value);
    }
    return true;
  }
  function commit() {
    const typed = current();
    if (locked()) return typed;
    const value = typed===null ? null : clamp(typed);
    if (value!==null) report(value);
    pending = undefined;
    const accepted = controlled ? external() : value;
    held = accepted;
    if (typed!==accepted) text.set(shown(accepted));
    return value;
  }
  function button(parent,count,key) {
    const view = part(parent,()=>props[key+"Class"],()=>props[key+"Style"]);
    prop(view,"focusable",false);
    prop(view,"accessibilityElementsHidden",true);
    bindProp(view,"disabled",()=>!move(count,false));
    prop(view,"onPress",()=>move(count,true));
    placeSlot(view,props[key]);
  }
  const right = untracked(()=>props.controlsRight);
  if (!right) button(node,-1,"decrementButton");
  placeSlot(node,props.prefix);
  const field = Input({
    ref:r => { input=r; }, role:"spinbutton", autoCorrect:false,
    get value(){ return text(); },
    get placeholder(){ return props.placeholder ?? ""; },
    get class(){ return props.inputClass; },
    get style(){ return props.inputStyle; },
    get keyboardType(){ return min()>=0 ? "decimal-pad" : "numbers-and-punctuation"; },
    get readonly(){ return locked(); },
    get disabled(){ return !!props.disabled; },
    get accessibilityLabel(){ return props.accessibilityLabel; },
    get accessibilityDescribedBy(){ return props.accessibilityDescribedBy; },
    get accessibilityValue(){
      return {min:finite(min())??undefined,max:finite(max())??undefined,now:current()??undefined,text:text()||undefined};
    },
    accessibilityActions:[{name:"increment"},{name:"decrement"}],
    onAccessibilityAction({actionName}){
      if (actionName==="increment") move(1,true);
      if (actionName==="decrement") move(-1,true);
    },
    onChange:edit,
    onSubmit(){
      if (props.disabled) return;
      const value = commit();
      props.onSubmit?.({value});
    },
    onFocus(){
      if (props.disabled) { input?.blur(); return; }
      focused.set(true);
      props.onFocus?.();
    },
    onBlur(){
      if (!focused.peek()) return;
      focused.set(false);
      commit();
      props.onBlur?.();
    },
  });
  insert(node,field);
  placeSlot(node,props.suffix);
  if (right) {
    const controls = part(node,()=>props.controlsClass,()=>props.controlsStyle);
    bindProp(controls,"__dataFlags",()=>props.disabled ? 1024 : 0);
    button(controls,1,"incrementButton");
    button(controls,-1,"decrementButton");
  } else button(node,1,"incrementButton");
  cond(node,()=>focused()&&!locked(),()=>{
    keymap.bind({up:()=>move(1,true),down:()=>move(-1,true),pageup:()=>move(10,true),pagedown:()=>move(-10,true)},
      {when:"always",overFocused:true,repeat:true});
  },null,true);
  effect(() => {
    if (props.disabled && focused.peek()) untracked(() => {
      focused.set(false);
      input?.blur();
      props.onBlur?.();
    });
  });
  optionRef(node,props.ref,{focus(){if (!props.disabled) input?.focus();}});
  return node;
}

// A single field owns selection, autofill and accessibility. Its last
// accepted edit can be ahead of the code the app is currently showing.
export function OtpInput(props) {
  const node = createView();
  for (const key of ["testID","disabled","disabledStyle","style"]) forward(node,props,key);
  forwardClasses(node,props);
  const length = computed(() => {
    const n = props.length ?? 0;
    if (!Number.isInteger(n) || n < 0 || n > 4096) throw RangeError("invalid number of OTP cells");
    return n;
  });
  const alpha = () => props.validationType === "alphanumeric";
  const own = signal(untracked(() => props.defaultValue ?? ""));
  const code = computed(() => props.value ?? own());
  const digits = computed(() => {
    const result = [], n = length();
    for (const ch of code()) {
      if (result.length===n) break;
      result.push(ch);
    }
    return result;
  });
  const focused = signal(false);
  const active = computed(() => focused() && !props.disabled ? Math.min(length()-1,digits().length) : -1);
  const groups = computed(() => {
    const n = length();
    const count = Math.min(n,Math.max(1,Math.trunc(props.groups) || 1));
    if (!count) return [];
    const size = Math.floor(n/count), extra = n%count;
    return Array.from({length:count},(_,i) => ({start:i*size+Math.min(i,extra),count:size+(i<extra)}));
  });
  const opacity = createAnimatedValue(1);
  let run, input, typed = untracked(code);
  const echoes = [];
  function stop() { run?.stop(); run=undefined; }
  function blink(hold) {
    stop();
    opacity.set(1);
    if (reduceMotion()) return;
    const easing = {steps:1,position:"jump-end"};
    run = Animated.sequence([Animated.delay(hold),Animated.keyframes(opacity,{
      keyframes:[{value:0,easing},{value:1,easing},0],duration:1000,easing:"linear",iterations:"infinite"
    })]);
    run.start();
  }
  cleanup(stop);
  function cell(group,i) {
    const item = part(group,() => props.cellClass,() => props.cellStyle);
    bindProp(item,"disabled",() => !!props.disabled);
    const digit = computed(() => digits()[i]);
    const filled = () => digit() != null;
    bindProp(item,"__dataFlags",() => (filled()?512:0) | (active()===i?256:0));
    cond(item,filled,() => {
      const text = createText();
      effect(() => setText(text,props.masked ? "•" : digit() ?? ""));
      bindFieldText(text,props,"cell");
      insert(item,text);
    });
    cond(item,() => !filled() && active()===i,() => {
      part(item,() => props.caretClass,() => ({...flattenStyle(props.caretStyle),opacity}));
    });
  }
  each(node,groups,g => g.start+":"+g.count,g => {
    const group = createView();
    prop(group,"accessibilityElementsHidden",true);
    bindProp(group,"disabled",() => !!props.disabled);
    if ("groupClass" in props) bindProp(group,"class",() => props.groupClass);
    if ("groupStyle" in props) bindProp(group,"style",() => props.groupStyle);
    for (let i=0;i<g.count;i++) cell(group,g.start+i);
    return group;
  });
  function blur() {
    if (!focused.peek()) return;
    focused.set(false);
    stop();
    props.onBlur?.();
  }
  function change({value}) {
    const before = typed, n = length();
    const next = props.disabled ? before : otpEdit(before,value,n,alpha());
    if (next !== before) {
      typed = next;
      if (echoes.length === 16) echoes.shift();
      echoes.push(next);
      if (props.value == null) own.set(next);
      if (focused.peek()) blink(300);
      props.onChange?.({value:next});
      if (next.length >= n && next.length <= 2*n && Array.from(next).length === n) props.onComplete?.({value:next});
    }
    // An invalid-only edit must still force a native correction. Both
    // writes collapse into the final value in this commit.
    if (next === before && next !== value) prop(field,"value",value);
    prop(field,"value",next);
    if (next !== value && !props.disabled) input?.setSelection(next.length,next.length);
  }
  const field = Input({
    ref:r => { input=r; },
    style:{position:"absolute",inset:0,padding:0,borderWidth:0,backgroundColor:"transparent",color:"transparent",selectionColor:"transparent"},
    caret:false,autoComplete:"one-time-code",autoCorrect:false,
    get keyboardType(){ return alpha() ? "default" : "number-pad"; },
    get autoCapitalize(){ return alpha() ? "characters" : "none"; },
    get masked(){ return !!props.masked; },
    get readonly(){ return !!props.disabled; },
    get disabled(){ return !!props.disabled; },
    get accessibilityLabel(){ return props.accessibilityLabel; },
    get accessibilityDescribedBy(){ return props.accessibilityDescribedBy; },
    onChange:change,
    onSelectionChange({start,end}) {
      const last = typed.length;
      if (!props.disabled && (start!==end || end<last)) input?.setSelection(last,last);
    },
    onFocus() {
      if (props.disabled) { input?.blur(); return; }
      focused.set(true);
      blink(500);
      props.onFocus?.();
    },
    onBlur:blur,
  });
  insert(node,field);
  effect(() => {
    const next = code();
    const at = echoes.indexOf(next);
    if (at >= 0) { echoes.splice(0,at+1); return; }
    echoes.length=0;
    typed = next;
    prop(field,"value",next);
  });
  effect(() => {
    if (props.disabled && focused.peek()) untracked(() => { input?.blur(); blur(); });
  });
  optionRef(node,props.ref,{focus(){if (!props.disabled) input?.focus();}});
  return node;
}

// Reuse the numbered places when the page moves. Only a custom renderer
// that received a different state needs a fresh owner.
export function Pagination(props) {
  const node = root(props,null,() => ({flexDirection:"row",...flattenStyle(props.style)}));
  prop(node,"role","navigation");
  const positive = n => Math.min(0xffffffff,Math.max(1,Math.trunc(n)||1));
  const total = computed(() => positive(props.totalPages));
  const current = computed(() => Math.min(total(),positive(props.page)));
  const visible = computed(() => Math.max(5,positive(props.visiblePages)));
  const places = computed(() => {
    const n = total()<=1 ? 0 : Math.min(total(),visible()+2);
    if (n>4098) throw RangeError("too many visible pagination items");
    return Array.from({length:n},(_,i)=>i);
  });
  const table = computed(() => {
    if (props.compact || !places().length) return null;
    const out = new Uint32Array(places().length);
    return out.subarray(0,pageSlots(out.buffer,current(),total(),visible()));
  });
  let focused;
  const follow = signal(null);
  effect(() => {
    const from = current(), pending = follow.peek();
    if (pending && pending.from!==from && pending.page!==from) follow.set(null);
  });
  function item(kind,at) {
    const box = createView();
    const page = kind==="page", gap = kind==="ellipsis", previous = kind==="previous";
    const step = !page && !gap;
    const label = () => previous ? props.previousAccessibilityLabel : props.nextAccessibilityLabel;
    const number = computed(() => step ? (previous ? Math.max(1,current()-1) : Math.min(total(),current()+1)) : table()?.[at]);
    const shown = computed(() => step || (gap ? number()===0 : !!number()));
    const selected = computed(() => page && number()===current());
    const disabled = computed(() => !!props.disabled || (step && number()===current()));
    if ("itemClass" in props) bindProp(box,"class",() => shown() ? props.itemClass : "");
    bindProp(box,"style",() => shown() ? props.itemStyle : {display:"none"});
    if (!gap) {
      prop(box,"role","button");
      if (step) bindProp(box,"accessibilityLabel",label);
      bindProp(box,"disabled",disabled);
      if (page) {
        bindProp(box,"accessibilityState",()=>selected()?{selected:true,current:"page"}:{});
        effect(() => {
          const pending = follow();
          if (!pending || !shown() || number()!==pending.page || current()!==pending.page) return;
          follow.set(null);
          if (focused && focused!==box) prop(box,"__focus",true);
        });
      }
      prop(box,"onFocus",()=>{focused=box;});
      prop(box,"onBlur",()=>{if (focused===box) focused=undefined;});
      cleanup(()=>{if (focused===box) focused=undefined;});
      prop(box,"onPress",() => {
        const target = number();
        if (!shown() || disabled() || target===current()) return;
        if (focused===box && (page || target===1 || target===total()))
          follow.set({from:current(),page:target});
        props.onChange?.({page:target});
      });
    } else bindProp(box,"__dataFlags",() => disabled()?1024:0);
    if ("renderItem" in props) {
      each(box,() => {
        if (!shown()) return [];
        const state = {kind,page:number(),current:selected(),disabled:disabled()};
        if (gap) {
          state.start = state.page = table()[at-1]+1;
          state.end = table()[at+1];
        }
        return [state];
      }, s => [s.page,s.end,s.disabled,s.current].join("/"), s => props.renderItem(s));
    } else {
      const text = createText();
      bindFieldText(text,props,"item");
      effect(() => setText(text,!shown() ? "" : gap ? "…" : page ? String(number()) : label() ?? (previous?"‹":"›")));
      insert(box,text);
    }
    return box;
  }
  insert(node,item("previous"));
  each(node,places,i=>i,i=>{
    const slot = element("region");
    insert(slot,item("page",i));
    if (i) insert(slot,item("ellipsis",i));
    return slot;
  });
  content(node,props.children);
  insert(node,item("next"));
  return node;
}
