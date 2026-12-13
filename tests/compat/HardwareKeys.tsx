import { Input, mount, signal, Text, View } from "nsh";

const log = signal("");
const add = (value: string) => log.set(log() + value);
mount(() => <View onKeyDown={e=>add(e.repeat ? "R" : "D")} onKeyUp={()=>add("U")}>
  <View onKeyUp={()=>add("p")}>
    <View testID="target" focusable style={{width:90,height:32}}
      onKeyDown={e=>add(e.key + "/" + e.code + (e.modifiers.shift ? "+" : ""))}
      onKeyUp={e=>add(e.key)}/>
  </View>
  <Input testID="field"/>
  <Text>keys {log()}</Text>
</View>);
