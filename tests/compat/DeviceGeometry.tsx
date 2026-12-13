import { effect, horizontalSizeClass, mount, signal, Text, View } from "nsh";
import * as device from "nsh/device";

if (device.horizontalSizeClass !== horizontalSizeClass || device.reservedRegions().length)
  throw Error("device exports");
let changes = 0;
const reads = signal(0);
effect(() => { horizontalSizeClass(); changes++; });
mount(() => <View>
  <Text>{horizontalSizeClass()} {device.verticalSizeClass()} {device.pixelRatio()}</Text>
  <Text onPress={()=>reads.set(changes)}>Read</Text>
  <Text>{reads()} horizontal changes</Text>
</View>);
