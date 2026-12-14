import {mount,Text} from "nsh";
import {history,createRichEditor,undo,redo,setTextSelection,insertText,setMeta,type RichStepJSON} from "nsh/base";
// Capture text, selection, undo depth and redo depth on the same inputs
// as the desktop nsh runner. A fully overwritten edit has no redo step.
let n=0;
const r=(from:number,to:number,text:string):RichStepJSON=>({stepType:"replace",from,to,...(text?{slice:{content:[{type:"text",text}]}}:{})});
function test(name:string,local:RichStepJSON[],remote:RichStepJSON[],expected:string){
 const e=createRichEditor({content:"abcdef",plugins:[history({newGroupDelay:10000})]});
 const log=()=>[e.getText(),e.selection.head,e.undoDepth,e.redoDepth].join("/");

 e.run(setTextSelection(3));
 e.dispatch({steps:local});
 e.dispatch({steps:remote,meta:{addToHistory:false}});
 const before=log();
 if (!e.can(undo()) || !e.run(undo())) throw Error(name+" undo");
 const after=log(), redone=e.run(redo());
 if (before+" "+after !== expected || (redone ? log()!==before : after!==log() || e.redoDepth!==0))
   throw Error(name+" "+before+" "+after+" "+log());
 e.dispose();
 ++n;
}
test("inner",[r(3,3,"xy")],[r(4,4,"R")],"abxRycdef/6/1/0 abcdef/3/0/1");
test("left",[r(3,3,"xy")],[r(2,4,"R")],"aRycdef/4/1/0 aRcdef/3/0/1");
test("right",[r(3,3,"xy")],[r(4,7,"R")],"abxRef/5/1/0 abRef/4/0/1");
test("middle",[r(3,5,"xy")],[r(4,4,"R")],"abxRyef/3/1/0 abcdef/3/0/1");
test("before",[r(3,5,"xy")],[r(1,4,"R")],"Ryef/2/1/0 Rcdef/2/0/1");
test("all",[r(3,5,"xy")],[r(2,6,"R")],"aRf/3/1/0 aRf/3/0/0");
test("exact",[r(3,5,"xy")],[r(3,5,"R")],"abRef/3/1/0 abcdef/3/0/1");
test("deleted",[r(3,5,"")],[r(3,3,"R")],"abRef/4/1/0 abRcdef/4/0/1");
test("multi",[r(3,3,"xy")],[r(1,1,"P"),r(10,10,"Q")],"PabxycdefQ/6/1/0 PabcdefQ/4/0/1");
test("both",[r(2,2,"X"),r(6,6,"Y")],[r(3,3,"Z"),r(7,7,"K")],"aXZbcdKYef/5/1/0 aZbcdKef/4/0/1");
test("unrecorded",[r(2,3,"X"),r(4,6,"Y")],[r(1,1,"Z"),r(5,5,"K")],"ZaXcKYf/4/1/0 ZabcKdef/4/0/1");
// An edit made between undo and redo must map across both branches.
const branch=createRichEditor({content:"abcdefgh",plugins:[history({newGroupDelay:10000})]});
branch.run(setTextSelection(4));
branch.run(insertText("XYZ"));
branch.run(setMeta("closeHistory$",true));
branch.dispatch({steps:[r(1,1,"F"),r(9,10,"G")]});
branch.run(undo());
branch.dispatch({steps:[r(2,3,"W"),r(4,5,"L")],meta:{addToHistory:false}});
for (const [cmd,text,head] of [[undo(),"aWcdefgh",4],[redo(),"aWcLYZdefgh",7],[redo(),"FaWcLYZdGfgh",8]] as const) {
  if (!branch.run(cmd) || branch.getText()!==text || branch.selection.head!==head) throw Error("branch "+text);
}
branch.dispose();
mount(()=><Text>{"mapped "+n}</Text>);
