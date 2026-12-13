import { terminal as termOp } from "nsh:rt";

// The sink's value is cumulative, including marked text. No feedback to
// the screen until the application echoes it through write().
function terminalSink(send,live,mark) {
  let sent="",pending,composing=false,clearing=false,boundary=0;
  function change(value) {
    if (composing && !live()) {pending=value;return;}
    const previous=sent;
    sent=value;
    if (clearing && !value.startsWith(previous)) {clearing=false;return;}
    if (value.startsWith(previous)) {send(value.slice(previous.length));return;}
    const old=Array.from(previous),next=Array.from(value);
    let n=0;
    while (n<old.length && old[n]===next[n]) n++;
    if (composing) n=Math.max(n,Math.min(boundary,old.length));
    const erase=composing || n===next.length ? old.length-n : 0;
    send("\x7f".repeat(erase)+next.slice(n).join(""));
  }
  return {
    onChange:e=>change(e.value),
    onCompositionChange(e) {
      if (!composing && e.composing) boundary=Array.from(sent).length;
      composing=e.composing;
      mark(composing && !live()?e.text:null);
      if (!composing && pending!==undefined) {
        const value=pending;
        pending=undefined;
        change(value);
      }
    },
    onKeyPress:e=>{if (e.key==="Backspace" && !sent && !composing) send("\x7f");},
    clear(input) {
      if (sent && input && !composing) {
        clearing=true;
        input.setSelection(0,sent.length);
        input.insertText("");
      }
    }
  };
}
function terminalPaste(value,bracketed) {
  let text=value.replace(/\r\n?|\n/g,"\r");
  const open="\x1b[200~",end="\x1b[201~";
  if (text.includes("\x1b")) {
    const result=[];
    for (const ch of text) {
      result.push(ch);
      if (ch!=="~" || result.length<6) continue;
      const suffix=result.slice(-6).join("");
      if (suffix===open || suffix===end) result.length-=6;
    }
    text=result.join("");
  }
  return bracketed?open+text+end:text;
}
function terminalBindings(send,mode,submit) {
  const keys={enter:submit};
  const fixed=(key,value)=>{keys[key]=()=>send(value);};
  for (const [key,value] of Object.entries({backspace:"\x7f",escape:"\x1b",tab:"\t","shift+tab":"\x1b[Z",
    "alt+left":"\x1bb","alt+right":"\x1bf","alt+backspace":"\x1b\x7f",
    "cmd+backspace":"\x15","cmd+left":"\x01","cmd+right":"\x05"})) fixed(key,value);
  for (let i=0;i<26;i++) fixed("ctrl+"+String.fromCharCode(97+i),String.fromCharCode(i+1));
  for (const [i,s] of ["OP","OQ","OR","OS","[15~","[17~","[18~","[19~","[20~","[21~","[23~","[24~"].entries())
    fixed("f"+(i+1),"\x1b"+s);
  for (let i=0;i<8;i++) {
    const prefix=(i&4?"ctrl+":"")+(i&1?"shift+":"")+(i&2?"alt+":"");
    for (const [k,v] of Object.entries({up:"A",down:"B",right:"C",left:"D",home:"H",end:"F"})) {
      if (keys[prefix+k]) continue;
      if (i) fixed(prefix+k,"\x1b[1;"+(i+1)+v);
      else keys[k]=()=>send((mode()&2?"\x1bO":"\x1b[")+v);
    }
    for (const [k,v] of Object.entries({delete:3,pageup:5,pagedown:6}))
      fixed(prefix+k,"\x1b["+v+(i?";"+(i+1):"")+"~");
  }
  keymap.bind(keys,{when:"always",repeat:true,forFocus:true});
}
function terminalPaint(node,text,runs) {
  if (!text || runs.length===6 && !(runs[2]|runs[3]|runs[4])) {setText(node,text);return;}
  const hex=value=>value?"#"+(value&0xffffff).toString(16).padStart(6,"0"):undefined;
  const attr=[];
  for (let i=1;i<runs.length;i+=5) {
    const flags=runs[i+1];
    let fg=hex(runs[i+2]),bg=hex(runs[i+3]);
    if (flags&64) [fg,bg]=[bg??"#ffffff",fg??"#000000"];
    if (flags&32) fg=(fg??"#808080")+"88";
    if (flags&128) fg="#00000000";
    attr.push(runs[i],flags&23,0,0,0,fg,bg,0);
  }
  richText(node,text,attr,8);
}
export function Terminal(props) {
  const handle=termOp(0,Math.max(0,Math.min(0xffffffff,Math.trunc(props.scrollback??1000))));
  const size=signal(null),state=signal(new Uint32Array([24,0,0,1,80,24])),count=signal(24);
  const active=signal(false),marked=signal(null);
  const height=()=>Math.max(1,props.lineHeight??18);
  const font=()=>Math.max(1,props.fontSize??13);
  const cell=computed(()=>Math.max(.1,tableWidth("0000000000",font(),true)/10));
  let live=true,first=true,timer,input;
  function send(data) {if (data && live) props.onData?.({data});}
  function apply([data,payload]) {
    const next=new Uint32Array(data);
    batch(()=>{count.set(next[0]);state.set(next);});
    let start=0;
    for (let i=6;live && i<next.length;i+=2) {
      const end=next[i+1],value=payload.slice(start,end);
      if (next[i]===0) props.onBell?.();
      if (next[i]===1) props.onTitleChange?.({title:value});
      if (next[i]===2) send(value);
      start=end;
    }
  }
  const sink=terminalSink(send,()=>props.sendComposing,mark=>marked.set(mark));
  function clearInput(){if(live) sink.clear(input);}
  function submit(){send("\r");clearInput();}
  function focus(){if(live) input?.focus();}
  function write(text){if (live) apply(termOp(1,handle,String(text)));}
  // The keyboard sink is the single labeled accessibility target.
  const host=Object.getOwnPropertyDescriptors(props);
  delete host.accessibilityLabel;
  const node=root(Object.defineProperties({},host),null,()=>({overflow:"hidden",...flattenStyle(props.style)}),null,null,null,{
    write,reset:()=>write("\x1bc"),text:async()=>live?termOp(4,handle):"",focus,clearInput
  });
  cleanup(()=>{live=false;clearTimeout(timer);input=undefined;termOp(5,handle);});
  prop(node,"onPress",focus);
  prop(node,"focusable",false);
  const list=element("list");
  prop(list,"style",{flex:1,minHeight:0});
  prop(list,"alignment","bottom");
  prop(list,"selectable",true);
  prop(list,"maintainVisibleContentPosition",{autoscrollToBottomThreshold:1});
  prop(list,"onLayout",e=>{
    const last=size.peek(),s=e.bounds.size;
    if (s.width!==last?.width || s.height!==last?.height) size.set(s);
    props.onLayout?.(e);
  });
  insert(node,list);
  effect(()=>{
    const frame=size();
    if (!frame?.width || !frame.height) return;
    const cols=Math.max(1,Math.min(65535,Math.floor(frame.width/cell())));
    const rows=Math.max(1,Math.min(65535,Math.floor(frame.height/height())));
    clearTimeout(timer);
    if (!first && cols===state.peek()[4] && rows===state.peek()[5]) return;
    const fit=()=>{
      if(!live) return;
      first=false;
      apply(termOp(2,handle,cols,rows));
      props.onResize?.({cols,rows});
    };
    if (first) untracked(fit); else timer=setTimeout(fit,80);
  });
  // The list source changes only when the number of retained rows changes.
  // One revision read per mounted slot, no JS array for the whole history.
  optionList(list,()=>({length:count(),at:i=>i}),height(),2,index=>{
    const row=createView(),text=createText("");
    let stamp=0,previous=-1;
    bindProp(row,"style",()=>({height:height(),overflow:"hidden"}));
    bindProp(text,"style",()=>({fontSize:font(),fontFamily:props.fontFamily??"monospace",height:height(),lineHeight:height(),numberOfLines:1}));
    insert(row,text);
    effect(()=>{
      const slot=index(),n=state()[0];
      if (!live || slot==null || slot>=n) return;
      const result=termOp(3,handle,slot,slot===previous?stamp:0);
      if (!result) return;
      const data=new Uint32Array(result[0]);
      previous=slot;stamp=data[0];
      terminalPaint(text,result[1],data);
    });
    cond(row,()=>{
      const s=state();
      return active() && index()===s[0]-s[5]+s[2] && (!!(s[3]&1) || marked()!=null);
    },()=>{
      const cursor=createView(),label=createText("");
      bindProp(cursor,"class",()=>props.cursorClass);
      bindProp(cursor,"style",()=>({position:"absolute",top:0,left:state()[1]*cell(),height:height(),
        ...(marked()!=null?{}:{width:cell(),...(!props.cursorClass && {backgroundColor:"#80808088"}),...props.cursorStyle})}));
      bindText(label,()=>marked()??"");
      bindProp(label,"style",()=>({fontSize:font(),lineHeight:height(),textDecorationLine:"underline"}));
      insert(cursor,label);
      return cursor;
    });
    return row;
  },true,true);
  cond(node,active,()=>{terminalBindings(send,()=>state.peek()[3],submit);},null,true);
  const field=Input({
    ref:r=>{input=r;},value:"",caret:false,autoCorrect:false,autoCapitalize:"none",pasteBehavior:"report",submitBehavior:"submit",
    get accessibilityLabel(){return props.accessibilityLabel;},
    get style() {
      const s=state(),lh=height();
      return {position:"absolute",left:s[1]*cell(),top:s[2]*lh+Math.max(0,(size()?.height??0)-s[5]*lh),
        height:lh,width:1,opacity:.02,pointerEvents:"none",padding:0,borderWidth:0,backgroundColor:"#00000000",color:"#00000000"};
    },
    onFocus:()=>active.set(true),onBlur:()=>active.set(false),
    onChange:sink.onChange,onCompositionChange:sink.onCompositionChange,onKeyPress:sink.onKeyPress,
    onPaste:e=>send(terminalPaste(e.text,!!(state.peek()[3]&4))),onSubmit:submit
  });
  insert(node,field);
  return node;
}
