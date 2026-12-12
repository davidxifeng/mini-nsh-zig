import { mount, Text, View, signal } from "nsh";
import { RichEditor, Toolbar, createRichEditor, toggleMark, RichEditorPlugin, type RichEditorRef } from "nsh/base";

const guard = new RichEditorPlugin("guard").filterTransaction(tr =>
  !tr.docChanged || !JSON.stringify(tr.doc).includes("forbidden"));
const session = createRichEditor({plugins:[guard]});
let ref:RichEditorRef | null = null;
const status = signal("");
mount(() => <View style={{flex:1}}>
  <RichEditor testID="rich" editor={session} autoFocus ref={node => { ref = node; }}
    onChange={({change}) => status.set(change.doc.content![0].type + " " + change.selection.head)}
    bubbleMenu={<Toolbar><View testID="bold" onPress={() => session.run(toggleMark("bold"))}><Text>B</Text></View></Toolbar>}/>
  <View testID="select" onPress={() => { ref?.focus(); ref?.setSelection(6,8); }}><Text>{status()}</Text></View>
</View>);
