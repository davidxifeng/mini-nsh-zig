import { mount, ScreenTransition, ShaderTransition, signal, View } from "nsh";

const source = `
fn shade(uv:vec2f)->vec4f {
  return vec4f(sample_from(uv).r, sample_to(uv).g, nsh.progress, 1.);
}`;
const step = signal(0);
mount(()=><View testID="root" style={{flex:1}}>
  <ShaderTransition testID="swap" source={step()<3 ? source : undefined} fallback="none"
      value={step()} paused duration={2000} style={{flex:1}}>
    <View testID="child" onPress={()=>step.update(n=>n+1)}
      style={{flex:1,backgroundColor:["#ff0000","#00ff00","#0000ff","#ff0000","#00ff00"][step()]}}/>
  </ShaderTransition>
  <ScreenTransition value={step()===4} duration={2000}/>
</View>);
