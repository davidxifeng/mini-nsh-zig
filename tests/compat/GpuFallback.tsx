import { gpuView, mount, Shader, shadersAvailable, signal, Text } from "nsh";

const Scene = gpuView<{handle: number; revision: number}>("example/scene", {props: ["handle", "revision"]});
const revision = signal(0);
if (shadersAvailable()) throw Error("no GPU provider loaded");
mount(() => <Scene handle={1} revision={revision()} testID="scene">
  <Shader source="fn shade(uv:vec2f)->vec4f{return vec4f(1.);}" paused>
    <Text onPress={() => revision.update(n => n + 1)}>No GPU {revision()}</Text>
  </Shader>
</Scene>);
