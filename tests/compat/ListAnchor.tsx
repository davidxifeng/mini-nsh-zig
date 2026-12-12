import { List, Text, View, signal, mount, type ListRef } from "nsh";

let list!: ListRef;
const rows = signal(Array.from({ length: 12 }, (_, id) => ({ id, height: 40 })));
const starts = signal(0), ends = signal(0);
const result = signal("unread");
async function read() {
  const p = await list.measureScrollPosition();
  result.set(`${p?.index}/${p?.offset}`);
}
function prepend() {
  rows.set([{ id: -2, height: 30 }, { id: -1, height: 55 }, ...rows().map(r => ({ ...r }))]);
}
mount(() => <View>
  <List ref={list} testID="messages" each={rows()} keyExtractor={row => row.id}
    estimatedItemSize={40} style={{height:120}} overscan={4}
    onLoadMoreAtStart={() => starts.set(starts() + 1)} loadMoreAtStartThreshold={0.25}
    onLoadMore={() => ends.set(ends() + 1)} loadMoreThreshold={0}>
    {(row, index) => <View style={{height:row().height}}><Text>{index()} row {row().id}</Text></View>}
  </List>
  <View testID="read" onPress={read}><Text>{result()}</Text></View>
  <View testID="prepend" onPress={prepend}><Text>{starts()} starts {ends()} ends</Text></View>
</View>);
