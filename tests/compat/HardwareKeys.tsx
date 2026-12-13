import { Input, mount, signal, Text, View } from "nsh";

const mode = signal<"text" | "all" | readonly string[]>(["return", "mod+k", "tab"]);
const log = signal("");
const add = (value: string) => log.set(log() + value);
mount(() => <View onKeyDown={e=>add(e.repeat ? "R" : "D")} onKeyUp={()=>add("U")}>
  <View onKeyUp={()=>add("p")}>
    <View testID="target" focusable style={{width:90,height:32}}
      onKeyDown={e=>add(e.key + "/" + e.code + (e.modifiers.shift ? "+" : ""))}
      onKeyUp={e=>add(e.key)}/>
  </View>
  <Input testID="field"/>
  <View captureKeys={mode()} onKeyDown={e=>add(e.defaultPrevented ? "Y" : "N")}>
    <View testID="capture" focusable onPress={()=>add("P")}><Text>Press</Text></View>
    <Input disabled/><Input testID="search"/>
    <View testID="all" onPress={()=>mode.set("all")}><Text>All</Text></View>
    <View testID="text" onPress={()=>mode.set("text")}><Text>Text</Text></View>
  </View>
  <Text>keys {log()}</Text>
</View>);
