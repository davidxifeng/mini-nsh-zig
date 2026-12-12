import { View, mount, signal } from "nsh";
import { Editor } from "nsh/base";

const dark = signal(false), search = signal(true), change = signal(false);
const at = (column:number) => ({line:0,column});
function decorations() {
  const style = change() ? {fontWeight:"bold" as const} : {
    color:dark() ? "#aa4422" : "#2288aa",
    backgroundColor:dark() ? "#ffeedd" : "#ddeeff"
  };
  return [{range:{start:at(0),end:at(5)},style}];
}
mount(() => <View>
  <Editor testID="code" defaultValue="const s = 42" language="ts" decorations={decorations()}
    search={{query:search() ? "on" : ""}}
    style={{width:260,height:80,color:dark() ? "#667788" : "#223344"}}/>
  <Editor testID="plain" defaultValue="plain" style={{width:260,height:80,color:dark() ? "#8899aa" : "#112233"}}/>
  <View testID="theme" onPress={() => dark.set(!dark())}/>
  <View testID="clear" onPress={() => search.set(false)}/>
  <View testID="weight" onPress={() => change.set(true)}/>
</View>);
