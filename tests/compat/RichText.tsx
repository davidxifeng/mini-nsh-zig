import { Text, View, mount, signal } from "nsh";
import { TextView } from "nsh/base";
const result = signal("Ready"), changed = signal(false);
mount(() => <View style={{width:360,backgroundColor:"#ffffff"}}>
  <TextView testID="article" selectable links="report"
    styles={{root:{fontSize:18,lineHeight:28},link:{color:"#e62532"},strong:{fontWeight:700}}}
    markdown={"中🍎 [Open here](#" + (changed() ? "two" : "one") + ") **bold** and *italic*  \n~~gone~~ " +
      String.fromCharCode(96) + "code" + String.fromCharCode(96)}
    onLinkPress={e => result.set(e.url + " " + e.modifiers.shift)} />
  <TextView document={{blocks:[{type:"codeBlock",language:"zig",code:changed() ? "const y = 2;" : "const x = 1;"}]}}
    codeBlockActions={[{id:"run",label:"Execute"}]}
    onCodeBlockAction={e => result.set(e.id + " " + e.code.code)} />
  <View testID="change" onPress={() => changed.set(true)}><Text>{result()}</Text></View>
</View>);
