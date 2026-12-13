import { Scroll, Text, View, List, mount, signal, type ListRef, type ScrollRef } from "nsh";

const log = signal("");
const show = signal(true);
let pane!: ScrollRef;
let list!: ListRef;
function record(kind: string, y: number) {
  log.set(log() + kind + y);
}
mount(() => <View>
  {show() && <Scroll testID="pane" style={{height:100}} ref={pane}
    onScrollDragStart={e=>record("D",e.offset.y)} onScrollDragEnd={e=>record("U",e.offset.y)}
    onMomentumStart={e=>record("M",e.offset.y)} onMomentumEnd={e=>record("F",e.offset.y)}
    onScroll={e=>record("S",e.offset.y)} onScrollEnd={e=>record("E",e.offset.y)}>
    <View style={{height:500}}/>
  </Scroll>}
  <List testID="feed" each={[1,2,3,4]} itemHeight={50} ref={list} initialScrollAtEnd
    style={{height:100}} onScrollEnd={e=>record("L",e.offset.y)}>
    {item=><Text>{item()}</Text>}
  </List>
  <Text>Events {log()}</Text>
  <View testID="reset" onPress={()=>log.set("")}/>
  <View testID="move" onPress={()=>pane.scrollTo({y:320,animated:true})}/>
  <View testID="hide" onPress={()=>show.set(false)}/>
  <View testID="end" onPress={()=>list.scrollToEnd({animated:false})}/>
</View>);
