import { fontScale, Input, mount, signal, Text, View } from "nsh";
import { setFontScale } from "nsh/device";

let rejected = 0;
for (const value of [0, -1, Infinity, NaN, 1e300, 1e-300, "2"]) {
  try { setFontScale(value as number); }
  catch (e) { if (e instanceof TypeError) rejected++; }
}
const fixed = signal(false);
mount(() => <View style={{alignItems:"flex-start"}}>
  <Input testID="field" style={{fontSize:10}}/>
  <Text testID="plain" style={{fontSize:10,lineHeight:14}} allowFontScaling={!fixed()}>Abcd</Text>
  <Text testID="rich" maxFontSizeMultiplier={1.5} style={{fontSize:12}}>Here <Text style={{fontSize:16}}>Cap</Text></Text>
  <Text testID="fixed" allowFontScaling={false} style={{fontSize:12}}>{fontScale()} rejected {rejected}</Text>
  <Text onPress={()=>setFontScale(2)}>Zoom</Text>
  <Text onPress={()=>fixed.set(!fixed())}>Toggle</Text>
  <Text onPress={()=>setFontScale("system")}>Reset</Text>
</View>);
