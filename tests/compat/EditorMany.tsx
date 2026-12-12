import { View, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";
let ref!: EditorRef;
const entries = Array.from({length:17425},(_,index) => ({label:"item"+String(index).padStart(5,"0")}));
mount(() => <View>
  <Editor ref={r => ref=r} testID="code" style={{height:64}} completion completionTriggerCharacters={["/","."]}
    onCompletionRequest={e => ref.presentCompletions(e.id,e.character === "." ?
      [{label:"🍎耳语"},{label:"耳语"}] : entries)}/>
  <View testID="shorten" onPress={() => ref.edit([{
    range:{start:{line:0,column:17},end:{line:0,column:18}},text:""
  }])}/>
</View>);
