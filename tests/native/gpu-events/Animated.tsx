import { Animated, AnimatedValue, Easing, gpuView, mount, signal, Text, View } from "nsh";

const Meter = gpuView<{ value: number; bias?: number }, { done: number }>("probe/meter", {
  props: ["value", "bias"], events: ["done"],
});
const progress = new AnimatedValue(0), bias = new AnimatedValue(7);
const sample = Animated.add(progress, 10);
const playing = signal(true), result = signal(0);
const play = () => Animated.timing(progress, {toValue: 100, duration: 200, easing: Easing.linear}).start();

mount(() => <View>
  <Text testID="play" onPress={play}>Value {result()}</Text>
  <Meter testID="meter" style={{width: 40, height: 40}}
    value={playing() ? sample : 10} bias={playing() ? bias : undefined} onDone={n => result.set(n)}
    onPress={() => playing.set(!playing())} />
</View>);
