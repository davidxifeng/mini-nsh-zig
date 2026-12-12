import { View, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";
let ref!: EditorRef;
// A distant viewport cannot see the opening comment. Its first pass
// should be corrected once the full parse arrives.
const rows = "let i = 0;\n".repeat(8192);
mount(() => <View>
  <Editor testID="ed" style={{width:440,height:220}}
    defaultValue={"/*\n"+rows} language="ts" ref={r => ref=r}/>
  <View testID="bottom" onPress={() => ref.goToLine(8192)}/>
  <View testID="top" onPress={() => ref.goToLine(0)}/>
</View>);
