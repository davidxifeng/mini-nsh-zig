import {mount,Text} from "nsh";
import {createRichEditor,history,undo,redo,insertText,setTextSelection,setMeta,starterKit,StarterKit,RichEditorPlugin} from "nsh/base";

function check(ok:boolean,label:string) { if (!ok) throw Error(label); }
for (const options of [{plugins:[]},{plugins:[new RichEditorPlugin("nothing")]},
                       {extensions:[StarterKit.configure({history:false})]}]) {
  const e=createRichEditor(options);
  e.run(insertText("a"));
  check(e.undoDepth===0 && !e.can(undo()) && !e.run(undo()) && e.getText()==="a","history off");
  e.dispose();
}
for (const options of [{},{plugins:[history({})]},{plugins:[starterKit()]},{extensions:[StarterKit]}]) {
  const e=createRichEditor(options);
  check(e.run(insertText("x")) && e.undoDepth===1 && e.run(undo()) && !e.getText(),"history on");
  check(e.run(redo()) && e.getText()==="x","redo");
  e.dispose();
}
// Adjacent edits share a snapshot. Moving the cursor only matters if the
// next edit is disjoint. closeHistory$ explicitly ends the current event.
const typing=createRichEditor({content:"ab",plugins:[history({newGroupDelay:10000})]});
function expect(text:string,past:number,future=0) {
  check(typing.getText()===text && typing.undoDepth===past && typing.redoDepth===future,"history at "+text);
}
typing.run(insertText("x"));
typing.run(insertText("y"));
expect("xyab",1);
typing.run(setTextSelection(5));
typing.run(insertText("!"));
typing.run(insertText("?"));
expect("xyab!?",2);
typing.run(setMeta("closeHistory$",true));
typing.run(insertText("3"));
expect("xyab!?3",3);
typing.run(undo());expect("xyab!?",2,1);
typing.run(undo());expect("xyab",1,2);
check(typing.selection.head===5,"undo cursor");
typing.run(undo());expect("ab",0,3);
typing.run(redo());expect("xyab",1,2);
typing.run(insertText("Z"));expect("xyabZ",2);

// The host clock sets grouping time. A composition can span non-adjacent edits.
const remote=createRichEditor({plugins:[history({})]});
for (const [from,composition] of [[1,1],[2,1],[1,2],[4,2],[1,3]]) {
  remote.dispatch({steps:[{stepType:"replace",from,to:from,slice:{content:[{type:"text",text:"a"}]}}],
    meta:{composition}});
}
check(remote.undoDepth===3 && remote.run(undo()) && remote.getText()==="aaaa","composition boundary");
check(remote.run(undo()) && remote.getText()==="aa","composition undo");
// NSH history.rs non_history_changes_are_mapped_over. Patches on either
// side survive across two groups, including a patch with a redo pending.
const shared=createRichEditor({plugins:[history({})]});
function patch(from:number,text:string) {
  shared.dispatch({steps:[{stepType:"replace",from,to:from,slice:{content:[{type:"text",text}]}}],
    meta:{addToHistory:false}});
}
function state(text:string,head:number,past:number,future:number) {
  check(shared.getText()===text && shared.selection.head===head &&
    shared.undoDepth===past && shared.redoDepth===future,"patch "+text);
}
shared.run(insertText("abc"));
shared.run(setMeta("closeHistory$",true));
shared.run(insertText("def"));
patch(1,"X");
patch(8,"Y");
state("XabcdefY",9,2,0);
check(shared.can(undo()) && shared.can(undo()),"undo preview");
shared.run(undo());state("XabcY",6,1,1);
shared.run(undo());state("XY",3,0,2);
shared.run(redo());state("XabcY",6,1,1);
shared.run(redo());state("XabcdefY",9,2,0);
shared.run(undo());
patch(1,"Z");
shared.run(redo());state("ZXabcdefY",10,2,0);
mount(()=><Text>rich history passed</Text>);
