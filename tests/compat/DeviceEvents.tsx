import { accentColor, effect, mount, network, setColorScheme, signal, Text, View } from "nsh";
import * as device from "nsh/device";

let reads = 0;
const sample = signal(0);
if (device.network() !== network() || !Object.isFrozen(network())) throw Error("device snapshots");
effect(() => { network(); reads++; });
function status() {
  const s = network();
  return [s.online, s.kind, s.expensive, s.constrained, s.cellularData].join(" ");
}
mount(()=><View>
  <Text>{device.lifecycle()} wakes {device.wakeCount()}</Text>
  <Text>{status()}</Text>
  <Text>{accentColor() ?? "no accent"}</Text>
  <Text onPress={()=>setColorScheme("light")}>Light</Text>
  <Text onPress={()=>setColorScheme("dark")}>Dark</Text>
  <Text onPress={()=>sample.set(reads)}>Sample</Text>
  <Text>{sample()} routes</Text>
</View>);
