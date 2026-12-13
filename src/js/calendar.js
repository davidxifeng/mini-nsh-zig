// Calendar and date picker share the same segmented time editor. Only
// format changes replace the segment owners. Editing updates their labels.
import { timeEdit } from "nsh:rt";
const padTime = n=>String(n).padStart(2,"0");
function readTime(value,fallback=0) {
  const match=/^(\d{2}):(\d{2})(?::(\d{2}))?$/.exec(value??"");
  if (!match || +match[1]>=24 || +match[2]>=60 || +match[3]>=60) return fallback;
  return +match[1]*3600 + +match[2]*60 + +(match[3]??0);
}
function clockPart(time,i,twelve) {
  const hour=Math.floor(time/3600);
  const value=i===0 ? (twelve?(hour+11)%12+1:hour) : i===1 ? Math.floor(time/60)%60 : i===2 ? time%60 : Math.floor(hour/12);
  return {segment:["hour","minute","second","period"][i],value,label:i===3 ? (value?"PM":"AM") : padTime(value)};
}
function clockLabel(time,seconds,twelve) {
  const part=i=>clockPart(time,i,twelve).label;
  return part(0)+":"+part(1)+(seconds?":"+part(2):"")+(twelve?" "+part(3):"");
}
function calendarSlot(parent,read,render) {
  const holder=part(parent,null,()=>({justifyContent:"center"}));
  each(holder,()=>[read()],v=>v.label,v=>{
    const slot=createView();
    content(slot,render(v));
    return slot;
  });
}

function timeSegments(node,props) {
  const record=new Uint32Array(7), active=signal(0), focused=signal(false);
  const time=signal(readTime(props.value??props.defaultValue));
  const twelve=()=>props.hourCycle==="h12", seconds=()=>props.precision==="second";
  const shown=()=>clockLabel(time(),seconds(),twelve());
  const field=element("input");
  prop(field,"style",{position:"absolute",left:0,right:0,top:0,bottom:0,padding:0,color:"transparent",backgroundColor:"transparent"});
  prop(field,"autoCorrect",false);
  bindProp(field,"readonly",()=>!!props.disabled);
  bindProp(field,"disabled",()=>!!props.disabled);
  bindProp(field,"accessibilityLabel",()=>props.accessibilityLabel);
  if ("accessibilityDescribedBy" in props) bindProp(field,"accessibilityDescribedBy",()=>props.accessibilityDescribedBy);
  bindProp(field,"value",shown);
  effect(()=>{
    record[3]=+twelve();
    record[4]=+seconds();
    record[5]=readTime(props.min);
    record[6]=readTime(props.max,86400);
    if (!record[4] && active()===2 || !record[3] && active()===3) active.set(0);
    if (props.disabled) focused.set(false);
  });
  effect(()=>{
    const incoming=readTime(props.value,null);
    if (incoming!=null && incoming!==time.peek()) {record[2]=0; time.set(incoming);}
  });
  function edit(action) {
    if (props.disabled) return;
    const old=time.peek();
    record[0]=old;
    record[1]=active.peek();
    timeEdit(record.buffer,action);
    active.set(record[1]);
    if (old!==record[0]) {
      time.set(record[0]);
      props.onChange?.({value:clockLabel(record[0],!!record[4],false)});
    }
  }
  prop(field,"onChange",value=>{
    const before=shown();
    let i=0, trail=0;
    while (i<value.length && value[i]===before[i]) i++;
    while (trail<Math.min(before.length,value.length)-i && value[ value.length-1-trail ]===before[before.length-1-trail]) trail++;
    const typed=value.slice(i,value.length-trail);
    if (!typed && value.length<before.length) edit(14);
    for (const ch of typed.normalize("NFKC")) {
      if (/^[0-9]$/.test(ch)) edit(+ch);
      else if (ch==="a"||ch==="A") edit(16);
      else if (ch==="p"||ch==="P") edit(17);
    }
    prop(field,"value",shown());
  });
  prop(field,"onFocus",()=>focused.set(true));
  prop(field,"onBlur",()=>{focused.set(false);edit(15);});
  insert(node,field);
  cond(node,focused,()=>{
    keymap.bind({up:()=>edit(10),down:()=>edit(11),left:()=>edit(12),right:()=>edit(13)},
      {when:"always",overFocused:true,repeat:true});
  },null,true);
  const items=computed(()=>[0,4,1,...(seconds()?[5,2]:[]),...(twelve()?[3]:[])]);
  each(node,items,i=>i,i=>{
    const sep=i>3;
    const item=sep ? createText(":") : createView();
    const selected=()=>focused() && active()===i;
    prop(item,"accessibilityElementsHidden",true);
    bindProp(item,"disabled",()=>!!props.disabled);
    bindProp(item,"class",()=>sep?props.separatorClass:project(props.segmentClass,"focus:",selected()));
    bindProp(item,"style",()=>sep?props.separatorStyle:props.segmentStyle);
    if (sep) return item;
    prop(item,"focusable",false);
    prop(item,"onPress",()=>{
      if (props.disabled) return;
      if (selected() && i===3) edit(time.peek()>=43200?16:17);
      else edit(18+i);
      prop(field,"__focus",true);
    });
    const entry=()=>clockPart(time(),i,twelve());
    if (props.renderSegment) calendarSlot(item,entry,props.renderSegment);
    else {
      const text=createText("");
      bindText(text,()=>entry().label);
      insert(item,text);
    }
    return item;
  });
}
export function TimeField(props) {
  const host=Object.getOwnPropertyDescriptors(props);
  delete host.accessibilityLabel;
  delete host.accessibilityDescribedBy;
  const node=root(Object.defineProperties({},host),null,()=>({flexDirection:"row",...props.style}));
  timeSegments(node,props);
  return node;
}
