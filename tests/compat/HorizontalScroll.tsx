import { mount, Scroll, View, Text, signal, type ScrollRef, type ScrollEvent } from "nsh";

let scroll!: ScrollRef;
const report = signal("initial"), width = signal(500);
mount(() => <View>
  <Scroll testID="strip" ref={scroll} horizontal style={{width:200,height:100}}
    onScroll={(e:ScrollEvent) => report.set([e.offset.x,e.contentSize.width].join("/"))}>
    <View style={{width:width(),height:100}} />
  </Scroll>
  <Text>{report()}</Text>
  <View testID="jump" onPress={() => scroll.scrollTo({x:700})}/>
  <View testID="shrink" onPress={() => width.set(50)}/>
</View>);
