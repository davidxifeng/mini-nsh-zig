import { View, Text, Scroll, mount, signal, type ViewRef, type ScrollRef } from "nsh";
import { createRichEditor, RichEditor, type RichEditorRef } from "nsh/base";
let a!:ViewRef, b!:ScrollRef, r!:RichEditorRef;
const session = createRichEditor({content:"hi"});
const log = signal("events ");
const note = (s:string) => () => log.set(log()+s);
mount(() => <View>
  <View focusable ref={v=>a=v} onFocus={note("A")} onBlur={note("a")} style={{height:20}}/>
  <Scroll focusable ref={v=>b=v} onFocus={note("B")} onBlur={note("b")} style={{height:20}}><Text>content</Text></Scroll>
  <RichEditor editor={session} ref={v=>r=v} onFocus={note("R")} onBlur={note("r")} style={{height:60}}/>
  <Text onPress={()=>a.focus()}>first</Text>
  <Text onPress={()=>{ b.focus(); a.blur(); }}>next</Text>
  <Text onPress={()=>b.blur()}>release</Text>
  <Text onPress={()=>session.focus()}>session</Text>
  <Text onPress={()=>session.blur()}>leave</Text>
  <Text onPress={()=>r.focus()}>take</Text>
  <Text onPress={()=>r.blur()}>drop</Text>
  <Text>{log()}</Text>
</View>);
