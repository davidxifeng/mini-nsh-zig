import {Overlay, View, Text, signal, mount} from "nsh";

const log=signal("initial");
mount(()=><View style={{width:200,height:160}}>
  <View testID="surface" style={{marginLeft:32,marginTop:10,width:150,height:130}}
    onTouchStart={()=>log.set(log()+" touch")} onPress={()=>log.set(log()+" press")}/>
  <Text>{log()}</Text>
  <Overlay testID="overlay" anchor={{x:60,y:30}} style={{width:40,height:20}}
    onPressOutside={({pagePosition:p})=>log.set(p.x+"/"+p.y)}>
    <View testID="inside" style={{width:40,height:20}} onPress={()=>log.set(log()+" inside")}/>
  </Overlay>
</View>);
