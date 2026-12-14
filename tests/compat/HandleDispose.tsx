import { Text, mount } from "nsh";
import { RichEditorPlugin, starterSchema, createRichEditor, Bold, StarterKit, ToastManager, insertText } from "nsh/base";
function check(value:boolean,label:string) { if (!value) throw Error(label); }
function drop(value:{dispose():void; [Symbol.dispose]():void}, read:()=>unknown) {
  check(value.dispose === value[Symbol.dispose],"alias");
  value.dispose();
  value[Symbol.dispose]();
  let stale = false;
  try { read(); } catch(e) { stale = e instanceof TypeError && String(e).includes("disposed"); }
  check(stale,"disposed handle");
}
const plugin = new RichEditorPlugin("live").filterTransaction(() => true);
const schema = starterSchema();
const editor = createRichEditor({schema,plugins:[plugin],content:"abc"});
drop(plugin,()=>plugin.capturing);
drop(schema,()=>schema.nodes);
check(editor.run(insertText("!")) && editor.getText() === "!abc","live state");
const kit = StarterKit.configure({});
const other = createRichEditor({extensions:[kit],content:"x"});
drop(kit,()=>kit.name);
check(other.run(insertText("z")) && other.getText() === "zx","live kit");
check(typeof Bold === "function" && !("dispose" in Bold),"class");
const bold = Bold.configure({});
drop(bold,()=>bold.name);
const toasts = new ToastManager();
toasts.push("test",{hello:"world"});
drop(toasts,()=>toasts.len());
editor.dispose();
other.dispose();
mount(() => <Text>dispose passed</Text>);
