import { mount, View, Text, Scroll, signal, type WheelEvent } from "nsh";

const log = signal("none");
const listener = (name:string) => (event:WheelEvent) => {
  const {position:p,pagePosition:q,delta:d,modifiers:m} = event;
  log.set([name,event.deltaMode,d.x,d.y,p.x,p.y,q.x,q.y,
    +m.control,+m.alt,+m.shift,+m.platform].join("/"));
};
mount(() => <View onWheel={listener("outside")}>
  <Scroll testID="scroll" smoothWheel={false} onScroll={()=>{}} style={{width:200,height:140}} onWheel={listener("scroll")}>
    <View testID="pad" onWheel={listener("pad")} style={{marginLeft:10,width:100,height:60}}>
      <View testID="child" style={{marginLeft:10,width:40,height:30}}/>
    </View>
    <View testID="timeline" panActivation={{direction:"right"}} style={{width:100,height:60}} onWheel={listener("axis")}/>
    <View style={{height:800}}/>
  </Scroll>
  <Text>{log()}</Text>
</View>);
