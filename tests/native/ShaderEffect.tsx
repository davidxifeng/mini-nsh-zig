import { Animated, AnimatedValue, Easing, mount, ShaderEffect, ScreenEffect, signal, View } from "nsh";

const source = `
fn shade(uv:vec2f)->vec4f {
  let c = sample_content(uv);
  return vec4f(nsh.progress * c.a,c.r,c.g,c.a);
}`;
const progress = new AnimatedValue(0);
Animated.timing(progress, {toValue:1,duration:200,easing:Easing.linear}).start();
const step = signal(0);
mount(()=><View testID="screen" style={{flex:1}}>
  <ShaderEffect testID="effect" source={step()<2 ? source : undefined}
    progress={progress} paused style={{width:80,height:40}}>
    <View testID="child" style={{flex:1,backgroundColor:step() ? "#00ff00" : "#ff0000"}}
      onPress={()=>step.update(n=>n+1)} />
  </ShaderEffect>
  <ScreenEffect source={step()===2 ? source : undefined} progress={0.25} paused />
</View>);
