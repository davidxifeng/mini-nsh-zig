import { mount, Text, View, signal } from "nsh";
import { RichEditor, Toolbar, createRichEditor, history, toggleMark, RichEditorPlugin, type RichEditorRef } from "nsh/base";

const guard = new RichEditorPlugin("guard").filterTransaction(tr =>
  !tr.docChanged || !JSON.stringify(tr.doc).includes("forbidden"));
const session = createRichEditor({plugins:[guard,history({})]});
let ref:RichEditorRef | null = null;
const status = signal("");
const selecting = signal(false);
mount(() => <View style={{flex:1}}>
  <RichEditor testID="rich" editor={session} autoFocus ref={node => { ref = node; }}
    onChange={({change}) => status.set(change.doc.content![0].type + " " + change.selection.head)}
    onSelectionChange={({selection})=>selecting.set(!selection.empty)}
    bubbleMenu={selecting() ? <Toolbar><View testID="bold" onPress={() => session.run(toggleMark("bold"))}><Text>B</Text></View></Toolbar> : undefined}/>
  <View testID="select" onPress={() => { ref?.focus(); ref?.setSelection(6,8); }}><Text>{status()}</Text></View>
</View>);
