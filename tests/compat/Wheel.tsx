import { Scroll, Text, View, signal, mount } from "nsh";
const events = signal("");
const points = signal([0, 150, 300]);
mount(() => <View>
  <Scroll testID="snap" style={{height:100}} snapToInterval={80} snapToAlignment="center"
    onScrollDragEnd={()=>events.update(x=>x+"D")} onMomentumStart={()=>events.update(x=>x+"M")}
    onMomentumEnd={()=>events.update(x=>x+"F")} onScrollEnd={e=>events.update(x=>x+"E"+e.offset.y)}
    onScroll={()=>{}}>
    <View style={{height:700}}/>
  </Scroll>
  <Scroll testID="pages" pagingEnabled style={{height:100}} onScroll={()=>{}}>
    <View style={{height:700}}/>
  </Scroll>
  <Scroll testID="points" snapToOffsets={points()} style={{height:100}} onScroll={()=>{}}>
    <View style={{height:700}}/>
  </Scroll>
  <Scroll testID="glide" smoothWheel wheelLineHeight={40} style={{height:100}} onScroll={()=>{}}>
    <View style={{height:700}}/>
  </Scroll>
  <Text>Events {events()}</Text>
  <View testID="update" onPress={()=>points.set([0,200,400])}/>
</View>);
