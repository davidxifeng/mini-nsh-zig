import { Canvas } from "nsh";
import { layoutRtl, pickerColor, canSampleColor, sampleColor } from "nsh:rt";

const pickers = context(null);
const pickerChannels = {
  rgb:{red:0,green:1,blue:2},
  hsb:{hue:4,saturation:5,brightness:6},
  hsl:{hue:7,saturation:8,lightness:9},
  oklch:{lightness:10,chroma:11,hue:12},
};
const pickerMax = [255,255,255,100,360,100,100,360,100,100,100,0.4,360];

function pickerChannel(props) {
  if (props.channel==="alpha") return 3;
  const map = pickerChannels[props.colorSpace]??pickerChannels.hsb;
  return map[props.channel??"hue"]??Object.values(map)[0];
}
function colorDigits(i) {return i<10 ? 1 : i===11 ? 1000 : 10;}
function colorRound(v,scale) {return Math.round(v*scale)/scale;}
function pickerHex(n) {return "#"+(n>>>0).toString(16).padStart(8,"0");}

function editColor(prev,arg,a,b) {
  const next = prev ? prev.slice() : new Float64Array(13);
  const rgba = pickerColor(next.buffer,arg,a,b);
  if (rgba==null) return;
  next.hex = pickerHex(rgba);
  return next;
}
function readColor(prev,text) {
  return editColor(prev,typeof text==="number"?pickerHex((text<<8)|255):String(text));
}

function colorText(m,format) {
  const opaque = m.hex.endsWith("ff");
  if (!format || format==="hex") return opaque ? m.hex.slice(0,7) : m.hex;
  const alpha = opaque ? "" : " / "+Math.round(m[3])/100;
  const n = i=>colorRound(m[i],10);
  let body;
  switch(format) {
    case "rgb": body = [0,1,2].map(i=>Math.round(m[i])).join(" "); break;
    case "oklch": body = n(10)+"% "+colorRound(m[11],1000)+" "+n(12); break;
    case "hsl": case "hsb": {
      const i = format==="hsb"?4:7;
      body = n(i)+" "+n(i+1)+"% "+n(i+2)+"%";
      break;
    }
    default: return colorText(m,"hex");
  }
  return format+"("+body+alpha+")";
}

function makePicker(props) {
  const initial = readColor(null,props.value??props.defaultValue??"#000");
  const model = signal(initial??readColor(null,"#000"));
  const reported = [];
  // A parent may echo either value or formatted. Preserve the channels
  // from the gesture across the quantized round trip.
  if ("value" in props) effect(()=>{
    const value = props.value;
    if (value==null) return;
    const prev = model.peek();
    let next;
    const at = reported.findIndex(e=>e.value===value || e.formatted===value);
    if (at>=0) {reported.splice(0,at+1);return;}
    if (!(next=readColor(prev,value))) return;
    const same = reported.findIndex(e=>e.value===next.hex || readColor(null,e.formatted)?.hex===next.hex);
    if (same>=0) {reported.splice(0,same+1);return;}
    reported.length = 0;
    if (prev.hex!==next.hex) model.set(next);
  });
  function emit(callback) {
    if (!callback) return;
    const m = model.peek();
    const event = {value:m.hex,formatted:colorText(m,props.format)};
    if ("value" in props) {
      if (reported.length>=32) reported.shift();
      reported.push({...event});
    }
    callback(event);
  }
  function set(next) {
    const prev = model.peek();
    if (!next || next.every((n,i)=>n===prev[i])) return;
    model.set(next);
    emit(props.onChange);
  }
  return {model,set,end:()=>emit(props.onChangeEnd),disabled:()=>!!props.disabled};
}

export function ColorPicker(props) {
  const node = root(props);
  const value = makePicker(props);
  content(node,pickers.Provider({value,get children(){return props.children;}}));
  return node;
}

