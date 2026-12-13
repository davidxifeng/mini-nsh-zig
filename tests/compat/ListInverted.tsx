import { List, Text, View, signal, mount, type ListRef } from "nsh";

const data = signal(Array.from({length:100}, (_,i)=>i));
const starts = signal(0);
let log!: ListRef;
mount(() => <View>
  <List testID="log" ref={log} each={data()} itemHeight={20} inverted overscan={0}
    style={{height:100}} onLoadMoreAtStart={()=>starts.update(x=>x+1)} loadMoreAtStartThreshold={0.5}>
    {item=><View testID={"msg-"+item()} style={{height:20}}><Text>Message {item()}</Text></View>}
  </List>
  <List testID="short" each={[0,1]} inverted itemHeight={20} style={{height:100}}>
    {item=><View testID={"short-"+item()} style={{height:20}}/>}
  </List>
  <Text>Starts {starts()}</Text>
  <View testID="add" onPress={()=>data.set([...data(),100,101])}/>
  <View testID="new" onPress={()=>data.set([-1,...data()])}/>
  <View testID="end" onPress={()=>log.scrollToEnd({animated:false})}/>
  <View testID="jump" onPress={()=>log.scrollToIndex({index:10,animated:false})}/>
</View>);
