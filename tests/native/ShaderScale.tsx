import { Shader, mount, signal } from "nsh";
const scale = signal(1);
const source = "fn shade(uv:vec2f)->vec4f{return vec4f(nsh.scale * 0.25,0.,0.,1.);}";
mount(()=><Shader testID="gradient" source={source} paused renderScale={scale()}
  onPress={()=>scale.set(scale()===1 ? 0.5 : 2)} style={{width:80,height:40}}/>);
