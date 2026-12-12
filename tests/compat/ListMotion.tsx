import { List, Scroll, View, Text, signal, mount, type ListRef, type ScrollRef } from "nsh";

const rows = signal(Array.from({length: 20}, (_, i) => i));
const size = signal(100), last = signal(0);
let list!: ListRef;
let pane!: ScrollRef;
function append(n: number) {
  rows.set(Array.from({length: rows().length + n}, (_, i) => i));
}
mount(() => <View>
  <List testID="log" ref={list} each={rows()} itemHeight={20} initialScrollAtEnd
    maintainVisibleContentPosition={{autoscrollToBottomThreshold: 20, animated: true}}
    onScroll={({offset}) => last.set(offset.y)} style={{height:size()}}>
    {row => <Text>Line {row()}</Text>}
  </List>
  <Scroll testID="pane" ref={pane} style={{height:100}}>
    <View style={{height:500}}/>
  </Scroll>
  <Text>Last {last()}</Text>
  <View testID="one" onPress={() => append(1)}/>
  <View testID="many" onPress={() => append(4)}/>
  <View testID="smaller" onPress={() => size.set(60)}/>
  <View testID="jump" onPress={() => {
    list.scrollToIndex({index:4,viewPosition:0.5,animated:true});
    pane.scrollTo({y:320,animated:true});
  }}/>
  <View testID="end" onPress={() => list.scrollToEnd({animated:true})}/>
  <View testID="back" onPress={() => list.scrollToOffset({offset:80,animated:true})}/>
  <View testID="stop" onPress={() => list.scrollToOffset({offset:45,animated:false})}/>
</View>);
