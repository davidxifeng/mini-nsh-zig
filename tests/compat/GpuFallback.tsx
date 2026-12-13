import { gpuView, mount, Shader, ShaderEffect, ScreenEffect, shadersAvailable, signal, Text } from "nsh";

const Scene = gpuView<{handle: number; revision: number}>("example/scene", {props: ["handle", "revision"]});
const revision = signal(0);
if (shadersAvailable()) throw Error("no GPU provider loaded");
mount(() => <Scene handle={1} revision={revision()} testID="scene">
  <Shader source="fn shade(uv:vec2f)->vec4f{return vec4f(1.);}" paused>
    <ShaderEffect source="fn shade(uv:vec2f)->vec4f{return sample_content(uv);}" progress={0.5}
        onReady={()=>{throw Error("effect without a device")}}>
      <Text onPress={() => revision.update(n => n + 1)}>No GPU {revision()}</Text>
    </ShaderEffect>
    <ScreenEffect source="fn shade(uv:vec2f)->vec4f{return sample_content(uv);}" />
  </Shader>
</Scene>);
