import { mount, Shader, View } from "nsh";

const left = "fn shade(uv:vec2f) -> vec4f { return vec4f(0., 0., 0., select(0., 1., uv.x < 0.5)); }";
const right = left.replace("<", ">");
mount(() => (
  <View testID="pair">
    <View testID="left">
      <Shader paused source={left} style={{ width: 128, height: 64 }} />
    </View>
    <View testID="right">
      <Shader paused source={right} style={{ width: 128, height: 64 }} />
    </View>
    <View testID="empty" />
  </View>
));