export function ColorField(props) {
  const p = pickers()??makePicker({}), draft = signal(null);
  const disabled = ()=>!!props.disabled || p.disabled();
  function written() {
    const m = p.model();
    if (props.channel==null) return colorText(m,props.format);
    const i = pickerChannel(props);
    return String(colorRound(m[i],colorDigits(i)));
  }
  function change({value}) {
    if (disabled()) return;
    draft.set(value);
    if (props.channel!=null && /^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/.test(value.trim()))
      p.set(editColor(p.model.peek(),pickerChannel(props),Number(value)));
  }
  function commit() {
    const value = draft.peek();
    if (value==null) return;
    draft.set(null);
    if (disabled()) return;
    if (props.channel==null) p.set(readColor(p.model.peek(),value));
    p.end();
  }
  const input = Object.getOwnPropertyDescriptors(props);
  const settings = {
    get value(){return draft()??written();},
    get keyboardType(){return props.channel==null?"default":"decimal";},
    get disabled(){return disabled();},get readonly(){return disabled();},
    autoCorrect:false,autoCapitalize:"none",onChange:change,onBlur:commit,onSubmit:commit,
  };
  return Input(Object.defineProperties({},Object.assign(input,Object.getOwnPropertyDescriptors(settings))));
}

const colorCover = {position:"absolute",top:0,bottom:0,left:0,right:0,pointerEvents:"none"};
function checkerboard(node,props) {
  if (!("checkerboardColor" in props)) return;
  insert(node,Canvas({style:colorCover,draw(ctx,{width,height}){
    if (props.checkerboardColor==null || width<=0 || height<=0) return;
    const cell = Math.max(1,props.checkerboardSize??4);
    ctx.fillStyle = props.checkerboardColor;
    for (let y=0;y*cell<height;y++)
      for (let x=y%2;x*cell<width;x+=2) ctx.fillRect(x*cell,y*cell,cell,cell);
  }}));
}

export function ColorSwatch(props) {
  const p = pickers();
  const disabled = ()=>!!(props.disabled || p?.disabled());
  const preset = computed(()=>props.color==null?null:readColor(null,props.color));
  const shown = ()=>preset()??p?.model()??readColor(null,"#000");
  const selected = ()=>!!p && preset()?.hex===p.model().hex;
  const host = Object.getOwnPropertyDescriptors(props);
  for (const key of ["accessibilityLabel","disabled","focusable"]) delete host[key];
  const node = root(Object.defineProperties({},host),null,
    ()=>({overflow:"hidden",...flattenStyle(props.style)}),()=>({selected:selected()}));
  prop(node,"accessible",true);
  prop(node,"role","button");
  bindProp(node,"disabled",disabled);
  bindProp(node,"focusable",()=>props.color!=null);
  bindProp(node,"accessibilityLabel",()=>props.accessibilityLabel??colorText(shown(),"hex"));
  prop(node,"onPress",()=>{
    if (disabled() || !preset()) return;
    const color = preset().hex;
    if (p) {
      p.set(readColor(p.model.peek(),color));
      p.end();
    }
    props.onPress?.({color});
  });
  checkerboard(node,props);
  const cover = createView();
  bindProp(cover,"style",()=>({...colorCover,backgroundColor:shown().hex}));
  insert(node,cover);
  content(node,props.children);
  return node;
}

export function ColorEyeDropper(props) {
  const p = pickers(), available = canSampleColor();
  const disabled = ()=>!available || !!props.disabled || !!p?.disabled();
  const host = Object.getOwnPropertyDescriptors(props);
  delete host.disabled;
  const node = root(Object.defineProperties({},host));
  prop(node,"role","button");
  prop(node,"accessible",true);
  bindProp(node,"disabled",disabled);
  let live = true, picking = false;
  cleanup(()=>{live=false;});
  prop(node,"onPress",()=>{
    if (picking || disabled()) return;
    picking = true;
    sampleColor().then(color=>{
      picking = false;
      if (!live || !color) return;
      if (p && !p.disabled()) {
        p.set(readColor(p.model.peek(),color));
        p.end();
      }
      props.onPick?.({color});
    },()=>{picking=false;});
  });
  content(node,props.children);
  return node;
}

