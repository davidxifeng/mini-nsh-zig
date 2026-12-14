import {mount,Text} from "nsh";
import {createRichEditor,setTextSelection,history,undo,redo,type RichNodeJSON,type RichStepJSON} from "nsh/base";
const p=(text:string):RichNodeJSON=>({type:"paragraph",content:[{type:"text",text}]});
const q=(...content:RichNodeJSON[]):RichNodeJSON=>({type:"blockquote",content});
function check(ok:boolean,label:string) { if (!ok) throw Error(label); }
const e=createRichEditor({content:[p("abc"),p("def")],plugins:[history({})]});
e.run(setTextSelection(7,2));
const wrap:RichStepJSON={stepType:"replaceAround",from:0,to:10,gapFrom:0,gapTo:10,
  insert:1,slice:{content:[q()]},structure:true};
e.dispatch({steps:[wrap]});
check(e.getJSON().content?.[0].type==="blockquote" && e.selection.anchor===8 && e.selection.head===3,"wrap");
e.applyTransaction({meta:{"closeHistory$":true},steps:[{stepType:"replaceAround",from:0,to:12,gapFrom:1,gapTo:11,
  insert:0,structure:true}]});
check(e.getJSON().content?.length===2 && e.selection.anchor===7 && e.selection.head===2,"lift");
check(e.run(undo()) && e.selection.head===3,"undo lift");
check(e.run(redo()) && e.selection.head===2,"redo lift");

const mixed=createRichEditor({content:[p("abc"),q(p("def"),p("xyz")),p("ghi")],plugins:[history({})]});
mixed.run(setTextSelection(2,9));
// Exact gap and open depths from NSH's replace_range_with on this selection.
mixed.dispatch({steps:[{stepType:"replaceAround",from:2,to:11,gapFrom:9,gapTo:10,insert:1,
  slice:{content:[p("Z"),q()],openStart:1,openEnd:1}}]});
check(mixed.getText()==="aZf\nxyz\nghi" && mixed.selection.anchor===2 && mixed.selection.head===3,"open gap");
check(mixed.run(undo()) && mixed.selection.head===9,"restore gap");

const mid=createRichEditor({content:[p("abcdefgh")],plugins:[history({})]});
mid.run(setTextSelection(4));
mid.dispatch({steps:[{stepType:"replaceAround",from:2,to:8,gapFrom:3,gapTo:6,insert:1,
  slice:{content:[{type:"text",text:"()"}]}}]});
check(mid.getText()==="a(cde)h" && mid.selection.head===4,"inline gap");
for (const step of [{...wrap,gapTo:8},{...wrap,gapFrom:2,gapTo:4},{...wrap,insert:99}]) {
  let rejected=false;
  try {e.dispatch({steps:[step]});} catch {rejected=true;}
  check(rejected && e.getText()==="abc\ndef" && e.selection.head===2,"guard gap");
}
mount(()=><Text>rich around passed</Text>);
