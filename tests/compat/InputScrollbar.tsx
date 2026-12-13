import { mount, signal, Text, View } from "nsh";
import { Input, Scrollbar } from "nsh/base";

const long = signal(true);
const install = () => Scrollbar.setTheme({ mode:"always", vertical:{
  class:"absolute inset-y-0 right-0 w-[12px]", thumbClass:"w-full", accessibilityLabel:"Notes"
}});
mount(() => {
  install();
  return <View style={{width:300}}>
    <Input testID="notes" multiline value={long() ? "one\n".repeat(60) : "one"} style={{height:100}}/>
    <Text testID="reset" onPress={() => Scrollbar.setTheme(null)}>Reset</Text>
    <Text testID="install" onPress={install}>Install</Text>
    <Text testID="shrink" onPress={() => long.set(false)}>Shrink</Text>
  </View>;
});
