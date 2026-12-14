import {mount,Text} from "nsh";
import {createRichEditor,history,undo,redo,setTextSelection,type RichNodeJSON,type RichTransactionJSON} from "nsh/base";
function check(ok:boolean,label:string) { if (!ok) throw Error(label); }
const p=(text:string):RichNodeJSON=>({type:"paragraph",content:[{type:"text",text}]});
const q=(...content:RichNodeJSON[]):RichNodeJSON=>({type:"blockquote",content});
const edit=(content:RichNodeJSON[])=>createRichEditor({content,plugins:[history({})]});
function replace(from:number,to:number,content:RichNodeJSON[]=[],openStart=0,openEnd=0):RichTransactionJSON {
  return {steps:[{stepType:"replace",from,to,...(content.length ? {slice:{content,openStart,openEnd}} : {})}]};
}
function expect(e:ReturnType<typeof edit>,text:string,a:number,b=a) {
  check(e.getText()===text && e.selection.anchor===a && e.selection.head===b,
    text+" got "+e.getText()+" "+e.selection.anchor+".."+e.selection.head);
}
// NSH model/node.rs replace_basic, replace_open_slices_nested and replace_utf16.
const pair=()=>edit([p("hello"),p("world")]);
const split=pair();
split.dispatch(replace(2,2,[p("llo"),p("wo")],1,1));
expect(split,"hllo\nwoello\nworld",1);
check(split.run(undo()),"undo split");
expect(split,"hello\nworld",1);
check(split.run(redo()),"redo split");
expect(split,"hllo\nwoello\nworld",1);
const join=pair();
join.run(setTextSelection(12,2));
join.applyTransaction(replace(3,10));
expect(join,"herld",5,2);
check(join.run(undo()),"undo join");
expect(join,"hello\nworld",12,2);

const nested=()=>edit([q(p("abc")),p("def")]);
const quote=nested();
quote.run(setTextSelection(9));
quote.dispatch(replace(9,9,[p("ne"),p("two")],1,1));
expect(quote,"abc\ndne\ntwoef",16);
const mixed=nested();
mixed.run(setTextSelection(3,10));
mixed.dispatch(replace(3,10,[q(p("x")),p("y")],2,1));
expect(mixed,"ax\nyf",3,8);
check(mixed.getJSON().content?.[0].type==="blockquote","preserve quote");
const utf=edit([p("a😀中b")]);
utf.run(setTextSelection(6));
utf.dispatch(replace(2,4));
expect(utf,"a中b",4);

const structural=pair();
let protectedText=false;
try {structural.dispatch({steps:[{stepType:"replace",from:1,to:2,structure:true}]});}
catch {protectedText=true;}
check(protectedText,"structure cannot consume text");
structural.dispatch({steps:[{stepType:"replace",from:6,to:8,structure:true}]});
expect(structural,"helloworld",1);
const moved=pair();
moved.run(setTextSelection(3));
moved.dispatch(replace(0,7,[p("yo")]));
expect(moved,"yo\nworld",5);
const fail=nested();
for (const tr of [replace(3,10),replace(3,3,[p("z")],3,3),replace(3,3,[p("z")]),
    replace(0,12),{steps:[...replace(3,3,[p("ne"),p("two")],1,1).steps,...replace(3,100).steps]}]) {
  let rejected=false;
  try {fail.dispatch(tr);} catch {rejected=true;}
  check(rejected && fail.undoDepth===0,"invalid step was applied");
  expect(fail,"abc\ndef",2);
}
mount(()=><Text>rich slices passed</Text>);
