import { mount, Shader, signal, View } from "nsh";

const red = signal(0);
const left = "struct Uniforms { r:f32, } fn shade(uv:vec2f) -> vec4f { let a = select(0., 1., uv.x < 0.5); return vec4f(uniforms.r * a, 0., 0., a); }";
const right = left.replace("<", ">");
mount(() => (
  <View testID="pair">
    <View testID="left">
      <Shader testID="paint" onPress={() => red.set(1)} paused source={left} uniforms={{r:red()}} style={{ width: 128, height: 64 }} />
    </View>
    <View testID="right">
      <Shader paused source={right} uniforms={{r:0}} style={{ width: 128, height: 64 }} />
    </View>
    <View testID="empty" />
  </View>
));
