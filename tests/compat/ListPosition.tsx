import { List, mount, signal, Text, View, type ListRef } from "nsh";

const sizes = signal([40, 60, 80, 100]);
const result = signal("Unread");
let variable!: ListRef;
let fixed!: ListRef;
let scrolls = 0;

async function read() {
  const a = await variable.measureScrollPosition();
  const b = await fixed.measureScrollPosition();
  result.set(`${a?.index}/${a?.offset} ${b?.index}/${b?.offset} events ${scrolls}`);
}
mount(() => <View>
  <List ref={variable} each={sizes()} estimatedItemSize={50} initialScrollAtEnd
    testID="variable" style={{height: 100}} onScroll={() => { scrolls++; }}>
    {(height, i) => <View style={{height: height()}}><Text>V{i()}</Text></View>}
  </List>
  <List ref={fixed} of={[0,1,2,3,4,5]} itemHeight={20} initialScrollIndex={3}
    testID="fixed" style={{height: 40}} overscan={0}>
    {row => <Text>F{row()}</Text>}
  </List>
  <View testID="read" onPress={read}><Text>{result()}</Text></View>
  <View testID="resize" onPress={() => sizes.set([70, 60, 80, 100])} />
  <View testID="shrink" onPress={() => sizes.set([20])} />
</View>);
