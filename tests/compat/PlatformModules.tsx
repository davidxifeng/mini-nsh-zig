import { mount, View, Text } from "nsh";
import { BackHandler, InputAccessoryView, isAvailable, Icon, TabBar } from "nsh/mobile";
import { BackHandler as android } from "nsh/android";
import { InputAccessoryView as accessory } from "nsh/ios";
import { Head } from "nsh/web";

let reads=0;
const icon=Icon({get symbol(){ reads++; return "test" },svg:"<svg/>"});
if(isAvailable || android!==BackHandler || accessory!==InputAccessoryView ||
  reads!==1 || JSON.stringify(icon)!=='{"svg":"<svg/>","symbol":"test"}') throw Error("mobile descriptors");
for (const bad of [()=>BackHandler.on("unknown" as never,()=>true),()=>BackHandler.on("press",0 as never)]) {
  try { bad(); throw Error("accepted back handler"); } catch (e){ if(!(e instanceof TypeError))throw e; }
}
BackHandler.exitApp();
function fail():never { throw Error("read platform-only input") }
mount(()=><View style={{width:200}}>
  <Head title={fail()} />
  <View style={{height:30}}/>
  <InputAccessoryView nativeID="bar"><Text>accessory</Text></InputAccessoryView>
  <TabBar items={[{title:"a",icon}]} style={{height:50}}/>
  <View testID="after" style={{height:25}}/>
</View>);
