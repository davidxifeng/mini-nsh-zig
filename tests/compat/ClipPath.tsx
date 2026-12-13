import { mount, View, signal } from "nsh";

const phase = signal(0);
const wide = signal(false);
mount(() => <View>
  <View testID="behind" style={{width:160,height:80}} onPress={()=>{}}>
    <View testID="panel" style={{width:wide()?160:100,height:80,
      clipPath:phase()===0?"inset(0 80% 0 0 round 10px)":phase()===1?"inset(0 round 10px)":"none",
      transitionProperty:"clip-path",transitionTimingFunction:"linear",transitionDuration:200}}>
      <View testID="child" style={{flex:1}} onPress={()=>{}}/>
    </View>
  </View>
  <View testID="next" onPress={()=>phase.set((phase()+1)%3)}/>
  <View testID="resize" onPress={()=>wide.set(!wide())}/>
</View>);
