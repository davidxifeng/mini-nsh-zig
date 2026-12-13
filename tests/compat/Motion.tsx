import { createMotion, mount, signal, Text, View, type MotionSpec } from "nsh";
const m = createMotion({enter:"fadeInUp",frameRate:30,delay:50,duration:200,easing:"linear"});
const done = signal(false);
const turn: MotionSpec = {keyframes:[{rotate:"0deg"},{rotate:"0.5turn"}],duration:100,easing:"linear"};
mount(() => <View>
  <View testID="card" style={{width:50,height:40,...m.style}}/>
  <Text testID="hide" onPress={() => m.play("fadeOutDown").then(r => done.set(r.finished))}>Fade</Text>
  <Text testID="turn" onPress={() => m.play(turn)}>Turn</Text>
  <Text testID="reset" onPress={m.reset}>Reset</Text>
  <Text>{done() ? "Finished" : "Waiting"}</Text>
</View>);
