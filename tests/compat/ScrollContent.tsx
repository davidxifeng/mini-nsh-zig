import { Scroll, Text, View, If, mount, signal, type ScrollRef } from "nsh";
const expanded = signal(false);
const report = signal("");
let ref!: ScrollRef;
const settings = {
  contentClass:"grow justify-center",
  get contentStyle() { return {padding:expanded() ? 4 : 8,gap:6}; },
};
mount(() => <View style={{flex:1}}>
  <Scroll style={{height:80}} contentStyle={{padding:12}}>
    <View testID="inner" style={{height:20}}/>
  </Scroll>
  <Scroll style={{height:80}} contentClass={expanded() ? "p-4" : "p-2"}>
    <View testID="inner2" style={{height:20}}/>
  </Scroll>
  <Scroll testID="pane" {...settings} style={{height:100}} ref={ref}
    onScroll={({offset,contentSize}) => report.set(offset.y+"/"+contentSize.height)}>
    <View testID="center" style={{height:20}}/>
    <If when={expanded()}><View testID="tail" style={{height:150}}/></If>
  </Scroll>
  <View testID="toggle" onPress={() => expanded.set(!expanded())}><Text>Toggle</Text></View>
  <View testID="end" onPress={() => ref.scrollTo({y:500})}><Text>{report()}</Text></View>
</View>);
