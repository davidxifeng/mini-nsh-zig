import {mount,Text} from "nsh";
import {createRichEditor,history,undo,redo,insertText,starterKit,StarterKit,RichEditorPlugin} from "nsh/base";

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
mount(()=><Text>rich history passed</Text>);