// The hue track is independent of the edited color. The other tracks
// only change with the channels perpendicular to the slider.
function sliderPaint(p,channel,direction) {
  let key, image;
  return ()=>{
    const i = channel(), dir = direction();
    if (i===4 || i===7)
      return "linear-gradient("+dir+",#f00,#ff0,#0f0,#0ff,#00f,#f0f,#f00)";
    const m = p.model();
    const start = i<4 ? 0 : i<7 ? 4 : i<10 ? 7 : 10;
    const next = [i,dir];
    for (let k=start;k<start+3;k++) if (k!==i) next.push(m[k]);
    if (key && key.length===next.length && next.every((v,j)=>key[j]===v)) return image;
    key = next;
    const n = i>=10 ? 12 : i===9 ? 2 : 1;
    const stops = [];
    for (let j=0;j<=n;j++) {
      const c = editColor(m,i,pickerMax[i]*j/n);
      stops.push(i===3 ? c.hex : c.hex.slice(0,7));
    }
    return image = "linear-gradient("+dir+","+stops.join(",")+")";
  };
}

function pickerDrag(node,disabled,begin,move,finish) {
  let start, x, y;
  prop(node,"onStartShouldSetResponder",()=>!disabled());
  prop(node,"onResponderTerminationRequest",()=>false);
  prop(node,"onResponderGrant",e=>{
    if (disabled()) return;
    x=e.pageX; y=e.pageY;
    start=begin(e);
  });
  // Page coordinates remain stable when the thumb moves under the finger.
  prop(node,"onResponderMove",e=>{
    if (start!=null && !disabled()) move(start,e.pageX-x,e.pageY-y);
  });
  function release() {
    if (start==null) return;
    start = null;
    finish();
  }
  prop(node,"onResponderRelease",release);
  prop(node,"onResponderTerminate",release);
}

