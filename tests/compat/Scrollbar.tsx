import { mount, signal, Scroll, View, Text, type ScrollRef, type ScrollEvent } from "nsh";
import { Scrollbar } from "nsh/base";

let strip!: ScrollRef;
const value = signal("initial");
mount(() => <View style={{width:200,height:100}}>
  <Scroll testID="strip" ref={strip} horizontal scrollbar={false} style={{flex:1}}
    onScroll={(e:ScrollEvent) => value.set("x=" + Math.round(e.offset.x))}>
    <View style={{width:500,height:100}}><Text>{value()}</Text></View>
  </Scroll>
  <Scrollbar testID="bar" scroll={strip} axis="horizontal" mode="hover"
    class="absolute inset-x-0 bottom-0 h-[10px]" thumbClass="bg-blue-500 h-full"/>
</View>);
