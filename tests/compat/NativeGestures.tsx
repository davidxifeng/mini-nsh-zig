import { View, Text, createAnimatedValue, mount, signal } from "nsh";
const disabled=signal(false);
const scale=createAnimatedValue(2), angle=createAnimatedValue(45);
const log=signal(""), raw=signal("");
const add=(s:string)=>log.update(v=>v+s);
mount(()=><View style={{paddingTop:10}}>
  <View testID="photo" disabled={disabled()} style={{width:120,height:80,transform:[{scale},{rotate:angle}]}}
    pinch={{scale}} rotation={{angle}}
    onPinchStart={e=>add("p"+e.scale)} onPinchEnd={e=>add("P"+e.scale)}
    onRotationStart={e=>add("r"+e.rotation)} onRotationEnd={e=>add("R"+e.rotation)}/>
  <View testID="raw" style={{height:80}} onPinch={e=>raw.set(e.phase+" "+e.delta+" "+e.position.x+","+e.pagePosition.y)}>
    <View testID="child" style={{width:100,height:40}}/>
  </View>
  <View testID="stop" onPress={()=>disabled.set(true)} style={{height:20}}/>
  <Text>values {log()}</Text>
  <Text>raw {raw()}</Text>
</View>);
