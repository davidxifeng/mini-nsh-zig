import { createAnimatedValue, mount, Scroll, View, signal } from "nsh";

const offset = createAnimatedValue(7);
const enabled = signal(false), bounce = signal(false), scale = signal(0.5);
mount(() => <View>
  <Scroll testID="sheet" minimumZoomScale={0.5} maximumZoomScale={2} centerContent
    zoomable={enabled()} bouncesZoom={bounce()} zoomScale={scale()} scrollValue={offset}
    style={{width:200,height:100}}>
    <View style={{width:200,height:100}}>
      <View testID="target" onPress={()=>{}} style={{width:40,height:40}}/>
    </View>
  </Scroll>
  <View testID="follow" style={{width:10,height:10,transform:[{translateY:offset}]}}/>
  <View testID="command" onPress={()=>scale.set(2)}/>
  <View testID="enable" onPress={()=>enabled.set(true)}/>
  <View testID="bounce" onPress={()=>bounce.set(true)}/>
</View>);
