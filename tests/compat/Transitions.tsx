import { mount, signal, View } from "nsh";

const on = signal(false);
const later = signal(false);
mount(() => <View>
  <View testID="fade" style={{width:on()?120:80,height:40,opacity:on()?0.2:1,
    backgroundColor:on()?"#ff0000":"#000000",transitionProperty:"opacity",
    transitionDuration:"0.2s",transitionTimingFunction:"linear"}}/>
  <View testID="ring" style={{width:80,height:40,opacity:on()?0.5:1,
    backgroundColor:on()?"#ff0000":"#000000",borderRadius:on()?16:0,
    transitionProperty:"background-color, border-radius",transitionDelay:"10ms",
    transitionDuration:80,transitionTimingFunction:"cubic-bezier(0,0,1,1)"}}/>
  <View testID="spring" style={{width:80,height:40,borderRadius:on()?10:0,
    transitionTimingFunction:"spring(100, 10, 1)"}}/>
  <View testID="instant" style={{opacity:on()?0.25:1,transitionProperty:"none",transitionDuration:100}}/>
  <View testID="late" style={{opacity:later()?0:1,transitionDuration:"100ms",transitionTimingFunction:"linear"}}/>
  <View testID="utility" class="duration-[0.08s] transition-opacity ease-linear delay-50"
    style={{width:80,height:40,opacity:on()?0:1, borderRadius:on()?10:0, transitionDelay:10}}/>
  <View testID="classSpring" class="transition-[border-radius] ease-spring-[200,15,2]"/>
  <View testID="change" onPress={() => on.set(!on())}/>
  <View testID="timer" onPress={() => setTimeout(() => later.set(true),25)}/>
</View>);
