import { mount, signal, View } from "nsh";
import { Button, Input } from "nsh/base";

const busy = signal(true);
const overrides = {
  get className() { return busy() ? "w-10 h-5" : "w-20 h-5"; },
  get classList() { return { "bg-red-500": busy(), "bg-blue-500": !busy() }; },
  get children(): never { throw new Error("spread must not evaluate children"); }
};
mount(() => <View>
  <View testID="toggled" class="h-5 w-10"
    classList={{"opacity-50":busy(), "bg-blue-500":!busy(), "opacity-25":null}}/>
  <View testID="spread" {...overrides}/>
  <View testID="inline" classList={{"bg-red-500":busy()}} class="h-5 w-10 bg-blue-500 opacity-25"
    style={{backgroundColor:"#123456",opacity:1}}/>
  <View testID="trigger" classList={{"bg-red-500 hover:bg-blue-500":busy()}}
    class={busy() ? "w-10 h-5" : "w-20 h-5 bg-white"}/>
  <Input testID="field" class="w-20 h-10" classList={{"opacity-50":busy()}}/>
  <Button testID="toggle" class="w-20 h-10" selected={busy()}
    classList={{"selected:bg-red-500":true}} onPress={() => busy.set(!busy())}>Toggle</Button>
</View>);
