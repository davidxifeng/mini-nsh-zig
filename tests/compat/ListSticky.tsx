import { List, View, Text, mount, signal, createAnimatedValue } from "nsh";
const bar = createAnimatedValue(0);
const enabled = signal(true), pressed = signal(-1);
mount(() => <View>
  <List testID="feed" of={{length:1000000, at:(i:number)=>i}} itemHeight={40}
    style={{height:120}} overscan={0} stickyHeaderOffset={bar}
    stickyHeaderIndices={enabled() ? [10,0,10] : []}>
    {item=><View testID={"row-"+item()} style={{height:40}} onPress={()=>pressed.set(item())}>
      <Text style={{width:100}}>Item {item()}</Text>
    </View>}
  </List>
  <Text>Pressed {pressed()}</Text>
  <View testID="move" onPress={()=>bar.set(24)}/>
  <View testID="reset" onPress={()=>bar.set(0)}/>
  <View testID="off" onPress={()=>enabled.set(false)}/>
</View>);
