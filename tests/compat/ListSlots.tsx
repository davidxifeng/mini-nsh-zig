import { List, Text, View, mount, signal, type ListRef } from "nsh";

const rows = signal<number[]>([]);
const titleHeight = signal(20);
const result = signal("unread");
let feed!: ListRef;
async function read() {
  const p = await feed.measureScrollPosition();
  result.set(`${p?.index}/${p?.offset}`);
}
mount(() => <View>
  <List each={rows()} ref={feed} testID="feed" itemHeight={40} overscan={0} style={{height:100, width:200}}
    header={<View testID="title" style={{height:titleHeight()}}><Text>Header</Text></View>}
    footer={() => <View testID="tail" style={{height:30}}><Text>Footer</Text></View>}
    empty={() => <View style={{height:25}}><Text>Empty</Text></View>}
    separator={<View style={{height:5}}><Text>Line</Text></View>}>
    {row => <Text>Item {row()}</Text>}
  </List>
  <View testID="fill" onPress={() => rows.set([0,1,2])}><Text>Fill</Text></View>
  <View testID="more" onPress={() => rows.set([0,1,2,3])}><Text>More</Text></View>
  <View testID="one" onPress={() => rows.set([1])}><Text>One</Text></View>
  <View testID="clear" onPress={() => rows.set([])}><Text>Clear</Text></View>
  <View testID="grow" onPress={() => titleHeight.set(30)}><Text>Grow</Text></View>
  <View testID="read" onPress={read}><Text>{result()}</Text></View>
</View>);
