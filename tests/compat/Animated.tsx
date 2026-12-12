import { Animated, AnimatedNode, AnimatedValue, createAnimatedValue, Easing, mount, signal, Text, View } from "nsh";
const v = createAnimatedValue(10), w = new AnimatedValue(0);
const derived = v.diffClamp(0, 100, {snap:true});
if (!(derived instanceof AnimatedNode) || derived instanceof AnimatedValue ||
    Animated.diffClamp(v, 0, 100, {snap:true}) !== derived) throw Error("invalid graph");
const spring = Animated.sampleSpring({toValue:1, stiffness:100, damping:200});
const coast = Animated.sampleDecay({velocity:1000, clamp:[0, 100]});
if (spring.length < 10 || !spring.every(Number.isFinite) || spring[spring.length-1] !== 1 ||
    coast[0] !== 0 || coast[coast.length-1] !== 100) throw Error("invalid samples");
const events = signal(""), result = signal("");
const timing = (toValue: number) => Animated.timing(v,{toValue, duration:100, easing:Easing.linear});
const track = Animated.sequence([Animated.delay(25), timing(30), timing(10)]);
track.start(r => events.set("callback " + r.finished)).then(r => events.update(s => s + " then " + r.finished));
function read() {
  Promise.all([v.getValue(), w.getValue()]).then(([a,b]) => result.set(a.toFixed(2) + "/" + b.toFixed(2)));
}
mount(() => <View>
  <Text>{events()}</Text><Text>{result()}</Text>
  <Text testID="read" onPress={read}>Read</Text>
  <Text testID="stop" onPress={() => v.stop().then(r => result.set("Stopped " + r.value))}>Stop</Text>
  <Text testID="reset" onPress={() => track.reset()}>Reset</Text>
  <Text testID="offset" onPress={() => {v.setOffset(5); v.flattenOffset(); v.extractOffset(); v.set(1);}}>Offset</Text>
  <Text testID="loop" onPress={() => {
    v.flattenOffset(); v.set(10);
    Animated.parallel([
      Animated.loop(Animated.sequence([timing(30),timing(10)]),{iterations:2}),
      Animated.keyframes(w,{keyframes:[0, {value:40, offset:0.5}, 100],duration:200,
        iterations:2,direction:"alternate",easing:"linear"})
    ]).start().then(r => events.set("done " + r.finished));
  }}>Loop</Text>
</View>);
