import { gpuView, mount, signal, Text, View } from "nsh";
import { Player } from "livliv-nsh-native";

const Puppet = gpuView<{handle: number}>("livliv-nsh-native/puppet", {props:["handle"]});
const first = new Player(), second = new Player();
first.pause();
second.pause();
const step = signal(0);
function advance() {
  const a = first.stats, b = second.stats;
  const active = step() === 0 || step() === 3;
  const current = active ? a : b;
  const expectedWidth = step() === 2 ? 160 : 96;
  if (current.views !== 1 || (active ? b : a).views !== 0 ||
      current.width !== expectedWidth * current.scale || current.height !== 64 * current.scale)
    throw Error(JSON.stringify({step:step(), a, b}));
  step.update(n => n + 1);
}
mount(() => <View>
  <If when={step() < 3} else={<Puppet handle={first.id} style={{width:96,height:64}}/>}>
    <Puppet handle={step() === 0 ? first.id : second.id} style={{width:step() === 2 ? 160 : 96, height:64}}/>
  </If>
  <Text testID="check" onPress={advance}>Step {step()}</Text>
</View>);
