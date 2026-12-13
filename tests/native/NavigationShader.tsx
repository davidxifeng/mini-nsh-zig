import { mount, signal, View } from "nsh";
import { createNavStack, Dialog, NavPage, NavStack } from "nsh/base";

const stack = createNavStack(["red"]);
const open = signal(false);
const spec = {
  source:`struct Uniforms { amount: f32 }
    fn shade(uv:vec2f)->vec4f {
      return vec4f(sample_from(uv).r, sample_to(uv).g, nsh.progress, 1.) * uniforms.amount;
    }`,
  duration:3000, uniforms:{amount:1}
};

mount(()=><View style={{flex:1}}>
  <NavStack testID="stack" state={stack} style={{flex:1}}>
    {(route:string)=><NavPage title={route} transitionShader={route==="red" ? undefined : spec}>
      <View testID={route} style={{flex:1,backgroundColor:route==="red" ? "#ff0000" : "#00ff00"}}
        onPress={()=>route==="red" ? stack.push("green") : stack.pop()} />
    </NavPage>}
  </NavStack>
  <View testID="marker" style={{position:"absolute",width:5,height:5}} onPress={()=>open.set(true)}>
    <Dialog open={open()} transitionShader={spec} style={{flex:1,backgroundColor:"#00ff00"}}>
      <View testID="close" style={{flex:1}} onPress={()=>open.set(false)}/>
    </Dialog>
  </View>
</View>);
