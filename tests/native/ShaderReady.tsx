import { Shader, mount, signal, Text, View } from "nsh";

const ready = signal(0), color = signal(0), revision = signal(0), visible = signal(true);
const normal = "struct Uniforms { r: f32, } fn shade(uv:vec2f) -> vec4f { return vec4f(uniforms.r, uv.y, 1., 1.); }";
const flipped = normal.replace("uv.y", "1. - uv.y");

mount(() => <View>
  <Text>Ready {ready()}</Text>
  <Text testID="source" onPress={() => revision.update(n => n + 1)}>Replace</Text>
  <Text testID="change" onPress={() => color.set(1)}>Uniform</Text>
  <If when={visible()}>
    <Shader source={revision() % 2 ? flipped : normal} paused uniforms={{r:color()}}
      style={{width:100, height:80}} onReady={() => {
        ready.update(n => n + 1);
        if (ready() === 3) visible.set(false);
      }}>
      <Text>Layer</Text>
    </Shader>
  </If>
</View>);
