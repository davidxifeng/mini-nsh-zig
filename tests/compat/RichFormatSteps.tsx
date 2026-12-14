import {mount,Text} from "nsh";
import {createRichEditor,history,undo,redo,setTextSelection,defineSchema,
  type RichNodeJSON,type RichStepJSON} from "nsh/base";

function check(ok:boolean,label:string) { if (!ok) throw Error(label); }
const text=(text:string):RichNodeJSON=>({type:"text",text});
const bold={type:"bold"}, italic={type:"italic"};
const mark=(from:number,to:number,mark:{type:string},remove=false):RichStepJSON=>
  ({stepType:remove?"removeMark":"addMark",from,to,mark});
const h={type:"heading",attrs:{level:2},content:[text("abc")]};
const p={type:"paragraph",content:[text("def")]};
const e=createRichEditor({plugins:[history({})],content:[h,p,{type:"codeBlock",content:[text("ghi")]}]});
const runs=()=>e.doc.content!.slice(0,3).map(row=>row.content!.map(n=>n.text+":"+
  (n.marks??[]).map(m=>m.type).join("+")).join(",")).join("/");
e.run(setTextSelection(2,7));
const level={stepType:"attr",pos:0,attr:"level",value:4};
e.dispatch({steps:[mark(2,13,bold),mark(1,3,italic),level]});
check(runs()==="a:italic,b:italic+bold,c:bold/def:bold/ghi:" && e.doc.content![0].attrs!.level===4 &&
  e.selection.anchor===2 && e.selection.head===7 && e.undoDepth===1,"range, order and attribute "+runs());
check(e.run(undo()) && runs()==="abc:/def:/ghi:" && e.doc.content![0].attrs!.level===2,"undo");
check(e.run(redo()) && e.doc.content![0].attrs!.level===4,"redo");
e.applyTransaction({steps:[mark(1,9,bold,true),mark(1,2,{type:"code"}),mark(1,2,bold)]});
check(runs()==="a:code,b:italic,c:/def:/ghi:","code excludes other marks "+runs());
for (const bad of [mark(1,100,bold),mark(1,3,{type:"absent"}),{...level,pos:1},{stepType:"missing"}]) {
  let rejected=false;
  const old=JSON.stringify(e.doc), depth=e.undoDepth;
  try { e.dispatch({steps:[{...level,value:5},bad]}); } catch { rejected=true; }
  check(rejected && JSON.stringify(e.doc)===old && e.undoDepth===depth,"atomic failure "+bad.stepType);
}
const soft=createRichEditor({content:[{type:"paragraph",content:[text("a"),{type:"hardBreak"},text("b")]}]});
soft.dispatch({steps:[{stepType:"addNodeMark",pos:2,mark:bold}]});
check(soft.doc.content![0].content![1].marks?.[0].type==="bold","node mark");
soft.dispatch({steps:[{stepType:"removeNodeMark",pos:2,mark:bold}]});
check(!soft.doc.content![0].content![1].marks?.length,"remove node mark");
const schema=defineSchema({nodes:{doc:{content:"paragraph+",attrs:{lang:{default:"en"}}},
  paragraph:{content:"text*"},text:{}}});
const custom=createRichEditor({schema,content:[p],plugins:[history({})]});
custom.dispatch({steps:[{stepType:"docAttr",attr:"lang",value:"ja"}]});
const language=()=>custom.doc.attrs!.lang;
check(language()==="ja" && custom.run(undo()) && language()==="en","document attribute");
const remote=createRichEditor({content:[h,p],plugins:[history({})]});
remote.dispatch({steps:[mark(2,4,bold),level]});
remote.dispatch({steps:[{stepType:"replace",from:1,to:1,slice:{content:[text("X")]}}],meta:{addToHistory:false}});
check(remote.run(undo()) && remote.getText()==="Xabc\ndef" && remote.doc.content![0].attrs!.level===2 &&
  !remote.doc.content![0].content![0].marks?.length,"mapped formatting");
check(remote.run(redo()) && remote.doc.content![0].content![1].marks?.[0].type==="bold","mapped redo");
mount(()=><Text>format steps passed</Text>);
