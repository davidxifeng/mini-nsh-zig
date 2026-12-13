import { createAnimatedValue, List, Scroll, Text, View, signal, mount } from "nsh";

const busy = signal(false), requests = signal(0), shown = signal(true);
const distance = createAnimatedValue(3), position = createAnimatedValue(0);
function refresh() {
  requests.set(requests()+1);
  busy.set(true);
}
mount(() => <View>
  <View testID="follow" style={{height:10, transform:[{translateY:position}]}}/>
  <View testID="arrow" style={{height:10, transform:[{translateY:distance}]}}/>
  <Scroll testID="custom" style={{height:100}} refreshIndicator={{height:50}}
    pullValue={distance} scrollValue={position} refreshing={busy()} onRefresh={refresh}>
    <View style={{height:300}}/>
  </Scroll>
  {shown() && <List testID="feed" style={{height:90}} each={[1,2]} itemHeight={35}
    refreshing={busy()} onRefresh={refresh}>
    {item=><Text>{item()}</Text>}
  </List>}
  <View testID="stop" onPress={()=>busy.set(false)}/>
  <View testID="hide" onPress={()=>shown.set(false)}/>
  <Text>Requests {requests()}</Text>
</View>);
