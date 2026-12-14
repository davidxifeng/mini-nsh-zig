import {mount,Text,View,signal} from "nsh";
import {createRichEditor,history,insertText,setTextSelection} from "nsh/base";

// Keep the same 256 paragraphs alive, typing in the middle of the document.
// Measure command dispatch separately from native text layout and painting.
const paragraph=Array(65).join("a");
const rows=Array(256).fill(paragraph);
const editor=createRichEditor({
  content:rows.map(text=>({type:"paragraph",content:[{type:"text",text}]})),
  plugins:[history({depth:512,newGroupDelay:60000})]
});
const start=128*(paragraph.length+2)+1;
editor.run(setTextSelection(start));
const status=signal("Type");
function type() {
  const key=insertText("x");
  for(let i=0;i<512;++i) if(!editor.run(key)) throw Error("input rejected");
  rows[128]="x".repeat(512)+paragraph;
  if(editor.getText()!==rows.join("\n") || editor.selection.head!==start+512)
    throw Error("unexpected typing result");
  console.log("undo_events="+editor.undoDepth);
  status.set("typing complete");
}
mount(()=><View testID="type" onPress={type}><Text>{status()}</Text></View>);