function colorAdjustable(props,area) {
  const p = pickers()??makePicker({}), vertical = !area && props.axis==="vertical";
  const disabled = ()=>!!props.disabled || p.disabled();
  const channel = ()=>area?6:pickerChannel(props);
  const host = Object.getOwnPropertyDescriptors(props);
  for (const key of ["disabled","accessibilityLabel","onFocus","onBlur"]) delete host[key];
  const node = root(Object.defineProperties({},host));
  bindProp(node,"disabled",disabled);
  const rail = createView(), thumb = createView();
  const bounds = signal({origin:{x:0,y:0},size:{width:0,height:0}});
  const mirrored = signal(false), focused = signal(false);
  const part = area?"panel":"track";
  if (part+"Class" in props) bindProp(rail,"class",()=>props[part+"Class"]);
  if ("thumbClass" in props) bindProp(thumb,"class",()=>props.thumbClass);
  prop(rail,"onLayout",e=>{
    bounds.set(e.bounds);
    if (!vertical) mirrored.set(layoutRtl(rail));
  });
  bindProp(rail,"__dataFlags",()=>disabled()?1024:0);
  const length = ()=>vertical?bounds().size.height:bounds().size.width;
  const fraction = ()=>p.model()[channel()]/pickerMax[channel()];
  function set(v) {
    if (disabled()) return;
    const i = channel(), scale = colorDigits(i);
    p.set(editColor(p.model.peek(),i,colorRound(v,scale)));
  }
  if (area) {
    bindProp(rail,"style",()=>({
      ...colorCover,overflow:"hidden",backgroundColor:"hsl("+p.model()[4]+" 100% 50%)",
      backgroundImage:"linear-gradient(to bottom,#0000,#000),linear-gradient("+
        (mirrored()?"to left":"to right")+",#fff,#fff0)",...flattenStyle(props.panelStyle)
    }));
    function place(x,y) {
      const {width,height} = bounds().size;
      if (!(width>0 && height>0)) return;
      const sat = (mirrored()?1-x/width:x/width)*100;
      p.set(editColor(p.model.peek(),13,Math.round(sat),Math.round((1-y/height)*100)));
    }
    pickerDrag(node,disabled,e=>{
      place(e.locationX,e.locationY);
      return {x:e.locationX,y:e.locationY};
    },(start,dx,dy)=>place(start.x+dx,start.y+dy),p.end);
  } else {
    bindProp(rail,"style",()=>({overflow:"hidden",pointerEvents:"none",...flattenStyle(props.trackStyle)}));
    checkerboard(rail,props);
    const fill = createView();
    const paint = sliderPaint(p,channel,()=>vertical?"to top":mirrored()?"to left":"to right");
    bindProp(fill,"style",()=>({...colorCover,backgroundImage:paint()}));
    insert(rail,fill);
    function place(distance) {
      if (length()>0) set(pickerMax[channel()]*distance/length());
    }
    const move = (start,dx,dy)=>place(start+(vertical?-dy:mirrored()?-dx:dx));
    pickerDrag(node,disabled,e=>{
      const {origin,size} = bounds();
      const x = e.locationX-origin.x;
      const start = vertical ? origin.y+size.height-e.locationY : mirrored() ? size.width-x : x;
      place(start);
      return start;
    },move,p.end);
    pickerDrag(thumb,disabled,()=>fraction()*length(),move,p.end);
  }
  const transform = [{translateX:"-50%"},{translateY:"-50%"}];
  bindProp(thumb,"style",()=>{
    const {origin,size} = bounds(), m = p.model();
    const x = area?m[5]/100:vertical?0.5:fraction();
    const y = !area && !vertical ? 0.5 : 1-fraction();
    const style = {position:"absolute",transform,
      left:origin.x+size.width*(mirrored()?1-x:x),top:origin.y+size.height*y};
    if (area) style.pointerEvents = "none";
    if (props.fillThumb) style.backgroundColor = channel()===3 ? m.hex : m.hex.slice(0,7);
    return {...style,...flattenStyle(props.thumbStyle)};
  });
  bindProp(thumb,"disabled",disabled);
  prop(thumb,"accessible",true);
  prop(thumb,"focusable",true);
  prop(thumb,"role","adjustable");
  forward(thumb,props,"accessibilityLabel");
  bindProp(thumb,"accessibilityValue",()=>{
    const i=channel(), m=p.model();
    return {min:0,max:pickerMax[i],now:m[i],text:area?colorText(m,"hex"):String(colorRound(m[i],colorDigits(i)))};
  });
  function nudge(dx,dy,edge) {
    if (disabled()) return;
    const i=channel(), m=p.model.peek();
    if (area && dx) p.set(editColor(m,5,Math.round(m[5]+dx)));
    else set(edge??m[i]+(dx+dy)/colorDigits(i));
    p.end();
  }
  prop(thumb,"accessibilityActions",[{name:"increment"},{name:"decrement"}]);
  prop(thumb,"onAccessibilityAction",({actionName})=>{
    if (actionName==="increment") nudge(0,1);
    if (actionName==="decrement") nudge(0,-1);
  });
  prop(thumb,"onPress",()=>{});
  prop(thumb,"onFocus",()=>focused.set(true));
  prop(thumb,"onBlur",()=>focused.set(false));
  insert(node,rail);
  insert(node,thumb);
  cond(thumb,()=>focused()&&!disabled(),()=>{
    const x = n=>()=>nudge(mirrored()?-n:n,0), y = n=>()=>nudge(0,n);
    keymap.bind({left:x(-1),right:x(1),up:y(1),down:y(-1),pageup:y(10),pagedown:y(-10),
      "shift+left":x(-10),"shift+right":x(10),"shift+up":y(10),"shift+down":y(-10)},
      {repeat:true,overFocused:true});
    if (!area) keymap.bind({home:()=>nudge(0,0,0),end:()=>nudge(0,0,pickerMax[channel()])},{overFocused:true});
  },null,true);
  return node;
}
export function ColorArea(props) { return colorAdjustable(props,true); }
export function ColorSlider(props) { return colorAdjustable(props,false); }
