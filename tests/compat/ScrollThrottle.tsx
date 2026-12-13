import { Scroll, Text, View, signal, mount, createAnimatedValue } from "nsh";
const output = signal(""), ms = signal(3000), shown = signal(true);
const offset = createAnimatedValue(0);
mount(() => <View>
  {shown() && <Scroll testID="pane" style={{height:100}} scrollValue={offset} scrollEventThrottle={ms()}
    onScroll={e=>output.set(output()+"/"+e.offset.y)}>
    <View style={{height:800}}/>
  </Scroll>}
  <View testID="mirror" style={{height:10,transform:[{translateY:offset}]}}/>
  <View testID="drop" onPress={()=>shown.set(false)}/>
  <View testID="invalid" onPress={()=>ms.set(NaN)}/>
  <View testID="enable" onPress={()=>ms.set(200)}/>
  <Text>Sent{output()}</Text>
</View>);
