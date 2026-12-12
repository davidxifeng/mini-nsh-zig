import { mount, Scroll, View, Text, signal, type ScrollRef, type ScrollEvent } from "nsh";

let pane!: ScrollRef;
const report = signal("initial"), taps = signal(0), max = signal(4), scale = signal(1);
const changed = (e:ScrollEvent) => report.set([e.zoomScale,e.offset.x,e.offset.y,e.contentSize.width,e.contentSize.height].join("/"));
mount(() => <View>
  <Scroll testID="photo" ref={pane} minimumZoomScale={1} maximumZoomScale={max()} zoomScale={scale()}
    onScroll={changed} style={{width:200,height:100}} contentClass="items-center">
    <View testID="content" style={{width:200,height:100,backgroundColor:"#ffffff"}}>
      <View testID="spot" style={{position:"absolute",left:40,top:20,width:20,height:10,backgroundColor:"#ff0000"}}
        onPress={() => taps.update(n=>n+1)}/>
    </View>
  </Scroll>
  <Text>{report()}</Text><Text>Taps {taps()}</Text>
  <View testID="target" onPress={() => pane.zoomTo({scale:3,x:100,y:50})}/>
  <View testID="pan" onPress={() => pane.scrollTo({x:400,y:200})}/>
  <View testID="out" onPress={() => pane.zoomTo({scale:1,animated:true})}/>
  <View testID="limit" onPress={() => max.set(2)}/>
  <View testID="disable" onPress={() => max.set(1)}/>
  <View testID="controlled" onPress={() => scale.set(4)}/>
</View>);
