import { List, Scroll, View, Text, signal, mount, type ListRef, type ScrollRef, type ScrollEvent } from "nsh";

let rows!: ListRef;
let variable!: ListRef;
let pane!: ScrollRef;
let count = 0;
const metrics = signal(""), legacy = signal(""), reading = signal("");
const data = { length: 1000000, at: (index: number) => index };
function report(e: ScrollEvent) {
  metrics.set([++count,e.offset.y,e.size.width,e.size.height,e.contentSize.height].join("/"));
}
const scrollProps = {ref:(r: ScrollRef | null) => { if (r) pane = r; }};
mount(() => <View>
  <List testID="rows" ref={r => {if (r) { rows = r; r.scrollTo({y:1,animated:false}); }}}
    style={{width:200,height:100}} of={data} itemHeight={20} overscan={0} onScroll={report}>
    {row => <Text>row {row()}</Text>}
  </List>
  <List testID="variable" ref={variable} of={[40,60,80,100]} estimatedItemSize={50}
    style={{width:200,height:100}} header={() => <View style={{height:20}}/>}>
    {height => <View style={{height:height()}}/>}
  </List>
  <Scroll testID="pane" {...scrollProps} style={{width:200,height:50}}
    onScroll={(y:number,h:number) => legacy.set([y,h].join("/"))}>
    <View style={{height:400}}/>
  </Scroll>
  <Text>{metrics()}</Text><Text>{legacy()}</Text><Text>{reading()}</Text>
  <View testID="center" onPress={async () => {
    rows.scrollToOffset({offset:800});
    rows.scrollToIndex({index:100000,viewPosition:0.5,viewOffset:5,animated:false});
    variable.scrollToIndex({index:2,viewPosition:1});
    const position = await rows.measureScrollPosition();
    reading.set([position?.index,position?.offset].join("/"));
  }}/>
  <View testID="end" onPress={() => { rows.scrollToEnd(); pane.scrollTo({y:500}); }}/>
  <View testID="home" onPress={() => { rows.scrollToOffset({offset:-40}); variable.scrollToEnd(); }}/>
</View>);
