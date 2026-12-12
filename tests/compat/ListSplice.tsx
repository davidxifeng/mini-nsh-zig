import { List, mount, signal, Text, View, type ListSource } from "nsh";

const rows = signal(Array.from({length:16}, (_, id) => ({id, height:40})));
function insert() {
  const next = rows().map(row => ({...row}));
  next.splice(2, 0, {id:40, height:60}, {id:41, height:30});
  rows.set(next);
}
let reads = 0, edits = 0;
const summary = signal("waiting");
function source(length: number, extra: number, splice?: readonly [number, number, number]): ListSource<number> {
  return {
    length,
    at(i: number) {
      if (++reads > 100) throw Error("read beyond pool");
      return i < 50 ? i : i - extra;
    },
    spliceFrom(previous: ListSource<number>) {
      edits++;
      if (!splice || previous.length - splice[1] + splice[2] !== length) throw Error("wrong splice baseline");
      return splice;
    }
  };
}
const items = signal(source(1000000,0));

mount(() => <View>
  <List testID="chat" each={rows()} keyExtractor={item => item.id}
    estimatedItemSize={40} overscan={5} style={{height:120}} contentClass="gap-1">
    {(item, i) => <View style={{height:item().height}}><Text>chat {item().id}/{i()}</Text></View>}
  </List>
  <List testID="log" each={items()} itemHeight={20} overscan={0} style={{height:60}}>
    {(item,i) => <Text>log {item()}/{i()}</Text>}
  </List>
  <View testID="insert" onPress={insert}/>
  <View testID="remove" onPress={() => rows.set(rows().filter(row=>row.id<40))}/>
  <View testID="extend" onPress={() => items.set(source(1000003,3,[50,0,3]))}/>
  <View testID="remove-log" onPress={() => items.set(source(1000000,0,[50,3,0]))}/>
  <View testID="append" onPress={() => items.set(source(1000001,0,[1000000,0,1]))}/>
  <View testID="stats" onPress={() => summary.set("edits " + edits + " bounded " + (reads < 50))}>
    <Text>{summary()}</Text>
  </View>
</View>);
