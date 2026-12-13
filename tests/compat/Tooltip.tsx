import { mount, signal, Text, View, Input } from "nsh";
import { Tooltip, Button } from "nsh/base";

const model = signal("Before");
const enabled = signal(true), pinned = signal(false), attached = signal(true);
const events = signal(""), touches = signal("");
const record = (event:string) => events.update(s => s + event);
mount(() => <View style={{width:400,height:400,padding:40}}>
  <Button testID="a" style={{width:100,height:40}} onPress={() => record("!")}
    tooltip={<Tooltip onOpenChange={e => record(e.reason)} onOpen={() => record("+")} onClose={() => record("-")}
      style={{width:80,height:24}}><View testID="bubble" style={{width:80,height:24}}><Text>First</Text></View></Tooltip>}>
    <Text>A</Text>
  </Button>
  <View testID="b" style={{height:35}} tooltip={<Text>Second</Text>}><Text>B</Text></View>
  <Input testID="c" focusStyle={{opacity:0.8}} style={{height:35}} tooltip={<Tooltip delay={0} disabled={!enabled()}><Text>Third</Text></Tooltip>}/>
  <View testID="d" style={{height:35}} tooltip={<Tooltip open={pinned()} delay={Infinity}><Text>Manual</Text></Tooltip>}/>
  <View testID="disable" onPress={() => enabled.set(false)}><Text>Disable</Text></View>
  <View testID="pin" onPress={() => pinned.set(!pinned())}><Text>Pin</Text></View>
  <View testID="remove" onPress={() => attached.set(false)}><Text>Remove</Text></View>
  <If when={attached()}>
    <View testID="pending" style={{height:30}} tooltip={<Tooltip delay={200} onOpen={() => record("late")}><Text>Pending</Text></Tooltip>}/>
  </If>
  <Text testID="model" tooltip={model()}>Model</Text>
  <View testID="update" onPress={() => model.set(model()==="Before"?"Voice model":"Voice model 2")}/>
  <Text>History{events()}</Text>
  <View testID="outer-tip" style={{height:30}} tooltip={<Text>Outer</Text>}
    onTouchStart={() => touches.set("down")} onTouchEnd={() => touches.update(s => s + " up")}>
    <View testID="inner-tip" style={{height:25}} tooltip={<Text>Inner</Text>}/>
  </View>
  <Text>Touch {touches()}</Text>
</View>);
