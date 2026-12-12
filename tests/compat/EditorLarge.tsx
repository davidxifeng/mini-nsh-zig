import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";
let ref!: EditorRef;
const text = "fn main() {\n  if (ready) {\n    foo();\n  }\n}\n".repeat(2048);
const state = signal("");
mount(() => <View>
  <Editor testID="editor" style={{width:440,height:200}} lineHeight={20} defaultValue={text} ref={r => ref=r}/>
  <Text>{state()}</Text>
  <View testID="all" onPress={async () => {
    ref.run("foldAll");
    ref.setScrollOffset({x:0,y:0});
    const boxes = await ref.rangeBounds({start:{line:10239,column:0},end:{line:10239,column:1}});
    state.set((await ref.folds()).length+"/"+boxes[0]?.bounds.origin.y);
  }}/>
  <View testID="clear" onPress={() => ref.run("unfoldAll")}/>
  <View testID="end" onPress={() => ref.goToLine(10240)}/>
</View>);
