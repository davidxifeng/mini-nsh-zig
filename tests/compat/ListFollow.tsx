import { List, Text, View, signal, mount } from "nsh";

const rows = signal(Array.from({length: 10}, (_, i) => i));
const height = signal(100), extra = signal(0), follow = signal(true), bottom = signal(true);
mount(() => <View>
  <List testID="log" each={rows()} estimatedItemSize={40} overscan={5} style={{height:height()}}
    maintainVisibleContentPosition={follow() ? {autoscrollToBottomThreshold:20} : undefined}>
    {row => <View style={{height:row() === 2 ? 40 + extra() : 40}}><Text>Log {row()}</Text></View>}
  </List>
  <List testID="chat" each={rows()} estimatedItemSize={40} overscan={12} alignment="bottom" style={{height:height()}}>
    {row => <View style={{height:row() === 2 ? 40 + extra() : 40}}><Text>Chat {row()}</Text></View>}
  </List>
  <List each={[1]} alignment={bottom() ? "bottom" : "top"} itemHeight={20} style={{height:100}}
    contentStyle={{paddingVertical:5}} header={<View testID="cap" style={{height:10}}/>}
    footer={<View testID="foot" style={{height:10}}/>}>
    {() => <View testID="short" style={{height:20}}/>}
  </List>
  <View testID="append" onPress={() => rows.set([...rows(), rows().length])}/>
  <View testID="grow" onPress={() => extra.set(30)}/>
  <View testID="shrink" onPress={() => height.set(80)}/>
  <View testID="disable" onPress={() => follow.set(false)}/>
  <View testID="top" onPress={() => bottom.set(false)}/>
</View>);
