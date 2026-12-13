import {mount, signal, Text, View, type PressEvent} from "nsh";
import {Button} from "nsh/base";

const order = signal(""), result = signal("");
function record(kind:string, e:PressEvent) {
  order.set(order()+kind);
  const m=e.modifiers;
  result.set([e.position.x,e.position.y,e.pagePosition.x,e.pagePosition.y,
    +m.control,+m.alt,+m.shift,+m.platform,+m.altGraph,e.clickCount].join("/"));
}
mount(()=><View style={{padding:20}}>
  <Button testID="go" style={{width:100,height:40}}
    onPressDown={e=>record("d",e)} onPressUp={e=>record("u",e)}
    onPress={e=>record("p",e)}>Test</Button>
  <View style={{width:120,height:50,padding:5}}
    onPressDown={e=>record("d",e)} onPressUp={e=>record("u",e)} onPress={e=>record("p",e)}>
    <View style={{width:100,height:40}} testID="child" delayLongPress={800}
      onLongPress={e=>{order.set(order()+"h"+e.position.x);}}/>
  </View>
  <Text>{order()}</Text>
  <Text>{result()}</Text>
</View>);
