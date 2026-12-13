import { mount, Shader, shadersAvailable, signal, Text, View } from "nsh";

const source = signal("fn shade(uv:vec2f)->vec4f{return vec4f(uv,0.,1.);}");
const level = signal(0);
const status = signal("idle");
if (!shadersAvailable()) throw Error("No shader support");
mount(()=><View>
  <Text>{status()}</Text>
  <Shader source={source()} uniforms={{level:level()}} style={{width:80,height:40}}
    onError={e=>status.update(old=>old+" / "+e.message)}
    onReady={()=>status.update(old=>old+" / ready")} />
  <View testID="change" onPress={()=>level.update(n=>n+1)} />
  <View testID="replace" onPress={()=>source.set(source().replace("uv,","1.-uv,"))} />
</View>);
