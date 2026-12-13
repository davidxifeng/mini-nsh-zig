import { mount, signal, View, Text } from "nsh";
import { Terminal, type TerminalRef } from "nsh/base";
let api!:TerminalRef;
const count=signal(0),height=signal(72),data=signal(""),shown=signal(true);
function write() {
  api.write("\x1b[31mwarning\x1b[0m!\r\nok\x1b[?1h\x1b[?2004h\x1b[6n");
}
mount(()=><View>
  {shown() && <Terminal ref={r=>{if (r) api=r}} accessibilityLabel="VT" style={{height:height(),width:300}}
    onData={e=>data.set(data()+e.data)} onResize={()=>count.set(count()+1)}/>}
  <Text>{"resize "+count()}</Text>
  <Text>{"bytes "+Array.from(data()).map(s=>s.codePointAt(0)).join(",")}</Text>
  <View testID="write" onPress={write}/>
  <View testID="grow" onPress={()=>height.set(108)}/>
  <View testID="clear" onPress={()=>data.set("")}/>
  <View testID="close" onPress={()=>shown.set(false)}/>
</View>);
