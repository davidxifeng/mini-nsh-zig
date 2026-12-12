import { mount, signal, cleanup, View, Text } from "nsh";

const rows = signal([{ id: 1, name: "A" }, { id: 2, name: "B" }]);
const a = {}, b = {};
const keys = signal([a, b, a, 1, "1", "__proto__"]);
const removed = signal(0);
let serial = 0, slot = 0, keyId = 0;

mount(() => <View>
  <Each of={rows()} key={row => row.id}>
    {(row, i) => {
      const id = ++serial;
      cleanup(() => removed.update(n => n + 1));
      return <View style={{ height: 20 }}><Text>Row {id} {row().name} {i()}</Text></View>;
    }}
  </Each>
  <Each of={rows()} key="index">
    {(row, i) => {
      const id = ++slot;
      return <Text>Slot {id} {row().name} {i()}</Text>;
    }}
  </Each>
  <Each of={keys()}>
    {(_, i) => {
      const id = ++keyId;
      return <Text>Key {id} {i()}</Text>;
    }}
  </Each>
  <View testID="swap" onPress={() => {
    rows.set([{ id: 2, name: "Bee" }, { id: 1, name: "Ay" }]);
    keys.set(["__proto__", "1", 1, b, a, a]);
  }}><Text>Removed {removed()}</Text></View>
  <View testID="drop" onPress={() => rows.set(rows().slice(1))}><Text>Drop</Text></View>
</View>);
