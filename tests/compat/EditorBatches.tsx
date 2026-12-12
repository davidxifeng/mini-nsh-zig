import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";

// Compare every row to the native paragraph path, including transitions
// between batches and variable-width text near a batch boundary.
const sample = Array.from({length:540}, (_,i) => {
  if (i === 128 || i === 403) return "漢字 🌸\tتجربة";
  if (i === 250) return "a simple wrapped paragraph ".repeat(6);
  if (i % 50 === 11) return "";
  return "    item("+i+")";
}).join("\n");
const at = (line:number,column=0) => ({line,column});
let code!: EditorRef, control!: EditorRef;
const state = signal("");
let checks = 0;
const both = (action:(ed:EditorRef) => void) => { action(code); action(control); };
async function rects(ed:EditorRef) {
  const rows = await ed.rangeBounds({start:at(0),end:at(999)});
  return rows.map(r => r.bounds);
}
mount(() => <View>
  <Editor testID="batch" ref={r => code=r} defaultValue={sample} softWrap style={{width:320,height:140}}/>
  <Editor ref={r => control=r} defaultValue={sample} softWrap style={{width:320,height:140}}
    decorations={[{style:{color:"#000000"},range:{start:at(0),end:at(0)}}]}/>
  <Text>{state()}</Text>
  <View testID="measure" onPress={async () => {
    const a = await rects(code), b = await rects(control);
    state.set(a.length > 200 && JSON.stringify(a) === JSON.stringify(b) ? "matched "+(++checks) : "different");
  }}/>
  <View testID="edit" onPress={() => both(ed => ed.edit([
    {range:{start:at(10),end:at(12)},text:"a\n"},
    {range:{start:at(215),end:at(215,3)},text:"🍎"},
    {range:{start:at(413),end:at(414,4)},text:"text\n  hi\n"}
  ]))}/>
  <View testID="fold" onPress={() => both(ed => ed.setFolds([{startLine:4,endLine:171},{startLine:230,endLine:260}]))}/>
  <View testID="end" onPress={() => both(ed => ed.goToLine(539))}/>
  <View testID="reset" onPress={() => both(ed => { ed.run("unfoldAll"); ed.run("undo"); })}/>
</View>);
