import { mount, signal, Text, View } from "nsh";
import {
  RichEditor, RichEditorPlugin, createRichEditor, history, defineExtension, type RichEditorSession,
} from "nsh/base";

let calls = 0;
const tag = defineExtension({
  name:"tag",node:{group:"inline",atom:true,inline:true,attrs:{label:{}}},
  addNodeView:() => props => <Text>{String(props.node.attrs.label)}</Text>,
});
const pasted = new RichEditorPlugin("paste").handlePaste((slice, clipboard) => {
  ++calls;
  if (clipboard.text !== "[link]") return false;
  if (clipboard.html || slice.content?.[0].content?.[0].text !== "[link]") throw Error("slice");
  return session.insertContent({type:"tag",attrs:{label:"Link"}});
});
const session: RichEditorSession = createRichEditor({extensions:[tag],plugins:[pasted,history({})]});
const status = signal("");
const locked = signal(false);
session.on("transaction",tr => {
  if (!tr.docChanged || tr.origin !== "user") return;
  const head = session.selection.head;
  if (session.textBetween(head-1,head) !== "$") return;
  const p = session.findParentNode("paragraph");
  if (!p || p.depth !== 1 || p.start !== 1 || session.composing) throw Error("paragraph");
  // Keep the listener's atom substitution independently undoable.
  session.dispatch({
    meta:{"closeHistory$":true},
    steps:[{stepType:"replace",from:head-1,to:head,slice:{content:[{type:"tag",attrs:{label:"Money"}}]}}],
    selection:{type:"text",anchor:head},
  });
});
function read() {
  status.set([session.composing,session.isEditable,calls,session.undoDepth].join("/"));
}
const transformed = createRichEditor({plugins:[history({}),new RichEditorPlugin("other")
  .transformPasted(() => ({content:[{type:"text",text:"ok"}]}))]});
if (!transformed.pasteText("test") || transformed.textBetween(1,3) !== "ok") throw Error("transform");
let invalid = false;
try {
  transformed.dispatch({steps:[
    {stepType:"replace",from:1,to:3,slice:{content:[{type:"text",text:"broken"}]}},
    {stepType:"replace",from:1,to:120},
  ]});
} catch { invalid = true; }
if (!invalid || transformed.textBetween(1,3) !== "ok" || transformed.undoDepth !== 1) throw Error("leak");
mount(() => <View style={{flex:1}}>
  <RichEditor editor={session} editable={!locked()} testID="rich"/>
  <View testID="read" onPress={read}><Text>{status()}</Text></View>
  <View testID="lock" onPress={() => { session.setEditable(false); locked.set(true); }}><Text>Lock</Text></View>
  <View testID="paste" onPress={() => session.pasteText("[link]")}><Text>Paste</Text></View>
</View>);
