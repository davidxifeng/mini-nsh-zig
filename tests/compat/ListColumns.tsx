import { List, View, Text, signal, mount, type ListRef } from "nsh";

const columns = signal(2), tall = signal(60);
const data = {length:1000000, at:(i:number)=>i};
let feed!: ListRef;
mount(() => <View>
  <List testID="grid" each={[0,1,2,3,4]} numColumns={2} estimatedItemSize={40}
    style={{width:220,height:160}} contentStyle={{columnGap:20,rowGap:10}}>
    {item=><View testID={"cell-" + item()} style={{height:item()===1?tall():40}}/>}
  </List>
  <List testID="feed" ref={feed} of={data} numColumns={columns()} itemHeight={20}
    overscan={0} style={{width:300,height:100}}>
    {item=><Text>Row {item()}</Text>}
  </List>
  <View testID="shrink" onPress={()=>tall.set(25)}/>
  <View testID="three" onPress={()=>columns.set(3)}/>
  <View testID="two" onPress={()=>columns.set(2)}/>
  <View testID="end" onPress={()=>feed.scrollToEnd({animated:false})}/>
</View>);
