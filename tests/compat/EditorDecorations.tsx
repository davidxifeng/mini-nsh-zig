import { View, mount, signal } from "nsh";
import { Editor, type EditorDecoration, type EditorRef } from "nsh/base";

const text = signal("one two three four"), revision = signal(0);
let code!: EditorRef;
function marks() {
  const version = revision();
  const value = text.peek();
  const pos = (column:number) => ({line:0,column});
  const runs: EditorDecoration[] = [];
  for (const word of ["one","two","three","four"]) {
    const start = value.indexOf(word);
    if (start < 0) continue;
    const color = version === 3 && word === "two" ? "#bb4411" : "#224488";
    runs.push({range:{start:pos(start),end:pos(start+word.length)},style:{color,fontWeight:"bold"}});
  }
  if (version === 4)
    runs.push({range:{start:pos(0),end:pos(value.length)},style:{color:"#556677"}});
  return runs;
}
mount(() => <View>
  <Editor testID="md" ref={r => code=r} defaultValue={text()} onChange={e => text.set(e.value)}
    style={{color:"#101010",height:100,width:360}} decorations={marks()}/>
  <View testID="refresh" onPress={() => revision.set(revision()+1)}/>
  <View testID="undo" onPress={() => code.run("undo")}/>
</View>);
