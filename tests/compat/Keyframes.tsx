import { AnimatedValue, mount, signal, Text, View } from "nsh";

const size = signal(40);
const active = signal(false);
const alpha = new AnimatedValue(0.8);
const once = {height:40, animationDuration:1000, animationIterationCount:1, animationFrameRate:24};
mount(() => <View>
  <View testID="spin" class="animate-spin" style={{...once, width:size()}} />
  <View testID="bounce" class="animate-bounce" style={once} />
  <View testID="ping" class="animate-ping" style={{...once, animationDelay:"250ms", animationTimingFunction:"linear"}} />
  <View testID="pulse" class="animate-pulse" style={{...once, opacity:alpha}} />
  {active() ? <View testID="loop" style={{height:40, animationName:"bounce", animationFrameRate:30}} /> : null}
  <Text testID="resize" onPress={() => size.set(80)}>Resize</Text>
  <Text testID="toggle" onPress={() => active.set(!active())}>Toggle</Text>
</View>);
