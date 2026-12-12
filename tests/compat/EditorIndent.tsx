import { View, mount, signal } from "nsh";
import { Editor, type EditorRef } from "nsh/base";
const language = signal("component.TSX");
let code!: EditorRef;
const at = (line:number,column=0) => ({line,column});
mount(() => <View>
  <Editor testID="code" ref={r => code=r} language={language()} highlighting={false}
    style={{height:140,width:310}} defaultValue="  {}"/>
  <View testID="undo" onPress={() => code.run("undo")}/>
  <View testID="above" onPress={() => code.run("newlineAbove")}/>
  <View testID="below" onPress={() => code.run("newlineBelow")}/>
  <View testID="py" onPress={() => { language.set("test.py"); code.setValue('if name == "#": # note'); }}/>
  <View testID="go" onPress={() => { language.set("main.go"); code.setValue("func f() { // note"); }}/>
  <View testID="jsx" onPress={() => code.setValue("return <View>")}/>
  <View testID="single" onPress={() => code.setValue("🍎 xx")}/>
  <View testID="block" onPress={() => code.setValue("a\n\nb\nc")}/>
  <View testID="multi" onPress={() => code.setSelections([
    {anchor:at(0,1),head:at(0,1)}, {anchor:at(2,1),head:at(2,1)}
  ])}/>
</View>);
