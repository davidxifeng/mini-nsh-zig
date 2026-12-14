import {List, Text, View, mount, signal, type TextSelectionEvent} from "nsh";

const rows = Array.from({ length: 100 }, (_, i) => ({
  key: "k" + i, text: i === 1 ? "0123456789🌸!" : "item " + i
}));
const report = signal("ready");
function selection(e: TextSelectionEvent) {
  report.set(e.text ? [e.anchor?.key, e.anchor?.offset, e.focus?.key, e.focus?.offset, JSON.stringify(e.text)].join("/") : "clear");
}

mount(() => <View>
  <View selectable testID="area" style={{height:120}} onSelectionChange={selection}>
    <List testID="list" each={rows} estimatedItemSize={30} style={{height:120}}>
      {item => <Text testID={item().key} style={{width:154,height:30}}>{item().text}</Text>}
    </List>
  </View>
  <Text>{report()}</Text>
</View>);
