import {List, Text, View, mount, signal, type TextSelectionEvent} from "nsh";
const rows = Array.from({length:100}, (_,i) => ({key:"k"+i,id:i,text:i < 2 ? "A🌸" : "item "+i}));
const state = signal("ready");
function report(e:TextSelectionEvent) {
  state.set(e.text ? [e.anchor?.key,e.anchor?.offset,e.focus?.key,e.focus?.offset].join("/") : "clear");
}
mount(() => <View>
  <List testID="list" selectable each={rows} itemHeight={30} overscan={0}
    style={{height:120}} onSelectionChange={report}>
    {item => <Text testID={item().key} style={{height:30}}>{item().text}</Text>}
  </List>
  <Text>{state()}</Text>
</View>);
