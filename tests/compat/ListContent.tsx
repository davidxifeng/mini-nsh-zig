import { List, Text, View, signal, mount, type ListRef } from "nsh";
let rows!: ListRef;
const compact = signal(false);
const metrics = signal("");
mount(() => <View style={{flex:1}}>
  <List testID="rows" ref={rows} style={{height:80}} each={[30,40,50]} estimatedItemSize={40}
    contentClass={compact() ? "px-4 py-2 gap-y-3" : "px-2 py-3 gap-2"}
    contentStyle={compact() ? {paddingTop:0,rowGap:0} : {paddingTop:10}}
    header={<View testID="head" style={{height:10}}/>}
    footer={<View testID="foot" style={{height:6}}/>}
    onScroll={e => metrics.set([e.offset.y,e.contentSize.width,e.contentSize.height].join("/"))}>
    {(height,index) => <View testID={"row-"+index()} style={{height:height()}}/>}
  </List>
  <List each={["Plum"]} contentClass="px-4" style={{height:60}}>
    {item => <View testID="plum" style={{height:30}}><Text>{item()}</Text></View>}
  </List>
  <List each={[1]} contentStyle={{paddingHorizontal:10,alignItems:"center"}} style={{height:60}}>
    {() => <View testID="center" style={{width:20,height:15}}/>}
  </List>
  <Text>{metrics()}</Text>
  <View testID="compact" onPress={() => compact.set(true)}><Text>Compact</Text></View>
  <View testID="jump" onPress={() => rows.scrollToIndex({index:1})}><Text>Jump</Text></View>
  <View testID="end" onPress={() => rows.scrollToEnd()}><Text>End</Text></View>
</View>);
