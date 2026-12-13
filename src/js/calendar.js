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

// Civil months use year * 12 + month - 1. Keep a keyed owner per
// displayed month so navigating retains overlapping pages and their slots.
import { monthDates } from "nsh:rt";
const dateLabel = (y,m,d)=>String(y).padStart(4,"0")+"-"+padTime(m)+"-"+padTime(d);
const monthIndex = date=>Number(date.slice(0,4))*12+Number(date.slice(5,7))-1;
const firstDate = value=>Array.isArray(value)?value[0]:value;
function dateOnly(value) {
  if (typeof value!=="string" || !/^\d{4}-\d{2}-\d{2}(?:[T ]|$)/.test(value)) return null;
  const date=value.slice(0,10), stamp=Date.parse(date+"T00:00:00Z");
  return Number.isFinite(stamp) && new Date(stamp).toISOString().slice(0,10)===date && monthIndex(date)>=12 ? date : null;
}
function dateValue(value,range) {
  if (!range) return dateOnly(firstDate(value));
  return [dateOnly(firstDate(value)),dateOnly(Array.isArray(value)?value[1]:null)];
}
function isDateDisabled(rule,date,weekday) {
  if (!rule) return false;
  if (Array.isArray(rule)) return rule.includes(weekday);
  if (typeof rule==="function") return !!rule(date);
  if ("from" in rule || "to" in rule) return (!rule.from||date>=rule.from) && (!rule.to||date<=rule.to);
  return !!((rule.before&&date<rule.before)||(rule.after&&date>rule.after));
}
function dateSpan(date,start,end) {
  return (date===start?1:0)|(date===end?2:0)|(start<date&&date<end?4:0);
}
function dateEntry(kind,value,year=0,month=0) {
  return {kind,value,year,month,today:false,outside:false};
}
function datePart(parent,props,key,style) {
  return part(parent,()=>props[key+"Class"],()=>({...style,...props[key+"Style"]}));
}
function dateGrid(node,props,initial,change) {
  const now=new Date(), today=dateLabel(now.getFullYear(),now.getMonth()+1,now.getDate());
  const shown=signal(dateValue(initial,props.range)), reach=signal(null);
  const page=signal(monthIndex(firstDate(shown())||dateOnly(props.defaultMonth)||today));
  const mode=signal("day"), yearPage=signal(0);
  const months=computed(()=>Math.max(1,Math.trunc(props.numberOfMonths)||1));
  const years=computed(()=>props.yearRange??[now.getFullYear()-50,now.getFullYear()+50]);
  const firstDay=computed(()=>((Math.trunc(props.firstDayOfWeek)||0)%7+7)%7);
  const focus=signal(null), cursor=signal(null), cells=new Map();
  // Ask a pure matcher only once for a date, even where adjacent
  // pages overlap. Ignore a queued batch after disposal or replacement.
  const matcher=computed(()=>({rule:props.disabledMatcher,answers:new Map(),pending:new Set(),revision:signal(0)}));
  let live=true;
  cleanup(()=>{live=false;});
  function blocked(date,weekday) {
    const request=matcher();
    const {rule,answers,pending,revision}=request;
    if (typeof rule!=="function") return isDateDisabled(rule,date,weekday);
    if (answers.has(date)) return answers.get(date);
    revision();
    if (!pending.size) queueMicrotask(()=>{
      if (!live || untracked(matcher)!==request) return;
      for (const day of pending) answers.set(day,!!rule(day));
      pending.clear();
      revision.update(v=>v+1);
    });
    pending.add(date);
    return false;
  }
  const dates=new Uint32Array(42);
  const rows={flexDirection:"row"};
  const state=()=>{
    const val=shown();
    return Array.isArray(val)?val:[val,null];
  };
  function show(value) {
    const start=firstDate(value);
    batch(()=>{
      reach.set(null);
      shown.set(value);
      if (start) page.set(monthIndex(start));
    });
  }
  effect(()=>{
    const value=props.value, range=props.range;
    if (value!==undefined) show(dateValue(value,range));
  });
  function select(date) {
    const [start,end]=state();
    const half=props.range && (!start || !!end || date<start);
    const next=props.range?(half?[date,null]:[start,date]):date;
    batch(()=>{show(next);change(next,half);});
  }
  function move(dir) {
    reach.set(null);
    if (mode()==="year") yearPage.update(p=>p+20*dir);
    else if (mode()==="day") page.update(p=>Math.min(120000-months(),Math.max(12,p+dir)));
  }
  function toggle(next) {
    if (mode()===next) mode.set("day");
    else {
      const [from,to]=years();
      const year=Math.max(from,Math.min(to-1,Math.floor(page()/12)));
      yearPage.set(from+Math.floor((year-from)/20)*20);
      mode.set(next);
    }
  }
  function item(parent,entry,label,press,selected,disabled,column=false) {
    const box=createView();
    if ("itemClass" in props) bindProp(box,"class",()=>props.itemClass);
    if (column || "itemStyle" in props) bindProp(box,"style",()=>column?
      {...props.itemStyle,flex:1,minWidth:0}:props.itemStyle);
    prop(box,"role",press?"button":entry.kind==="weekday"?"columnheader":"header");
    if (typeof label==="function") bindProp(box,"accessibilityLabel",label);
    else prop(box,"accessibilityLabel",label);
    if (disabled) bindProp(box,"disabled",disabled);
    if (selected || disabled) {
      const flags=computed(()=>(selected?.()?1:0)|(disabled?.()?2:0));
      bindProp(box,"accessibilityState",()=>{
        const v=flags();
        return {...(v&1?{selected:true}:{}),...(v&2?{disabled:true}:{})};
      });
    }
    if (press) prop(box,"onPress",()=>{if (!disabled?.()) press();});
    content(box,props.renderItem?props.renderItem(entry):String(typeof label==="function"?label():entry.value));
    if (parent) insert(parent,box);
    return box;
  }

  const head=datePart(node,props,"header",rows);
  function arrow(previous) {
    const key=previous?"previous":"next";
    item(head,dateEntry(key,0),()=>props[key+"AccessibilityLabel"]??(previous?"‹":"›"),
      ()=>move(previous?-1:1),null,()=>mode()==="month"||mode()==="year"&&
        (previous?yearPage()<=years()[0]:yearPage()+20>=years()[1]));
  }
  arrow(true);
  each(head,()=>Array.from({length:months()},(_,i)=>page()+i),p=>months()>1?-p:p,p=>{
    const year=Math.floor(p/12), month=p%12+1;
    const multi=months()>1;
    const title=createView();
    prop(title,"style",{flexDirection:"row",flex:1,justifyContent:"center"});
    item(title,dateEntry("monthToggle",month,year,month),String(month),multi?null:()=>toggle("month"),()=>mode()==="month");
    if (!multi) item(title,dateEntry("yearToggle",year,year),String(year),()=>toggle("year"),()=>mode()==="year");
    return title;
  });
  arrow(false);
  const body=datePart(node,props,"body",rows);
  function dayCell(row,month,year,code,weekday) {
    const m=Math.floor(code/100)%100, d=code%100;
    const date=dateLabel(Math.floor(code/10000),m,d);
    const entry={...dateEntry("day",d,year,month),date,today:date===today,outside:month!==m};
    const disabled=computed(()=>blocked(date,weekday));
    // Bits 0..7 match the core data mask. The high bit here is an
    // independent selection bit: a preview is never an AX selection.
    const marks=computed(()=>{
      const value=shown(), start=firstDate(value), end=Array.isArray(value)?value[1]:null;
      let flags=(entry.today?64:0)|(entry.outside?128:0);
      if (!start) return flags;
      if (end) flags|=dateSpan(date,start,end);
      else if (Array.isArray(value)) {
        const hover=reach();
        if (hover && hover>=start) flags|=dateSpan(date,start,hover)<<3;
      }
      if (date===start || end && date>=start && date<=end) flags|=256;
      return flags;
    });
    const cell=item(row,entry,date,()=>select(date),()=>!!(marks()&256),disabled,true);
    bindProp(cell,"__dataFlags",()=>marks()&255);
    const hover=()=>{if (!disabled() && reach.peek()!==date) reach.set(date);};
    prop(cell,"onMouseMove",hover);
    prop(cell,"onMouseLeave",()=>{if(reach.peek()===date) reach.set(null);});
    if (entry.outside) { prop(cell,"focusable",false); return; }
    const slot={cell,disabled};
    cells.set(date,slot);
    cleanup(()=>{if (cells.get(date)===slot) cells.delete(date);});
    bindProp(cell,"focusable",()=>date===stop() && !disabled());
    prop(cell,"onFocus",()=>{focus.set(date);cursor.set(date);hover();});
    prop(cell,"onBlur",()=>{if (focus.peek()===date) focus.set(null);});
  }
  const revision=signal(0);
  const stop=computed(()=>{
    revision();
    const enabled=d=>cells.has(d)&&!cells.get(d).disabled();
    const start=firstDate(shown());
    for(const d of [cursor(),start,today]) if(enabled(d)) return d;
    let first=null;
    for(const [d,cell] of cells) if((first==null||d<first)&&!cell.disabled()) first=d;
    return first;
  });
  function drawMonth(p,first) {
    const year=Math.floor(p/12), month=p%12+1;
    const panel=createView();
    bindProp(panel,"class",()=>props.monthClass);
    bindProp(panel,"style",()=>({flex:1,...props.monthStyle}));
    const weekdays=datePart(panel,props,"row",rows);
    for (let i=0;i<7;i++) {
      const day=(first+i)%7;
      item(weekdays,dateEntry("weekday",day),String(day),null,null,null,true);
    }
    const count=monthDates(p,first,dates.buffer);
    for (let i=0;i<count;i+=7) {
      const week=datePart(panel,props,"row",rows);
      for (let j=0;j<7;j++) dayCell(week,month,year,dates[i+j],(first+j)%7);
    }
    revision.update(n=>n+1);
    return panel;
  }
  each(body,()=>{
    if(mode()==="day") return Array.from({length:months()},(_,i)=>(page()+i)*7+firstDay());
    return [mode()==="month"?-1:-(yearPage()+2)];
  },key=>key,key=>{
    if (key>=0) return drawMonth(Math.floor(key/7),key%7);
    const panel=createView();
    prop(panel,"style",{flex:1});
    const byMonth=key===-1, year=Math.floor(page()/12);
    const start=byMonth?1:yearPage(), end=byMonth?13:Math.min(start+20,years()[1]);
    let row;
    for(let n=start;n<end;n++) {
      if ((n-start)%(byMonth?3:5)===0) row=datePart(panel,props,"row",rows);
      const entry=byMonth?dateEntry("month",n,year,n):dateEntry("year",n,n);
      item(row,entry,String(n),()=>{
        page.set(byMonth?year*12+n-1:n*12+page()%12);
        mode.set("day");
      },()=>byMonth?n===page()%12+1:n===Math.floor(page()/12),null,true);
    }
    return panel;
  });
  const pendingFocus=signal(null);
  effect(()=>{
    const key=pendingFocus();
    if(!key) return;
    revision();
    const next=cells.get(key);
    if (next) {
      pendingFocus.set(null);
      if (!next.disabled()) prop(next.cell,"__focus",true);
    }
  });
  function step(days,months=0) {
    const original=days;
    const current=focus.peek();
    if (!current) return;
    const d=new Date(current+"T00:00:00Z");
    let skip=days;
    if(months) {
      const day=d.getUTCDate();
      d.setUTCMonth(d.getUTCMonth()+months+1,0);
      d.setUTCDate(Math.min(day,d.getUTCDate()));
      skip=Math.sign(months);
    } else {
      if(days==="home" || days==="end") {
        const back=(d.getUTCDay()+7-firstDay())%7;
        skip=days==="home"?1:-1;
        days=skip===1?-back:6-back;
      }
      d.setUTCDate(d.getUTCDate()+days);
    }
    for(let i=0;i<=366;i+=Math.abs(skip)) {
      if(d.getUTCFullYear()<=0 || d.getUTCFullYear()>9999) return;
      const date=d.toISOString().slice(0,10);
      if (date===current) return;
      const request=matcher();
      const disabled=blocked(date,d.getUTCDay());
      if (request.pending.has(date)) {
        queueMicrotask(()=>{
          if (live && focus.peek()===current && request===untracked(matcher) && request.answers.has(date))
            step(original,months);
        });
        return;
      }
      if(!disabled) {
        batch(()=>{
          cursor.set(date);
          if(!cells.has(date)) page.set(monthIndex(date));
          pendingFocus.set(date);
        });
        return;
      }
      d.setUTCDate(d.getUTCDate()+skip);
    }
  }
  cond(node,()=>!!focus(),()=>{
    keymap.bind({left:()=>step(-1),right:()=>step(1),up:()=>step(-7),down:()=>step(7),
      home:()=>step("home"),end:()=>step("end"),pageup:()=>step(0,-1),pagedown:()=>step(0,1),
      "shift+pageup":()=>step(0,-12),"shift+pagedown":()=>step(0,12)},
      {when:"notEditing",repeat:true});
  },null,true);
  return ()=>{const day=stop(); if(day) pendingFocus.set(day);};
}
export function Calendar(props) {
  const node=root(props);
  dateGrid(node,props,props.value===undefined?props.defaultValue:props.value,
    (value,half)=>(half?props.onChangeStart:props.onChange)?.({value}));
  return node;
}

