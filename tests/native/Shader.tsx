import { Shader, mount, shadersAvailable, View, signal } from "nsh";

if (!shadersAvailable()) throw Error("Expected a Metal provider");
const red = signal(0);
const source = `
struct Uniforms { r: f32, }
fn shade(uv:vec2f) -> vec4f { return vec4f(uniforms.r, uv.y, 1., 1.); }
`;
mount(() => <View style={{width:180, height:100, backgroundColor:"#00ff00"}}>
  <Shader testID="gradient" onPress={() => red.set(1)} source={source}
      uniforms={{r:red()}} paused style={{width:100, height:80}}>
    <View style={{width:20, height:20, backgroundColor:"#ff0000"}}/>
  </Shader>
</View>);
