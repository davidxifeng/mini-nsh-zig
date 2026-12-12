import { View, signal, mount, setColorScheme } from "nsh";
import { Editor, type EditorRef, type EditorDecoration } from "nsh/base";

const enabled = signal(true), custom = signal(false), language = signal("example.ts");
const text = signal('const a = "🍎"; // 桜\nlet b = 2;\nlet c = 3;');
const marks: EditorDecoration[] = [
  {range:{start:{line:0,column:0},end:{line:0,column:3}},style:{color:"#990044"}},
  {range:{start:{line:0,column:6},end:{line:0,column:7}},token:"title"}
];
let ref!: EditorRef;
setColorScheme("light");
mount(() => <View style={{backgroundColor:"#ffffff"}}>
  <Editor ref={r => ref=r} value={text()} onChange={e => text.set(e.value)} testID="code"
    language={language()} highlighting={enabled()} decorations={custom() ? marks : []}
    search={{query:"桜"}} fontSize={16} lineHeight={24}
    style={{height:100,width:320,color:"#101010"}}/>
  <Editor value={text()} readOnly language="markdown" highlighting={false} testID="probe"
    style={{height:1,opacity:0}}/>
  <View testID="toggle" onPress={() => enabled.set(!enabled())}/>
  <View testID="dark" onPress={() => setColorScheme("dark")}/>
  <View testID="custom" onPress={() => custom.set(!custom())}/>
  <View testID="unknown" onPress={() => language.set("missing-grammar")}/>
  <View testID="undo" onPress={() => ref.run("undo")}/>
</View>);
