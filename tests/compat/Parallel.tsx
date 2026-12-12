import { Animated, AnimatedValue, Easing, mount, signal, Text, View } from "nsh";

const x = new AnimatedValue(0), y = new AnimatedValue(0);
const result = signal("pending");
const move = (v: AnimatedValue, toValue: number) =>
  Animated.timing(v, {toValue, duration:200, easing:Easing.linear});

function run(together: boolean) {
  x.set(0); y.set(0);
  result.set("pending");
  const group = Animated.parallel([move(x,100), move(y,40)], {stopTogether:together});
  Animated.sequence([group, move(y,80)]).start(r => result.set("finished " + r.finished));
}
mount(() => <View>
  <View testID="dot" style={{width:5,height:5,transform:[{translateX:x},{translateY:y}]}}/>
  <Text>{result()}</Text>
  <Text testID="apart" onPress={() => run(false)}>Apart</Text>
  <Text testID="together" onPress={() => run(true)}>Together</Text>
  <Text testID="switch" onPress={() => move(x,125).start()}>Replace</Text>
  <Text testID="stop" onPress={() => y.stop()}>Stop</Text>
</View>);
