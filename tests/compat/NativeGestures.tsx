import { View, Text, createAnimatedValue, mount, signal } from "nsh";
const x=createAnimatedValue(2),y=createAnimatedValue(5), pan=signal("");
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
  <View testID="drag" style={{height:80,translate:[x,y]}} pan={{x,y}} panActivation={{edge:"left",activeOffsetX:10,failOffsetY:8}}
    onPanStart={e=>pan.set("start "+e.translation.x+" "+e.origin.x+" "+e.value?.y)}
    onPanEnd={e=>pan.set((e.cancelled?"cancel":"end")+" "+e.translation.x+" "+e.value?.x+" "+e.value?.y+" "+e.velocity.x)}/>
  <Text>pan {pan()}</Text>
  <Text>values {log()}</Text>
  <Text>raw {raw()}</Text>
</View>);
