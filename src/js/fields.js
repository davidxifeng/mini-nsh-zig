import { Animated } from "nsh";
import { otpEdit } from "nsh:rt";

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
      if ("cellClass" in props) bindProp(text,"class",() => (props.cellClass??"").split(/\s+/).filter(t=>/^(text-|font-|leading-|tracking-)/.test(t)).join(" "));
      if ("cellStyle" in props) bindProp(text,"style",() => {
        const src = flattenStyle(props.cellStyle)??{}, out = {};
        for (const k of ["color","fontSize","fontFamily","fontWeight","fontStyle","letterSpacing","lineHeight","textAlign"])
          if (k in src) out[k] = src[k];
        return out;
      });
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
