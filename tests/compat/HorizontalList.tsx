import { mount, List, View, Text, signal, type ListRef, type ScrollEvent } from "nsh";

let strip!: ListRef;
const horizontal = signal(true);
const report = signal("");
mount(() => <View>
  <List testID="strip" ref={strip} horizontal={horizontal()} of={{length:10000,at:(i:number)=>i}}
    overscan={0} estimatedItemSize={40} style={{width:120,height:80}}
    contentStyle={{paddingLeft:10,paddingBottom:5,columnGap:5,alignItems:"flex-end"}}
    onScroll={(e:ScrollEvent) => report.set([e.offset.x,e.offset.y,e.contentSize.width].join("/"))}>
    {item=><View testID={"item-"+item()} style={{width:40,height:40}}><Text>Cell {item()}</Text></View>}
  </List>
  <Text>{report()}</Text>
  <View testID="jump" onPress={()=>strip.scrollToIndex({index:200,animated:false})}/>
  <View testID="direct" onPress={()=>strip.scrollTo({x:55,animated:false})}/>
  <View testID="vertical" onPress={()=>horizontal.set(false)}/>
  <View testID="end" onPress={()=>strip.scrollToEnd({animated:false})}/>
</View>);
