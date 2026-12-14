import { mount, Text, View, signal } from "nsh";
import { createRichEditor, RichEditor } from "nsh/base";
const doc = createRichEditor();
const lock = signal(false);
const report = signal("");
mount(() => <View style={{flex:1}}>
  <RichEditor testID="doc" editor={doc} editable={!lock()}
    onCompositionChange={e=>report.set([e.composing,doc.revision,doc.getText()].join("/"))}
    onReadonlyInput={()=>report.set("locked")}/>
  <View testID="lock" onPress={()=>lock.set(true)}><Text>{report()}</Text></View>
</View>);
