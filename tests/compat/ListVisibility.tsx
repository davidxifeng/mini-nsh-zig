import { View, Text, If, List, signal, mount } from "nsh";
const summary = signal(""), delayed = signal("waiting"), shown = signal(true);
const rows = {length:1000000, at:(i:number) => ({id:"r"+i})};
let calls = 0;
mount(() => <View>
  <List each={rows} testID="view" itemHeight={40} style={{height:100}} overscan={4}
    viewabilityConfig={{itemVisibleThreshold:0.75}}
    onViewableItemsChange={({viewableItems,changed}) => {
      summary.set([++calls,viewableItems.map(t => t.key).join(","),
        changed.map(t => (t.isViewable ? "+" : "-")+t.item.id).join(",")].join("/"));
    }}>
    {row => <Text>{row().id}</Text>}
  </List>
  <If when={shown()}>
    <List each={[0,1,2,3,4,5]} testID="delay" estimatedItemSize={40} style={{height:100}}
      keyExtractor={i => "key"+i}
      viewabilityConfig={{viewAreaCoverageThreshold:0.3,minimumViewTime:50}}
      onViewableItemsChange={info => delayed.set(info.viewableItems.map(t => t.key).join("/"))}>
      {i => <View style={{height:40}}><Text>delayed {i()}</Text></View>}
    </List>
  </If>
  <View testID="remove" onPress={() => shown.set(false)}/>
  <Text>{summary()}</Text><Text>{delayed()}</Text>
</View>);
