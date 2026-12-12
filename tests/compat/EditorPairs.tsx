import { View, mount, signal } from "nsh";
import { Editor, type EditorRef } from "nsh/base";
let ref!: EditorRef;
const language = signal("test.rs"), auto = signal(true);
const pos = (line:number,column:number) => ({line,column});
mount(() => <View>
  <Editor ref={r => ref=r} testID="pairs" language={language()} highlighting={false}
    autoClose={auto()} style={{width:340,height:150}}/>
  <View testID="reset" onPress={() => ref.setValue("")}/>
  <View testID="undo" onPress={() => ref.run("undo")}/>
  <View testID="md" onPress={() => language.set("notes.md")}/>
  <View testID="disable" onPress={() => auto.set(false)}/>
  <View testID="nested" onPress={() => ref.setValue("fn f() {\n    if x {\n        ")}/>
  <View testID="cursors" onPress={() => {
    ref.setValue("a\nb");
    ref.setSelections([{anchor:pos(0,1),head:pos(0,1)}, {anchor:pos(1,1),head:pos(1,1)}]);
  }}/>
  <View testID="select" onPress={() => {
    ref.setValue("one\n日本🍎");
    ref.setSelections([{anchor:pos(0,0),head:pos(0,3)}, {anchor:pos(1,0),head:pos(1,4)}]);
  }}/>
</View>);
