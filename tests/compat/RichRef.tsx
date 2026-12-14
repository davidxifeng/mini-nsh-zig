import { mount, signal, View, Text } from "nsh";
import { RichEditor, createRichEditor, history, undo, type RichEditorRef } from "nsh/base";

const editor = createRichEditor({content:"abc",plugins:[history({})]});
let ref!:RichEditorRef;
const status = signal("go");
function check(ok:boolean, label:string) { if (!ok) throw Error(label); }
async function run() {
  const initial = await ref.docJson() as any;
  initial.content[0].content[0].text = "mutated";
  check(editor.getText() === "abc", "snapshot");
  const before = editor.revision;
  editor.setEditable(false);
  ref.insertText("x");
  check(editor.getText() === "abc" && !editor.isEditable && before === editor.revision, "readonly");
  let rejected = false;
  try { await ref.setDocJson({type:"doc",content:[{type:"unknown"}]}); }
  catch (e) { rejected = String(e).includes("setDocJson"); }
  check(rejected && editor.getText() === "abc" && before === editor.revision, "invalid");
  await ref.setDocJson({type:"doc",content:[{type:"paragraph",content:[{type:"text",text:"next"}]}]});
  const pos = await ref.selection();
  check(pos.kind === "text" && pos.empty && pos.head === 5 && editor.getText() === "next", "replace");
  check(editor.run(undo()) && editor.getText() === "abc", "undo");
  editor.setEditable(true);
  ref.setSelection(2,3);
  ref.insertText("B");
  const state = await ref.stateJson() as any;
  check(state.selection.type === "text" && state.selection.head === 3 &&
    state.doc.content[0].content[0].text === "aBc", "typed");
  status.set("ref passed");
}
mount(() => <View><Text onPress={()=>run().catch(e=>status.set(String(e)))}>{status()}</Text>
  <RichEditor editor={editor} ref={r=>ref=r} testID="doc" style={{height:80}}/></View>);