function pickerDateText(date,time,props) {
  if (!date) return "";
  const twelve=props.hourCycle==="h12", seconds=props.timePrecision==="second";
  if (props.dateFormat==null)
    return date.replaceAll("-","/")+(props.timePrecision?" "+clockLabel(time,seconds,twelve):"");
  const h=clockPart(time,0,false).label, m=clockPart(time,1,false).label, s=clockPart(time,2,false).label;
  const map={"%":"%",F:date,Y:date.slice(0,4),y:date.slice(2,4),m:date.slice(5,7),d:date.slice(8),
    H:h,M:m,S:s,I:clockPart(time,0,true).label,p:time<43200?"AM":"PM",R:h+":"+m,T:h+":"+m+":"+s};
  let invalid=false;
  const label=props.dateFormat.replace(/%(.?)/g,(_,key)=>{
    if (!Object.hasOwn(map,key)) invalid=true;
    return map[key]??"";
  });
  return invalid?"":label;
}

export function DatePicker(props) {
  const own=signal(props.defaultValue??null), edited=signal(null);
  const value=()=>props.value===undefined?own():props.value;
  const current=computed(()=>dateValue(value(),props.range));
  const times=computed(()=>{
    const edit=edited();
    if(edit && edit.value===value()) return edit.times;
    const raw=value();
    const a=readTime(firstDate(raw)?.slice(11),readTime(props.defaultTime));
    const b=Array.isArray(raw)?readTime(raw[1]?.slice(11),a):a;
    return [a,b];
  });
  const editsTime=()=>!!props.timePrecision && !props.range;
  const time=i=>clockLabel(times()[i],props.timePrecision==="second",false);
  function timed(v) {
    const stamp=(d,i)=>d && props.timePrecision?d+"T"+time(i):d;
    return Array.isArray(v)?[stamp(v[0],0),stamp(v[1],1)]:stamp(v,0);
  }
  const shown=computed(()=>{
    const v=current(), stamp=(d,i)=>pickerDateText(d,times()[i],props);
    if (!Array.isArray(v)) return stamp(v,0);
    return v[0]&&v[1]?[stamp(v[0],0),stamp(v[1],1)].join(" - "):"";
  });
  const owner=createView(), trigger=props.trigger??createView();
  const width=signal(0), focused=signal(false);
  const panel=Object.create(props,{
    align:{get:()=>props.align??"start"},
    popupStyle:{get:()=>({minWidth:width(),...props.popupStyle})}
  });
  const state=popupState(panel);
  const open=()=>!props.disabled && state.open();
  const toggle=()=>{if (!props.disabled) state.request(!open(),"triggerPress");};
  const cancel=()=>state.cancel("cancel","closeOnEscape");
  function report(v) {
    if (props.value===undefined) own.set(v);
    props.onChange?.({value:v});
  }
  function clear() {
    if (!props.cleanable || props.disabled || !firstDate(current())) return;
    batch(()=>{
      edited.set(null);
      report(props.range?[null,null]:null);
      state.request(false,"select");
    });
  }
  function pick(v,half) {
    if (props.disabled) return;
    if (half) { props.onChangeStart?.({value:timed(v)}); return; }
    // Desktop keeps the popup open for the time. Picking the same
    // day a second time confirms it without reporting a duplicate edit.
    if (editsTime()) {
      if (v===current()) state.request(false,"select");
      else report(timed(v));
    } else {
      report(timed(v));
      state.request(false,"select");
    }
  }
  effect(()=>{if(props.disabled) {state.reset();focused.set(false);}});
  forwardClasses(owner,props);
  forward(owner,props,"style");
  for (const k of ["accessibilityLabel","accessibilityDescribedBy","disabled","testID"]) forward(trigger,props,k);
  prop(trigger,"role","combobox");
  bindProp(trigger,"accessibilityValue",()=>shown()?{text:shown()}:null);
  bindProp(trigger,"accessibilityState",()=>({expanded:open(),hasPopup:true}));
  prop(trigger,"onLayout",e=>width.set(e.bounds.size.width));
  prop(trigger,"onFocus",()=>focused.set(true));
  prop(trigger,"onBlur",()=>focused.set(false));
  prop(trigger,"onPress",toggle);
  if (!("trigger" in props)) {
    const text=createText("");
    bindText(text,shown);
    insert(trigger,text);
  }
  insert(owner,trigger);
  cond(owner,()=>focused()&&!props.disabled,()=>{
    keymap.bind({enter:toggle,backspace:clear,delete:clear},{when:"notEditing",overFocused:true});
  },null,true);
  if ("cleanable" in props) cond(owner,()=>props.cleanable&&!!firstDate(current()),()=>{
    const clearButton=createView();
    prop(clearButton,"role","button");
    prop(clearButton,"focusable",false);
    forward(clearButton,props,"disabled");
    bindProp(clearButton,"accessibilityLabel",()=>props.clearButtonAccessibilityLabel);
    bindProp(clearButton,"class",()=>props.clearButtonClass);
    bindProp(clearButton,"style",()=>props.clearButtonStyle);
    prop(clearButton,"onPress",clear);
    content(clearButton,props.clearButton??"×");
    return clearButton;
  });
  function render(box) {
    hostControl(box,{}, {onCancel:cancel});
    if ("header" in props) content(box,props.header);
    const body=datePart(box,props,"content");
    if ("presets" in props) cond(body,()=>!!props.presets?.length,()=>{
      const choices=createView();
      bindProp(choices,"class",()=>props.presetsClass);
      bindProp(choices,"style",()=>props.presetsStyle);
      each(choices,()=>props.presets,p=>p,p=>{
        const button=createView();
        prop(button,"role","button");
        prop(button,"focusable",false);
        prop(button,"accessibilityLabel",p.label);
        if (p.description) prop(button,"accessibilityDescription",p.description);
        bindProp(button,"class",()=>props.presetClass);
        bindProp(button,"style",()=>props.presetStyle);
        prop(button,"onPress",()=>{
          if (props.disabled) return;
          const fallback=readTime(props.defaultTime);
          const a=readTime(firstDate(p.value)?.slice(11),fallback);
          const b=Array.isArray(p.value)?readTime(p.value[1]?.slice(11),fallback):a;
          batch(()=>{
            edited.set({value:value(),times:[a,b]});
            report(timed(dateValue(p.value,props.range)));
            state.request(false,"select");
          });
        });
        content(button,p.label);
        if(p.description) {
          const desc=createText(p.description);
          bindProp(desc,"class",()=>props.presetDescriptionClass);
          bindProp(desc,"style",()=>props.presetDescriptionStyle);
          insert(button,desc);
        }
        return button;
      });
      return choices;
    });
    const main=part(body), grid=datePart(main,props,"calendar");
    const focusDay=dateGrid(grid,Object.create(props,{value:{get:current}}),current(),pick);
    cond(main,editsTime,()=>{
      const line=createView();
      bindProp(line,"class",()=>props.timeClass);
      bindProp(line,"style",()=>({flexDirection:"row",alignItems:"center",justifyContent:"space-between",...props.timeStyle}));
      if ("timeLabel" in props) content(line,props.timeLabel);
      const field=datePart(line,props,"timeField",{flexDirection:"row"});
      timeSegments(field,Object.create(props,{
        value:{get:()=>time(0)},precision:{get:()=>props.timePrecision},
        accessibilityLabel:{get:()=>props.timeAccessibilityLabel},
        onChange:{value:e=>{
          if (props.disabled) return;
          edited.set({value:value(),times:[readTime(e.value),times()[1]]});
          if(current()) report(timed(current()));
        }}
      }));
      return line;
    });
    if ("footer" in props) content(box,props.footer);
    focusDay();
  }
  return mountAnchored(owner,trigger,panel,{...state,open},false,null,render);
}
