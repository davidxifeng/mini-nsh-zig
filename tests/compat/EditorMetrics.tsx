import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";

const text = "fn office() {\n  first()\n\n  字🍎;\n\tabc\n  abc abc abc abc abc abc abc abc abc abc\n}\nlast";
const position = (line:number,column=0) => ({line,column});
let code!: EditorRef, reference!: EditorRef;
const status = signal(""), wrapped = signal(true), size = signal(14);
async function boxes(editor:EditorRef) {
  const rows = await editor.rangeBounds({start:position(0),end:position(7,4)});
  return rows.map(row => [row.bounds.origin.x,row.bounds.origin.y,row.bounds.size.width,row.bounds.size.height]);
}
mount(() => <View style={{backgroundColor:"#ffffff"}}>
  <Editor testID="code" ref={r => code=r} defaultValue={text} style={{width:300,height:260}}
    fontSize={size()} lineHeight={size()+7} softWrap={wrapped()} language="ts"/>
  {/* A zero-length decoration keeps the control on the native paragraph path. */}
  <Editor testID="reference" ref={r => reference=r} defaultValue={text}
    fontSize={size()} lineHeight={size()+7} softWrap={wrapped()} language="ts"
    style={{width:300,height:260}} decorations={[{style:{color:"#000000"},range:{start:position(0),end:position(0)}}]}/>
  <Text>{status()}</Text>
  <View testID="measure" onPress={async () => {
    const a = await boxes(code), b = await boxes(reference);
    status.set(a.every(row => row[2] > 0 && row[2] < 500) && JSON.stringify(a) === JSON.stringify(b) ? "match "+a.length : "mismatch");
  }}/>
  <View testID="fold" onPress={() => { code.fold(0); reference.fold(0); }}/>
  <View testID="resize" onPress={() => { size.set(17); wrapped.set(false); }}/>
  <View testID="reset" onPress={() => { code.unfold(0); reference.unfold(0); }}/>
</View>);
