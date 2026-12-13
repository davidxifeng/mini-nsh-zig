import { Overlay, View, Text, mount, setSnapToWindowMargin, signal } from "nsh";
import { Popover } from "nsh/base";

let errors = 0;
for (const value of [-1, Infinity, NaN, "3" as unknown as number]) {
  try { setSnapToWindowMargin(value); }
  catch (error) { if (error instanceof TypeError) ++errors; }
}
const open=signal(true);
mount(()=><View style={{width:180,height:120}}>
  <Text>rejected {errors}</Text>
  <View testID="edge" style={{height:24}} onPress={()=>setSnapToWindowMargin(0)}/>
  <View testID="inset" style={{height:24}} onPress={()=>setSnapToWindowMargin(16)}/>
  <Popover defaultOpen testID="pop" placement="right" align="end" trigger={<View style={{width:8,height:8}}/>}>
    <View style={{height:30,width:40}}/>
  </Popover>
  <Overlay testID="own" margin={2} style={{width:40,height:16}} anchor={{x:1,y:1}}/>
  <If when={open()}>
    <Overlay testID="outer" placement="right" style={{width:40,height:16}}
      anchor={{x:200,y:145}} onCancel={()=>open.set(false)} />
  </If>
</View>);
