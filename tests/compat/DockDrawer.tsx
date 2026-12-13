import { mount, signal, Text, View } from "nsh";
import { DockArea, type DockAreaRef } from "nsh/base";

let dock: DockAreaRef | undefined;
const width = signal(420), changes = signal(0);
const pane = (id: string) => {
  const clicks = signal(0);
  return <Text testID={id} onPress={() => clicks.update(n => n+1)}>{id} {clicks()}</Text>;
};
mount(() => <View>
  <DockArea style={{width:width(),height:240}} ref={v => dock = v}
    defaultLayout={{center:{type:"tabs",panels:["body"]},
      left:{layout:{type:"tabs",panels:["files"]},size:160},
      bottom:{layout:{type:"tabs",panels:["logs"]},open:false,size:120}}}
    onLayoutChange={() => changes.update(n => n+1)}
    tabBarClass="h-[24px]" renderPanel={({id}) => pane(id)}/>
  <Text>Edits {changes()}</Text>
  <Text testID="left" onPress={() => dock?.toggleDock("left")}>Toggle</Text>
  <Text testID="bottom" onPress={() => dock?.setDockOpen("bottom",true)}>Bottom</Text>
  <Text testID="width" onPress={() => width.set(width() === 420 ? 720 : 420)}>Resize</Text>
  <Text testID="shrink" onPress={() => dock?.setDockSize("left",75)}>Shrink</Text>
</View>);
